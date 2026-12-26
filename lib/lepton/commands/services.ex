defmodule Lepton.Commands.Services do
  @moduledoc "The service manager (`svc`/`systemctl`, `journalctl`) and `httpd`, a static web server to run under it."

  use Lepton.Command

  alias Lepton.{Ctx, IO, Services, Style}
  alias Lepton.Services.Unit

  @usage """
  svc                              list services
  svc status [NAME...]             state, PID, uptime and recent log lines
  svc start|stop|restart NAME...   control a service
  svc enable|disable [--now] NAME  start at boot (--now: also start/stop it)
  svc logs NAME [-n N] [-f]        its log (-f: follow; C-c to stop)
  svc cat NAME                     show the unit file
  svc new NAME COMMAND...          create ~/.config/lepton/services/NAME.service
  svc edit NAME                    edit (or create) a unit file in le
  svc is-active|is-enabled NAME    for scripts (exit status 0 = yes)\
  """

  defcmd "svc", "start, stop and restart long-running services (like systemctl)",
    usage: "svc [list|status|start|stop|restart|enable|disable|logs|cat|new|edit] ...",
    aliases: ["systemctl"] do
    svc(args, ctx)
  end

  defcmd "journalctl", "show service logs (journalctl -u NAME [-n N] [-f])", usage: "journalctl -u NAME [-n N] [-f]" do
    {opts, _} = Lepton.Args.getopt(args, "u:n:f")

    case opts["u"] do
      nil -> IO.err(ctx, "journalctl: Lepton keeps logs per service: journalctl -u NAME (see: svc)"); 1
      name -> logs(ctx, name, opts)
    end
  end

  defcmd "httpd", "web server: files, and HTTPS in front of web apps (Phoenix), WebSockets too",
    usage: "httpd [-p PORT] [-s TLS_PORT] [-x APP_URL] [-b MAX_BODY] [-l RATE] [-c CERT -k KEY] [-r] [-f CONFIG] [DIR]" do
    {opts, rest} = Lepton.Args.getopt(args, "p:s:x:b:l:c:k:rf:")
    httpd(ctx, opts, rest)
  end

  defcmd "cert", "TLS certificates for httpd: a local CA, self-signed, Let's Encrypt",
    usage: "cert list | local HOST... | self-signed HOST... | letsencrypt [-m EMAIL] [--staging] [--dns cloudflare] DOMAIN... | cloudflare [--remove] | renew | import NAME CERT KEY | rm NAME | ca | trust" do
    cert(args, ctx)
  end

  defcmd "sshd", "SSH server: log in to Lepton from other machines, with keys only", usage: "sshd [-p PORT]", root: true do
    {opts, _} = Lepton.Args.getopt(args, "p:")
    sshd(ctx, Lepton.Args.int(opts, "p", Lepton.SSHD.default_port()))
  end

  defcmd "crond", "the cron daemon: runs the jobs in the crontabs (the cron service runs it)", usage: "crond", root: true do
    Lepton.Cron.daemon(&IO.puts(ctx, &1))
  end

  defcmd "postgresql", "the PostgreSQL database server: set it up (for Phoenix apps), see how it is, run it",
    usage: "postgresql [status] | setup | server" do
    postgresql(args, ctx)
  end

  defcmd "tor", "Tor, the anonymity network: install it, see how it is, check that traffic goes through it (off until you start it)",
    usage: "tor [status] | setup | check | server" do
    tor(args, ctx)
  end

  defcmd "docker", "Docker's command: run and manage containers and images (docker run, ps, images, compose, build...)",
    help: false, usage: "docker COMMAND [ARG...]" do
    Lepton.Docker.cli(args, ctx)
  end

  defcmd "dockerd", "Docker's daemon: see how it is (running, where images are kept), or run it (the docker service does)",
    usage: "dockerd [status] | server" do
    dockerd(args, ctx)
  end

  defcmd "psql", "PostgreSQL's SQL shell, with Lepton's line editor (as the postgres role by default)",
    help: false, usage: "psql [-U ROLE] [-d DATABASE] [-h HOST] [-p PORT] [-c SQL] [-f FILE] [DATABASE [ROLE]]" do
    Lepton.Postgres.Psql.run(args, ctx)
  end

  defcmd "crontab", "your table of commands to run at set times (cron): list, edit, install or remove it, or test a job now",
    usage: "crontab [-u USER] -l | -e | -r | -t [N] | FILE | -" do
    crontab(args, ctx)
  end

  # -- svc ------------------------------------------------------------------------------------

  # Changing services is for root; looking at them is for everyone.
  @svc_changes ~w(start stop restart reload enable disable new edit)

  defp svc([cmd | _], ctx) when cmd in @svc_changes and ctx.user != "root", do: Lepton.Users.denied(ctx, "svc #{cmd}")

  defp svc(args, ctx) do
    case args do
      [] -> list(ctx)
      [cmd | _] when cmd in ["list", "list-units", "ls"] -> list(ctx)
      ["status"] -> list(ctx)
      ["status" | names] -> each(names, &status(ctx, &1))
      ["start" | names] when names != [] -> each(names, &start(ctx, &1))
      ["stop" | names] when names != [] -> each(names, &stop(ctx, &1))
      [cmd | names] when cmd in ["restart", "reload"] and names != [] -> each(names, &restart(ctx, &1))
      ["enable" | rest] when rest != [] -> enable(ctx, rest, true)
      ["disable" | rest] when rest != [] -> enable(ctx, rest, false)
      ["logs", name | rest] -> logs(ctx, name, elem(Lepton.Args.getopt(rest, "n:f"), 0))
      ["cat", name] -> cat(ctx, name)
      ["new", name | cmd] when cmd != [] -> new(ctx, name, Enum.join(cmd, " "))
      ["edit", name] -> edit(ctx, name)
      ["is-active", name] -> if(Services.status(name).state == :active, do: say(ctx, "active", 0), else: say(ctx, to_string(Services.status(name).state), 3))
      ["is-enabled", name] -> if(Services.enabled?(name), do: say(ctx, "enabled", 0), else: say(ctx, "disabled", 1))
      ["daemon-reload"] -> say(ctx, "Unit files are read at every start; nothing to reload.", 0)
      _ -> IO.puts(ctx, @usage); 2
    end
  end

  defp say(ctx, text, status) do
    IO.puts(ctx, text)
    status
  end

  defp each(names, fun), do: Enum.reduce(names, 0, fn n, status -> max(fun.(String.replace_suffix(n, ".service", "")), status) end)

  defp start(ctx, name) do
    case Services.start_ordered(name, log: &IO.puts(ctx, "svc: " <> &1)) do
      {:ok, :already_running} ->
        IO.puts(ctx, "#{name} is already running")
        0

      {:ok, pid} ->
        # Report a service that dies straight away (bad command, port in use).
        Process.sleep(400)

        case Services.status(name) do
          %{state: :active} -> IO.puts(ctx, "#{paint(ctx, "●", "bold green")} started #{name} (PID #{pid})"); 0
          %{state: :activating} = s -> IO.err(ctx, "#{name} #{Services.describe(s.result)}; restarting (svc status #{name})"); 1
          s -> IO.err(ctx, "#{name} #{Services.describe(s.result)}"); print_tail(ctx, s.tail, 5); 1
        end

      {:error, e} ->
        IO.err(ctx, "svc: #{e}")
        1
    end
  end

  defp stop(ctx, name) do
    case Services.stop(name) do
      :ok -> IO.puts(ctx, "stopped #{name}"); 0
      {:ok, :not_running} -> IO.puts(ctx, "#{name} is not running"); 0
      {:error, e} -> IO.err(ctx, "svc: #{e}"); 1
    end
  end

  # (and what needs it, stopped with it, started again after it)
  defp restart(ctx, name) do
    dependents = Services.dependents(name)

    case Services.stop(name) do
      {:error, e} -> IO.err(ctx, "svc: #{e}"); 1
      _ -> Enum.reduce(Enum.reverse(dependents), start(ctx, name), &max(start(ctx, &1), &2))
    end
  end

  defp enable(ctx, args, on?) do
    {now, names} = Enum.split_with(args, &(&1 == "--now"))

    each(names, fn name ->
      cond do
        on? and Services.unit_path(name) == nil ->
          IO.err(ctx, "svc: no unit file for #{name}")
          1

        true ->
          Services.set_enabled(name, on?)
          IO.puts(ctx, "#{if on?, do: "enabled", else: "disabled"} #{name}" <> if(on?, do: " (starts at boot)", else: ""))
          if now == [], do: 0, else: if(on?, do: start(ctx, name), else: stop(ctx, name))
      end
    end)
  end

  defp list(ctx) do
    case Services.list() do
      {:error, e} ->
        IO.err(ctx, "svc: #{e}")
        1

      [] ->
        IO.puts(ctx, "No services. Create one: svc new NAME COMMAND...")
        0

      services ->
        IO.puts(ctx, paint(ctx, "  SERVICE          STATE        ENABLED   PID    UPTIME    DESCRIPTION", "bold"))

        for s <- services do
          state = String.pad_trailing(state_word(s), 12)
          IO.puts(ctx, "#{dot(ctx, s.state)} #{String.pad_trailing(s.name, 16)} #{paint(ctx, state, state_style(s.state))} #{String.pad_trailing(if(s.enabled, do: "enabled", else: "-"), 9)} #{String.pad_trailing(to_string(s.pid || "-"), 6)} #{String.pad_trailing(if(s.state == :active, do: ago(s.since), else: "-"), 9)} #{s.description || ""}")
        end

        0
    end
  end

  defp status(ctx, name) do
    case Services.status(name) do
      {:error, e} ->
        IO.err(ctx, "svc: #{e}")
        1

      %{unit: {:error, e}, state: :inactive} ->
        IO.err(ctx, "svc: #{e}")
        4

      s ->
        desc = if is_map(s.unit) and s.unit.description, do: " - " <> s.unit.description, else: ""
        IO.puts(ctx, "#{dot(ctx, s.state)} #{paint(ctx, name, "bold")}#{desc}")
        loaded = if is_map(s.unit), do: "#{s.unit.path}; #{if s.enabled, do: "enabled", else: "disabled"}", else: elem(s.unit, 1)
        IO.puts(ctx, "    Loaded: #{loaded}")
        IO.puts(ctx, "    Active: #{paint(ctx, state_word(s), state_style(s.state))}#{since(s)}")
        if s.pid, do: IO.puts(ctx, "       PID: #{s.pid}  (#{s.unit.exec_start})")
        if is_map(s.unit) and s.unit.user, do: IO.puts(ctx, "      User: #{s.unit.user}")
        print_order(ctx, s.unit)
        if is_map(s.unit) and s.unit.restart != "no", do: IO.puts(ctx, "   Restart: #{s.unit.restart} after #{s.unit.restart_sec}s (#{s.restarts} so far)")
        if is_map(s.unit) and s.unit.ignored != [], do: IO.puts(ctx, "   Ignored: #{Enum.join(s.unit.ignored, ", ")} (not supported)")
        print_tail(ctx, s.tail, 10)
        if s.state == :active, do: 0, else: 3
    end
  end

  defp print_order(ctx, %Lepton.Services.Unit{} = u) do
    for {label, names} <- [{"     After", u.after}, {"  Requires", u.requires}, {"     Wants", u.wants}], names != [],
      do: IO.puts(ctx, "#{label}: #{Enum.join(names, " ")}")
  end

  defp print_order(_ctx, _), do: :ok

  defp print_tail(_ctx, [], _n), do: :ok

  defp print_tail(ctx, lines, n) do
    IO.puts(ctx, "")
    for l <- Enum.take(lines, -n), do: IO.puts(ctx, l)
  end

  defp logs(ctx, name, opts) do
    name = String.replace_suffix(name, ".service", "")
    n = Lepton.Args.int(opts, "n", if(opts["f"], do: 10, else: 50))

    case Services.logs(name, n) do
      [] when not is_map_key(opts, "f") -> IO.puts(ctx, "No log for #{name} yet (#{Services.log_path(name)})")
      lines -> Enum.each(lines, &IO.puts(ctx, &1))
    end

    if opts["f"] do
      :ok = Services.follow(name)
      follow(ctx)
    else
      0
    end
  end

  defp follow(ctx) do
    receive do
      {:svc_log, line} ->
        IO.puts(ctx, line)
        follow(ctx)
    end
  end

  defp cat(ctx, name) do
    case Services.unit_path(name) do
      nil -> IO.err(ctx, "svc: no unit file for #{name}"); 1
      path -> IO.puts(ctx, paint(ctx, "# " <> path, "dimmed")); Elixir.IO.write(ctx.stdout, File.read!(path)); 0
    end
  end

  defp new(ctx, name, command) do
    path = Path.join(Services.user_dir(), name <> ".service")

    cond do
      not Unit.valid_name?(name) ->
        IO.err(ctx, "svc: invalid service name #{inspect(name)}")
        1

      File.exists?(path) ->
        IO.err(ctx, "svc: #{Ctx.tildify(ctx, path)} already exists (svc edit #{name})")
        1

      true ->
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, template(name, command))
        IO.puts(ctx, "created #{Ctx.tildify(ctx, path)}\nstart it with: svc start #{name}   (svc enable #{name} to start at boot)")
        0
    end
  end

  defp edit(ctx, name) do
    path = Services.unit_path(name) || Path.join(Services.user_dir(), name <> ".service")

    # Shipped units are edited as a user copy that overrides them.
    path =
      if String.starts_with?(path, Services.system_dir()) do
        copy = Path.join(Services.user_dir(), name <> ".service")
        File.mkdir_p!(Path.dirname(copy))
        File.cp!(path, copy)
        copy
      else
        path
      end

    unless File.exists?(path) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, template(name, "echo replace me with your command"))
    end

    {:ok, le} = Lepton.Commands.lookup("le")
    status = Lepton.Commands.invoke(le, [path], ctx)
    IO.puts(ctx, "Changes apply at the next start: svc restart #{name}")
    status
  end

  defp template(name, command) do
    """
    [Unit]
    Description=#{name}

    [Service]
    ExecStart=#{command}
    # no | on-failure | always
    Restart=on-failure
    RestartSec=2
    """
  end

  defp state_word(%{state: :active}), do: "active"
  defp state_word(%{state: :activating}), do: "restarting"
  defp state_word(%{state: :failed}), do: "failed"
  defp state_word(%{state: :inactive}), do: "inactive"

  defp state_style(:active), do: "bold green"
  defp state_style(:failed), do: "bold red"
  defp state_style(:activating), do: "yellow"
  defp state_style(_), do: "dimmed"

  defp dot(ctx, state), do: paint(ctx, "●", state_style(state))

  defp since(%{since: nil}), do: ""

  defp since(%{state: state, since: {_, {_, {h, m, s}}}} = st) do
    at = Enum.map_join([h, m, s], ":", &String.pad_leading(to_string(&1), 2, "0"))

    case state do
      :active -> " since #{at}; #{ago(st.since)} ago"
      _ -> " since #{at}" <> if(st.result, do: " (#{Services.describe(st.result)})", else: "")
    end
  end

  defp ago(nil), do: "-"

  defp ago({mono, _}) do
    s = div(System.monotonic_time(:millisecond) - mono, 1000)

    cond do
      s < 60 -> "#{s}s"
      s < 3600 -> "#{div(s, 60)}min #{rem(s, 60)}s"
      true -> "#{div(s, 3600)}h #{div(rem(s, 3600), 60)}min"
    end
  end

  defp paint(ctx, text, style), do: Style.apply(text, style, Style.color?(ctx) and Lepton.TTY.tty?(ctx.stdout))

  # -- httpd ----------------------------------------------------------------------------------

  defp httpd(ctx, opts, rest) do
    log = &IO.puts(ctx, &1)

    base =
      case opts["f"] do
        nil -> {:ok, %Lepton.HTTPD{}}
        path -> Lepton.HTTPD.config(Ctx.path(ctx, path))
      end

    root? = Lepton.Users.root?(ctx)

    with {:ok, cfg} <- base,
         {:ok, cfg} <- httpd_flags(ctx, cfg, opts, rest),
         low = Enum.filter([cfg.port, cfg.tls_port], &(&1 && &1 < 1024)),
         :ok <- if(low == [] or root?, do: :ok, else: {:error, "port #{Enum.join(low, " and ")}: ports below 1024 need root (sudo httpd ...), or use one above (-p 8080)"}) do
      # (files served with the rights of who started it)
      Lepton.HTTPD.run(%{cfg | log: log, reader: if(root?, do: nil, else: ctx)})
    else
      {:error, msg} when is_binary(msg) -> IO.err(ctx, "httpd: #{msg}"); 1
      {:error, r} -> IO.err(ctx, "httpd: #{opts["f"]}: #{:file.format_error(r)}"); 1
    end
  end

  # The command line's site (a directory or an app), on top of the config file's.
  defp httpd_flags(ctx, cfg, opts, rest) do
    cfg = %{cfg | port: Lepton.Args.int(opts, "p", cfg.port), redirect_https: cfg.redirect_https || opts["r"] == true}
    cfg = if opts["s"], do: %{cfg | tls_port: Lepton.Args.int(opts, "s", 8443)}, else: cfg
    cfg = %{cfg | cert: opts["c"] && Ctx.path(ctx, opts["c"]), key: opts["k"] && Ctx.path(ctx, opts["k"])}
    cfg = if opts["b"], do: %{cfg | max_body: Lepton.HTTPD.size(opts["b"]) || :bad}, else: cfg
    cfg = if opts["l"], do: %{cfg | rate_limit: Lepton.HTTPD.RateLimit.parse(opts["l"]) || :bad}, else: cfg

    site =
      cond do
        opts["x"] -> %{host: "*", proxy: opts["x"], root: nil, cert: nil, key: nil}
        rest != [] or cfg.sites == [] -> %{host: "*", root: Ctx.path(ctx, List.first(rest, ".")), proxy: nil, cert: nil, key: nil}
        true -> nil
      end

    cond do
      site && site.root && not File.dir?(site.root) -> {:error, "#{site.root}: no such directory"}
      site && site.proxy && URI.parse(site.proxy).scheme != "http" -> {:error, "#{site.proxy}: the app's address is http://HOST:PORT"}
      (cfg.cert == nil) != (cfg.key == nil) -> {:error, "-c CERT and -k KEY go together"}
      cfg.max_body == :bad -> {:error, "-b #{opts["b"]}: a size, as 100M (bytes, or K, M, G)"}
      cfg.rate_limit == :bad -> {:error, "-l #{opts["l"]}: requests per second, minute or hour per address, as 120/m"}
      true -> {:ok, %{cfg | sites: cfg.sites ++ List.wrap(site)}}
    end
  end

  # -- cert -----------------------------------------------------------------------------------

  @cert_changes ~w(local self-signed letsencrypt cloudflare renew import rm trust)

  defp cert([sub | _], ctx) when sub in @cert_changes and ctx.user != "root", do: Lepton.Users.denied(ctx, "cert #{sub}")

  defp cert(args, ctx) do
    case args do
      [] -> cert_list(ctx)
      ["list"] -> cert_list(ctx)
      ["local" | hosts] when hosts != [] -> cert_made(ctx, Lepton.Certs.local(hosts), "from Lepton's local CA")
      ["self-signed" | hosts] when hosts != [] -> cert_made(ctx, Lepton.Certs.self_signed(hosts), "self-signed")
      ["letsencrypt" | rest] -> cert_acme(ctx, rest)
      ["cloudflare" | rest] -> cert_cloudflare(ctx, rest)
      ["renew" | _] -> cert_renew(ctx)
      ["import", name, c, k] -> cert_done(ctx, Lepton.Certs.import(name, Ctx.path(ctx, c), Ctx.path(ctx, k)), "#{name} imported")
      ["rm", name] -> cert_done(ctx, Lepton.Certs.remove(name), nil)
      ["ca"] -> Lepton.Certs.ca(); IO.write(ctx, File.read!(Lepton.Certs.ca_cert_path())); 0
      ["trust"] -> Lepton.Certs.ca(); Lepton.Certs.trust_local_ca(); IO.puts(ctx, "Lepton's local CA is trusted (Firefox: after a restart)."); 0
      _ -> IO.err(ctx, "usage: cert list | local HOST... | self-signed HOST... | letsencrypt [-m EMAIL] [--staging] [--dns cloudflare] DOMAIN... | cloudflare [--remove] | renew | import NAME CERT KEY | rm NAME | ca | trust"); 2
    end
  end

  defp cert_list(ctx) do
    now = System.os_time(:second)

    for c <- Lepton.Certs.list() do
      days = div(c.not_after - now, 86_400)
      left = if days < 0, do: "EXPIRED", else: "#{days} days"
      IO.puts(ctx, "#{String.pad_trailing(c.name, 24)} #{String.pad_trailing(left, 10)} #{Enum.join(c.hosts, " ")}  (#{c.issuer})")
    end

    0
  end

  defp cert_made(ctx, {:ok, name}, how) do
    IO.puts(ctx, "#{Path.join(Lepton.Certs.dir(), name)}.crt (#{how}); httpd uses it for its names.")
    0
  end

  defp cert_done(ctx, :ok, msg) do
    if msg, do: IO.puts(ctx, msg)
    0
  end

  defp cert_done(ctx, {:error, msg}, _), do: (IO.err(ctx, "cert: #{msg}"); 1)

  defp cert_acme(ctx, args) do
    {opts, domains} = Lepton.Args.getopt(dns_arg(args), "m:")

    if domains == [] or opts["dns"] == true do
      IO.err(ctx, "usage: cert letsencrypt [-m EMAIL] [--staging] [--dns cloudflare] DOMAIN...")
      2
    else
      dir = if opts["staging"], do: Lepton.Certs.acme_directory(:staging), else: opts["directory"] || Lepton.Certs.acme_directory(:production)

      case Lepton.Certs.acme(domains, email: opts["m"], directory: dir, dns: opts["dns"], log: &IO.puts(ctx, "cert: " <> &1)) do
        {:ok, name} -> cert_made(ctx, {:ok, name}, "from Let's Encrypt")
        {:error, msg} -> IO.err(ctx, "cert: #{msg}"); 1
      end
    end
  end

  # --dns cloudflare, as --dns=cloudflare (long options take a value with =).
  defp dns_arg(["--dns", v | rest]), do: ["--dns=" <> v | dns_arg(rest)]
  defp dns_arg([a | rest]), do: [a | dns_arg(rest)]
  defp dns_arg([]), do: []

  # The Cloudflare API token for --dns cloudflare: asked for (hidden), or
  # a line of standard input; checked with Cloudflare, then kept.
  defp cert_cloudflare(ctx, ["--remove"]) do
    File.rm(Lepton.Certs.Cloudflare.token_path())
    IO.puts(ctx, "The Cloudflare API token is removed.")
    0
  end

  defp cert_cloudflare(ctx, []) do
    token =
      if ctx.tty,
        do: Lepton.Setup.read_secret(ctx, "Cloudflare API token (Edit zone DNS): "),
        else: (case IO.read_line(ctx.stdin) do line when is_binary(line) -> line; _ -> "" end)

    case Lepton.Certs.Cloudflare.save_token(token) do
      :ok ->
        IO.puts(ctx, "The token works; kept for cert letsencrypt --dns cloudflare (and renewals).")
        0

      {:error, msg} ->
        IO.err(ctx, "cert: #{msg}")
        1
    end
  end

  defp cert_cloudflare(ctx, _), do: (IO.err(ctx, "usage: cert cloudflare [--remove]"); 2)

  defp cert_renew(ctx) do
    Enum.reduce(Lepton.Certs.renew(), 0, fn
      {name, {:ok, _}}, st -> IO.puts(ctx, "#{name}: renewed"); st
      {name, {:error, msg}}, _ -> IO.err(ctx, "cert: #{name}: #{msg}"); 1
    end)
  end

  # -- sshd -----------------------------------------------------------------------------------

  defp sshd(ctx, port) do
    # Trap exits so `svc stop` / C-c shut the daemon down cleanly.
    Process.flag(:trap_exit, true)

    case Lepton.SSHD.start(port, log: self()) do
      {:ok, daemon} ->
        # (stopped with this process, even if it's killed)
        Lepton.SSHD.bind_to(daemon)
        {:ok, key} = Lepton.SSHD.host_key()
        IO.puts(ctx, "sshd: listening on port #{port}, keys only (no passwords)")
        IO.puts(ctx, "sshd: host key #{Lepton.SSH.fingerprint(Lepton.SSH.public(key))} (ED25519)")

        for {_iface, l} <- Lepton.Net.leases(),
            do: IO.puts(ctx, "sshd: log in with: ssh USER@#{Lepton.Net.format_ip(l.ip)}#{if port != 22, do: " -p #{port}", else: ""}")

        serve_sshd(ctx, daemon)

      {:error, reason} ->
        IO.err(ctx, "sshd: cannot listen on port #{port}: #{inspect(reason)}")
        1
    end
  end

  defp serve_sshd(ctx, daemon) do
    receive do
      {:sshd_log, line} -> IO.puts(ctx, "sshd: " <> line); serve_sshd(ctx, daemon)
      {:EXIT, _from, reason} -> Lepton.SSHD.stop(daemon); exit(reason)
      {:signal, sig} when sig in [:term, :int] -> Lepton.SSHD.stop(daemon); 0
      _ -> serve_sshd(ctx, daemon)
    end
  end

  # -- crontab --------------------------------------------------------------------------------

  @crontab_usage "usage: crontab [-u USER] -l | -e | -r | -t [N] | FILE | -"

  @template """
  # Your crontab: commands to run at set times, in local time (see `date`).
  # Each line: minute hour day-of-month month day-of-week command
  #   *  any     1,15  a list     1-5  a range     */10  every tenth
  # or @reboot, @hourly, @daily, @weekly, @monthly, @yearly, then the command.
  # What a job prints goes to the cron log: svc logs cron. Test one now: crontab -t
  #
  # m  h  dom mon dow  command
  # */5 *  *   *   *   date >> ~/heartbeat.log
  # 0  3  *   *   1-5  rsync -a ~/notes/ /media/BACKUP/notes/
  """

  defp crontab(args, ctx) do
    {opts, operands} = Lepton.Args.getopt(args, "u:lerith")
    user = opts["u"] || ctx.user

    cond do
      opts["u"] && opts["u"] != ctx.user && not Lepton.Users.root?(ctx) ->
        IO.err(ctx, "crontab: only root may use -u for another user")
        1

      Lepton.Users.get(user) == nil ->
        IO.err(ctx, "crontab: no such user: #{user}")
        1

      opts["l"] ->
        case Lepton.Cron.read(user) do
          nil -> IO.err(ctx, "no crontab for #{user}"); 1
          text -> IO.write(ctx, text); 0
        end

      opts["r"] ->
        case Lepton.Cron.remove(user) do
          :ok -> 0
          _ -> IO.err(ctx, "no crontab for #{user}"); 1
        end

      opts["e"] ->
        edit_crontab(ctx, user)

      opts["t"] ->
        test_cron_job(ctx, user, operands)

      match?([_], operands) ->
        text =
          case operands do
            ["-"] -> {:ok, IO.read_all(ctx.stdin)}
            [file] -> File.read(Ctx.path(ctx, file))
          end

        case text do
          {:ok, t} -> install_crontab(ctx, user, t)
          {:error, r} -> IO.err(ctx, "crontab: #{hd(operands)}: #{:file.format_error(r)}"); 1
        end

      true ->
        IO.err(ctx, @crontab_usage)
        1
    end
  end

  # -t: number the jobs that run as `user`; -t N: run job N now, as cron would.
  defp test_cron_job(ctx, user, operands) do
    jobs = Lepton.Cron.jobs_for(user)

    case {operands, jobs} do
      {_, []} ->
        IO.err(ctx, "crontab: no jobs for #{user}")
        1

      {[], _} ->
        width = jobs |> length() |> Integer.to_string() |> String.length()

        for {{source, line, _}, n} <- Enum.with_index(jobs, 1) do
          note = if source == :system, do: "   (/etc/crontab)", else: ""
          IO.puts(ctx, "#{String.pad_leading(Integer.to_string(n), width)}  #{line}#{note}")
        end

        0

      {[n], _} ->
        with {i, ""} when i >= 1 <- Integer.parse(n),
             {_, _, job} <- Enum.at(jobs, i - 1) do
          prefix = "(#{user}) "
          IO.puts(ctx, "running: #{job.command}")
          Lepton.Cron.run(job, Lepton.Users.get(user), &IO.puts(ctx, String.replace_prefix(&1, prefix, "")))
        else
          _ ->
            IO.err(ctx, "crontab: no job #{n} (crontab -t lists them)")
            1
        end

      _ ->
        IO.err(ctx, @crontab_usage)
        1
    end
  end

  defp install_crontab(ctx, user, text) do
    case Lepton.Cron.install(user, text) do
      :ok ->
        0

      {:error, errors} ->
        for {n, msg} <- errors, do: IO.err(ctx, "crontab: line #{n}: #{msg}")
        IO.err(ctx, "crontab: errors in crontab file, can't install")
        1
    end
  end

  # Edit a copy; install it if it changed and parses, else offer to edit again.
  defp edit_crontab(ctx, user) do
    if ctx.tty == nil do
      IO.err(ctx, "crontab: -e needs a terminal; use crontab FILE")
      1
    else
      old = Lepton.Cron.read(user)
      tmp = Path.join(System.tmp_dir() || "/tmp", "crontab.#{user}.#{System.unique_integer([:positive])}")
      File.write!(tmp, old || @template)

      try do
        edit_loop(ctx, user, tmp, old || @template)
      after
        File.rm(tmp)
      end
    end
  end

  defp edit_loop(ctx, user, tmp, before) do
    Lepton.Editor.run([tmp], ctx)
    text = File.read!(tmp)

    cond do
      text == before ->
        IO.puts(ctx, "crontab: no changes made to crontab")
        0

      true ->
        case Lepton.Cron.install(user, text) do
          :ok ->
            IO.puts(ctx, "crontab: installing new crontab")
            0

          {:error, errors} ->
            for {n, msg} <- errors, do: IO.err(ctx, "crontab: line #{n}: #{msg}")
            IO.write(ctx, "Errors in crontab file. Edit again? (y/n) ")

            case IO.read_line(ctx.stdin) do
              line when is_binary(line) ->
                if String.trim(line) in ["y", "Y", "yes"], do: edit_loop(ctx, user, tmp, before), else: (IO.puts(ctx, "crontab: edits left in #{tmp} were not installed"); 1)

              _ ->
                1
            end
        end
    end
  end

  # -- docker ------------------------------------------------------------------------------------------

  defp dockerd(["server"], ctx) when ctx.user != "root", do: Lepton.Users.denied(ctx, "dockerd server")

  defp dockerd(["server"], ctx) do
    case Lepton.Docker.serve(&IO.write(ctx, &1)) do
      status when is_integer(status) -> status
      {:error, e} -> IO.err(ctx, "dockerd: #{e}"); 1
    end
  end

  defp dockerd(args, ctx) when args in [[], ["status"]] do
    alias Lepton.Docker

    if Docker.installed?() do
      svc = Services.status("docker")
      state = if is_map(svc), do: svc.state, else: :inactive
      up? = Docker.running?()
      boot = if Services.enabled?("docker"), do: "starts at boot", else: "not started at boot"
      IO.puts(ctx, "Docker #{Docker.version()}: #{if up?, do: "running, on #{Docker.socket()}", else: "not running"}")
      IO.puts(ctx, "  service:  docker, #{state}, #{boot}")
      IO.puts(ctx, "  data:     #{Docker.data_root()}#{if Lepton.Persist.installed?(), do: "", else: " (in memory: the live system keeps nothing)"}")
      IO.puts(ctx, "  cgroups:  " <> if(Docker.cgroups?(), do: "v2, on /sys/fs/cgroup", else: "not mounted yet (the service mounts them)"))
      IO.puts(ctx, "  who:      root and the sudo group (docker ...)")
      unless up?, do: IO.puts(ctx, "Start it with: sudo svc start docker (svc logs docker: what it said)")
      if up?, do: 0, else: 3
    else
      IO.puts(ctx, "Docker isn't installed. Install it with: sudo app install docker")
      1
    end
  end

  defp dockerd(_, ctx) do
    IO.err(ctx, "usage: dockerd [status] | server")
    2
  end

  # -- tor ---------------------------------------------------------------------------------------------

  defp tor([cmd | _], ctx) when cmd in ["setup", "server"] and ctx.user != "root", do: Lepton.Users.denied(ctx, "tor #{cmd}")

  defp tor(args, ctx) when args in [[], ["status"]] do
    alias Lepton.Tor

    if Tor.installed?() do
      svc = Services.status("tor")
      state = if is_map(svc), do: svc.state, else: :inactive
      up? = Tor.listening?()
      boot = if Services.enabled?("tor"), do: "starts at boot", else: "not started at boot"
      IO.puts(ctx, "Tor #{Tor.version()}: #{if up?, do: "running, SOCKS on 127.0.0.1:#{Tor.socks_port()}", else: "off"}")
      IO.puts(ctx, "  service:  tor, #{state}, #{boot}")

      if up? do
        case Tor.bootstrap() do
          {100, _} -> IO.puts(ctx, "  network:  connected (bootstrapped 100%)")
          {pct, what} -> IO.puts(ctx, "  network:  connecting, #{pct}% (#{what})")
          nil -> IO.puts(ctx, "  network:  connecting (svc logs tor)")
        end
      end

      routed = Enum.any?(Lepton.Proxy.system().chain, &String.contains?(&1, "127.0.0.1:#{Tor.socks_port()}"))
      IO.puts(ctx, "  Lepton:   " <> if(routed, do: "its connections go through Tor (sudo proxy off stops that)", else: "connects directly (sudo proxy set #{Tor.proxy_url()} sends it through Tor)"))
      IO.puts(ctx, "  settings: #{Tor.torrc_path()}")

      unless up?, do: IO.puts(ctx, "Start it with: sudo svc start tor (sudo svc enable tor: at every boot too)")
      0
    else
      IO.puts(ctx, "Tor isn't installed. Install it with: sudo tor setup (it stays off until you start it)")
      1
    end
  end

  defp tor(["setup"], ctx) do
    alias Lepton.Tor
    say = &IO.puts(ctx, String.trim_trailing(&1))

    installed =
      if Tor.installed?() do
        :ok
      else
        IO.puts(ctx, "Installing Tor...")
        Lepton.Apps.install(Tor.app(), say)
      end

    with :ok <- installed, :ok <- Tor.prepare() do
      IO.puts(ctx, """
      Tor #{Tor.version()} is installed, and off: nothing goes through it yet.

        sudo svc start tor        turn it on (a SOCKS proxy on 127.0.0.1:#{Tor.socks_port()})
        sudo svc enable tor       ... and at every boot
        tor check                 does traffic come out of Tor?
        sudo proxy set #{Tor.proxy_url()}
                                  send Lepton's connections (web, git, ssh, irc) through it
        sudo svc stop tor         turn it off (sudo proxy off first, if you set it)\
      """)

      0
    else
      {:error, e} ->
        IO.err(ctx, "tor: #{e}")
        1
    end
  end

  defp tor(["check"], ctx) do
    alias Lepton.Tor

    cond do
      not Tor.listening?() ->
        IO.err(ctx, "tor: Tor isn't running (sudo svc start tor)")
        1

      true ->
        IO.puts(ctx, "Asking check.torproject.org through Tor...")

        # (a circuit just after Tor starts often fails: once more, on another)
        result =
          case Tor.check() do
            {:error, why} ->
              IO.puts(ctx, "(#{why}: trying again)")
              Process.sleep(3000)
              Tor.check()

            ok ->
              ok
          end

        case result do
          {:ok, %{tor: true, ip: ip}} -> IO.puts(ctx, "Yes: connections through 127.0.0.1:#{Tor.socks_port()} come out of Tor (as #{ip})."); 0
          {:ok, %{tor: false, ip: ip}} -> IO.puts(ctx, "No: the connection came from #{ip}, which isn't a Tor exit."); 1
          {:error, why} -> IO.err(ctx, "tor: #{why} (still connecting? tor status)"); 1
        end
    end
  end

  defp tor(["server"], ctx) do
    case Lepton.Tor.serve(&IO.write(ctx, &1)) do
      status when is_integer(status) -> status
      {:error, e} -> IO.err(ctx, "tor: #{e}"); 1
    end
  end

  defp tor(_, ctx) do
    IO.err(ctx, "usage: tor [status] | setup | check | server")
    2
  end


  # -- postgresql ------------------------------------------------------------------------------------

  defp postgresql([cmd | _], ctx) when cmd in ["setup", "server"] and ctx.user != "root", do: Lepton.Users.denied(ctx, "postgresql #{cmd}")

  defp postgresql(args, ctx) when args in [[], ["status"]] do
    alias Lepton.Postgres

    if Postgres.installed?() do
      svc = Services.status("postgresql")
      state = if is_map(svc), do: svc.state, else: :inactive
      up? = Postgres.listening?()
      IO.puts(ctx, "PostgreSQL #{Postgres.version()}: #{if up?, do: "running on localhost:#{Postgres.port()}", else: "not running"}")
      IO.puts(ctx, "  service:  postgresql, #{state}, #{if Services.enabled?("postgresql"), do: "starts at boot", else: "not started at boot"}")
      IO.puts(ctx, "  data:     #{Postgres.data_dir()}#{if Postgres.initialized?(), do: "", else: " (not created yet: sudo postgresql setup)"}")
      IO.puts(ctx, "  socket:   #{Postgres.socket_dir()} (psql connects through it)")
      IO.puts(ctx, "  Phoenix:  username \"postgres\", password \"#{Postgres.default_password()}\", hostname \"localhost\"")
      if not up?, do: IO.puts(ctx, "Start it with: sudo svc start postgresql")
      0
    else
      IO.puts(ctx, "PostgreSQL isn't installed. Install it, create its database and start it with: sudo postgresql setup")
      1
    end
  end

  defp postgresql(["setup"], ctx) do
    alias Lepton.Postgres
    say = &IO.puts(ctx, String.trim_trailing(&1))

    installed =
      if Postgres.installed?() do
        :ok
      else
        IO.puts(ctx, "Installing PostgreSQL...")
        Lepton.Apps.install(Postgres.app(), say)
      end

    with :ok <- installed,
         :ok <- Postgres.prepare(),
         :ok <- Postgres.init_cluster(say) do
      Services.set_enabled("postgresql", true)

      case Services.start("postgresql") do
        {:ok, _} ->
          up? = Enum.find(1..100, fn _ -> Postgres.listening?() || (Process.sleep(200) && false) end)

          if up? do
            IO.puts(ctx, """
            PostgreSQL #{Postgres.version()} is running on localhost:#{Postgres.port()}, and starts at boot.

              psql                     the SQL shell, as the postgres superuser
              createdb NAME            a database (pg_dump, pg_restore and the rest are there too)
              svc logs postgresql      its log

            A Phoenix app's config/dev.exs works as it is: username "postgres",
            password "#{Postgres.default_password()}", hostname "localhost". Change the password with
              psql -c "ALTER USER postgres PASSWORD 'new password'"\
            """)

            0
          else
            IO.err(ctx, "postgresql: the server didn't start; see: svc logs postgresql")
            1
          end

        {:error, e} ->
          IO.err(ctx, "postgresql: #{e}")
          1
      end
    else
      {:error, e} ->
        IO.err(ctx, "postgresql: #{e}")
        1
    end
  end

  defp postgresql(["server"], ctx) do
    case Lepton.Postgres.serve(&IO.write(ctx, &1)) do
      status when is_integer(status) -> status
      {:error, e} -> IO.err(ctx, "postgresql: #{e}"); 1
    end
  end

  defp postgresql(_, ctx) do
    IO.err(ctx, "usage: postgresql [status] | setup | server")
    2
  end
end
