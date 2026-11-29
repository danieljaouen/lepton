defmodule Lepton.Traceroute do
  @moduledoc """
  `traceroute`: the routers on the way to a host. ICMP echo requests go
  out with a time-to-live of 1, 2, 3...; the router where one runs out
  says so (ICMP time exceeded), and the host itself answers (echo
  reply). Three probes a hop by default.

  No root needed: the probes go through an unprivileged ICMP ("ping")
  socket, and the routers' errors come back on its error queue
  (`IP_RECVERR`), each with the router's address and the probe it's
  about (its sequence number).
  """

  @payload :binary.copy(<<0x4C>>, 32)

  @doc """
  Trace the way to `ip` (IPv4). `opts`: `:first` (1), `:max` (30),
  `:queries` (3), `:wait` (ms, 3000), `:hop` (a function given each hop's
  results as they come: `{ttl, [probe]}`, a probe being `{addr, ms,
  note}` or `:timeout`). Returns `{:ok, reached?}` or `{:error, why}`.
  """
  def trace(ip, opts \\ []) do
    first = opts[:first] || 1
    max = opts[:max] || 30
    queries = opts[:queries] || 3
    wait = opts[:wait] || 3000
    hop = opts[:hop] || fn _ -> :ok end

    with {:ok, s} <- open() do
      try do
        reached =
          Enum.reduce_while(first..max//1, false, fn ttl, _ ->
            results = probe_hop(s, ip, ttl, queries, wait)
            hop.({ttl, results})
            if Enum.any?(results, &match?({^ip, _, _}, &1)), do: {:halt, true}, else: {:cont, false}
          end)

        {:ok, reached}
      after
        :socket.close(s)
      end
    end
  end

  defp open do
    with {:ok, s} <- :socket.open(:inet, :dgram, 1),
         :ok <- :socket.setopt(s, {:ip, :recverr}, true) do
      {:ok, s}
    else
      {:error, :eacces} -> {:error, "ICMP sockets aren't allowed for this user (net.ipv4.ping_group_range)"}
      {:error, why} -> {:error, "can't open an ICMP socket: #{inspect(why)}"}
    end
  end

  # One hop: its probes sent together, then their answers (or not) gathered.
  defp probe_hop(s, ip, ttl, queries, wait) do
    :ok = :socket.setopt(s, {:ip, :ttl}, ttl)

    sent =
      for q <- 1..queries do
        seq = rem(ttl * 16 + q, 65536)
        t = System.monotonic_time(:microsecond)
        :socket.sendto(s, echo(seq), %{family: :inet, addr: ip, port: 0})
        {seq, t}
      end

    deadline = System.monotonic_time(:millisecond) + wait
    answers = gather(s, Map.new(sent), %{}, deadline)

    for {seq, t} <- sent do
      case answers[seq] do
        nil -> :timeout
        {addr, at, note} -> {addr, (at - t) / 1000, note}
      end
    end
  end

  # Both queues read in turn (one socket can't be read from two processes
  # at once: the reads wait for each other): replies, then errors, then a
  # millisecond's pause, until each probe is answered or the wait is over.
  defp gather(s, pending, got, deadline) do
    got =
      Enum.reduce(replies(s, []) ++ errors(s, []), got, fn {seq, addr, at, note}, got ->
        if Map.has_key?(pending, seq) and not Map.has_key?(got, seq), do: Map.put(got, seq, {addr, at, note}), else: got
      end)

    cond do
      map_size(got) == map_size(pending) -> got
      System.monotonic_time(:millisecond) >= deadline -> got
      true ->
        receive do
        after
          1 -> gather(s, pending, got, deadline)
        end
    end
  end

  # The host's echo replies.
  defp replies(s, acc) do
    case :socket.recvfrom(s, 0, [], 0) do
      {:ok, {%{addr: addr}, <<0, 0, _ck::16, _id::16, seq::16, _::binary>>}} -> replies(s, [{seq, addr, System.monotonic_time(:microsecond), nil} | acc])
      {:ok, _} -> replies(s, acc)
      _ -> acc
    end
  end

  # The routers' errors: time exceeded on the way, unreachable at the end.
  defp errors(s, acc) do
    case :socket.recvmsg(s, 0, 0, [:errqueue], 0) do
      {:ok, msg} ->
        case classify(msg) do
          {seq, addr, note} -> errors(s, [{seq, addr, System.monotonic_time(:microsecond), note} | acc])
          nil -> errors(s, acc)
        end

      _ ->
        acc
    end
  end

  # An echo request; the kernel sets its ID (and checksum) for a ping socket.
  defp echo(seq), do: <<8, 0, 0::16, 0::16, seq::16>> <> @payload

  @doc """
  An error-queue message as `{seq, router, note}`: the probe it's about
  (from the probe's header, given back), who said so, and a mark for an
  unreachable (`!N`, `!H`, `!P`, `!X`, ...) or nil.
  """
  def classify(%{iov: [<<8, 0, _ck::16, _id::16, seq::16, _::binary>> | _], ctrl: ctrl}) do
    Enum.find_value(ctrl, fn
      %{level: :ip, type: :recverr, value: %{origin: :icmp, offender: %{addr: addr}} = v} -> {seq, addr, note(v)}
      _ -> nil
    end)
  end

  def classify(_), do: nil

  defp note(%{type: :time_exceeded}), do: nil

  defp note(%{type: t, code: code}) when t in [:dest_unreach, 3] do
    case code do
      0 -> "!N"
      1 -> "!H"
      2 -> "!P"
      3 -> nil
      4 -> "!F"
      5 -> "!S"
      c when c in [9, 10, 13] -> "!X"
      c -> "!<#{c}>"
    end
  end

  defp note(_), do: nil

  @doc "A hop's line, as traceroute writes it: ` 3  name (addr)  1.234 ms  1.250 ms *`."
  def line({ttl, results}, name_of) do
    {parts, _} =
      Enum.map_reduce(results, nil, fn
        :timeout, last ->
          {"*", last}

        {addr, ms, note}, last ->
          time = :erlang.float_to_binary(ms / 1, decimals: 3) <> " ms" <> if(note, do: " " <> note, else: "")
          if addr == last, do: {time, last}, else: {name_of.(addr) <> "  " <> time, addr}
      end)

    String.pad_leading(Integer.to_string(ttl), 2) <> "  " <> Enum.join(parts, "  ")
  end
end
