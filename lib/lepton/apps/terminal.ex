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

  @doc "On a pipe: input from a file, output to `ctx`."
  def batch(argv, ctx, user, env) do
    {input, tmp} =
      if ctx.stdin != nil and not TTY.tty?(ctx.stdin) do
        tmp = Path.join(System.tmp_dir!(), "lepton-in-#{System.pid()}-#{Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false)}")
        File.write!(tmp, Lepton.IO.read_all(ctx.stdin))
        File.chmod(tmp, 0o644)
        {tmp, tmp}
      else
        {"/dev/null", nil}
      end

    try do
      cmd = "exec #{Enum.map_join(argv, " ", &sh_quote/1)} < #{sh_quote(input)}"
      port = open(user, "/bin/sh", ["-c", cmd], ctx, env)
      drain(port, ctx)
    after
      if tmp, do: File.rm(tmp)
    end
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
    me = self()
    reader = spawn_link(fn -> read_keys(tty, me) end)

    try do
      port = open(user, script, script_argv(argv, size), ctx, env)
      os_pid = with {:os_pid, p} <- Port.info(port, :os_pid), do: p, else: (_ -> nil)
      relay(port, tty, os_pid)
    after
      send(reader, :stop)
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

  defp read_keys(tty, owner) do
    receive do
      :stop -> :ok
    after
      0 ->
        case TTY.read_key(tty, 200) do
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

      {:native_key, key} when is_binary(key) ->
        Port.command(port, Keys.encode(key))
        relay(port, tty, os_pid)

      {:native_key, _} ->
        relay(port, tty, os_pid)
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

  defp open(user, exe, argv, ctx, env) do
    {exe, argv} = Lepton.RunAs.command(user, exe, argv)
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
