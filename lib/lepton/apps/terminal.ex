defmodule Lepton.Apps.Terminal do
  @moduledoc """
  Running a native program (an app's command: Claude Code, `htop`, `jq`)
  from Lepton's shell, as its user.

    * **On a terminal**: through util-linux's `script`, which gives it a
      terminal of its own (a pseudo-terminal) of the same size. Lepton's
      terminal is put in raw mode; the keys typed go to it, what it
      writes comes back, and a resize is passed on (`stty` and SIGWINCH).
    * **On a pipe** (`jq . < file`, `cmd | rg x`): a plain process. Its
      input is what came on standard input, from a file (a port can't
      close its program's input on its own), and its output goes to
      standard output.
  """

  alias Lepton.{Keys, TTY}

  @doc "Run `argv` (`[program | args]`) for `ctx` as `user` with `env`; on a terminal through `script` (its path). Returns the exit status."
  def run(script, argv, ctx, user, env) do
    if ctx.tty && TTY.tty?(ctx.stdin) && TTY.tty?(ctx.stdout) && script && File.exists?(script),
      do: interactive(script, argv, ctx, user, env),
      else: batch(argv, ctx, user, env)
  end

  @doc """
  On a pipe: input streamed to the program as it comes, output to `ctx`.

  The input goes through a named pipe, written by a process of ours as
  `ctx.stdin` gives it and closed at its end, so the program starts at
  once and reads as the input arrives: a pipe that stays open (`tail -f
  log | elixir filter.exs`, or a caller that never closes its end)
  doesn't keep it from starting. (A port can't close a program's standard
  input on its own, which is why it isn't the port's.)
  """
  def batch(argv, ctx, user, env) do
    piped = ctx.stdin != nil and not TTY.tty?(ctx.stdin)
    path = Path.join(System.tmp_dir!(), "lepton-in-#{System.pid()}-#{Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false)}")

    cond do
      not piped ->
        run_batch(argv, "/dev/null", ctx, user, env)

      Lepton.Sys.mkfifo(path) == :ok ->
        File.chmod(path, 0o644)
        me = self()
        feeder = spawn(fn -> feed(path, ctx.stdin, me) end)

        try do
          run_batch(argv, path, ctx, user, env)
        after
          stop_feeder(feeder, path)
          File.rm(path)
        end

      true ->
        # (no named pipes: all of the input first, from a file)
        File.rm(path)
        File.write!(path, Lepton.IO.read_all(ctx.stdin))
        File.chmod(path, 0o644)

        try do
          run_batch(argv, path, ctx, user, env)
        after
          File.rm(path)
        end
    end
  end

  defp run_batch(argv, input, ctx, user, env) do
    cmd = "exec #{Enum.map_join(argv, " ", &sh_quote/1)} < #{sh_quote(input)}"
    port = open(user, "/bin/sh", ["-c", cmd], ctx, env)
    drain(port, ctx)
  end

  # The pipe's writing end, opened once the program opens the reading end
  # (as its standard input); the input is copied in as it comes, and the
  # pipe closed at its end, which the program reads as its end of file.
  # If the program stops reading, writing fails (no reader) and this
  # stops. It then waits to be stopped (`stop_feeder/2`).
  defp feed(path, stdin, parent) do
    case :file.open(String.to_charlist(path), [:raw, :binary, :write]) do
      {:ok, w} ->
        send(parent, {:fifo_open, self()})
        copy(stdin, w)
        :file.close(w)

      _ ->
        :ok
    end

    receive do: (:never -> :ok)
  end

  defp copy(stdin, w) do
    case Lepton.IO.read_line(stdin) do
      :eof -> :ok
      data -> if :file.write(w, data) == :ok, do: copy(stdin, w)
    end
  end

  # The program has ended. A feeder still waiting to open the pipe (the
  # program never opened it) waits for a reader: give it one, so that
  # nothing stays blocked, then stop it.
  defp stop_feeder(feeder, path) do
    receive do
      {:fifo_open, ^feeder} -> :ok
    after
      0 ->
        me = self()

        reader =
          spawn(fn ->
            with {:ok, r} <- :file.open(String.to_charlist(path), [:raw, :read]), do: :file.close(r)
            send(me, {:fifo_unblocked, self()})
          end)

        # (the feeder stays until the reader has opened: it's the writer
        # that reader's opening waits for)
        receive do: ({:fifo_unblocked, ^reader} -> :ok), after: (1_000 -> :ok)
    end

    Process.exit(feeder, :kill)
  end

  defp drain(port, ctx) do
    receive do
      {^port, {:data, d}} ->
        Lepton.IO.write(ctx, d)
        drain(port, ctx)

      {^port, {:exit_status, s}} ->
        s
    end
  end

  @doc "On a terminal: under `script`, keys in and output out, until it ends."
  def interactive(script, argv, ctx, user, env) do
    tty = ctx.tty
    size = TTY.size(tty)
    env = env |> Map.merge(%{"TERM" => TTY.term(tty) || "xterm-256color", "COLORTERM" => "truecolor"}) |> script_shell()
    TTY.set_mode(tty, :raw)
    start_reader(tty)

    try do
      # (root's too through runas: Ctrl-C must reach it, and Lepton's VM ignores SIGINT)
      port = open(user, script, script_argv(argv, size), ctx, env, terminal: true)
      os_pid = with {:os_pid, p} <- Port.info(port, :os_pid), do: p, else: (_ -> nil)
      # (a program it starts may borrow the terminal for Lepton's own: lend/2)
      if os_pid && Process.whereis(__MODULE__.Registry), do: Registry.register(__MODULE__.Registry, :lenders, {os_pid, user.name})
      relay(port, tty, os_pid)
    after
      send(Process.get(:native_reader), :stop)
      # Whatever state it left the terminal in: cursor shown, no bracketed paste, no mouse.
      TTY.write(tty, "\e[?25h\e[?2004l\e[?1000l\e[?1006l\e[0m")
      TTY.set_mode(tty, :cooked)
    end
  end

  @doc """
  `script` runs its command with `$SHELL -c`: a shell that's a program
  on disk. Lepton's own (`/bin/lsh`, every account's) isn't one, so then
  busybox's `/bin/sh` instead. (`exists?` is for tests.)
  """
  def script_shell(env, exists? \\ &File.regular?/1) do
    shell = env["SHELL"]
    if shell && exists?.(shell), do: env, else: Map.put(env, "SHELL", "/bin/sh")
  end

  @doc "The `script` command line that runs `argv` on a terminal of `rows` by `cols`."
  def script_argv(argv, {rows, cols}) do
    cmd = "/bin/busybox stty rows #{rows} cols #{cols} 2>/dev/null; exec #{Enum.map_join(argv, " ", &sh_quote/1)}"
    ["--quiet", "--return", "--flush", "--command", cmd, "/dev/null"]
  end

  defp start_reader(tty) do
    me = self()
    Process.put(:native_reader, spawn_link(fn -> read_keys(tty, me) end))
  end

  @doc """
  The terminal a program of `user`'s on the pseudo-terminal `pty` (its
  `/dev/pts/N`) runs on, lent to the caller: `{:ok, tty, lender}`, or
  `:error` when it isn't one of Lepton's. `le` in Claude Code (`lepton
  -t le FILE`, through Lepton.Bridge) opens Lepton's editor on it: the
  relay stops reading keys until `give_back/2`, so the editor gets them.
  """
  def lend(pty, user) do
    lenders = if Process.whereis(__MODULE__.Registry), do: Registry.lookup(__MODULE__.Registry, :lenders), else: []

    lender =
      Enum.find_value(lenders, fn {pid, {script_pid, owner}} ->
        owner == user && pty in ptys(script_pid) && pid
      end)

    with pid when is_pid(pid) <- lender do
      ref = make_ref()
      send(pid, {:lend, self(), ref})

      receive do
        {:lent, ^ref, tty} -> {:ok, tty, {pid, ref}}
      after
        5000 -> :error
      end
    else
      _ -> :error
    end
  end

  @doc "Give back a terminal `lend/2` lent."
  def give_back({pid, ref}), do: send(pid, {:give_back, ref})

  # The terminals of the program under `script` (its children's input).
  defp ptys(script_pid) do
    for child <- children(script_pid), {:ok, link} <- [File.read_link("/proc/#{child}/fd/0")], do: link
  end

  defp read_keys(tty, owner) do
    receive do
      :stop -> :ok
    after
      0 ->
        case TTY.read_input(tty, 200) do
          :timeout -> :ok
          key -> send(owner, {:native_key, key})
        end

        read_keys(tty, owner)
    end
  end

  defp relay(port, tty, os_pid) do
    receive do
      {^port, {:data, d}} ->
        TTY.write(tty, d)
        relay(port, tty, os_pid)

      {^port, {:exit_status, s}} ->
        s

      {:native_key, {:resize, rows, cols}} ->
        resize(os_pid, rows, cols)
        relay(port, tty, os_pid)

      # Keys, and what the terminal sends the program that asked for it
      # (pastes, mouse reports, answers such as OSC 11's colour): as bytes.
      {:native_key, key} when is_binary(key) or elem(key, 0) in [:paste, :mouse, :report, :cpr] ->
        Port.command(port, Keys.encode(key))
        relay(port, tty, os_pid)

      {:native_key, _} ->
        relay(port, tty, os_pid)

      {:lend, borrower, ref} ->
        lent(port, tty, os_pid, borrower, ref)
    end
  end

  # Lent: no keys read (the borrower reads them), output still shown;
  # given back, keys again, and the program told to draw itself again
  # (SIGWINCH), as it would after an editor on any terminal.
  defp lent(port, tty, os_pid, borrower, ref) do
    reader = Process.get(:native_reader)
    mon = Process.monitor(reader)
    send(reader, :stop)
    receive(do: ({:DOWN, ^mon, :process, ^reader, _} -> :ok))
    watch = Process.monitor(borrower)
    send(borrower, {:lent, ref, tty})
    result = lent_loop(port, tty, ref, watch)
    Process.demonitor(watch, [:flush])
    TTY.set_mode(tty, :raw)
    start_reader(tty)

    case result do
      {:exit, s} ->
        s

      :back ->
        {rows, cols} = TTY.size(tty)
        resize(os_pid, rows, cols)
        relay(port, tty, os_pid)
    end
  end

  defp lent_loop(port, tty, ref, watch) do
    receive do
      {^port, {:data, d}} ->
        TTY.write(tty, d)
        lent_loop(port, tty, ref, watch)

      {^port, {:exit_status, s}} -> {:exit, s}
      {:give_back, ^ref} -> :back
      {:DOWN, ^watch, :process, _, _} -> :back
    end
  end

  # The program under `script` (RunAs's runas execs script, script starts
  # the shell that execs it): set its terminal's size, then SIGWINCH.
  defp resize(nil, _rows, _cols), do: :ok

  defp resize(script_pid, rows, cols) do
    with [child | _] <- children(script_pid) do
      Lepton.Sys.shim("stty", ["-F", "/proc/#{child}/fd/0", "rows", to_string(rows), "cols", to_string(cols)])
      Lepton.Sys.shim("kill", ["-WINCH", to_string(child)])
    end
  end

  @doc "The processes whose parent is `pid`."
  def children(pid, proc \\ "/proc") do
    for entry <- File.ls!(proc), entry =~ ~r/^\d+$/, ppid(Path.join([proc, entry, "stat"])) == pid, do: String.to_integer(entry)
  rescue
    _ -> []
  end

  defp ppid(stat_file) do
    # "PID (NAME) STATE PPID ...": the name may hold ") ", so the last one ends it.
    with {:ok, stat} <- File.read(stat_file),
         [_ | _] = parts <- :binary.matches(stat, ") "),
         {at, _} = List.last(parts),
         [_state, ppid | _] <- String.split(binary_part(stat, at + 2, byte_size(stat) - at - 2), " ") do
      String.to_integer(ppid)
    else
      _ -> nil
    end
  end

  defp open(user, exe, argv, ctx, env, opts \\ []) do
    {exe, argv} = Lepton.RunAs.command(user, exe, argv, opts)
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: argv, cd: ctx.cwd, env: charlists(env)])
    # (stopped with the command: Ctrl-C, a closed terminal; a program that
    # ended at once has no process left to guard)
    with {:os_pid, os_pid} <- Port.info(port, :os_pid), do: Lepton.MixVM.guard(os_pid, self())
    port
  end

  @doc "Quote `s` for /bin/sh."
  def sh_quote(s), do: "'" <> String.replace(s, "'", "'\\''") <> "'"

  defp charlists(env), do: Enum.map(env, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)
end
