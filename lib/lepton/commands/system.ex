defmodule Lepton.Commands.System do
  @moduledoc "Process, kernel and system utilities."

  use Lepton.Command
  alias Lepton.{Proc, Sys}

  defcmd "ps", "report a snapshot of the current processes", usage: "ps [-e] [aux]" do
    {opts, rest} = getopt(args, "efA")
    # BSD style too: aux, auxw, ax.
    all = opts["e"] || opts["A"] || Enum.any?(rest, &Regex.match?(~r/^[auwxf]*x[auwxf]*$/, &1))
    IO.puts(ctx, "  PID  PPID TTY          STAT   TIME CMD")
    now = System.monotonic_time(:millisecond)

    for p <- Proc.list() do
      tty = if p.tty, do: tty_name(p.tty), else: "?"
      stat = if p.state == :stopped, do: "T", else: "S"
      secs = div(now - p.started, 1000)
      time = "#{div(secs, 60)}:#{String.pad_leading(to_string(rem(secs, 60)), 2, "0")}"
      IO.puts(ctx, Enum.join([pad(p.pid, 5), pad(p.ppid, 5), String.pad_trailing(tty, 12), String.pad_trailing(stat, 4), pad(time, 6), p.cmd], " "))
    end

    if all, do: kernel_procs(ctx)
    0
  end

  defp tty_name(tty) do
    Lepton.TTY.name(tty) |> String.replace_prefix("/dev/", "")
  catch
    :exit, _ -> "?"
  end

  # With -e, also show the Linux processes underneath (the VM, programs
  # such as Firefox and daemons, kernel threads), their PIDs as kPID:
  # what `kill kPID` takes.
  defp kernel_procs(ctx) do
    for p <- Sys.os_processes() do
      IO.puts(ctx, Enum.join([pad("k#{p.pid}", 5), pad("k#{p.ppid}", 5), String.pad_trailing("?", 12), String.pad_trailing(p.state, 4), pad("-", 6), p.cmd], " "))
    end
  end

  # The user ID a command runs as, for signalling Linux processes.
  defp caller_uid(ctx) do
    cond do
      Lepton.Users.root?(ctx) -> 0
      u = Lepton.Users.lookup(ctx.user) -> u.uid
      true -> -1
    end
  end

  # A Linux process (`kPID`), with the user's rights: :ok or {:error, reason}.
  defp signal_os(ctx, pid, sig), do: Sys.os_signal(pid, sig, caller_uid(ctx))

  defp pad(v, n), do: String.pad_leading(to_string(v), n)

  defcmd "kill", "send a signal to a process", usage: "kill [-9|-STOP|-CONT|-TERM] PID..." do
    {sig, pids} =
      case args do
        ["-l" | _] ->
          IO.puts(ctx, "TERM KILL STOP CONT INT")
          {:list, []}

        ["-" <> s | rest] -> {signal(s), rest}
        rest -> {:term, rest}
      end

    Enum.reduce(pids, 0, fn p, status ->
      result =
        case p do
          # A Linux process, as `ps -e` lists it.
          "k" <> n ->
            case Integer.parse(n) do
              {pid, ""} -> signal_os(ctx, pid, sig)
              _ -> {:error, :esrch}
            end

          _ ->
            with {pid, ""} <- Integer.parse(String.trim_leading(p, "%")),
                 :ok <- may_signal(ctx, pid),
                 :ok <- Proc.signal(pid, sig) do
              :ok
            else
              {:error, :esrch} = e -> e
              {:error, _} = e -> e
              _ -> {:error, :esrch}
            end
        end

      case result do
        :ok ->
          status

        {:error, :eperm} ->
          IO.err(ctx, "kill: (#{p}) - Operation not permitted")
          1

        _ ->
          hint = if os_pid?(p), do: " (Linux process #{p} is k#{p}: see ps -e)", else: ""
          IO.err(ctx, "kill: (#{p}) - No such process#{hint}")
          1
      end
    end)
  end

  # A Lepton process, with the user's rights: root may signal any, others
  # their own, and those on their own terminal (a `sudo` command of theirs,
  # as Ctrl-C would).
  defp may_signal(ctx, pid) do
    case Proc.lookup(pid) do
      nil -> {:error, :esrch}
      p -> if Lepton.Users.root?(ctx) or Proc.user(p) == ctx.user or (p.tty != nil and p.tty == ctx.tty), do: :ok, else: {:error, :eperm}
    end
  end

  defp signal(s) when s in ["9", "KILL", "SIGKILL"], do: :kill
  defp signal(s) when s in ["19", "STOP", "SIGSTOP", "20", "TSTP"], do: :stop
  defp signal(s) when s in ["18", "CONT", "SIGCONT"], do: :cont
  defp signal(_), do: :term

  # A plain number that's a Linux process but not a Lepton one.
  defp os_pid?(p) do
    case Integer.parse(p) do
      {n, ""} -> Proc.lookup(n) == nil and Sys.os_process(n) != nil
      _ -> false
    end
  end

  # Linux processes whose command line has `pattern` (not kernel threads,
  # nor Lepton's own VM and helpers, which run every Lepton command and
  # would only match by accident).
  defp os_matches(pattern) do
    me = String.to_integer(System.pid())
    for p <- Sys.os_processes(), p.pid not in [1, me], not String.starts_with?(p.cmd, "["), String.contains?(p.cmd, pattern), do: p
  end

  defcmd "pgrep", "look up processes by name (Lepton's, and Linux ones as kPID)", usage: "pgrep PATTERN" do
    pattern = List.first(args) || ""
    matches = for p <- Proc.list(), p.beam != self(), String.contains?(p.cmd, pattern), do: to_string(p.pid)
    os = for p <- os_matches(pattern), do: "k#{p.pid}"
    Enum.each(matches ++ os, &IO.puts(ctx, &1))
    if matches ++ os == [], do: 1, else: 0
  end

  defcmd "pkill", "signal processes by name (Lepton's, and Linux ones you may signal)", usage: "pkill PATTERN" do
    pattern = List.first(args) || ""
    killed = for p <- Proc.list(), p.pid != 1, String.contains?(p.cmd, pattern), p.beam != self(), may_signal(ctx, p.pid) == :ok, do: Proc.signal(p.pid, :term)
    os = for p <- os_matches(pattern), signal_os(ctx, p.pid, :term) == :ok, do: p
    if killed == [] and os == [], do: 1, else: 0
  end

  defcmd "top", "display Lepton processes (q to quit)", usage: "top" do
    Lepton.Top.run(ctx)
  end

  defcmd "lsof", "list open files: which of Lepton's processes (and Linux ones, as kPID) has what open",
    help: false, usage: "lsof [-atnPlw] [-p PID,...] [-u USER,...] [-c NAME] [-i [46][PROTO][@HOST][:PORT]] [+D DIR] [+d DIR] [FILE...]" do
    case lsof_args(args, %{names: [], pids: [], users: [], cmds: [], nets: [], dirs: [], and: false, terse: false}) do
      {:ok, o} ->
        lsof(o, ctx)

      {:help} ->
        IO.puts(ctx, "usage: lsof [-atnPlw] [-p PID,...] [-u USER,...] [-c NAME] [-i [46][PROTO][@HOST][:PORT]] [+D DIR] [+d DIR] [FILE...]")
        0

      {:unknown, opt} ->
        # (options of lsof's own that Lepton's lacks: the lsof package's, if it's installed)
        case Lepton.Apps.Packages.command("lsof") do
          {:ok, cmd} ->
            Lepton.Commands.invoke(cmd, args, ctx)

          :error ->
            IO.err(ctx, "lsof: unknown option #{opt}")
            IO.err(ctx, "usage: lsof [-atnPlw] [-p PID,...] [-u USER,...] [-c NAME] [-i [46][PROTO][@HOST][:PORT]] [+D DIR] [+d DIR] [FILE...]")
            1
        end

      {:error, msg} ->
        IO.err(ctx, "lsof: " <> msg)
        1
    end
  end

  defp lsof_args([], o), do: {:ok, o}
  defp lsof_args([h | _], _o) when h in ["-h", "-?", "--help"], do: {:help}
  defp lsof_args(["--" | names], o), do: {:ok, %{o | names: o.names ++ names}}
  defp lsof_args([d, dir | rest], o) when d in ["+D", "+d"], do: lsof_args(rest, %{o | dirs: o.dirs ++ [{d, dir}]})
  defp lsof_args([d], _o) when d in ["+D", "+d"], do: {:error, "#{d} needs a directory"}

  defp lsof_args(["-" <> flags = opt | rest], o) when flags != "" do
    lsof_flags(String.graphemes(flags), rest, o, opt)
  end

  defp lsof_args([name | rest], o), do: lsof_args(rest, %{o | names: o.names ++ [name]})

  defp lsof_flags([], rest, o, _opt), do: lsof_args(rest, o)

  defp lsof_flags([f | more], rest, o, _opt) when f in ["p", "u", "c"] do
    {value, rest} = if more != [], do: {Enum.join(more), rest}, else: {List.first(rest), Enum.drop(rest, 1)}

    if value in [nil, ""] do
      {:error, "-#{f} needs a value"}
    else
      key = %{"p" => :pids, "u" => :users, "c" => :cmds}[f]
      values = if f == "c", do: [value], else: String.split(value, ",", trim: true)
      lsof_args(rest, Map.update!(o, key, &(&1 ++ values)))
    end
  end

  defp lsof_flags(["i" | more], rest, o, _opt) do
    {spec, rest} =
      cond do
        more != [] -> {Enum.join(more), rest}
        # (the address may come as the next word, `-i :22`, when it looks like one)
        (next = List.first(rest)) && Regex.match?(~r/^([46]|tcp|udp|TCP|UDP|@|:)/, next) && not File.exists?(next) -> {next, tl(rest)}
        true -> {nil, rest}
      end

    case Lepton.Lsof.net_spec(spec) do
      {:ok, s} -> lsof_args(rest, %{o | nets: o.nets ++ [s]})
      :error -> {:error, "unknown network address: #{spec}"}
    end
  end

  defp lsof_flags([f | more], rest, o, opt) do
    case f do
      "a" -> lsof_flags(more, rest, %{o | and: true}, opt)
      "t" -> lsof_flags(more, rest, %{o | terse: true}, opt)
      # (never resolving names nor port numbers, nor listing users by ID, nor warning: these change nothing)
      f when f in ["n", "P", "l", "w"] -> lsof_flags(more, rest, o, opt)
      _ -> {:unknown, opt}
    end
  end

  defp lsof(o, ctx) do
    {names, missing} =
      Enum.reduce(o.names, {[], []}, fn name, {ok, bad} ->
        path = Ctx.path(ctx, name)

        case :file.read_file_info(String.to_charlist(path)) do
          {:ok, st} -> {ok ++ [{:file, st, mount_point?(path, st)}], bad}
          {:error, reason} -> {ok, bad ++ [{name, reason}]}
        end
      end)

    for {name, reason} <- missing, do: IO.err(ctx, "lsof: status error on #{name}: #{:file.format_error(reason)}")
    dirs = for {d, dir} <- o.dirs, do: {d, ctx |> Ctx.path(dir) |> real_path()}
    root = Lepton.Users.root?(ctx)

    selections =
      [
        if(names != [] or dirs != [], do: fn e -> Enum.any?(names, &Lepton.Lsof.on_file?(e, &1)) or Enum.any?(dirs, &in_dir?(e, &1)) end),
        if(o.nets != [], do: fn e -> Enum.any?(o.nets, &Lepton.Lsof.on_net?(e, &1)) end),
        if(o.pids != [], do: fn e -> to_string(e.pid) in o.pids end),
        if(o.users != [], do: fn e -> e.user in o.users end),
        if(o.cmds != [], do: fn e -> Enum.any?(o.cmds, &String.starts_with?(e.command, &1)) end)
      ]
      |> Enum.reject(&is_nil/1)

    # (names that don't exist select nothing: with only those, nothing is listed)
    selections = if selections == [] and missing != [], do: [fn _ -> false end], else: selections
    combine = if o.and, do: &Enum.all?/2, else: &Enum.any?/2

    found =
      for e <- Lepton.Lsof.entries(),
          # Without root, only your own processes (lsof's own can't read others' either).
          root or e.user == ctx.user,
          selections == [] or combine.(selections, & &1.(e)),
          do: e

    cond do
      found == [] -> :ok
      o.terse -> found |> Enum.map(&to_string(&1.pid)) |> Enum.uniq() |> Enum.each(&IO.puts(ctx, &1))
      true -> Enum.each(Lepton.Lsof.format(found), &IO.write(ctx, &1))
    end

    if found == [] or missing != [], do: 1, else: 0
  end

  defp mount_point?(path, {:file_info, _, :directory, _, _, _, _, _, _, dev, _, _, _, _}) do
    path == "/" or
      case :file.read_file_info(String.to_charlist(Path.dirname(Path.expand(path)))) do
        {:ok, parent} -> elem(parent, 9) != dev
        _ -> false
      end
  end

  defp mount_point?(_, _), do: false

  defp in_dir?(%{name: name, net: nil}, {d, dir}) do
    if d == "+D", do: name == dir or String.starts_with?(name, String.trim_trailing(dir, "/") <> "/"), else: Path.dirname(name) == dir
  end

  defp in_dir?(_, _), do: false

  defp real_path(path), do: Lepton.HTTPD.real_path(path) || path

  defcmd "free", "display amount of free and used memory", usage: "free [-h] [-m]" do
    {opts, _} = getopt(args, "hmk")
    m = Sys.meminfo()
    fmt = fn n -> cond do
      opts["h"] -> Lepton.Commands.Core.human(n)
      opts["m"] -> to_string(div(n, 1024 * 1024))
      true -> to_string(div(n, 1024))
    end end

    total = m["MemTotal"] || 0
    free = m["MemFree"] || 0
    avail = m["MemAvailable"] || free
    shared = m["Shmem"] || 0
    cache = (m["Cached"] || 0) + (m["Buffers"] || 0)
    used = total - avail
    IO.puts(ctx, "               total        used        free      shared  buff/cache   available")
    IO.puts(ctx, "Mem:    " <> Enum.map_join([total, used, free, shared, cache, avail], "", &String.pad_leading(fmt.(&1), 12)))
    beam = :erlang.memory()
    IO.puts(ctx, "BEAM:   " <> Enum.map_join([beam[:total], beam[:processes], beam[:binary], beam[:code], beam[:ets]], "", &String.pad_leading(fmt.(&1), 12)) <> "   (total processes binary code ets)")
    0
  end

  defcmd "uptime", "tell how long the system has been running", usage: "uptime" do
    secs = trunc(Sys.uptime_seconds())
    days = div(secs, 86_400)
    hm = "#{div(rem(secs, 86_400), 3600)}:#{String.pad_leading(to_string(div(rem(secs, 3600), 60)), 2, "0")}"
    up = if days > 0, do: "#{days} days, #{hm}", else: hm
    users = length(Proc.logins())
    IO.puts(ctx, " #{clock()} up #{up},  #{users} user#{if users == 1, do: "", else: "s"},  load average: #{Sys.loadavg() |> String.replace(" ", ", ")}")
    0
  end

  defp clock do
    {_, {h, m, s}} = Lepton.Time.erl()
    Enum.map_join([h, m, s], ":", &String.pad_leading(to_string(&1), 2, "0"))
  end

  defcmd "uname", "print system information", usage: "uname [-asnrmo]" do
    {opts, _} = getopt(args, "asnrvmo")
    all = opts["a"]
    arch = :erlang.system_info(:system_architecture) |> to_string() |> String.split("-") |> hd()

    parts =
      [
        {"s", "Linux"},
        {"n", Sys.hostname()},
        {"r", Sys.kernel_release()},
        {"v", "Lepton #{Lepton.Init.version()} (Elixir #{System.version()}, OTP #{System.otp_release()})"},
        {"m", arch},
        {"o", "Lepton"}
      ]
      |> Enum.filter(fn {k, _} -> all || opts[k] end)
      |> Enum.map(&elem(&1, 1))

    IO.puts(ctx, Enum.join(if(parts == [], do: ["Linux"], else: parts), " "))
    0
  end

  defcmd "arch", "print the machine's hardware name (uname -m)", usage: "arch" do
    Lepton.Coreutils.System.arch(args, ctx)
  end

  defcmd "nproc", "print the number of processors available", usage: "nproc [--all] [--ignore=N]" do
    Lepton.Coreutils.System.nproc(args, ctx)
  end

  defcmd "hostid", "print the host's numeric identifier, in hexadecimal", usage: "hostid" do
    Lepton.Coreutils.System.hostid(args, ctx)
  end

  defcmd "hostname", "show or set the system's host name", usage: "hostname [NAME]" do
    case args do
      [] -> IO.puts(ctx, Sys.hostname()); 0
      [_ | _] when ctx.user != "root" -> Lepton.Users.denied(ctx, "hostname")
      [name | _] ->
        case Sys.set_hostname(name) do
          :ok -> 0
          _ -> IO.err(ctx, "hostname: you must be root to change the host name"); 1
        end
    end
  end

  defcmd "whoami", "print effective user name", usage: "whoami" do
    IO.puts(ctx, ctx.user)
    0
  end

  defcmd "who", "show who is logged in: at the console or over SSH, since when, from where",
    usage: "who [-H] [-q] [-b] [-m | am i]" do
    {opts, rest} = getopt(args, "Hqbm")
    zone = Lepton.Time.zone(ctx)
    logins = Proc.logins()
    logins = if opts["m"] || rest == ["am", "i"] || rest == ["am", "I"], do: Enum.filter(logins, &(&1.pid == own_login(ctx, logins))), else: logins

    cond do
      rest not in [[], ["am", "i"], ["am", "I"]] ->
        IO.err(ctx, "who: usage: who [-H] [-q] [-b] [-m | am i]")
        2

      opts["q"] ->
        IO.puts(ctx, Enum.map_join(logins, " ", & &1.user))
        IO.puts(ctx, "# users=#{length(logins)}")
        0

      true ->
        if opts["H"], do: IO.puts(ctx, String.trim_trailing(who_line("NAME", "LINE", "TIME", "COMMENT")))
        if opts["b"], do: IO.puts(ctx, who_line("", "system boot", when_(System.os_time(:second) - trunc(Sys.uptime_seconds()), zone), ""))
        for l <- logins, do: IO.puts(ctx, String.trim_trailing(who_line(l.user, l.line, when_(l.at, zone), if(l.from, do: "(#{l.from})", else: ""))))
        0
    end
  end

  defp who_line(name, line, time, comment), do: Enum.join([String.pad_trailing(name, 8), String.pad_trailing(line, 12), String.pad_trailing(time, 16), comment], " ")

  defp when_(unix, zone), do: Calendar.strftime(Lepton.Time.local(unix, zone), "%Y-%m-%d %H:%M")

  # The login this command runs under: the one on its terminal, else (a
  # tmux pane's) the login shell it descends from.
  defp own_login(ctx, logins) do
    on_tty = ctx.tty && Enum.find(logins, &(&1.tty == ctx.tty))
    pids = MapSet.new(logins, & &1.pid)
    (on_tty && on_tty.pid) || ancestor_login(Proc.lookup(ctx.pid || Proc.current()), pids, 64)
  end

  defp ancestor_login(nil, _, _), do: nil
  defp ancestor_login(_, _, 0), do: nil
  defp ancestor_login(p, pids, n), do: if(p.pid in pids, do: p.pid, else: ancestor_login(if(p.ppid > 0, do: Proc.lookup(p.ppid)), pids, n - 1))

  defcmd "groups", "print the groups a user is in (you, or each USER)", usage: "groups [USER...]" do
    Lepton.Coreutils.System.groups(args, ctx)
  end

  defcmd "users", "print the names of the users logged in, on one line", usage: "users" do
    Lepton.Coreutils.System.users(args, ctx)
  end

  defcmd "logname", "print the name you logged in as (which su and sudo don't change)", usage: "logname" do
    Lepton.Coreutils.System.logname(args, ctx)
  end

  defcmd "pinky", "a lightweight finger: who is logged in (name, terminal, since when, from where), or -l USER's details",
    usage: "pinky [-f] [-w] [-i] [-q] [USER...] | pinky -l [-b] [-h] [-p] USER..." do
    Lepton.Coreutils.System.pinky(args, ctx)
  end

  defcmd "id", "print user and group information", usage: "id [USER]" do
    name = List.first(args) || ctx.user

    case Lepton.Users.lookup(name) do
      nil ->
        IO.err(ctx, "id: '#{name}': no such user")
        1

      u ->
        groups = [{u.name, u.gid} | Lepton.Users.groups_of(u.name)] |> Enum.uniq_by(&elem(&1, 1))
        groups = if u.name == "root", do: [{"root", 0}], else: groups
        IO.puts(ctx, "uid=#{u.uid}(#{u.name}) gid=#{u.gid}(#{u.name}) groups=" <> Enum.map_join(groups, ",", fn {g, gid} -> "#{gid}(#{g})" end))
        0
    end
  end

  defcmd "date", "print the date and time (in the local time zone)", usage: "date [-u] [-I] [+FORMAT]" do
    {opts, rest} = getopt(args, "uI")
    zone = if opts["u"], do: "UTC", else: Lepton.Time.zone(ctx)
    now = Lepton.Time.local(System.os_time(:second), zone)

    text =
      case {rest, opts["I"]} do
        {["+" <> fmt | _], _} -> strftime(now, fmt)
        {_, true} -> Date.to_iso8601(now)
        _ -> strftime(now, "%a %b %e %H:%M:%S %Z %Y")
      end

    IO.puts(ctx, text)
    0
  end

  defcmd "ntpd", "keep the clock right with NTP (the ntpd service runs it); -q: set it once",
    usage: "ntpd [-q] [-p SERVER]...", root: true do
    {servers, rest} = ntpd_servers(args, [])

    case rest do
      ["-q"] ->
        case Lepton.NTP.once(if servers == [], do: Lepton.NTP.servers(), else: servers) do
          {:ok, a, stepped} ->
            IO.puts(ctx, "ntpd: #{a.host} (#{:inet.ntoa(a.server)}): offset #{Float.round(a.offset, 3)} s, delay #{Float.round(a.delay, 3)} s; " <>
              if(stepped, do: "clock set", else: "clock is right"))
            0

          {:error, reason} ->
            IO.err(ctx, "ntpd: #{if is_binary(reason), do: reason, else: "no time server answered (#{inspect(reason)})"}")
            1
        end

      [] ->
        Lepton.NTP.daemon(&IO.puts(ctx, &1), if(servers == [], do: [], else: [servers: servers]))

      _ ->
        IO.err(ctx, "usage: ntpd [-q] [-p SERVER]...")
        2
    end
  end

  defp ntpd_servers(["-p", s | rest], acc), do: ntpd_servers(rest, acc ++ [s])
  defp ntpd_servers([a | rest], acc), do: (fn {s, r} -> {s, [a | r]} end).(ntpd_servers(rest, acc))
  defp ntpd_servers([], acc), do: {acc, []}

  defcmd "timedatectl", "the clock and time zone: show them, set the zone, list zones, turn NTP on or off",
    usage: "timedatectl [status] | set-timezone ZONE|auto | list-timezones [TEXT] | set-ntp yes|no" do
    timedatectl(args, ctx)
  end

  defp timedatectl(args, ctx) when args in [[], ["status"]] do
    now = System.os_time(:second)
    {zone, mode} = Lepton.Time.setting()
    local = Lepton.Time.local(now, zone)
    ntp = Lepton.NTP.status()

    service =
      case Lepton.Services.status("ntpd") do
        %{state: state} -> to_string(state)
        _ -> "unknown"
      end

    synced =
      case ntp do
        %{last_sync: t, server: server, offset: off} when is_integer(t) ->
          "#{if ntp.synced, do: "yes", else: "no"} (#{server}, offset #{Float.round(off, 3)} s, #{ago(now - t)})"

        _ ->
          "no"
      end

    how = if mode == :auto, do: "automatic, from this network's address", else: "set with timedatectl"

    for {k, v} <- [
          {"Local time", strftime(local, "%a %Y-%m-%d %H:%M:%S %Z")},
          {"Universal time", strftime(Lepton.Time.local(now, "UTC"), "%a %Y-%m-%d %H:%M:%S UTC")},
          {"Time zone", "#{zone} (#{local.zone_abbr}, #{Lepton.Time.offset(local)}), #{how}"},
          {"Clock synchronized", synced},
          {"NTP service", "#{service} (#{if Lepton.Services.enabled?("ntpd"), do: "enabled", else: "disabled"})"}
        ] do
      IO.puts(ctx, String.pad_leading(k, 18) <> ": " <> v)
    end

    0
  end

  defp timedatectl(["set-timezone", zone], ctx) do
    cond do
      not Lepton.Users.root?(ctx) ->
        Lepton.Users.denied(ctx, "timedatectl set-timezone")

      zone == "auto" ->
        :ok = Lepton.Time.set_zone(Lepton.Time.zone(), :auto)
        IO.puts(ctx, "The time zone is automatic again: ntpd looks it up from this network's address.")

        case Lepton.NTP.geo_zone() do
          {:ok, z} -> Lepton.Time.set_zone(z, :auto); IO.puts(ctx, "Time zone: #{z}")
          {:error, _} -> IO.puts(ctx, "(It can't be looked up now; ntpd will when the network is up.)")
        end

        0

      true ->
        case Lepton.Time.set_zone(zone, :manual) do
          :ok -> 0
          {:error, msg} -> IO.err(ctx, "timedatectl: #{msg} (see timedatectl list-timezones)"); 1
        end
    end
  end

  defp timedatectl(["list-timezones" | filter], ctx) do
    f = filter |> List.first("") |> String.downcase()
    for z <- Lepton.TZ.zones(), String.contains?(String.downcase(z), f), do: IO.puts(ctx, z)
    0
  end

  defp timedatectl(["set-ntp", on], ctx) when on in ~w(yes no true false 1 0 on off) do
    if Lepton.Users.root?(ctx) do
      on? = on in ~w(yes true 1 on)
      Lepton.Services.set_enabled("ntpd", on?)
      if on?, do: Lepton.Services.start("ntpd"), else: Lepton.Services.stop("ntpd")
      0
    else
      Lepton.Users.denied(ctx, "timedatectl set-ntp")
    end
  end

  defp timedatectl(_, ctx) do
    IO.err(ctx, "usage: timedatectl [status] | set-timezone ZONE|auto | list-timezones [TEXT] | set-ntp yes|no")
    2
  end

  defp ago(s) when s < 60, do: "#{s} s ago"
  defp ago(s) when s < 3600, do: "#{div(s, 60)} min ago"
  defp ago(s), do: "#{div(s, 3600)} h ago"

  @days ~w(Mon Tue Wed Thu Fri Sat Sun)
  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  def strftime(dt, fmt) do
    Regex.replace(~r/%([a-zA-Z%])/, fmt, fn _, c ->
      p2 = &String.pad_leading(to_string(&1), 2, "0")

      case c do
        "Y" -> to_string(dt.year)
        "y" -> p2.(rem(dt.year, 100))
        "Z" -> Map.get(dt, :zone_abbr, "UTC")
        "z" -> Lepton.Time.offset(dt)
        "A" -> Enum.at(~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday), Date.day_of_week(dt) - 1)
        "B" -> Enum.at(~w(January February March April May June July August September October November December), dt.month - 1)
        "I" -> p2.(rem(dt.hour + 11, 12) + 1)
        "p" -> if dt.hour < 12, do: "AM", else: "PM"
        "m" -> p2.(dt.month)
        "d" -> p2.(dt.day)
        "e" -> String.pad_leading(to_string(dt.day), 2)
        "H" -> p2.(dt.hour)
        "M" -> p2.(dt.minute)
        "S" -> p2.(dt.second)
        "a" -> Enum.at(@days, Date.day_of_week(dt) - 1)
        "b" -> Enum.at(@months, dt.month - 1)
        "s" -> to_string(DateTime.to_unix(dt))
        "F" -> Date.to_iso8601(dt)
        "T" -> "#{p2.(dt.hour)}:#{p2.(dt.minute)}:#{p2.(dt.second)}"
        "j" -> dt |> Date.day_of_year() |> to_string() |> String.pad_leading(3, "0")
        "%" -> "%"
        other -> "%" <> other
      end
    end)
  end

  defcmd "cal", "display a calendar", usage: "cal" do
    today = DateTime.to_date(Lepton.Time.local())
    first = Date.new!(today.year, today.month, 1)
    IO.puts(ctx, String.pad_leading("#{Enum.at(~w(January February March April May June July August September October November December), today.month - 1)} #{today.year}", 15))
    IO.puts(ctx, "Su Mo Tu We Th Fr Sa")
    offset = rem(Date.day_of_week(first), 7)
    days = for d <- 1..Date.days_in_month(first), do: if(d == today.day and Lepton.Style.color?(ctx), do: "\e[7m#{String.pad_leading(to_string(d), 2)}\e[0m", else: String.pad_leading(to_string(d), 2))

    (List.duplicate("  ", offset) ++ days)
    |> Enum.chunk_every(7)
    |> Enum.each(&IO.puts(ctx, Enum.join(&1, " ")))

    0
  end

  defcmd "lepton", "run a Lepton command line; from native programs (Claude Code's bash), /usr/bin/lepton does the same through Lepton's bridge",
    usage: "lepton [-i | -n | -t] COMMAND [ARGS...] | lepton [-i | -n | -t] -c LINE" do
    {stdin, args} =
      case args do
        ["-i" | rest] -> {ctx.stdin, rest}
        ["-n" | rest] -> {nil, rest}
        # (on the terminal: here, where it is anyway)
        ["-t" | rest] -> {ctx.stdin, rest}
        _ -> {ctx.stdin, args}
      end

    line =
      case args do
        ["-c", line] -> line
        [] -> nil
        argv -> Enum.map_join(argv, " ", &Lepton.ClaudeCode.sh_quote/1)
      end

    if line,
      do: Lepton.Shell.run_string(line, cwd: ctx.cwd, env: ctx.env, stdin: stdin, stdout: ctx.stdout, stderr: ctx.stderr, tty: ctx.tty, user: ctx.user),
      else: (Lepton.IO.err(ctx, "usage: lepton [-i | -n | -t] COMMAND [ARGS...] | lepton [-i | -n | -t] -c LINE"); 2)
  end

  defcmd "sleep", "delay for a specified amount of time", usage: "sleep SECONDS" do
    secs = args |> List.first("1") |> Float.parse() |> then(fn {f, _} -> f; :error -> 1.0 end)
    Process.sleep(trunc(secs * 1000))
    0
  end

  defcmd "env", "print the environment, or run a command in a modified one", usage: "env [NAME=VALUE...] [COMMAND [ARG...]]" do
    {assigns, cmd} = Enum.split_while(args, &String.contains?(&1, "="))
    env = Enum.reduce(assigns, ctx.env, fn a, env -> [k, v] = String.split(a, "=", parts: 2); Map.put(env, k, v) end)

    case cmd do
      [] ->
        for {k, v} <- Enum.sort(env), do: IO.puts(ctx, "#{k}=#{v}")
        0

      [name | rest] ->
        shell = %Lepton.Shell{ctx: %{ctx | env: env}}
        Lepton.Shell.Exec.exec(name, rest, shell)
    end
  end

  defcmd "printenv", "print environment variables", usage: "printenv [NAME...]" do
    case args do
      [] -> for {k, v} <- Enum.sort(ctx.env), do: IO.puts(ctx, "#{k}=#{v}")
      names -> for n <- names, v = ctx.env[n], do: IO.puts(ctx, v)
    end

    0
  end

  defcmd "time", "run a command and report how long it took", usage: "time COMMAND [ARG...]" do
    case args do
      [] -> 0
      [name | rest] ->
        t0 = System.monotonic_time(:microsecond)
        status = Lepton.Shell.Exec.exec(name, rest, %Lepton.Shell{ctx: ctx})
        us = System.monotonic_time(:microsecond) - t0
        IO.write(ctx.stderr, "\nreal\t#{:erlang.float_to_binary(us / 1_000_000, decimals: 3)}s\n")
        status
    end
  end

  defcmd "nice", "run a command at a lower priority (-n N: how much, 10), or print the current niceness",
    usage: "nice [-n N] COMMAND [ARG...]" do
    Lepton.Coreutils.System.nice(args, ctx)
  end

  defcmd "nohup", "run a command that goes on after you log out (a hangup), its output in nohup.out",
    usage: "nohup COMMAND [ARG...]" do
    Lepton.Coreutils.System.nohup(args, ctx)
  end

  defcmd "timeout", "run a command with a time limit: TERM (or -s SIGNAL) when it is up, KILL -k DURATION later; 124 if it ran out, as GNU timeout",
    usage: "timeout [-s SIGNAL] [-k DURATION] [-v] [--preserve-status] [--foreground] DURATION COMMAND [ARG...]" do
    Lepton.Timeout.cli(args, ctx)
  end

  defcmd "script", "record a terminal session (a shell, or -c COMMAND) in a file, a typescript, as util-linux's script",
    usage: "script [-a] [-q] [-e] [-f] [-c COMMAND] [-I FILE] [-O FILE] [-B FILE] [-T FILE | -t[FILE]] [-m classic|advanced] [FILE]" do
    Lepton.Script.cli(args, ctx)
  end

  defcmd "scriptreplay", "play back a session script recorded, at its own speed (faster with -d), from its timing file",
    usage: "scriptreplay [-t] TIMING [TYPESCRIPT [DIVISOR]] | scriptreplay -T TIMING [-s FILE | -O FILE | -I FILE | -B FILE] [-d DIVISOR] [-m MAXDELAY] [-x out|in]" do
    Lepton.ScriptReplay.cli(args, ctx)
  end

  defcmd "watch", "run a command again and again, its output full screen; -d highlights what changed",
    usage: "watch [-n SECS] [-d[=permanent]] [-t] [-g] [-e] [-b] [-q CYCLES] [-x] [-c] [-w] [-p] COMMAND" do
    Lepton.Watch.cli(args, ctx)
  end

  # -- kernel & devices --------------------------------------------------------------------

  defcmd "mount", "mount a filesystem / list mounts", usage: "mount [-t TYPE] [-o OPTS] SOURCE DIR" do
    {opts, operands} = getopt(args, "t:o:")

    case operands do
      [] ->
        for m <- Sys.mounts(), do: IO.puts(ctx, "#{m.device} on #{m.dir} type #{m.type} (#{m.options})")
        0

      [_src, _dir] when ctx.user != "root" ->
        Lepton.Users.denied(ctx, "mount")

      [src, dir] ->
        case Sys.mount(opts["t"] || "auto", src, Ctx.path(ctx, dir), opts["o"]) do
          :ok -> 0
          {:error, msg} -> IO.err(ctx, "mount: #{msg}"); 32
        end

      _ ->
        IO.err(ctx, "usage: mount [-t TYPE] SOURCE DIR")
        1
    end
  end

  defcmd "dd", "copy a file, a device or standard input block by block",
    usage: "dd [if=FILE] [of=FILE] [bs=SIZE] [count=N] [skip=N] [seek=N] [conv=LIST] [status=progress|noxfer|none]" do
    Lepton.DD.main(args, ctx)
  end

  defcmd "od", "dump bytes as numbers or characters (octal, hex, decimal, C escapes)",
    usage: "od [-A o|d|x|n] [-t TYPE]... [-bcdosx] [-j SKIP] [-N COUNT] [-w WIDTH] [-v] [FILE...]" do
    Lepton.OD.main(args, ctx)
  end

  defcmd "burn", "write an ISO to a USB drive or SD card (the Desktop's Burn ISO)", usage: "burn [IMAGE]" do
    Lepton.Burn.CLI.main(args, ctx)
  end

  defcmd "lsblk", "disks, USB drives and SD cards: partitions, filesystems and where they're mounted", usage: "lsblk" do
    mounts = Map.new(Sys.mounts(), &{String.replace_prefix(&1.device, "/dev/", ""), &1.dir})

    rows =
      for d <- Lepton.Media.block_devices(), d.size > 0 do
        {type, label} = Lepton.Media.FS.probe("/dev/" <> d.name)
        name = if d.partition?, do: "  " <> d.name, else: d.name
        [name, Lepton.Install.Disk.human(d.size), to_string(d.bus || ""), type || "", label || "", mounts[d.name] || ""]
      end

    # Each column as wide as its widest (a Mac's nvme0n1p10, 233.8 GiB), as lsblk does.
    rows = [~w(NAME SIZE BUS FSTYPE LABEL MOUNTPOINT) | rows]
    widths = rows |> Enum.zip_with(& &1) |> Enum.map(fn col -> col |> Enum.map(&String.length/1) |> Enum.max() end)

    for row <- rows do
      line =
        Enum.zip([row, widths, [:left, :right, :left, :left, :left, :left]])
        |> Enum.map_join("  ", fn {v, w, :right} -> String.pad_leading(v, w); {v, w, :left} -> String.pad_trailing(v, w) end)

      IO.puts(ctx, String.trim_trailing(line))
    end

    0
  end

  defcmd "eject", "unmount a USB drive or SD card so it's safe to remove", usage: "eject [DEVICE|DIR]" do
    target =
      case {args, Lepton.Media.mounted()} do
        {[t], _} -> t
        {[], [only]} -> only.device
        {[], []} -> {:error, "no USB drive or SD card is mounted"}
        {[], many} -> {:error, "which one? " <> Enum.map_join(many, ", ", & &1.dir)}
        _ -> {:error, "usage: eject [DEVICE|DIR]"}
      end

    # A mount point (or a directory in one), else a device name (sdb1, /dev/sdb).
    dir = fn t -> if File.dir?(Ctx.path(ctx, t)), do: Ctx.path(ctx, t), else: t end

    with t when is_binary(t) <- target, {:ok, dirs} <- Lepton.Media.eject(dir.(t)) do
      IO.puts(ctx, "Ejected #{Enum.join(dirs, ", ")}: it's safe to remove.")
      0
    else
      {:error, msg} ->
        IO.err(ctx, "eject: #{msg}")
        1
    end
  end

  defcmd "umount", "unmount a filesystem", usage: "umount DIR...", root: true do
    Enum.reduce(args, 0, fn dir, st ->
      case Sys.umount(Ctx.path(ctx, dir)) do
        :ok -> st
        {:error, msg} -> IO.err(ctx, "umount: #{msg}"); 32
      end
    end)
  end

  defcmd "dmesg", "print the kernel ring buffer", usage: "dmesg" do
    # busybox's dmesg reads it with syslog(2); Erlang's reads of /dev/kmsg
    # fail (EINVAL) on some kernels.
    with true <- File.exists?("/bin/busybox"), {out, 0} when out != "" <- Lepton.Sys.shim("dmesg", []) do
      IO.write(ctx, out)
      0
    else
      _ -> kmsg_dmesg(ctx)
    end
  end

  defp kmsg_dmesg(ctx) do
    case File.open("/dev/kmsg", [:read, :binary, :raw]) do
      {:ok, _fd} ->
        # /dev/kmsg reads block at the end; read the snapshot via a helper process.
        lines = kmsg_snapshot()
        for l <- lines, do: IO.puts(ctx, l)
        0

      _ ->
        IO.err(ctx, "dmesg: kernel log not available")
        1
    end
  end

  defp kmsg_snapshot do
    parent = self()

    reader =
      spawn(fn ->
        {:ok, fd} = :file.open("/dev/kmsg", [:read, :binary, :raw])
        loop_kmsg(fd, parent)
      end)

    collect_kmsg(reader, [])
  end

  defp loop_kmsg(fd, parent) do
    case :file.read(fd, 8192) do
      {:ok, data} -> send(parent, {:kmsg, self(), data}); loop_kmsg(fd, parent)
      # The oldest messages were overwritten while we read: carry on from the next.
      {:error, :epipe} -> loop_kmsg(fd, parent)
      _ -> send(parent, {:kmsg_done, self()})
    end
  end

  defp collect_kmsg(reader, acc) do
    receive do
      {:kmsg, ^reader, data} ->
        line =
          case String.split(data, ";", parts: 2) do
            [meta, msg] ->
              ts = meta |> String.split(",") |> Enum.at(2, "0") |> String.to_integer()
              "[#{String.pad_leading(:erlang.float_to_binary(ts / 1_000_000, decimals: 6), 12)}] #{String.trim_trailing(msg) |> String.split("\n") |> hd()}"

            _ ->
              String.trim(data)
          end

        collect_kmsg(reader, [line | acc])

      {:kmsg_done, ^reader} ->
        Enum.reverse(acc)
    after
      200 ->
        Process.exit(reader, :kill)
        Enum.reverse(acc)
    end
  end

  defcmd "usb", "USB devices as a tree: hubs, their ports and what is plugged in", usage: "usb", aliases: ["lsusb"] do
    case {args, Lepton.USB.devices()} do
      {[_ | _], _} ->
        IO.err(ctx, "usage: usb")
        2

      {[], []} ->
        IO.puts(ctx, "No USB controllers (the VM has none, or its driver isn't loaded).")
        0

      {[], devices} ->
        Enum.each(Lepton.USB.describe(devices), &IO.puts(ctx, &1))
        0
    end
  end

  defcmd "input", "keyboards, mice, touchpads and tablets: the input devices and what each is", usage: "input" do
    case Lepton.Photon.Input.all() do
      [] ->
        IO.puts(ctx, "No input devices.")

      devices ->
        for d <- devices do
          where = if d.usb, do: "  (USB #{d.usb})", else: ""
          IO.puts(ctx, String.pad_trailing(Path.basename(d.path), 9) <> String.pad_trailing(to_string(d.kind || "other"), 10) <> (d.name || "?") <> where)
        end
    end

    0
  end

  defcmd "lsmod", "show the status of modules in the Linux kernel", usage: "lsmod" do
    IO.puts(ctx, "Module                  Size  Used by")

    for m <- Lepton.Kmod.loaded() do
      IO.puts(ctx, String.pad_trailing(m.name, 20) <> String.pad_leading(to_string(m.size), 8) <> "  " <> m.refs <> " " <> m.used_by)
    end

    0
  end

  defcmd "modprobe", "add a module (and its dependencies) to the kernel", usage: "modprobe MODULE [PARAM=VALUE...]", root: true do
    case args do
      ["-r", mod] -> rmmod(ctx, mod)
      [mod | params] ->
        case Lepton.Kmod.modprobe(mod, params) do
          :ok -> 0
          {:error, msg} -> IO.err(ctx, "modprobe: #{msg}"); 1
        end

      [] ->
        IO.err(ctx, "usage: modprobe MODULE")
        1
    end
  end

  defcmd "rmmod", "remove a module from the kernel", usage: "rmmod MODULE...", root: true do
    Enum.reduce(args, 0, fn m, st -> max(st, rmmod(ctx, m)) end)
  end

  defp rmmod(ctx, mod) do
    case Lepton.Kmod.rmmod(mod) do
      :ok -> 0
      {:error, msg} -> IO.err(ctx, "rmmod: #{msg}"); 1
    end
  end

  defcmd "etc", "/etc: whether your changes to it are kept, what differs from the release's, and putting files back",
    usage: "etc [status] | diff [FILE] | reset FILE..." do
    alias Lepton.Persist.Etc

    active = Etc.active?()

    case args do
      a when a in [[], ["status"]] ->
        if active do
          n = length(Etc.changes())
          IO.puts(ctx, "/etc is the release's, with your changes over it: they're kept across restarts (in #{Etc.upper_dir()}).")
          IO.puts(ctx, "#{n} #{if n == 1, do: "file differs", else: "files differ"} from the release's#{if n > 0, do: " (etc diff lists them)", else: ""}.")
        else
          IO.puts(ctx, "/etc is the release's, in memory: changes to it are gone at the next restart" <>
            if(Lepton.Persist.installed?(), do: " (it couldn't be layered: see /var/log/messages).", else: " (the live ISO keeps nothing)."))
        end

        0

      _ when not active ->
        IO.err(ctx, "etc: /etc isn't layered here: it's the release's, and resets at boot")
        1

      ["diff"] ->
        for {how, rel} <- Etc.changes() do
          IO.puts(ctx, "#{%{changed: "M", added: "A", deleted: "D"}[how]} /etc/#{rel}")
        end

        0

      ["diff", file] ->
        rel = file |> String.replace_prefix("/etc/", "") |> String.trim_leading("/")
        release = Path.join(Etc.image_dir(), rel)
        mine = Path.join("/etc", rel)
        from = if File.exists?(release), do: release, else: "/dev/null"
        to = if File.exists?(mine), do: mine, else: "/dev/null"
        Lepton.Shell.run_string("diff -u #{Lepton.Shell.Options.quote_value(from)} #{Lepton.Shell.Options.quote_value(to)}", cwd: ctx.cwd, env: ctx.env, stdout: ctx.stdout, stderr: ctx.stderr, user: ctx.user)
        |> then(&if(&1 == 1, do: 0, else: &1))

      ["reset" | _] when ctx.user != "root" ->
        Lepton.Users.denied(ctx, "etc reset")

      ["reset" | files] when files != [] ->
        files
        |> Enum.map(fn f ->
          case Etc.reset(f) do
            :ok -> IO.puts(ctx, "#{f}: as the release has it") && 0
            {:error, why} -> IO.err(ctx, "etc: #{why}") && 1
          end
        end)
        |> Enum.max()

      _ ->
        IO.err(ctx, "usage: etc [status] | diff [FILE] | reset FILE...")
        2
    end
  end

  defcmd "logrotate", "rotate, compress and remove old logs, as their configuration says (/etc/logrotate.conf)",
    usage: "logrotate [-dfv] [-s STATEFILE] [CONFIG...]" do
    {o, files} = Lepton.Args.getopt(args, "dfvs:m:")
    o = Map.new(o, fn {k, v} -> {Map.get(%{"debug" => "d", "force" => "f", "verbose" => "v", "state" => "s", "mail" => "m"}, k, k), v} end)
    files = if files == [], do: ["/etc/logrotate.conf"], else: Enum.map(files, &Lepton.Ctx.path(ctx, &1))
    verbose = o["v"] || o["d"]
    if o["d"], do: IO.puts(ctx, "(debug: nothing will be changed)")

    case Lepton.Logrotate.read(files) do
      {:error, msg} ->
        IO.err(ctx, "logrotate: " <> String.replace(msg, "\n", "\nlogrotate: "))
        1

      {:ok, entries} ->
        run_script = fn script, arg ->
          Lepton.Shell.run_string(script, args: [arg], cwd: "/", env: ctx.env, stdout: ctx.stdout, stderr: ctx.stderr, user: ctx.user)
        end

        result =
          Lepton.Logrotate.run(entries,
            force: o["f"] == true,
            debug: o["d"] == true,
            state: o["s"] && Lepton.Ctx.path(ctx, o["s"]),
            say: if(verbose, do: &IO.puts(ctx, &1), else: fn _ -> :ok end),
            run: run_script
          )

        case result do
          {:ok, _} ->
            0

          {:error, msgs, _} ->
            for m <- msgs, do: IO.err(ctx, "logrotate: " <> m)
            1
        end
    end
  end

  defcmd "flock", "run a command holding a lock on a file, so two copies of it don't run at once (as util-linux's flock)",
    usage: "flock [-s|-x] [-n] [-w SECONDS] [-E CODE] FILE (COMMAND [ARG...] | -c COMMANDS)" do
    flock(args, ctx)
  end

  defcmd "sync", "flush filesystem buffers", usage: "sync" do
    Sys.sync()
    0
  end

  defcmd "poweroff", "power off the machine (flushes the disk first)", usage: "poweroff", aliases: ["halt", "shutdown"], root: true do
    if Sys.native?() do
      # Same path as the power button: announce, flush, remount read-only, off.
      Lepton.Power.shutdown("poweroff")
      Process.sleep(:infinity)
    else
      IO.err(ctx, "poweroff: not running as the system init")
      1
    end
  end

  defcmd "battery", "the battery: how full, charging or not, and how long it lasts",
    usage: "battery [-s]" do
    case {args, Lepton.Battery.status()} do
      {a, nil} when a in [[], ["-s"]] ->
        IO.err(ctx, "battery: no battery (a desktop computer, or a virtual machine)")
        1

      {[], st} ->
        IO.puts(ctx, "Battery: " <> Lepton.Battery.text(st))
        0

      {["-s"], st} ->
        IO.puts(ctx, if(st.percent, do: "#{st.percent}%", else: "?%"))
        0

      _ ->
        IO.err(ctx, "usage: battery [-s]")
        2
    end
  end

  defcmd "power", "the battery, sleep, and what the power key and closing the lid do (lid: sleep, the screen off, power off, or nothing)",
    usage: "power [status] | suspend | lid [suspend | display-off | poweroff | nothing]" do
    case args do
      a when a in [[], ["status"]] ->
        battery = case Lepton.Battery.status() do
          nil -> "none"
          st -> Lepton.Battery.text(st)
        end

        lid = %{"suspend" => "sleeps until it opens", "display-off" => "turns the screen off until it opens", "poweroff" => "powers off", "nothing" => "does nothing"}[Lepton.Power.lid_action()]
        IO.puts(ctx, "Battery:    #{battery}\nPower key:  powers off cleanly (as poweroff)\nLid closed: #{lid} (power lid #{Lepton.Power.lid_action()})")
        0

      ["lid"] ->
        IO.puts(ctx, Lepton.Power.lid_action())
        0

      ["suspend"] ->
        cond do
          not Lepton.Users.root?(ctx) ->
            IO.err(ctx, "power: only root puts the machine to sleep (sudo power suspend)")
            1

          true ->
            IO.puts(ctx, "Going to sleep: open the lid or press a key to wake.")

            case Lepton.Power.suspend("power suspend") do
              :ok -> IO.puts(ctx, "Awake."); 0
              {:error, :already} -> IO.err(ctx, "power: already going to sleep"); 1
              {:error, why} -> IO.err(ctx, "power: #{why}"); 1
            end
        end

      ["lid", action] ->
        cond do
          not Lepton.Users.root?(ctx) ->
            IO.err(ctx, "power: only root can change what the lid does (sudo power lid #{action})")
            1

          true ->
            case Lepton.Power.set_lid_action(action) do
              :ok ->
                IO.puts(ctx, "Closing the lid now #{%{"suspend" => "puts the machine to sleep", "display-off" => "turns the screen off", "poweroff" => "powers off", "nothing" => "does nothing"}[action]}.")
                0

              {:error, why} ->
                IO.err(ctx, "power: #{why}")
                2
            end
        end

      _ ->
        IO.err(ctx, "usage: power [status] | suspend | lid [suspend | display-off | poweroff | nothing]")
        2
    end
  end

  defcmd "reboot", "reboot the machine", usage: "reboot", root: true do
    IO.puts(ctx, "Rebooting...")
    Process.sleep(200)

    case Sys.reboot() do
      :ok -> Process.sleep(:infinity)
      _ -> IO.err(ctx, "reboot: not running as the system init"); 1
    end
  end

  # -- terminal -------------------------------------------------------------------------------

  defcmd "clear", "clear the terminal screen", usage: "clear", aliases: ["cls"] do
    IO.write(ctx, "\e[H\e[2J\e[3J")
    0
  end

  defcmd "reset", "reset the terminal", usage: "reset" do
    IO.write(ctx, "\ec\e[?25h\e[0m")
    0
  end

  defcmd "resize", "set the terminal size from the terminal emulator's window", usage: "resize" do
    if ctx.tty do
      case Lepton.TTY.probe_size(ctx.tty, 500) do
        {:ok, {rows, cols}} ->
          IO.puts(ctx, "COLUMNS=#{cols};\nLINES=#{rows};")
          0

        :error ->
          IO.err(ctx, "resize: terminal did not answer")
          1
      end
    else
      1
    end
  end

  defcmd "stty", "show terminal settings (size)", usage: "stty [size | rows N cols M]" do
    case {args, ctx.tty} do
      {_, nil} -> 1
      {["rows", r, "cols", c], tty} -> Lepton.TTY.set_size(tty, {String.to_integer(r), String.to_integer(c)}); 0
      {_, tty} ->
        {r, c} = Lepton.TTY.size(tty)
        IO.puts(ctx, "#{r} #{c}")
        0
    end
  end

  defcmd "tty", "print the file name of the terminal", usage: "tty" do
    if ctx.tty, do: (IO.puts(ctx, Lepton.TTY.name(ctx.tty)); 0), else: (IO.puts(ctx, "not a tty"); 1)
  end

  # -- clipboard (pbcopy/pbpaste on macOS, xclip on Linux - both from the dotfiles) ------------

  defcmd "pbcopy", "copy standard input to the clipboard", usage: "pbcopy [-o]", aliases: ["xclip", "xsel", "wl-copy"] do
    if "-o" in args do
      IO.write(ctx, Lepton.Clipboard.get())
    else
      text = IO.read_all(ctx.stdin)
      Lepton.Clipboard.put(text)
      # Also hand it to the host terminal (OSC 52), e.g. iTerm2 over serial.
      if ctx.tty, do: Lepton.TTY.write(ctx.tty, Lepton.Clipboard.osc52(text))
    end

    0
  end

  defcmd "pbpaste", "paste the clipboard to standard output", usage: "pbpaste", aliases: ["wl-paste"] do
    IO.write(ctx, Lepton.Clipboard.get())
    0
  end

  # -- passwords ------------------------------------------------------------------------------

  defcmd "vault", "the password manager: logins, notes and cards in an encrypted vault", usage: Lepton.Vault.CLI.usage() do
    Lepton.Vault.CLI.run(args, ctx)
  end

  # -- help ------------------------------------------------------------------------------------

  defcmd "help", "list available commands", usage: "help [COMMAND]" do
    case args do
      [name | _] -> brief(ctx, name)
      [] ->
        IO.puts(ctx, "Lepton OS #{Lepton.Init.version()} - commands (`help CMD` or `man CMD` for details)\n")
        cmds = Lepton.Commands.all() |> Map.values() |> Enum.uniq_by(& &1.name) |> Enum.sort_by(& &1.name)
        for c <- cmds, do: IO.puts(ctx, "  " <> String.pad_trailing(c.name, 14) <> c.summary)
        IO.puts(ctx, "\nShell builtins: " <> Enum.join(Lepton.Shell.Builtins.names(), " "))
        IO.puts(ctx, "Keybindings: `keys` shows the bindings loaded from your dotfiles.")
        IO.puts(ctx, "Documentation: https://trylepton.app/docs/")
        0
    end
  end

  # `help CMD` (and `CMD --help`, Lepton.Command): the summary and synopsis.
  @doc false
  def brief(ctx, name) do
    case Lepton.Commands.lookup(name) do
      {:ok, c} ->
        IO.puts(ctx, "#{c.name} - #{c.summary}")
        if c.usage, do: IO.puts(ctx, "usage: #{c.usage}")
        if c.aliases != [], do: IO.puts(ctx, "also: #{Enum.join(c.aliases, ", ")}")
        IO.puts(ctx, "`man #{c.name}` for the manual")
        0

      :error ->
        if Lepton.Shell.Builtins.builtin?(name), do: (IO.puts(ctx, "#{name}: shell builtin (`man #{name}`)"); 0), else: (IO.err(ctx, "help: no such command: #{name}"); 1)
    end
  end

  defcmd "man", "show the manual page for a command", usage: "man [-k KEYWORD | -f NAME] [1] NAME" do
    case args do
      ["-k" | words] when words != [] -> apropos(ctx, words, :keyword)
      ["-f" | names] when names != [] -> Enum.reduce(names, 0, &max(apropos(ctx, &1, :name), &2))
      ["1", name | _] -> man(ctx, name)
      [name | _] when name not in ["-k", "-f"] -> man(ctx, name)
      _ -> IO.err(ctx, "What manual page do you want?\nusage: man [-k KEYWORD | -f NAME] NAME"); 1
    end
  end

  defp man(ctx, name) do
    tty? = ctx.tty != nil and Lepton.TTY.tty?(ctx.stdout)

    case native_man(name, man_width(ctx, tty?), tty? and Lepton.Style.color?(ctx)) do
      {:ok, text} ->
        if tty?, do: Lepton.Pager.run(ctx, text, "#{name}(1)"), else: IO.write(ctx, text)
        0

      :error ->
        lepton_man(ctx, name)
    end
  end

  # A package's command (app install) with no page of Lepton's: the
  # package's own manual page, as its mandoc formats it. (Lepton's apps
  # with pages of their own, firefox or widevine, keep those.)
  defp native_man(name, width, color?) do
    with {:ok, %{package: pkg, name: cmd}} when is_binary(pkg) <- Lepton.Commands.lookup(name),
         nil <- Lepton.Man.source(cmd) do
      Lepton.Apps.Packages.man_text(pkg, cmd, width, color?)
    else
      _ -> :error
    end
  end

  defp lepton_man(ctx, name) do
    case Lepton.Man.page(name) do
      nil ->
        IO.err(ctx, "No manual entry for #{name}")
        16

      page ->
        tty? = ctx.tty != nil and Lepton.TTY.tty?(ctx.stdout)
        width = man_width(ctx, tty?)
        text = Lepton.Man.render(page, width, tty? and Lepton.Style.color?(ctx))
        if tty?, do: Lepton.Pager.run(ctx, text, "#{page.name}(1)"), else: IO.write(ctx, text)
        0
    end
  end

  # MANWIDTH, else the terminal's width up to 80 columns.
  defp man_width(ctx, tty?) do
    case Integer.parse(Ctx.get_env(ctx, "MANWIDTH", "")) do
      {w, ""} when w >= 20 -> w
      _ -> if tty?, do: ctx.tty |> Lepton.TTY.size() |> elem(1) |> min(80), else: 80
    end
  end

  defcmd "apropos", "search the manual pages' names and summaries (-t: their text too)",
    usage: "apropos [-a] [-t] KEYWORD..." do
    {flags, words} = Enum.split_with(args, &(&1 in ["-a", "--and", "-t", "--text"]))

    if words == [] or Enum.any?(words, &String.starts_with?(&1, "-")) do
      IO.err(ctx, "usage: apropos [-a] [-t] KEYWORD...")
      2
    else
      apropos(ctx, words, :keyword, all: Enum.any?(flags, &(&1 in ["-a", "--and"])), text: Enum.any?(flags, &(&1 in ["-t", "--text"])))
    end
  end

  defcmd "whatis", "the one-line summary of a manual page", usage: "whatis NAME..." do
    if args == [],
      do: (IO.err(ctx, "usage: whatis NAME..."); 2),
      else: Enum.reduce(args, 0, &max(apropos(ctx, &1, :name), &2))
  end

  defp apropos(ctx, words, how, opts \\ []) do
    found =
      case how do
        :keyword -> Lepton.Man.apropos(words, opts)
        :name -> for p <- [Lepton.Man.page(words)], p != nil, do: {p.name, p.summary}
      end

    if found == [] do
      IO.err(ctx, "#{Enum.join(List.wrap(words), " ")}: nothing appropriate.")
      16
    else
      w = found |> Enum.map(&String.length(elem(&1, 0))) |> Enum.max() |> max(10)
      # On a terminal, a line found in a page's text fits the width.
      fit = if ctx.tty != nil and Lepton.TTY.tty?(ctx.stdout), do: &Lepton.Width.slice(&1, 0, elem(Lepton.TTY.size(ctx.tty), 1) - 5), else: & &1

      for hit <- found do
        IO.puts(ctx, String.pad_trailing("#{elem(hit, 0)}(1)", w + 3) <> " - " <> elem(hit, 1))
        with {_, _, line} <- hit, do: IO.puts(ctx, "    " <> fit.(line))
      end

      0
    end
  end

  defcmd "keys", "show keybindings loaded from the dotfiles", usage: "keys [editor|tmux|shell|git]" do
    Lepton.Dotfiles.describe(ctx, List.first(args))
  end

  defcmd "neofetch", "show system information", usage: "neofetch", aliases: ["about"] do
    mem = Sys.meminfo()
    logo = [
      "    __     ",
      "   / /     ",
      "  / /      ",
      " / /___    ",
      "/_____/    ",
      "           ",
      "           "
    ]

    info = [
      "#{ctx.user || "root"}@#{Sys.hostname()}",
      "OS: Lepton #{Lepton.Init.version()} aarch64",
      "Kernel: Linux #{Sys.kernel_release()}",
      "Runtime: Elixir #{System.version()} / OTP #{System.otp_release()} (ERTS #{:erlang.system_info(:version)})",
      "Uptime: #{trunc(Sys.uptime_seconds())}s   Processes: #{length(Proc.list())} lepton, #{:erlang.system_info(:process_count)} beam",
      "Memory: #{div((mem["MemTotal"] || 0) - (mem["MemAvailable"] || 0), 1_048_576)}MiB / #{div(mem["MemTotal"] || 0, 1_048_576)}MiB   #{if Lepton.Persist.installed?(), do: "installed", else: "live"}",
      "Written by Claude (Anthropic) - see `credits`"
    ]

    color = Lepton.Style.color?(ctx)

    for {l, i} <- Enum.zip(logo, info) do
      IO.puts(ctx, (if color, do: "\e[1;36m#{l}\e[0m", else: l) <> i)
    end

    0
  end

  # -- running foreign (ELF) programs --------------------------------------------------------------

  @doc "Run a native Linux executable through an Erlang port (stdin/stdout piped)."
  def run_native(path, args, ctx) do
    port = Port.open({:spawn_executable, path}, [:binary, :exit_status, :stderr_to_stdout, :use_stdio, args: args, cd: ctx.cwd, env: Enum.map(ctx.env, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)])
    # (stopped with this command: a service stopped, Ctrl-C)
    Lepton.Sys.guard(port)
    native_loop(port, ctx)
  end

  defp native_loop(port, ctx) do
    receive do
      {^port, {:data, d}} -> IO.write(ctx, d); native_loop(port, ctx)
      {^port, {:exit_status, s}} -> s
    end
  end

  # -- flock ------------------------------------------------------------------------------------------
  #
  # The lock is the kernel's (flock(2)), so native programs and other
  # Lepton commands respect it: busybox's flock takes it and holds it,
  # running `cat` (which waits on its input), and says so; the command
  # runs; closing busybox's input lets the lock go.

  defp flock(args, ctx), do: flock_opts(args, %{shared: false, nb: false, wait: nil, code: 1}, ctx)

  defp flock_opts([o | rest], opts, ctx) when o in ["-s", "--shared"], do: flock_opts(rest, %{opts | shared: true}, ctx)
  defp flock_opts([o | rest], opts, ctx) when o in ["-x", "-e", "--exclusive"], do: flock_opts(rest, %{opts | shared: false}, ctx)
  defp flock_opts([o | rest], opts, ctx) when o in ["-n", "--nb", "--nonblock"], do: flock_opts(rest, %{opts | nb: true}, ctx)
  defp flock_opts([o | rest], opts, ctx) when o in ["-o", "--close"], do: flock_opts(rest, opts, ctx)

  defp flock_opts([o, secs | rest], opts, ctx) when o in ["-w", "--timeout", "--wait"] do
    case Float.parse(secs) do
      {s, ""} -> flock_opts(rest, %{opts | wait: round(s * 1000)}, ctx)
      _ -> flock_usage(ctx, "-w: #{secs} isn't a number of seconds")
    end
  end

  defp flock_opts([o, code | rest], opts, ctx) when o in ["-E", "--conflict-exit-code"] do
    case Integer.parse(code) do
      {c, ""} -> flock_opts(rest, %{opts | code: c}, ctx)
      _ -> flock_usage(ctx, "-E: #{code} isn't a number")
    end
  end

  defp flock_opts(["-u" | _], _opts, ctx), do: flock_usage(ctx, "-u (unlock a file descriptor) isn't supported: flock FILE COMMAND holds the lock while COMMAND runs")

  defp flock_opts([file | rest], opts, ctx) do
    command =
      case rest do
        [c, cmd] when c in ["-c", "--command"] -> cmd
        [] -> nil
        argv -> Enum.map_join(argv, " ", &Lepton.Shell.Options.quote_value/1)
      end

    cond do
      file =~ ~r/^\d+$/ -> flock_usage(ctx, "a file descriptor (flock #{file}) isn't supported: flock FILE COMMAND holds the lock while COMMAND runs")
      command == nil -> flock_usage(ctx, "a command is needed")
      true -> flock_run(Lepton.Ctx.path(ctx, file), command, opts, ctx)
    end
  end

  defp flock_opts([], _opts, ctx), do: flock_usage(ctx, nil)

  defp flock_usage(ctx, msg) do
    if msg, do: IO.err(ctx, "flock: " <> msg)
    IO.err(ctx, "usage: flock [-s|-x] [-n] [-w SECONDS] [-E CODE] FILE (COMMAND [ARG...] | -c COMMANDS)")
    64
  end

  defp flock_run(path, command, opts, ctx) do
    # (the lock file is made if need be, as the user's)
    unless File.exists?(path), do: Lepton.Users.own_new(ctx, path, fn -> File.touch(path) end)

    case flock_take(path, opts) do
      {:ok, holder} ->
        try do
          Lepton.Shell.run_string(command, cwd: ctx.cwd, env: ctx.env, stdin: ctx.stdin, stdout: ctx.stdout, stderr: ctx.stderr, tty: ctx.tty, user: ctx.user)
        after
          flock_release(holder)
        end

      :busy ->
        opts.code

      {:error, msg} ->
        IO.err(ctx, "flock: #{msg}")
        1
    end
  end

  @doc false
  # Take the lock on `path`: `{:ok, holder}` (a port holding it), `:busy`
  # (-n, or -w ran out), or `{:error, message}`.
  def flock_take(path, opts) do
    if not File.exists?(path) do
      {:error, "#{path}: no such file or folder"}
    else
      flags = [if(opts.shared, do: "-s", else: "-x")] ++ if(opts.nb, do: ["-n"], else: [])
      # (busybox by its path, as Lepton's own environment may have no PATH)
      args = ["flock"] ++ flags ++ [path, "/bin/busybox", "sh", "-c", "echo locked; exec /bin/busybox cat"]
      port = Port.open({:spawn_executable, "/bin/busybox"}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: args, env: [{~c"PATH", ~c"/bin:/usr/bin"}]])

      receive do
        {^port, {:data, "locked" <> _}} -> {:ok, port}
        {^port, {:exit_status, _}} -> :busy
        {^port, {:data, other}} ->
          flock_release(port)
          {:error, String.trim(other)}
      after
        opts.wait || :infinity ->
          flock_release(port)
          :busy
      end
    end
  end

  @doc false
  def flock_release(port) do
    os = with {:os_pid, p} <- Port.info(port, :os_pid), do: p, else: (_ -> nil)

    try do
      Port.close(port)
    catch
      _, _ -> :ok
    end

    # (cat ends when its input closes; busybox's flock with it, letting the lock go)
    if os, do: Lepton.Sys.shim("kill", [Integer.to_string(os)])
    receive do
      {^port, {:exit_status, _}} -> :ok
    after
      0 -> :ok
    end

    true
  end
end
