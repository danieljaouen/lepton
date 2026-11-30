defmodule Lepton.DD do
  @moduledoc """
  `dd`: copy a file (or a device, or standard input) block by block, as
  GNU dd does: `if=`, `of=`, `bs=` (or `ibs=` and `obs=`), `count=`,
  `skip=`, `seek=`, `conv=` (`notrunc`, `fsync`, `fdatasync`, `sync`,
  `excl`, `nocreat`), `status=` (`none`, `noxfer`, `progress`) and
  `iflag=`/`oflag=` (`fullblock`, `count_bytes`, `skip_bytes`,
  `seek_bytes`). Sizes take GNU's suffixes (`c` `w` `b` `kB` `K` `KiB`
  `MB` `M` `MiB` `GB` `G` `GiB` ... and `NxM`). The summary (`N+M
  records in` ...) goes to standard error.
  """

  alias Lepton.{Ctx, IO}

  @units %{
    "c" => 1, "w" => 2, "b" => 512,
    "kB" => 1000, "K" => 1024, "KiB" => 1024, "k" => 1024,
    "MB" => 1_000_000, "M" => 1_048_576, "MiB" => 1_048_576,
    "GB" => 1_000_000_000, "G" => 1_073_741_824, "GiB" => 1_073_741_824,
    "TB" => 1_000_000_000_000, "T" => 1_099_511_627_776, "TiB" => 1_099_511_627_776
  }

  @doc "Run `dd` with its operands; the exit status."
  def main(args, ctx) do
    case options(args) do
      {:ok, o} ->
        try do
          copy(o, ctx)
        catch
          {:dd_error, msg} ->
            IO.err(ctx, "dd: " <> msg)
            1
        end

      {:error, msg} ->
        IO.err(ctx, "dd: " <> msg)
        1
    end
  end

  @doc "GNU dd's sizes: `4M`, `1KiB`, `2x512`, `512` ... (nil if not one)."
  def size(s) do
    s
    |> String.split("x")
    |> Enum.reduce_while(1, fn part, acc ->
      case Regex.run(~r/^(\d+)([A-Za-z]*)$/, part) do
        [_, n, ""] -> {:cont, acc * String.to_integer(n)}
        [_, n, u] when is_map_key(@units, u) -> {:cont, acc * String.to_integer(n) * @units[u]}
        _ -> {:halt, nil}
      end
    end)
  end

  @defaults %{bs: 512, ibs: nil, obs: nil, count: nil, skip: 0, seek: 0, conv: [], status: nil, iflag: [], oflag: [], if: nil, of: nil}

  defp options(args) do
    Enum.reduce_while(args, {:ok, @defaults}, fn arg, {:ok, o} ->
      case String.split(arg, "=", parts: 2) do
        [k, v] ->
          case operand(k, v, o) do
            {:ok, o} -> {:cont, {:ok, o}}
            err -> {:halt, err}
          end

        _ ->
          {:halt, {:error, "unrecognized operand '#{arg}'"}}
      end
    end)
  end

  defp operand(k, v, o) when k in ["if", "of"], do: {:ok, Map.put(o, String.to_atom(k), v)}

  defp operand(k, v, o) when k in ["bs", "ibs", "obs", "count", "skip", "seek"] do
    case size(v) do
      nil -> {:error, "invalid number: '#{v}'"}
      0 when k in ["bs", "ibs", "obs"] -> {:error, "invalid number: '#{v}'"}
      n -> {:ok, Map.put(o, String.to_atom(k), n)}
    end
  end

  defp operand(k, v, o) when k in ["conv", "iflag", "oflag"],
    do: {:ok, Map.update!(o, String.to_atom(k), &(&1 ++ String.split(v, ",", trim: true)))}

  defp operand("status", v, o) when v in ["none", "noxfer", "progress"], do: {:ok, %{o | status: v}}
  defp operand("status", v, _), do: {:error, "invalid status level: '#{v}'"}
  defp operand(k, _, _), do: {:error, "unrecognized operand '#{k}'"}

  defp fail(msg), do: throw({:dd_error, msg})

  # -- the copy -------------------------------------------------------------------------------

  defp copy(o, ctx) do
    ibs = o.ibs || o.bs
    obs = o.obs || o.bs
    input = open_in(o.if, ctx)

    try do
      output = open_out(o, obs, ctx)

      try do
        skip(input, o, ibs)
        now = System.monotonic_time(:microsecond)
        st = %{in_full: 0, in_part: 0, out_full: 0, out_part: 0, read: 0, written: 0, start: now, shown: nil, pending: <<>>}
        st = loop(input, output, o, ibs, obs, st, ctx)
        st = drain(output, obs, st, true)
        if "fsync" in o.conv or "fdatasync" in o.conv or "sync" in o.oflag, do: sync(output)
        if st.shown, do: IO.write(ctx.stderr, "\n")
        report(st, o, ctx)
        0
      after
        close(output)
      end
    after
      close(input)
    end
  end

  defp loop(input, output, o, ibs, obs, st, ctx) do
    by_bytes = "count_bytes" in o.iflag

    left =
      cond do
        o.count == nil -> ibs
        by_bytes -> min(ibs, o.count - st.read)
        st.in_full + st.in_part >= o.count -> 0
        true -> ibs
      end

    if left <= 0 do
      st
    else
      case read(input, left, "fullblock" in o.iflag) do
        :eof ->
          st

        data ->
          got = byte_size(data)
          # (conv=sync: a short block padded to the full size)
          data = if "sync" in o.conv and got < ibs, do: data <> :binary.copy(<<0>>, ibs - got), else: data
          st = if got == ibs, do: %{st | in_full: st.in_full + 1}, else: %{st | in_part: st.in_part + 1}
          st = drain(output, obs, %{st | read: st.read + got, pending: st.pending <> data}, false)
          loop(input, output, o, ibs, obs, progress(st, o, ctx), ctx)
      end
    end
  end

  # Write out what's pending, obs at a time (and, at the end, what's left).
  defp drain(output, obs, st, last) do
    cond do
      byte_size(st.pending) >= obs ->
        <<block::binary-size(^obs), rest::binary>> = st.pending
        write(output, block)
        drain(output, obs, %{st | pending: rest, out_full: st.out_full + 1, written: st.written + obs}, last)

      last and st.pending != <<>> ->
        write(output, st.pending)
        %{st | pending: <<>>, out_part: st.out_part + 1, written: st.written + byte_size(st.pending)}

      true ->
        st
    end
  end

  # -- ends -----------------------------------------------------------------------------------

  defp open_in(nil, ctx), do: {:dev, ctx.stdin}

  defp open_in(name, ctx) do
    path = Ctx.path(ctx, name)

    with :ok <- Lepton.Users.check_read(ctx, path),
         {:ok, fd} <- File.open(path, [:read, :binary, :raw]) do
      {:file, fd}
    else
      {:error, r} -> fail("failed to open '#{name}': #{why(r)}")
    end
  end

  defp open_out(%{of: nil}, _obs, ctx), do: {:dev, ctx.stdout}

  defp open_out(o, obs, ctx) do
    path = Ctx.path(ctx, o.of)
    exists = File.exists?(path)
    device = match?({:ok, %{type: t}} when t in [:device, :other], File.stat(path))

    cond do
      "excl" in o.conv and exists -> fail("failed to open '#{o.of}': File exists")
      "nocreat" in o.conv and not exists -> fail("failed to open '#{o.of}': No such file or directory")
      true -> :ok
    end

    # (read and write: a device or a kept file isn't truncated on opening)
    with :ok <- Lepton.Users.check_write(ctx, path),
         {:ok, fd} <- File.open(path, [:read, :write, :binary, :raw]) do
      at = if "seek_bytes" in o.oflag, do: o.seek, else: o.seek * obs
      {:ok, _} = :file.position(fd, at)
      # (as GNU dd: a file is cut at where writing starts, unless conv=notrunc)
      if not device and "notrunc" not in o.conv, do: :file.truncate(fd)
      {:file, fd}
    else
      {:error, r} -> fail("failed to open '#{o.of}': #{why(r)}")
    end
  end

  defp skip(_input, %{skip: 0}, _ibs), do: :ok

  defp skip(input, o, ibs) do
    n = if "skip_bytes" in o.iflag, do: o.skip, else: o.skip * ibs

    case input do
      {:file, fd} -> {:ok, _} = :file.position(fd, {:cur, n})
      {:dev, _} -> discard(input, n)
    end
  end

  defp discard(_input, 0), do: :ok

  defp discard(input, n) do
    case read(input, min(n, 65_536), false) do
      :eof -> :ok
      data -> discard(input, n - byte_size(data))
    end
  end

  defp read({:file, fd}, n, _full) do
    case :file.read(fd, n) do
      {:ok, data} -> data
      :eof -> :eof
      {:error, r} -> fail("error reading: #{why(r)}")
    end
  end

  defp read({:dev, nil}, _, _), do: :eof

  defp read({:dev, dev}, n, full) do
    case IO.read_chars(dev, n) do
      :eof -> :eof
      data when full and byte_size(data) < n ->
        case read({:dev, dev}, n - byte_size(data), true) do
          :eof -> data
          more -> data <> more
        end

      data ->
        data
    end
  end

  defp write({:file, fd}, data) do
    case :file.write(fd, data) do
      :ok -> :ok
      {:error, r} -> fail("error writing: #{why(r)}")
    end
  end

  defp write({:dev, dev}, data), do: IO.write(dev, data)

  defp sync({:file, fd}), do: :file.sync(fd)
  defp sync(_), do: :ok

  defp close({:file, fd}), do: File.close(fd)
  defp close(_), do: :ok

  defp why(:eacces), do: "Permission denied"
  defp why(:enoent), do: "No such file or directory"
  defp why(:eisdir), do: "Is a directory"
  defp why(:enospc), do: "No space left on device"
  defp why(r), do: :file.format_error(r) |> to_string()

  # -- what it says ---------------------------------------------------------------------------

  # status=progress: the bytes so far, once a second.
  defp progress(st, %{status: "progress"}, ctx) do
    now = System.monotonic_time(:microsecond)

    if now - (st.shown || st.start) >= 1_000_000 do
      IO.write(ctx.stderr, "\r" <> copied(st.written, now - st.start, true) <> "  ")
      %{st | shown: now}
    else
      st
    end
  end

  defp progress(st, _, _), do: st

  defp report(_st, %{status: "none"}, _ctx), do: :ok

  defp report(st, o, ctx) do
    lines = "#{st.in_full}+#{st.in_part} records in\n#{st.out_full}+#{st.out_part} records out\n"
    lines = if o.status == "noxfer", do: lines, else: lines <> copied(st.written, System.monotonic_time(:microsecond) - st.start, false) <> "\n"
    IO.write(ctx.stderr, lines)
  end

  @doc """
  GNU dd's line: `1048576 bytes (1.0 MB, 1.0 MiB) copied, 0.0123 s, 85.2 MB/s`
  (`whole`: the seconds as a whole number, as its progress line has them).
  """
  def copied(bytes, micros, whole \\ false) do
    secs = micros / 1_000_000
    sizes = Enum.reject([bytes >= 1000 && human(bytes, 1000, ~w(kB MB GB TB PB)), bytes >= 1024 && human(bytes, 1024, ~w(KiB MiB GiB TiB PiB))], &(!&1))
    paren = if sizes == [], do: "", else: " (" <> Enum.join(sizes, ", ") <> ")"
    time = if whole, do: "#{trunc(secs)} s", else: seconds(secs) <> " s"
    rate = if secs > 0, do: human_rate(bytes / secs), else: "Infinity B/s"
    "#{bytes} bytes#{paren} copied, #{time}, #{rate}"
  end

  # n in the largest unit it's at least one of; two digits or more whole,
  # one with a decimal, as GNU dd writes them.
  defp human(n, base, units), do: human(n / base, base, units, 0)

  defp human(v, base, units, i) when v >= base and i < length(units) - 1, do: human(v / base, base, units, i + 1)

  defp human(v, _base, units, i) do
    unit = Enum.at(units, i)
    if v >= 10, do: "#{round(v)} #{unit}", else: "#{:erlang.float_to_binary(v / 1, decimals: 1)} #{unit}"
  end

  defp human_rate(r) when r < 1000, do: "#{round(r)} B/s"
  defp human_rate(r), do: human(r, 1000, ~w(kB MB GB TB PB)) <> "/s"

  # (about six significant digits, as GNU dd prints the time)
  defp seconds(s) when s <= 0, do: "0"

  defp seconds(s) do
    digits = max(0, 5 - floor(:math.log10(s)))
    s |> :erlang.float_to_binary(decimals: digits) |> String.trim_trailing("0") |> String.trim_trailing(".")
  end
end
