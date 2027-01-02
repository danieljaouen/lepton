defmodule Lepton.Coreutils.System do
  @moduledoc """
  GNU coreutils' system tools: `arch`, `nproc`, `hostid`, `logname`,
  `groups`, `users`, `pinky`, `nice` and `nohup`.
  """

  import Bitwise
  alias Lepton.{Coreutils, IO, Proc, Users}

  def arch([], ctx) do
    IO.puts(ctx, machine())
    0
  end

  def arch([a | _], ctx), do: Coreutils.fail(ctx, "arch", "extra operand '#{a}'")

  @doc "The machine's hardware name, as uname -m (aarch64)."
  def machine, do: :erlang.system_info(:system_architecture) |> to_string() |> String.split("-") |> hd()

  # -- nproc -----------------------------------------------------------------------------

  def nproc(args, ctx) do
    with {:ok, o, []} <- Coreutils.parse(args, %{"--all" => {:all, true}, "--ignore" => {:ignore, :value}}, %{all: false, ignore: "0"}),
         {:ok, ignore} <- Coreutils.int(o.ignore, "number") do
      n =
        cond do
          o.all -> :erlang.system_info(:logical_processors) |> then(&if(is_integer(&1), do: &1, else: System.schedulers()))
          (omp = omp_threads(ctx)) != nil -> omp
          true -> :erlang.system_info(:logical_processors_available) |> then(&if(is_integer(&1), do: &1, else: System.schedulers_online()))
        end

      IO.puts(ctx, Integer.to_string(max(n - ignore, 1)))
      0
    else
      {:ok, _, [x | _]} -> Coreutils.fail(ctx, "nproc", "extra operand '#{x}'")
      {:error, msg} -> Coreutils.fail(ctx, "nproc", msg)
    end
  end

  # (OMP_NUM_THREADS, then OMP_THREAD_LIMIT as a cap, as GNU's)
  defp omp_threads(ctx) do
    parse = fn name ->
      case Integer.parse(Lepton.Ctx.get_env(ctx, name, "") |> String.split(",") |> hd()) do
        {n, ""} when n > 0 -> n
        _ -> nil
      end
    end

    case {parse.("OMP_NUM_THREADS"), parse.("OMP_THREAD_LIMIT")} do
      {nil, nil} -> nil
      {n, nil} -> n
      {nil, limit} -> min(limit, System.schedulers_online())
      {n, limit} -> min(n, limit)
    end
  end

  # -- hostid ----------------------------------------------------------------------------

  def hostid([], ctx) do
    IO.puts(ctx, id() |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(8, "0"))
    0
  end

  def hostid([a | _], ctx), do: Coreutils.fail(ctx, "hostid", "extra operand '#{a}'")

  @doc "The host's 32-bit identifier: /etc/hostid, else from its IPv4 address (glibc's gethostid)."
  def id(etc \\ "/etc") do
    case File.read(Path.join(etc, "hostid")) do
      {:ok, <<n::little-32, _::binary>>} ->
        n

      _ ->
        case :inet.getaddr(String.to_charlist(Lepton.Sys.hostname()), :inet) do
          {:ok, {a, b, c, d}} ->
            n = a ||| b <<< 8 ||| c <<< 16 ||| d <<< 24
            (n <<< 16 ||| n >>> 16) &&& 0xFFFFFFFF

          _ ->
            0
        end
    end
  end

  # -- logname / users / groups ----------------------------------------------------------

  def logname([], ctx) do
    case login(ctx) do
      nil -> Coreutils.fail(ctx, "logname", "no login name")
      l -> IO.puts(ctx, l.user); 0
    end
  end

  def logname([a | _], ctx), do: Coreutils.fail(ctx, "logname", "extra operand '#{a}'")

  # The login this command runs under: the one on its terminal, else the
  # login shell it descends from (a tmux pane's).
  defp login(ctx) do
    logins = Proc.logins()
    on_tty = ctx.tty && Enum.find(logins, &(&1.tty == ctx.tty))
    by_pid = Map.new(logins, &{&1.pid, &1})
    on_tty || ancestor(Proc.lookup(ctx.pid || Proc.current()), by_pid, 64)
  end

  defp ancestor(nil, _, _), do: nil
  defp ancestor(_, _, 0), do: nil
  defp ancestor(p, by_pid, n), do: by_pid[p.pid] || ancestor(if(p.ppid > 0, do: Proc.lookup(p.ppid)), by_pid, n - 1)

  def users([], ctx) do
    names = Proc.logins() |> Enum.map(& &1.user) |> Enum.sort()
    if names != [], do: IO.puts(ctx, Enum.join(names, " "))
    0
  end

  # (GNU users reads a utmp FILE: Lepton keeps no such file)
  def users([f | _], ctx), do: Coreutils.fail(ctx, "users", "#{f}: Lepton keeps logins in memory, not in a utmp file")

  def groups([], ctx) do
    case Users.lookup(ctx.user) do
      nil -> Coreutils.fail(ctx, "groups", "cannot find name for user '#{ctx.user}'")
      u -> IO.puts(ctx, Enum.join(group_names(u), " ")); 0
    end
  end

  def groups(names, ctx) do
    Enum.reduce(names, 0, fn name, status ->
      case Users.lookup(name) do
        nil -> Coreutils.fail(ctx, "groups", "'#{name}': no such user")
        u -> IO.puts(ctx, "#{name} : " <> Enum.join(group_names(u), " ")); status
      end
    end)
  end

  @doc "A user's groups by name, the primary one first (as id prints them)."
  def group_names(%Users{name: "root"}), do: ["root"]

  def group_names(u) do
    primary = Map.get(Users.names_by_id().groups, u.gid, u.name)
    [primary | Enum.map(Users.groups_of(u.name), &elem(&1, 0))] |> Enum.uniq()
  end

  # -- pinky -----------------------------------------------------------------------------

  @pinky %{"-l" => {:long, true}, "-s" => {:long, false}, "-b" => {:no_home, true}, "-h" => {:no_project, true}, "-p" => {:no_plan, true},
           "-f" => {:no_heading, true}, "-w" => {:no_name, true}, "-i" => {:no_where, true}, "-q" => {:quick, true}}

  def pinky(args, ctx) do
    defaults = %{long: false, no_home: false, no_project: false, no_plan: false, no_heading: false, no_name: false, no_where: false, quick: false}

    with {:ok, o, names} <- Coreutils.parse(args, @pinky, defaults) do
      if o.long do
        if names == [], do: Coreutils.fail(ctx, "pinky", "no username specified; at least one must be specified when using -l"), else: Enum.reduce(names, 0, &(long(ctx, &1, o) |> max(&2)))
      else
        short(ctx, names, o)
      end
    else
      {:error, msg} -> Coreutils.fail(ctx, "pinky", msg)
    end
  end

  defp short(ctx, names, o) do
    no_name = o.no_name or o.no_where or o.quick
    no_where = o.no_where or o.quick
    zone = Lepton.Time.zone(ctx)
    logins = Proc.logins() |> Enum.filter(&(names == [] or &1.user in names))
    row = fn login, name, tty, idle, at, where ->
      [String.pad_trailing(login, 8), if(no_name, do: "", else: " " <> String.pad_trailing(name, 19)), " ", String.pad_trailing(tty, 9),
       if(o.quick, do: "", else: " " <> String.pad_trailing(idle, 6)), " ", String.pad_trailing(at, 16), if(no_where, do: "", else: " " <> where)]
      |> Enum.join() |> String.trim_trailing()
    end

    unless o.no_heading, do: IO.puts(ctx, row.("Login", "Name", " TTY", "Idle", "When", "Where"))

    for l <- logins do
      u = Users.lookup(l.user)
      real = (u && u.gecos || "") |> String.split(",") |> hd()
      at = Calendar.strftime(Lepton.Time.local(l.at, zone), "%Y-%m-%d %H:%M")
      IO.puts(ctx, row.(l.user, real, " " <> l.line, "", at, l.from || ""))
    end

    0
  end

  defp long(ctx, name, o) do
    case Users.lookup(name) do
      nil ->
        IO.puts(ctx, "Login name: #{String.pad_trailing(name, 30)}In real life:  ???")
        0

      u ->
        real = (u.gecos || "") |> String.split(",") |> hd()
        IO.puts(ctx, "Login name: #{String.pad_trailing(u.name, 30)}In real life:  #{real}")

        unless o.no_home do
          IO.puts(ctx, "Directory: #{String.pad_trailing(u.home || "", 31)}Shell:  #{u.shell}")
        end

        for {skip, file, label} <- [{o.no_project, ".project", "Project: "}, {o.no_plan, ".plan", "Plan:\n"}], !skip, u.home do
          case File.read(Path.join(u.home, file)) do
            {:ok, text} -> IO.write(ctx, label <> text <> if(String.ends_with?(text, "\n"), do: "", else: "\n"))
            _ -> :ok
          end
        end

        IO.puts(ctx, "")
        0
    end
  end

  # -- nice ------------------------------------------------------------------------------

  def nice(args, ctx) do
    current = Process.get(:lepton_nice, 0)

    parsed =
      case args do
        ["-n", n | rest] -> {n, rest}
        ["--adjustment=" <> n | rest] -> {n, rest}
        ["--adjustment", n | rest] -> {n, rest}
        ["-n" <> n | rest] when n != "" -> {n, rest}
        ["--" | rest] -> {"10", rest}
        ["-" <> n = arg | rest] -> if Regex.match?(~r/^-?\d+$/, n), do: {n, rest}, else: {:bad, arg}
        rest -> {"10", rest}
      end

    case parsed do
      {:bad, arg} ->
        Coreutils.fail(ctx, "nice", "invalid option -- '#{String.slice(arg, 1, 1)}'", 125)

      {_n, []} when args == [] ->
        IO.puts(ctx, Integer.to_string(current))
        0

      {_n, []} ->
        Coreutils.fail(ctx, "nice", "a command must be given with an adjustment", 125)

      {n, [cmd | rest]} ->
        case Integer.parse(n) do
          {adj, ""} ->
            adj = if adj < 0 and ctx.user != "root" do
              IO.err(ctx, "nice: cannot set niceness: Permission denied")
              0
            else
              adj
            end

            level = (current + adj) |> max(-20) |> min(19)
            # (above 0: behind everything else; below: normal, as no command
            # may run ahead of the system itself)
            old_priority = Process.flag(:priority, if(level > 0, do: :low, else: :normal))
            Process.put(:lepton_nice, level)

            try do
              Lepton.Shell.Exec.exec(cmd, rest, %Lepton.Shell{ctx: ctx})
            after
              Process.put(:lepton_nice, current)
              Process.flag(:priority, old_priority)
            end

          _ ->
            Coreutils.fail(ctx, "nice", "invalid adjustment '#{n}'", 125)
        end
    end
  end

  # -- nohup -----------------------------------------------------------------------------

  def nohup([], ctx), do: Coreutils.fail(ctx, "nohup", "missing operand", 125)
  def nohup(["--" | rest], ctx), do: nohup(rest, ctx)
  def nohup(["--help" | _], ctx), do: nohup_help(ctx)

  def nohup([cmd | rest], ctx) do
    in_tty = Lepton.TTY.tty?(ctx.stdin)
    out_tty = Lepton.TTY.tty?(ctx.stdout)
    err_tty = Lepton.TTY.tty?(ctx.stderr)

    out_file =
      if out_tty do
        here = Lepton.Ctx.path(ctx, "nohup.out")
        home = Path.join(Lepton.Ctx.get_env(ctx, "HOME", "/"), "nohup.out")
        Enum.find([here, home], &(Users.check_write(ctx, &1) == :ok))
      end

    cond do
      out_tty and out_file == nil ->
        Coreutils.fail(ctx, "nohup", "failed to open 'nohup.out': Permission denied", 125)

      true ->
        shown = if out_file, do: Lepton.Ctx.tildify(ctx, out_file) |> then(&if(Path.dirname(out_file) == ctx.cwd, do: "nohup.out", else: &1))

        cond do
          in_tty and out_tty -> IO.err(ctx, "nohup: ignoring input and appending output to '#{shown}'")
          out_tty -> IO.err(ctx, "nohup: appending output to '#{shown}'")
          in_tty -> IO.err(ctx, "nohup: ignoring input")
          true -> :ok
        end

        # (no terminal: a hangup on it doesn't reach the command; its own
        # process, so the command goes on when nohup itself is gone)
        {_pid, _beam, ref} =
          Proc.spawn(Enum.join([cmd | rest], " "), [tty: nil, ppid: ctx.pid, user: ctx.user, monitor: true], fn pid ->
            # (opened here: a file belongs to the process that opens it)
            stdin = if in_tty, do: elem(File.open("/dev/null", [:read, :binary]), 1), else: ctx.stdin
            stdout = if out_file, do: (Users.own_new(ctx, out_file, fn -> File.open(out_file, [:append, :binary]) end) |> elem(1)), else: ctx.stdout
            stderr = if err_tty, do: stdout, else: ctx.stderr
            if out_file, do: File.chmod(out_file, 0o600)
            if is_pid(stdout) and not out_tty, do: Process.group_leader(self(), stdout)
            status = Lepton.Shell.Exec.exec(cmd, rest, %Lepton.Shell{ctx: %{ctx | pid: pid, tty: nil, stdin: stdin, stdout: stdout, stderr: stderr}})
            exit({:lsh_status, status})
          end)

        receive do
          {:DOWN, ^ref, :process, _, reason} -> Lepton.Shell.Exec.status_of(reason)
        end
    end
  end

  defp nohup_help(ctx) do
    IO.puts(ctx, "usage: nohup COMMAND [ARG...]")
    0
  end
end
