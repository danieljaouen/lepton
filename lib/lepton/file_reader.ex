defmodule Lepton.FileReader do
  @moduledoc """
  A file opened for reading as an I/O device: what commands read their
  input from (`Lepton.Commands.Core.open_input/2`, the shell's `<`).

  Like `File.open(path, [:read, :binary])`, but byte for byte: Erlang's
  file I/O server turns "\\r\\n" into "\\n" when it reads a line
  (`file:read_line/1`), which changed the lines of Windows text files and
  binary files read by `head`, `grep`, `wc`, `sort`... Here a line is
  everything up to and including "\\n", as on Unix.

  It answers the I/O requests readers make (`get_line`, `get_chars`,
  `requests`, `getopts`, `setopts`) and the file requests `position` and
  `close` (`File.close/1`). The process that opened it owns it: when that
  process ends, the file is closed.
  """

  @chunk 65_536

  @doc "Open `path`: `{:ok, device}` or `{:error, reason}`, as `File.open/2`."
  def open(path) do
    owner = self()
    ref = make_ref()

    pid =
      spawn(fn ->
        case :file.open(String.to_charlist(path), [:read, :binary, :raw]) do
          {:ok, fd} ->
            send(owner, {ref, :ok})
            loop(%{fd: fd, buf: "", owner: Process.monitor(owner)})

          {:error, _} = e ->
            send(owner, {ref, e})
        end
      end)

    receive do
      {^ref, :ok} -> {:ok, pid}
      {^ref, e} -> e
    end
  end

  defp loop(st) do
    receive do
      {:io_request, from, reply_as, req} ->
        {reply, st} = request(req, st)
        send(from, {:io_reply, reply_as, reply})
        loop(st)

      {:file_request, from, ref, :close} ->
        send(from, {:file_reply, ref, :file.close(st.fd)})

      {:file_request, from, ref, {:position, at}} ->
        {reply, st} = position(at, st)
        send(from, {:file_reply, ref, reply})
        loop(st)

      {:file_request, from, ref, _other} ->
        send(from, {:file_reply, ref, {:error, :enotsup}})
        loop(st)

      {:DOWN, mon, :process, _, _} when mon == st.owner ->
        :file.close(st.fd)

      _ ->
        loop(st)
    end
  end

  defp request({:get_line, _enc, _prompt}, st), do: line(st)
  defp request({:get_line, _prompt}, st), do: line(st)
  defp request({:get_chars, _enc, _prompt, n}, st), do: chars(n, st)
  defp request({:get_chars, _prompt, n}, st), do: chars(n, st)
  defp request({:getopts}, st), do: {[binary: true, encoding: :latin1], st}
  defp request({:setopts, _opts}, st), do: {:ok, st}

  defp request({:requests, reqs}, st) do
    Enum.reduce(reqs, {:ok, st}, fn req, {_, st} -> request(req, st) end)
  end

  defp request(_req, st), do: {{:error, :request}, st}

  # Up to and including the next "\n" (or what's left at the end).
  defp line(%{buf: buf} = st) do
    case :binary.match(buf, "\n") do
      {i, 1} ->
        {binary_part(buf, 0, i + 1), %{st | buf: binary_part(buf, i + 1, byte_size(buf) - i - 1)}}

      :nomatch ->
        more(st, [buf])
    end
  end

  # (a long line: each chunk is searched once, the line kept as a list)
  defp more(st, acc) do
    case :file.read(st.fd, @chunk) do
      {:ok, data} ->
        case :binary.match(data, "\n") do
          {i, 1} -> {IO.iodata_to_binary(Enum.reverse([binary_part(data, 0, i + 1) | acc])), %{st | buf: binary_part(data, i + 1, byte_size(data) - i - 1)}}
          :nomatch -> more(st, [data | acc])
        end

      _ ->
        case IO.iodata_to_binary(Enum.reverse(acc)) do
          "" -> {:eof, %{st | buf: ""}}
          rest -> {rest, %{st | buf: ""}}
        end
    end
  end

  # Up to `n` bytes: what's buffered, else a read.
  defp chars(n, %{buf: ""} = st) do
    case :file.read(st.fd, max(n, 1)) do
      {:ok, data} -> {data, st}
      :eof -> {:eof, st}
      {:error, _} = e -> {e, st}
    end
  end

  defp chars(n, %{buf: buf} = st) when byte_size(buf) <= n, do: {buf, %{st | buf: ""}}

  defp chars(n, %{buf: buf} = st) do
    {binary_part(buf, 0, n), %{st | buf: binary_part(buf, n, byte_size(buf) - n)}}
  end

  # The file's position is past what's buffered: a position from the
  # current one counts from where the reader is.
  defp position(at, st) do
    at =
      case at do
        :cur -> {:cur, -byte_size(st.buf)}
        {:cur, off} -> {:cur, off - byte_size(st.buf)}
        other -> other
      end

    {:file.position(st.fd, at), %{st | buf: ""}}
  end
end
