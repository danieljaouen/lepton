defmodule Lepton.Script do
  @moduledoc """
  `script`: record a terminal session (a shell, or `-c COMMAND`) in a
  file, a typescript, as util-linux's script.

  The shell runs on a terminal of its own, a `Lepton.TTY` whose output
  comes back here: written to the real terminal and to the file, as it
  comes. Keys typed on the real terminal (in raw mode while the session
  lasts) go on to it, encoded as the terminal sent them (`Lepton.Keys`),
  so C-c, C-z, C-d, full-screen programs and window resizes work as
  they do outside. Input that isn't a terminal (a pipe, a file) is
  typed into it, and a C-d at its end.

  The file starts with `Script started on DATE [TERM=... TTY=...
  COLUMNS=... LINES=...]` and ends with `Script done on DATE
  [COMMAND_EXIT_CODE="N"]`, as util-linux writes them. `-I FILE` logs
  the input too, `-B FILE` input and output in one file, `-T FILE` (or
  `-t`, to standard error) the timing, as `scriptreplay` reads it: a line
  `SECONDS BYTES` per piece of output (util-linux's classic format), or,
  when input is logged too (or with `-m advanced`), `O SECONDS BYTES` and
  `I SECONDS BYTES`, in the order they came. Exit status 0, or the
  session's own with `-e`.
  """

  alias Lepton.{IO, Keys, Proc, TTY}

  @usage "script [-a] [-q] [-e] [-f] [-c COMMAND] [-I FILE] [-O FILE] [-B FILE] [-T FILE | -t[FILE]] [-m classic|advanced] [FILE]"

  def usage, do: @usage

  defmodule Backend do
    @moduledoc false
    # The session's terminal: its output goes to the script process.
    def open({owner, size}, _tty), do: {:ok, {owner, size}}
    def size({_owner, size}), do: size
    def write({owner, _}, data), do: send(owner, {:script_output, data})
  end

  def cli(args, ctx) do
    o0 = %{append: false, quiet: false, return: false, command: nil, input: nil, output: nil, both: nil, timing: nil, file: nil, format: nil}

    case parse(args, o0) do
      {:error, msg} ->
        IO.err(ctx, "script: " <> msg <> "\nusage: " <> @usage)
        1

      {:ok, o} ->
        run(ctx, o)
    end
  end

  @takes %{"-c" => :command, "--command" => :command, "-I" => :input, "--log-in" => :input, "-O" => :output, "--log-out" => :output,
           "-B" => :both, "--log-io" => :both, "-T" => :timing, "--log-timing" => :timing,
           "-m" => :format, "--logging-format" => :format}

  defp parse([], %{format: f}) when f not in [nil, "classic", "advanced"], do: {:error, "unsupported logging format: '#{f}' (classic or advanced)"}
  defp parse([], %{format: "classic"} = o) when o.input != nil or o.both != nil, do: {:error, "the classic timing format can't tell input from output (-I, -B): use -m advanced"}
  defp parse([], o), do: {:ok, o}
  defp parse([f | rest], o) when f in ["-a", "--append"], do: parse(rest, %{o | append: true})
  defp parse([f | rest], o) when f in ["-q", "--quiet"], do: parse(rest, %{o | quiet: true})
  defp parse([f | rest], o) when f in ["-e", "--return"], do: parse(rest, %{o | return: true})
  # (the file is written as output comes: always flushed)
  defp parse([f | rest], o) when f in ["-f", "--flush"], do: parse(rest, o)
  defp parse(["-t" | rest], o), do: parse(rest, %{o | timing: :stderr})
  defp parse(["--timing" | rest], o), do: parse(rest, %{o | timing: :stderr})
  defp parse(["--timing=" <> f | rest], o), do: parse(rest, %{o | timing: f})
  defp parse(["-t" <> f | rest], o), do: parse(rest, %{o | timing: f})
  defp parse([f, v | rest], o) when is_map_key(@takes, f), do: parse(rest, Map.put(o, @takes[f], v))
  defp parse([f], _o) when is_map_key(@takes, f), do: {:error, "option requires an argument -- '#{String.trim_leading(f, "-")}'"}

  defp parse(["--" <> long | rest], o) do
    case String.split(long, "=", parts: 2) do
      [k, v] when is_map_key(@takes, "--" <> k) -> parse(rest, Map.put(o, @takes["--" <> k], v))
      _ -> {:error, "unrecognized option '--#{long}'"}
    end
  end

  # (clustered: -qc CMD, -aq)
  defp parse(["-" <> flags = arg | rest], o) when byte_size(flags) > 1 do
    [c | more] = String.graphemes(flags)

    cond do
      c in ~w(a q e f) -> parse(["-" <> c, "-" <> Enum.join(more) | rest], o)
      is_map_key(@takes, "-" <> c) -> parse(rest, Map.put(o, @takes["-" <> c], Enum.join(more)))
      true -> {:error, "invalid option -- '#{arg}'"}
    end
  end

  defp parse(["-" <> _ = arg | _], _o), do: {:error, "invalid option -- '#{arg}'"}
  defp parse([file | rest], %{file: nil} = o), do: parse(rest, %{o | file: file})
  defp parse([extra | _], _o), do: {:error, "unexpected number of arguments: #{extra}"}

  defp run(ctx, o) do
    out_log = o.file || o.output || o.both || if(o.input, do: nil, else: "typescript")
    in_log = o.input || o.both
    mode = if o.append, do: [:append, :binary], else: [:write, :binary]

    with {:ok, out} <- open_log(ctx, out_log, mode),
         {:ok, inp} <- if(in_log == out_log and out_log != nil, do: {:ok, out}, else: open_log(ctx, in_log, mode)),
         {:ok, timing} <- open_timing(ctx, o.timing, mode) do
      unless o.quiet, do: IO.puts(ctx, started(out_log, in_log))
      # (input logged: the timing must say which is which)
      format = if o.format == "advanced" or (o.format == nil and in_log != nil), do: :advanced, else: :classic
      status = session(ctx, o, %{out: out, in: inp, timing: timing, format: format})
      for f <- Enum.uniq([out, inp, timing]), is_pid(f), do: File.close(f)
      unless o.quiet, do: IO.puts(ctx, "Script done.")
      if o.return, do: status, else: 0
    else
      {:error, msg} ->
        IO.err(ctx, "script: " <> msg)
        1
    end
  end

  defp open_log(_ctx, nil, _mode), do: {:ok, nil}

  defp open_log(ctx, file, mode) do
    path = Lepton.Ctx.path(ctx, file)

    with :ok <- Lepton.Users.check_write(ctx, path),
         {:ok, f} <- Lepton.Users.own_new(ctx, path, fn -> File.open(path, mode) end) do
      {:ok, f}
    else
      {:error, r} when is_atom(r) -> {:error, "cannot open #{file}: #{:file.format_error(r)}"}
      {:error, msg} -> {:error, "cannot open #{file}: #{msg}"}
    end
  end

  defp open_timing(_ctx, nil, _mode), do: {:ok, nil}
  defp open_timing(ctx, :stderr, _mode), do: {:ok, {:stderr, ctx.stderr}}
  defp open_timing(ctx, file, mode), do: open_log(ctx, file, mode)

  defp started(out, nil), do: "Script started, output log file is '#{out}'."
  defp started(nil, inp), do: "Script started, input log file is '#{inp}'."
  defp started(f, f), do: "Script started, file is '#{f}'."
  defp started(out, inp), do: "Script started, output log file is '#{out}', input log file is '#{inp}'."

  defp session(ctx, o, logs) do
    outer = ctx.tty
    interactive? = outer != nil and ctx.stdin == outer
    size = if outer, do: TTY.size(outer), else: {24, 80}
    {rows, cols} = size
    term = ctx.env["TERM"] || "xterm-256color"
    name = "/dev/pts/#{Proc.reserve_pts()}"
    {:ok, inner} = TTY.start(backend: {Backend, {self(), size}}, name: name, term: term, auto_probe: false)

    info = [if(o.command, do: ~s(COMMAND="#{o.command}")), ~s(TERM="#{term}"), ~s(TTY="#{name}"), ~s(COLUMNS="#{cols}"), ~s(LINES="#{rows}")]
    header = "Script started on #{now(ctx)} [#{info |> Enum.reject(&is_nil/1) |> Enum.join(" ")}]\n"
    for f <- Enum.uniq([logs.out, logs.in]), f != nil, do: Elixir.IO.binwrite(f, header)

    env = ctx.env |> Map.put("TERM", term) |> Map.put("COLUMNS", to_string(cols)) |> Map.put("LINES", to_string(rows))
    child = %{ctx | env: env, stdin: inner, stdout: inner, stderr: inner, tty: inner}

    {_pid, _beam, ref} =
      Proc.spawn(o.command || "lsh", [tty: inner, ppid: ctx.pid, user: ctx.user, monitor: true], fn pid ->
        child = %{child | pid: pid}

        status =
          if o.command,
            do: Lepton.Shell.run_string(o.command, cwd: child.cwd, env: env, stdin: inner, stdout: inner, stderr: inner, tty: inner, user: child.user),
            else: Lepton.Shell.interactive(child)

        exit({:lsh_status, status})
      end)

    me = self()

    # (script stopped, killed even: the session ends with it, as when a terminal closes)
    spawn(fn ->
      a = Process.monitor(me)

      receive do
        {:DOWN, ^a, _, _, _} ->
          Proc.hangup(inner)
          if Process.alive?(inner), do: GenServer.stop(inner, :normal)
      end
    end)

    if interactive?, do: TTY.set_mode(outer, :raw)

    feeder =
      cond do
        interactive? -> spawn_link(fn -> keys(outer, me) end)
        ctx.stdin != nil -> spawn_link(fn -> bytes(ctx.stdin, me) end)
        true -> nil
      end

    status =
      try do
        loop(ctx, inner, ref, logs, System.monotonic_time(:microsecond))
      after
        if feeder do
          Process.unlink(feeder)
          Process.exit(feeder, :kill)
        end

        if interactive?, do: TTY.set_mode(outer, :cooked)
        # (what the session left running in the background ends with it, as a closed terminal's)
        Proc.hangup(inner)
      end

    footer = "\nScript done on #{now(ctx)} [COMMAND_EXIT_CODE=\"#{status}\"]\n"
    for f <- Enum.uniq([logs.out, logs.in]), f != nil, do: Elixir.IO.binwrite(f, footer)
    status
  end

  defp loop(ctx, inner, ref, logs, last) do
    receive do
      {:script_output, data} ->
        IO.write(ctx, data)
        if logs.out, do: Elixir.IO.binwrite(logs.out, data)
        loop(ctx, inner, ref, logs, timing(logs, "O", last, data))

      {:script_key, {:resize, rows, cols}} ->
        TTY.set_size(inner, {rows, cols})
        loop(ctx, inner, ref, logs, last)

      {:script_key, key} ->
        loop(ctx, inner, ref, logs, typed(inner, logs, last, Keys.encode(key)))

      {:script_input, data} ->
        loop(ctx, inner, ref, logs, typed(inner, logs, last, data))

      {:DOWN, ^ref, :process, _, reason} ->
        # (output the session wrote before it ended is here by now: the terminal answers after it)
        _ = TTY.mode(inner)
        drain(ctx, logs, last)
        Lepton.Shell.Exec.status_of(reason)
    end
  end

  defp drain(ctx, logs, last) do
    receive do
      {:script_output, data} ->
        IO.write(ctx, data)
        if logs.out, do: Elixir.IO.binwrite(logs.out, data)
        drain(ctx, logs, timing(logs, "O", last, data))
    after
      0 -> :ok
    end
  end

  defp typed(inner, logs, last, data) do
    TTY.input(inner, data)

    if logs.in do
      Elixir.IO.binwrite(logs.in, data)
      timing(logs, "I", last, data)
    else
      last
    end
  end

  # A timing line for a piece of output (O) or input (I); classic: output only.
  defp timing(%{timing: nil}, _type, last, _data), do: last
  defp timing(%{format: :classic}, "I", last, _data), do: last
  defp timing(%{format: :advanced, out: nil}, "O", last, _data), do: last

  defp timing(%{timing: dest, format: format}, type, last, data) do
    now = System.monotonic_time(:microsecond)
    line = :io_lib.format(~c"~.6f ~b~n", [(now - last) / 1_000_000, byte_size(data)]) |> Elixir.IO.iodata_to_binary()
    line = if format == :advanced, do: type <> " " <> line, else: line

    case dest do
      {:stderr, dev} -> IO.write(dev, line)
      f -> Elixir.IO.binwrite(f, line)
    end

    now
  end

  defp keys(tty, owner) do
    send(owner, {:script_key, TTY.read_input(tty)})
    keys(tty, owner)
  end

  # Input that isn't a terminal: typed in as it comes, then C-d.
  defp bytes(dev, owner) do
    case IO.read_chars(dev, 4096) do
      :eof -> send(owner, {:script_input, <<4>>})
      data -> send(owner, {:script_input, data}); bytes(dev, owner)
    end
  end

  defp now(ctx) do
    dt = Lepton.Time.local(System.os_time(:second), Lepton.Time.zone(ctx))
    off = Lepton.Time.offset(dt)
    Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S") <> String.slice(off, 0, 3) <> ":" <> String.slice(off, 3, 2)
  end
end
