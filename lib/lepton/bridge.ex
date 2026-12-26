defmodule Lepton.Bridge do
  @moduledoc """
  Lepton's commands for native programs.

  Lepton's commands (`svc`, `app`, `vm`, Lepton's `git`, ...) are
  functions in Lepton's Erlang VM, so a native program (Claude Code's
  bash, a script run by it) can't run them as it runs a file. The bridge
  lets it: `lepton COMMAND [ARGS...]` (`/usr/bin/lepton`, an escript)
  connects to a Unix socket, and Lepton runs the command line in `lsh`,
  as the user the socket belongs to, sending back its output and exit
  status.

  Each user has a socket of their own, `/run/lepton/bridge/UID/socket`,
  in a directory only that user (and root) can open: whoever reaches the
  socket is that user, as with `ssh`. A command gets no terminal; its
  standard input is what the client sends (its own, unless that's a
  terminal), and its environment the client's variables, but for those
  that describe the native side (PATH, HOME, USER ...): Lepton's own.

  The protocol: Erlang terms (`term_to_binary`), each in a frame with a
  4-byte length. The client sends `{:run, command_line, cwd, stdin?, env}`,
  then `{:stdin, data}`... and `:eof` when it sends input; Lepton answers
  with `{:out, 1 | 2, data}`... and `{:exit, status}`.

  On a terminal: `lepton -t COMMAND` (`le` in Claude Code, its `$EDITOR`)
  sends `{:run, line, cwd, false, env, %{tty: "/dev/pts/N"}}`, its
  terminal. When that's the pseudo-terminal of a native program running
  on one of Lepton's terminals (Lepton.Apps.Terminal, as Claude Code
  does), for the same user, the command runs on Lepton's terminal itself,
  borrowed until it ends: keys, screen and size are Lepton's own.
  """

  use GenServer

  alias Lepton.{Ctx, Pipe, Proc, Shell, TTY, Users}

  @root "/run/lepton/bridge"

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "The socket of the user with `uid`."
  def socket(uid), do: Path.join([@root, to_string(uid), "socket"])

  @doc """
  Make sure `user` (a `Lepton.Users` user) has a socket, and return its
  path (nil off a native system).
  """
  def ensure(user) do
    if Process.whereis(__MODULE__) && Lepton.Sys.native?(), do: GenServer.call(__MODULE__, {:ensure, user}), else: nil
  end

  @doc """
  Make every user's socket. Boot calls it once the users are known (the
  data partition is mounted, `/etc/passwd` synced): when the bridge
  starts, they aren't yet.
  """
  def start_all do
    if Process.whereis(__MODULE__) && Lepton.Sys.native?(), do: GenServer.call(__MODULE__, :start_all), else: :ok
  end

  # -- server ---------------------------------------------------------------------------

  @impl true
  def init(nil), do: {:ok, %{listeners: %{}}}

  @impl true
  def handle_info(_, st), do: {:noreply, st}

  @impl true
  def handle_call(:start_all, _from, st) do
    {:reply, :ok, Enum.reduce(Users.list(), st, fn u, st -> elem(listen(st, u), 1) end)}
  end

  def handle_call({:ensure, user}, _from, st) do
    {path, st} = listen(st, user)
    {:reply, path, st}
  end

  defp listen(st, user) do
    path = socket(user.uid)

    if Map.has_key?(st.listeners, user.uid) and File.exists?(path) do
      {path, st}
    else
      case listen_at(path, user) do
        {:ok, acceptor} -> {path, %{st | listeners: Map.put(st.listeners, user.uid, acceptor)}}
        {:error, _} -> {nil, st}
      end
    end
  end

  @doc "Serve `user` on a socket at `path` (tests; `ensure/1` for the real ones)."
  def listen_at(path, user) do
    with {:ok, lsock} <- open(path, user) do
      acceptor = spawn(fn -> accept(lsock, user.name) end)
      :gen_tcp.controlling_process(lsock, acceptor)
      {:ok, acceptor}
    end
  end

  # The directory: the user's alone (0700), so the socket in it is too.
  @doc false
  def open(path, user) do
    dir = Path.dirname(path)
    File.mkdir_p!(Path.dirname(dir))
    File.chmod(Path.dirname(dir), 0o755)
    File.rm_rf(dir)
    File.mkdir_p!(dir)
    File.chown(dir, user.uid)
    File.chgrp(dir, user.gid)
    File.chmod(dir, 0o700)

    with {:ok, lsock} <- :gen_tcp.listen(0, [:binary, ifaddr: {:local, String.to_charlist(path)}, packet: 4, active: false, reuseaddr: true]) do
      File.chown(path, user.uid)
      File.chmod(path, 0o600)
      {:ok, lsock}
    end
  end

  defp accept(lsock, name) do
    case :gen_tcp.accept(lsock) do
      {:ok, sock} ->
        pid = spawn(fn -> receive(do: (:go -> serve(sock, name))) end)
        :gen_tcp.controlling_process(sock, pid)
        send(pid, :go)
        accept(lsock, name)

      {:error, _} ->
        :ok
    end
  end

  # One request: run it, relay its input and output, report its status.
  @doc false
  def serve(sock, name) do
    with {:ok, frame} <- :gen_tcp.recv(sock, 0, 10_000),
         {line, cwd, stdin?, given, opts} when is_binary(line) and is_binary(cwd) <- request(decode(frame)),
         %{} = user <- Users.get(name) do
      if is_binary(opts[:tty]), do: serve_tty(sock, user, line, cwd, given, opts[:tty]), else: serve_pipes(sock, user, line, cwd, stdin?, given)
    else
      _ -> :gen_tcp.close(sock)
    end
  end

  defp serve_pipes(sock, user, line, cwd, stdin?, given) do
    {:ok, stdin} = Pipe.open()
    outs = [out(sock, 1), out(sock, 2)]
    cwd = if File.dir?(cwd), do: cwd, else: user.home
    ctx = Users.as(%Ctx{cwd: cwd, env: Map.merge(passed_env(given), env(user))}, user)
    parent = self()

    {pid, beam, ref} =
      Proc.spawn(line, [user: user.name, monitor: true], fn _ ->
        Pipe.set_reader(stdin, self())
        send(parent, :started)
        status = Shell.run_string(line, cwd: ctx.cwd, env: ctx.env, stdin: stdin, stdout: hd(outs), stderr: List.last(outs), rc: true, user: user.name)
        exit({:shutdown, {:status, status}})
      end)

    receive(do: (:started -> :ok))
    # (the socket is watched even with no input coming: its closing is the
    # client gone)
    unless stdin?, do: Pipe.close_write(stdin)
    :inet.setopts(sock, active: :once)
    status = relay(sock, stdin, {pid, beam, ref})
    :gen_tcp.send(sock, :erlang.term_to_binary({:exit, status}))
    Enum.each(outs, &send(&1, :stop))
    :gen_tcp.close(sock)
  end

  # On the terminal the client's program runs on, borrowed (or, when it
  # isn't one of Lepton's, an error).
  defp serve_tty(sock, user, line, cwd, given, pty) do
    status =
      case Lepton.Apps.Terminal.lend(pty, user.name) do
        {:ok, tty, loan} ->
          try do
            cwd = if File.dir?(cwd), do: cwd, else: user.home
            env = Map.merge(passed_env(given), env(user)) |> Map.merge(%{"TERM" => TTY.term(tty) || "xterm-256color", "COLORTERM" => "truecolor"})
            ctx = Users.as(%Ctx{cwd: cwd, env: env}, user)

            {pid, beam, ref} =
              Proc.spawn(line, [tty: tty, user: user.name, monitor: true], fn _ ->
                status = Shell.run_string(line, cwd: ctx.cwd, env: ctx.env, stdin: tty, stdout: tty, stderr: tty, tty: tty, rc: true, user: user.name)
                exit({:shutdown, {:status, status}})
              end)

            :inet.setopts(sock, active: :once)
            relay(sock, nil, {pid, beam, ref})
          after
            TTY.set_mode(tty, :cooked)
            Lepton.Apps.Terminal.give_back(loan)
          end

        :error ->
          :gen_tcp.send(sock, :erlang.term_to_binary({:out, 2, "lepton: -t: #{pty} isn't a terminal of Lepton's (run it from Claude Code, or a program, started on Lepton)\n"}))
          1
      end

    :gen_tcp.send(sock, :erlang.term_to_binary({:exit, status}))
    :gen_tcp.close(sock)
  end

  defp relay(sock, stdin, {pid, beam, ref} = cmd) do
    receive do
      {:tcp, ^sock, frame} ->
        case decode(frame) do
          {:stdin, data} when is_binary(data) and stdin != nil -> IO.binwrite(stdin, data)
          :eof when stdin != nil -> Pipe.close_write(stdin)
          _ -> :ok
        end

        :inet.setopts(sock, active: :once)
        relay(sock, stdin, cmd)

      # The client went away (C-c, killed): so does the command, with what
      # it started (a server, `httpd`, runs as a process of its own), hung
      # up as a closed terminal's are.
      {:tcp_closed, ^sock} ->
        Proc.signal_tree(pid, :hup)
        Process.exit(beam, :kill)
        relay(sock, stdin, cmd)

      {:DOWN, ^ref, :process, ^beam, {:shutdown, {:status, status}}} -> status
      {:DOWN, ^ref, :process, ^beam, _} -> 255
    end
  end

  # {:run, line, cwd, stdin?, env} (env: the client's variables); the
  # older {:run, line, cwd, stdin?} has none.
  defp request({:run, line, cwd, stdin?, env, opts}) when is_map(env) and is_map(opts), do: {line, cwd, stdin?, env, opts}
  defp request({:run, line, cwd, stdin?, env}) when is_map(env), do: {line, cwd, stdin?, env, %{}}
  defp request({:run, line, cwd, stdin?}), do: {line, cwd, stdin?, %{}, %{}}
  defp request(_), do: nil

  # What describes the native side stays Lepton's: the user's own HOME,
  # USER, SHELL, PATH ..., and no terminal (TERM). The rest (GH_TOKEN,
  # NO_COLOR, EDITOR, the program's own settings) the command gets.
  @native_only ~w(PATH HOME USER LOGNAME SHELL PWD OLDPWD SHLVL _ TERM HOSTNAME LEPTON_BRIDGE ROOTDIR BINDIR EMU PROGNAME ESCRIPT_NAME)

  defp passed_env(env) do
    for {k, v} <- env, is_binary(k) and is_binary(v), k not in @native_only, Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/, k), into: %{}, do: {k, v}
  end

  defp decode(frame) do
    :erlang.binary_to_term(frame, [:safe])
  rescue
    _ -> nil
  end

  # The user's environment, as `sshd` gives a command: no terminal.
  defp env(user) do
    %{
      "HOME" => user.home,
      "USER" => user.name,
      "LOGNAME" => user.name,
      "SHELL" => user.shell,
      "PATH" => "/usr/local/bin:/usr/bin:/bin",
      "TERM" => "dumb",
      "LANG" => "C.UTF-8",
      "HOSTNAME" => Lepton.Sys.hostname()
    }
  end

  # An output stream (1 stdout, 2 stderr) as an I/O server, sending frames.
  defp out(sock, n), do: spawn(fn -> out_loop(sock, n) end)

  defp out_loop(sock, n) do
    receive do
      {:io_request, from, reply_as, req} ->
        send(from, {:io_reply, reply_as, out_request(sock, n, req)})
        out_loop(sock, n)

      :stop ->
        :ok
    end
  end

  defp out_request(sock, n, {:put_chars, enc, chars}) do
    data = if enc == :latin1, do: :erlang.iolist_to_binary(chars), else: :unicode.characters_to_binary(chars)

    case :gen_tcp.send(sock, :erlang.term_to_binary({:out, n, data})) do
      :ok -> :ok
      _ -> {:error, :epipe}
    end
  end

  defp out_request(sock, n, {:put_chars, enc, m, f, a}), do: out_request(sock, n, {:put_chars, enc, apply(m, f, a)})
  defp out_request(sock, n, {:requests, reqs}), do: Enum.reduce_while(reqs, :ok, fn r, _ -> case out_request(sock, n, r) do :ok -> {:cont, :ok}; e -> {:halt, e} end end)
  defp out_request(_, _, :getopts), do: [binary: true, encoding: :unicode]
  defp out_request(_, _, {:setopts, _}), do: :ok
  defp out_request(_, _, _), do: {:error, :enotsup}
end
