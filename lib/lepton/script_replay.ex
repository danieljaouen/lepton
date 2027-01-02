defmodule Lepton.ScriptReplay do
  @moduledoc """
  `scriptreplay`: play back a session `script` recorded, at the speed it
  was typed and shown, as util-linux's scriptreplay.

  It reads the timing file `script -T` wrote, in either of util-linux's
  formats: classic (`SECONDS BYTES` a line, the output's) or advanced
  (`O SECONDS BYTES` for output, `I ...` for input, and `H`/`S` lines of
  information and signals, which are skipped). For each line it waits
  SECONDS (divided by `-d`, at most `-m`), then writes the next BYTES of
  the log (the typescript's output, or with `-x in` its input). The
  typescript's `Script started on ...` line is skipped. With `-B`, input
  and output come from one file, in the order they were written.

  On a terminal, keys steer it: Space pauses and resumes, → while paused
  shows the next step, ↑ and ↓ make it faster and slower, `q` (or C-c)
  stops.
  """

  alias Lepton.{IO, TTY}

  @usage "scriptreplay [-t] TIMING [TYPESCRIPT [DIVISOR]] | scriptreplay -T TIMING [-s FILE | -O FILE | -I FILE | -B FILE] [-d DIVISOR] [-m MAXDELAY] [-x out|in]"

  def usage, do: @usage

  def cli(args, ctx) do
    o0 = %{timing: nil, out: nil, in: nil, both: nil, divisor: nil, maxdelay: nil, stream: "out", positional: []}

    with {:ok, o} <- parse(args, o0),
         {:ok, o} <- positional(o),
         {:ok, entries} <- read_timing(ctx, o.timing),
         {:ok, files} <- open_logs(ctx, o) do
      try do
        replay(ctx, entries, files, o)
      after
        for f <- Enum.uniq(Map.values(files)), f != nil, do: File.close(f)
      end
    else
      {:error, msg} ->
        IO.err(ctx, "scriptreplay: " <> msg)
        1
    end
  end

  @takes %{"-t" => :timing, "--timing" => :timing, "-T" => :timing, "--log-timing" => :timing, "-s" => :out, "--typescript" => :out,
           "-O" => :out, "--log-out" => :out, "-I" => :in, "--log-in" => :in, "-B" => :both, "--log-io" => :both,
           "-d" => :divisor, "--divisor" => :divisor, "-m" => :maxdelay, "--maxdelay" => :maxdelay, "-x" => :stream, "--stream" => :stream}

  defp parse([], o), do: {:ok, %{o | positional: Enum.reverse(o.positional)}}
  defp parse(["--" | rest], o), do: {:ok, %{o | positional: Enum.reverse(o.positional) ++ rest}}
  defp parse([f, v | rest], o) when is_map_key(@takes, f), do: with({:ok, o} <- put(o, @takes[f], v), do: parse(rest, o))
  defp parse([f], _o) when is_map_key(@takes, f), do: {:error, "option requires an argument -- '#{String.trim_leading(f, "-")}'\nusage: " <> @usage}

  defp parse(["--" <> long = arg | rest], o) do
    case String.split(long, "=", parts: 2) do
      [k, v] when is_map_key(@takes, "--" <> k) -> with({:ok, o} <- put(o, @takes["--" <> k], v), do: parse(rest, o))
      _ -> {:error, "unrecognized option '#{arg}'\nusage: " <> @usage}
    end
  end

  defp parse(["-" <> <<c::binary-size(1), v::binary>> = arg | rest], o) when v != "" do
    if is_map_key(@takes, "-" <> c),
      do: with({:ok, o} <- put(o, @takes["-" <> c], v), do: parse(rest, o)),
      else: {:error, "invalid option -- '#{arg}'\nusage: " <> @usage}
  end

  defp parse(["-" <> _ = arg | _], _o) when arg != "-", do: {:error, "invalid option -- '#{arg}'\nusage: " <> @usage}
  defp parse([a | rest], o), do: parse(rest, %{o | positional: [a | o.positional]})

  defp put(o, key, v) when key in [:divisor, :maxdelay] do
    case Float.parse(v) do
      {n, ""} when n > 0 -> {:ok, Map.put(o, key, n)}
      _ -> {:error, "invalid #{if key == :divisor, do: "speed divisor", else: "maximum delay"}: '#{v}'"}
    end
  end

  defp put(o, :stream, v) when v in ["out", "in"], do: {:ok, %{o | stream: v}}
  defp put(_o, :stream, v), do: {:error, "unsupported stream '#{v}' (out or in)"}
  defp put(o, key, v), do: {:ok, Map.put(o, key, v)}

  # TIMING [TYPESCRIPT [DIVISOR]], as far as the options haven't said them.
  defp positional(%{positional: []} = o), do: if(o.timing, do: defaults(o), else: {:error, "timing file not specified\nusage: " <> @usage})
  defp positional(%{positional: [_, _, _, extra | _]}), do: {:error, "unexpected argument: #{extra}"}

  defp positional(%{positional: ps} = o) do
    {o, ps} = if o.timing, do: {o, ps}, else: {%{o | timing: hd(ps)}, tl(ps)}
    {o, ps} = if ps != [] and o.out == nil and o.both == nil, do: {%{o | out: hd(ps)}, tl(ps)}, else: {o, ps}

    case ps do
      [] -> defaults(o)
      [d] when o.divisor == nil -> with({:ok, o} <- put(o, :divisor, d), do: defaults(o))
      [extra | _] -> {:error, "unexpected argument: #{extra}"}
    end
  end

  defp defaults(o) do
    o = if o.out == nil and o.in == nil and o.both == nil, do: %{o | out: "typescript"}, else: o
    {:ok, %{o | divisor: o.divisor || 1.0}}
  end

  @doc "A timing file's lines: `{:out | :in, seconds, bytes}` (others skipped)."
  def parse_timing(text) do
    for line <- String.split(text, ["\r\n", "\n"], trim: true),
        entry = timing_line(String.split(line)),
        entry != nil,
        do: entry
  end

  defp timing_line([delay, bytes]), do: entry(:out, delay, bytes)
  defp timing_line(["O", delay, bytes | _]), do: entry(:out, delay, bytes)
  defp timing_line(["I", delay, bytes | _]), do: entry(:in, delay, bytes)
  # (H: information, S: a signal; a delay all the same)
  defp timing_line([t, delay | _]) when t in ["H", "S"], do: entry(:skip, delay, "0")
  defp timing_line(_), do: nil

  defp entry(type, delay, bytes) do
    with {d, ""} <- Float.parse(delay), {n, ""} <- Integer.parse(bytes), true <- d >= 0 and n >= 0 do
      {type, d, n}
    else
      _ -> nil
    end
  end

  defp read_timing(ctx, file) do
    with :ok <- Lepton.Users.check_read(ctx, Lepton.Ctx.path(ctx, file)),
         {:ok, text} <- File.read(Lepton.Ctx.path(ctx, file)) do
      case parse_timing(text) do
        [] -> {:error, "#{file}: no timing lines in it (as script -T writes them)"}
        entries -> {:ok, entries}
      end
    else
      {:error, r} -> {:error, "cannot open #{file}: #{:file.format_error(r)}"}
    end
  end

  # The logs, each past its "Script started" line: %{out: dev, in: dev} (one dev for -B).
  defp open_logs(ctx, o) do
    with {:ok, out} <- open_log(ctx, o.both || o.out),
         {:ok, inp} <- if(o.both, do: {:ok, out}, else: open_log(ctx, o.in)) do
      {:ok, %{out: out, in: inp}}
    end
  end

  defp open_log(_ctx, nil), do: {:ok, nil}

  defp open_log(ctx, file) do
    path = Lepton.Ctx.path(ctx, file)

    with :ok <- Lepton.Users.check_read(ctx, path),
         {:ok, f} <- File.open(path, [:read, :binary]) do
      case Elixir.IO.binread(f, :line) do
        "Script started" <> _ -> :ok
        _ -> :file.position(f, 0)
      end

      {:ok, f}
    else
      {:error, r} -> {:error, "cannot open #{file}: #{:file.format_error(r)}"}
    end
  end

  # -- playing --------------------------------------------------------------------------

  defp replay(ctx, entries, files, o) do
    tty = ctx.tty
    keys? = tty != nil and ctx.stdin == tty
    me = self()

    reader =
      if keys? do
        TTY.set_mode(tty, :raw)
        spawn_link(fn -> read_keys(tty, me) end)
      end

    try do
      play(ctx, entries, files, %{divisor: o.divisor, maxdelay: o.maxdelay, show: String.to_atom(o.stream), paused: false, step: false})
    after
      if reader do
        Process.unlink(reader)
        Process.exit(reader, :kill)
        TTY.set_mode(tty, :cooked)
      end
    end
  end

  defp read_keys(tty, owner) do
    send(owner, {:replay_key, TTY.read_key(tty)})
    read_keys(tty, owner)
  end

  defp play(_ctx, [], _files, _st), do: 0

  defp play(ctx, [{type, delay, n} | rest] = entries, files, st) do
    ms = delay / st.divisor
    ms = if st.maxdelay, do: min(ms, st.maxdelay), else: ms

    case wait(round(ms * 1000), st) do
      :quit ->
        0

      {:again, st} ->
        # (the speed changed, or a pause ended: wait this step again at the new one)
        play(ctx, entries, files, st)

      {:go, st} ->
        case piece(files, type, n) do
          :eof ->
            0

          data ->
            if type == st.show and data != "", do: IO.write(ctx, data)
            play(ctx, rest, files, st)
        end
    end
  end

  # The step's bytes, read from its stream's log (none for H and S lines).
  defp piece(_files, :skip, _n), do: ""
  defp piece(files, type, n) do
    case Map.get(files, type) do
      nil -> ""
      _ when n == 0 -> ""
      f ->
        case Elixir.IO.binread(f, n) do
          data when is_binary(data) -> data
          _ -> :eof
        end
    end
  end

  # Wait `ms`, or until a key says otherwise; paused, until Space or →.
  defp wait(ms, %{paused: true} = st) do
    receive do
      {:replay_key, k} when k in [" ", "SPC"] -> {:go, %{st | paused: false}}
      {:replay_key, "<right>"} -> {:go, st}
      {:replay_key, k} -> key(k, st, ms)
    end
  end

  defp wait(ms, st) do
    receive do
      {:replay_key, k} when k in [" ", "SPC"] -> {:again, %{st | paused: true}}
      {:replay_key, k} -> key(k, st, ms)
    after
      max(ms, 0) -> {:go, st}
    end
  end

  defp key(k, st, ms) do
    case k do
      k when k in ["q", "C-c", "C-d"] -> :quit
      "<up>" -> {:again, %{st | divisor: st.divisor * 2}}
      "<down>" -> {:again, %{st | divisor: st.divisor / 2}}
      _ -> wait(ms, st)
    end
  end
end
