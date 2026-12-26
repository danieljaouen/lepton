defmodule Lepton.Commands.Network do
  @moduledoc "Network utilities."

  use Lepton.Command
  alias Lepton.Net

  defcmd "ss", "list sockets: listening and connected TCP, UDP and Unix ones, and the processes holding them (ss -tulnp)",
    usage: "ss [-tuxwlanpe46sH] [state STATE] [sport = :PORT] [dport = :PORT]",
    aliases: ["netstat"] do
    ss(args, ctx)
  end

  defcmd "irc", "chat on IRC, as irssi does: networks, channels and private messages in windows (TLS by default)",
    usage: "irc [-n NICK] [--plain] [NETWORK | HOST[:PORT]]... | irc cert NETWORK [--new]" do
    {opts, targets} = getopt(args, "n:")

    if match?(["cert" | _], targets) do
      irc_cert(ctx, tl(targets), opts)
    else
      irc_ui(ctx, targets, opts)
    end
  end

  # irc cert NETWORK: a key and certificate to log in with (CertFP, SASL EXTERNAL).
  defp irc_cert(ctx, [net], opts) do
    alias Lepton.IRC.{Cert, Config}
    config = Config.load(ctx)
    path = Map.get(config.certs, net) || Cert.default_path(ctx, net)
    path = String.replace_prefix(path, "~/", Lepton.Ctx.home(ctx) <> "/")
    new? = opts["new"] == true or not File.exists?(path)

    result =
      if new? do
        Cert.create(ctx, path, opts["n"] || config.nick)
      else
        with {:ok, kw} <- Cert.ssl_opts(path), do: {:ok, kw[:cert]}
      end

    case result do
      {:ok, der} ->
        unless Map.has_key?(config.certs, net) do
          Config.edit(ctx, fn lines -> lines ++ ["cert #{net} #{path}"] end)
        end

        fp = Cert.fingerprints(der)
        IO.puts(ctx, """
        #{if new?, do: "Made", else: "Using"} #{path} for #{net} (irc logs in with it: SASL EXTERNAL).

        Its fingerprints (networks show one of these):
          SHA-512  #{fp.sha512}
          SHA-256  #{fp.sha256}
          SHA-1    #{fp.sha1}

        Tell the network's NickServ once: connect (irc uses the certificate
        from now on), log in to your account with your password
        (/msg NickServ IDENTIFY ACCOUNT PASSWORD), then
          /msg NickServ CERT ADD
        which adds the certificate you're connected with (Libera.Chat, OFTC).
        Then a password isn't needed: take out a "sasl #{net} ..." line, if there is one.
        (man irc, or trylepton.app/docs/irc-login.html#logging-in-with-a-key)\
        """)

        0

      {:error, why} ->
        IO.err(ctx, "irc: #{why}")
        1
    end
  end

  defp irc_cert(ctx, _, _) do
    IO.err(ctx, "usage: irc cert NETWORK [--new]")
    2
  end

  defp irc_ui(ctx, targets, opts) do
    if is_pid(ctx.tty) and Lepton.TTY.tty?(ctx.stdin) and Lepton.TTY.tty?(ctx.stdout) do
      Lepton.IRC.UI.run(ctx, targets, nick: opts["n"], plain: opts["plain"] == true)
    else
      IO.err(ctx, "irc: needs a terminal (it's full-screen)")
      1
    end
  end

  defcmd "sendmail", "send a message (read from standard input) through your mail provider's server, as sendmail and msmtp do",
    usage: "sendmail [-t] [-i] [-v] [-f FROM] [-F NAME] [RECIPIENT...]" do
    {opts, rcpts} = getopt(args, "tivf:F:r:o:b:")
    sendmail(opts, rcpts, ctx)
  end

  defp sendmail(%{"b" => mode}, _rcpts, ctx) when mode != "m" do
    IO.err(ctx, "sendmail: -b#{mode} isn't supported: this sendmail hands each message to your mail server at once (no queue, no daemon)")
    64
  end

  defp sendmail(opts, rcpts, ctx) do
    text = Lepton.IO.read_all(ctx.stdin)
    # (traditionally a line with a dot alone ends the message; -i and -oi: it doesn't)
    text = if opts["i"] || opts["o"] == "i", do: text, else: text |> String.split(~r/\r?\n\.\r?\n|\r?\n\.\z|\A\.\r?\n/, parts: 2) |> hd()
    Lepton.Mail.deliver(ctx, text, rcpts, from: opts["f"] || opts["r"], name: opts["F"], headers: opts["t"] == true, verbose: opts["v"] == true, who: "sendmail")
  end

  defcmd "mail", "send a quick message: mail -s SUBJECT ADDRESS (the text from standard input, or typed), with attachments",
    usage: "mail [-s SUBJECT] [-c ADDRS] [-b ADDRS] [-a FILE]... [-r FROM] [-v] ADDRESS..." do
    case mail_args(args, %{to: [], cc: [], bcc: [], files: [], subject: nil, from: nil, verbose: false}) do
      {:error, msg} ->
        IO.err(ctx, "mail: " <> msg)
        IO.err(ctx, "usage: mail [-s SUBJECT] [-c ADDRS] [-b ADDRS] [-a FILE]... [-r FROM] [-v] ADDRESS...")
        64

      %{to: [], cc: [], bcc: []} ->
        IO.err(ctx, "mail: who to? mail [-s SUBJECT] ADDRESS... (this mail sends; Lepton keeps no mailbox to read)")
        64

      o ->
        mail_send(o, ctx)
    end
  end

  # -s SUBJECT, -c/-b ADDRS (comma lists), -a FILE (again for more), -r FROM, -v; the rest: addresses.
  defp mail_args([], o), do: %{o | files: Enum.reverse(o.files)}
  defp mail_args(["-s", s | rest], o), do: mail_args(rest, %{o | subject: s})
  defp mail_args(["-c", a | rest], o), do: mail_args(rest, %{o | cc: o.cc ++ split_addrs(a)})
  defp mail_args(["-b", a | rest], o), do: mail_args(rest, %{o | bcc: o.bcc ++ split_addrs(a)})
  defp mail_args(["-a", f | rest], o), do: mail_args(rest, %{o | files: [f | o.files]})
  defp mail_args(["-r", f | rest], o), do: mail_args(rest, %{o | from: f})
  defp mail_args(["-v" | rest], o), do: mail_args(rest, %{o | verbose: true})
  defp mail_args(["--" | rest], o), do: mail_args([], %{o | to: o.to ++ Enum.flat_map(rest, &split_addrs/1)})
  defp mail_args([flag], _o) when flag in ~w(-s -c -b -a -r), do: {:error, "#{flag} needs a value"}
  defp mail_args(["-" <> _ = flag | _], _o) when flag != "-", do: {:error, "no option #{flag}"}
  defp mail_args([a | rest], o), do: mail_args(rest, %{o | to: o.to ++ split_addrs(a)})

  defp split_addrs(s), do: s |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  defp mail_send(o, ctx) do
    files =
      Enum.reduce_while(o.files, {:ok, []}, fn f, {:ok, acc} ->
        path = Lepton.Ctx.path(ctx, f)

        with :ok <- Lepton.Users.check_read(ctx, path),
             {:ok, bytes} <- File.read(path) do
          {:cont, {:ok, acc ++ [{Path.basename(path), Lepton.HTTPD.content_type(path), bytes}]}}
        else
          {:error, why} -> {:halt, {:error, "#{f}: #{:file.format_error(why)}"}}
        end
      end)

    case files do
      {:error, why} ->
        IO.err(ctx, "mail: " <> why)
        66

      {:ok, attachments} ->
        typed? = Lepton.TTY.tty?(ctx.stdin)
        subject = o.subject || if(typed?, do: ask_line(ctx, "Subject: "), else: "")
        if typed?, do: IO.puts(ctx, "(the message: end it with a line holding a dot, or Ctrl-D)")
        body = if typed?, do: typed_body(ctx, []), else: Lepton.IO.read_all(ctx.stdin)
        text = Lepton.Mail.compose(%{to: o.to, cc: o.cc, bcc: o.bcc, subject: subject, body: body, attachments: attachments})
        status = Lepton.Mail.deliver(ctx, text, [], from: o.from, headers: true, verbose: o.verbose, who: "mail")
        if status == 0 and typed?, do: IO.puts(ctx, "Sent to #{Enum.join(o.to ++ o.cc ++ o.bcc, ", ")}.")
        status
    end
  end

  defp ask_line(ctx, prompt) do
    IO.write(ctx, prompt)

    case Lepton.IO.read_line(ctx) do
      :eof -> ""
      line -> String.trim_trailing(line, "\n")
    end
  end

  # Typed at a terminal: up to a line with a dot alone, or the end (Ctrl-D).
  defp typed_body(ctx, acc) do
    case Lepton.IO.read_line(ctx) do
      :eof -> acc |> Enum.reverse() |> Enum.join()
      line ->
        if String.trim_trailing(line, "\n") == ".", do: acc |> Enum.reverse() |> Enum.join(), else: typed_body(ctx, [line | acc])
    end
  end

  defcmd "dig", "ask a DNS server about a name and show its whole answer, as BIND's dig does",
    usage: "dig [@SERVER] [-p PORT] [-x ADDRESS] [-t TYPE] [-c CLASS] [NAME] [TYPE] [CLASS] [+short] [+tcp] [+norecurse] [+[no]all|answer|authority|additional|question|comments|stats|cmd] [+time=SECONDS]" do
    case dig_args(args, %{server: nil, port: 53, queries: [], type: nil, class: nil, show: ~w(cmd comments question answer authority additional stats)a, short: false, tcp: false, recurse: true, time: 5}) do
      {:error, msg} ->
        IO.err(ctx, "dig: " <> msg)
        1

      o ->
        dig_run(o, args, ctx)
    end
  end

  @dig_sections ~w(cmd comments question answer authority additional stats)a

  defp dig_args([], o) do
    queries = if o.queries == [], do: [{".", o.type || :ns, o.class || :in}], else: Enum.reverse(o.queries)
    # (a type or class given before or after the name applies to it; -t/-c to the rest)
    %{o | queries: Enum.map(queries, fn {n, t, c} -> {n, t || o.type || :a, c || o.class || :in} end)}
  end

  defp dig_args(["@" <> server | rest], o), do: dig_args(rest, %{o | server: server})
  defp dig_args(["-p", p | rest], o), do: (case Integer.parse(p) do {n, ""} when n in 1..65535 -> dig_args(rest, %{o | port: n}); _ -> {:error, "-p #{p}: not a port"} end)
  defp dig_args(["-t", t | rest], o), do: (case Lepton.Dig.type(t) do nil -> {:error, "#{t}: no such type"}; ty -> dig_args(rest, %{o | type: ty}) end)
  defp dig_args(["-c", c | rest], o), do: (case Lepton.Dig.class(c) do nil -> {:error, "#{c}: no such class"}; cl -> dig_args(rest, %{o | class: cl}) end)

  defp dig_args(["-x", addr | rest], o) do
    case Lepton.Dig.reverse(addr) do
      {:ok, name} -> dig_args(rest, %{o | queries: [{name, :ptr, nil} | o.queries]})
      {:error, why} -> {:error, why}
    end
  end

  defp dig_args([flag | rest], o) when flag in ["-4", "-6"], do: dig_args(rest, o)
  defp dig_args(["+short" | rest], o), do: dig_args(rest, %{o | short: true})
  defp dig_args(["+noshort" | rest], o), do: dig_args(rest, %{o | short: false})
  defp dig_args([t | rest], o) when t in ["+tcp", "+vc"], do: dig_args(rest, %{o | tcp: true})
  defp dig_args([t | rest], o) when t in ["+notcp", "+novc"], do: dig_args(rest, %{o | tcp: false})
  defp dig_args([t | rest], o) when t in ["+norecurse", "+norec"], do: dig_args(rest, %{o | recurse: false})
  defp dig_args([t | rest], o) when t in ["+recurse", "+rec"], do: dig_args(rest, %{o | recurse: true})
  defp dig_args(["+all" | rest], o), do: dig_args(rest, %{o | show: @dig_sections})
  defp dig_args(["+noall" | rest], o), do: dig_args(rest, %{o | show: []})

  defp dig_args(["+time=" <> s | rest], o) do
    case Integer.parse(s) do
      {n, ""} when n > 0 -> dig_args(rest, %{o | time: n})
      _ -> {:error, "+time=#{s}: seconds, a whole number"}
    end
  end

  defp dig_args(["+" <> opt = flag | rest], o) do
    {on?, name} = if String.starts_with?(opt, "no"), do: {false, String.slice(opt, 2..-1//1)}, else: {true, opt}
    name = %{"auth" => "authority", "add" => "additional", "quest" => "question", "comm" => "comments"}[name] || name

    case Enum.find(@dig_sections, &(Atom.to_string(&1) == name)) do
      nil -> {:error, "#{flag}: an option this dig doesn't know (man dig)"}
      s -> dig_args(rest, %{o | show: if(on?, do: Enum.uniq(o.show ++ [s]), else: o.show -- [s])})
    end
  end

  defp dig_args(["-" <> _ = flag | _], _o), do: {:error, "no option #{flag} (man dig)"}

  # A name, or a type or class for the name before it (or the next one).
  defp dig_args([word | rest], o) do
    {type, class} = {Lepton.Dig.type(word), Lepton.Dig.class(word)}

    cond do
      # (a name that's also a type's name, `mx.example.com`, has dots)
      type != nil and not String.contains?(word, ".") -> dig_args(rest, set_last(o, :type, type))
      class != nil and not String.contains?(word, ".") -> dig_args(rest, set_last(o, :class, class))
      true -> dig_args(rest, %{o | queries: [{word, nil, nil} | o.queries]})
    end
  end

  defp set_last(%{queries: [{n, t, c} | more]} = o, :type, v) when t == nil, do: %{o | queries: [{n, v, c} | more]}
  defp set_last(%{queries: [{n, t, c} | more]} = o, :class, v) when c == nil, do: %{o | queries: [{n, t, v} | more]}
  defp set_last(o, key, v), do: Map.put(o, key, v)

  defp dig_run(o, args, ctx) do
    server =
      case o.server do
        nil -> {:ok, hd(Lepton.Dig.system_servers())}
        s ->
          case :inet.getaddr(String.to_charlist(s), :inet) do
            {:ok, ip} -> {:ok, {ip, o.port}}
            _ -> case :inet.getaddr(String.to_charlist(s), :inet6) do
              {:ok, ip} -> {:ok, {ip, o.port}}
              _ -> {:error, "couldn't get the address of '#{s}': not found"}
            end
          end
      end

    case server do
      {:error, why} ->
        IO.err(ctx, "dig: " <> why)
        10

      {:ok, {ip, port}} ->
        port = if o.server, do: port, else: (if o.port != 53, do: o.port, else: port)
        shown = "#{:inet.ntoa(ip)}##{port}(#{o.server || :inet.ntoa(ip)})"
        if :cmd in o.show and not o.short, do: IO.puts(ctx, "\n; <<>> Lepton dig <<>> #{Enum.join(args, " ")}\n;; global options: +cmd")

        Enum.reduce(o.queries, 0, fn {name, type, class}, status ->
          case Lepton.Dig.query({ip, port}, name, type: type, class: class, tcp: o.tcp, recurse: o.recurse, timeout: o.time * 1000) do
            {:ok, r} ->
              lines =
                if o.short,
                  do: Lepton.Dig.short(r),
                  else: Lepton.Dig.format(r, o.show, %{server: shown, when: Calendar.strftime(NaiveDateTime.local_now(), "%a %b %d %H:%M:%S %Y")})

              for l <- lines, do: IO.puts(ctx, l)
              status

            {:error, :timeout} ->
              IO.puts(ctx, ";; communications error to #{shown}: timed out")
              IO.puts(ctx, ";; no servers could be reached")
              9

            {:error, why} ->
              IO.puts(ctx, ";; communications error to #{shown}: #{why}")
              9
          end
        end)
    end
  end

  defcmd "whois", "who a domain name, an IP address or an AS number belongs to (IANA, the registry, then the registrar)",
    usage: "whois [-h SERVER] [-p PORT] [-n] [-v] NAME|ADDRESS|ASN" do
    {opts, query} = getopt(args, "h:p:nv")

    port =
      case opts["p"] && Integer.parse(opts["p"]) do
        nil -> 43
        {p, ""} when p in 1..65535 -> p
        _ -> :bad
      end

    cond do
      query == [] or port == :bad ->
        IO.err(ctx, "usage: whois [-h SERVER] [-p PORT] [-n] [-v] NAME|ADDRESS|ASN")
        1

      true ->
        q = Enum.join(query, " ")

        case Lepton.Whois.lookup(q, server: opts["h"], port: port, follow: opts["n"] != true, env: ctx.env) do
          {:ok, answers} ->
            for {server, text} <- answers do
              # (-v, or several servers: which one said what)
              if opts["v"] || length(answers) > 1, do: IO.puts(ctx, "% #{server}:\n")
              IO.write(ctx, if(String.ends_with?(text, "\n"), do: text, else: text <> "\n"))
              if length(answers) > 1, do: IO.puts(ctx, "")
            end

            0

          {:error, why} ->
            IO.err(ctx, "whois: " <> why)
            1
        end
    end
  end

  defcmd "traceroute", "the routers on the way to a host, and how long each takes to answer (no root needed)",
    usage: "traceroute [-n] [-m MAX] [-f FIRST] [-q QUERIES] [-w SECONDS] HOST" do
    {opts, hosts} = getopt(args, "nm:f:q:w:I")
    num = fn k, default, range -> case opts[k] && Integer.parse(opts[k]) do
      nil -> default
      {n, ""} -> if n in range, do: n, else: :bad
      _ -> :bad
    end end

    {max, first, queries, wait} = {num.("m", 30, 1..255), num.("f", 1, 1..255), num.("q", 3, 1..10), num.("w", 3, 1..60)}

    cond do
      length(hosts) != 1 or :bad in [max, first, queries, wait] or first > max ->
        IO.err(ctx, "usage: traceroute [-n] [-m MAX] [-f FIRST] [-q QUERIES] [-w SECONDS] HOST")
        2

      true ->
        [host] = hosts

        case :inet.getaddr(String.to_charlist(host), :inet) do
          {:ok, ip} ->
            IO.puts(ctx, "traceroute to #{host} (#{:inet.ntoa(ip)}), #{max} hops max, 60 byte packets")
            names = :ets.new(:names, [:set])
            name_of = fn addr -> traceroute_name(addr, opts["n"] == true, names) end

            result =
              Lepton.Traceroute.trace(ip, first: first, max: max, queries: queries, wait: wait * 1000,
                hop: fn hop -> IO.puts(ctx, Lepton.Traceroute.line(hop, name_of)) end)

            :ets.delete(names)

            case result do
              {:ok, true} -> 0
              {:ok, false} -> 1
              {:error, why} -> IO.err(ctx, "traceroute: " <> why); 2
            end

          {:error, _} ->
            IO.err(ctx, "traceroute: #{host}: name not found")
            2
        end
    end
  end

  # A router's name (its PTR record, asked with a short wait) and address; -n: the address.
  defp traceroute_name(addr, numeric?, names) do
    a = to_string(:inet.ntoa(addr))

    cond do
      numeric? -> a
      hit = :ets.lookup(names, a) |> List.first() -> elem(hit, 1)
      true ->
        name =
          with {:ok, rev} <- Lepton.Dig.reverse(a),
               {:ok, r} <- Lepton.Dig.query(hd(Lepton.Dig.system_servers()), rev, type: :ptr, timeout: 1000),
               [ptr | _] <- Lepton.Dig.short(r) do
            String.trim_trailing(ptr, ".")
          else
            _ -> a
          end

        shown = "#{name} (#{a})"
        :ets.insert(names, {a, shown})
        shown
    end
  end

  defcmd "ip", "show / manipulate network interfaces, addresses and routes", usage: "ip [addr|link|route]" do
    case args do
      [obj | _] when obj in ["r", "route"] -> routes(ctx)
      [obj | _] when obj in ["l", "link"] -> links(ctx, false)
      _ -> links(ctx, true)
    end
  end

  defcmd "ifconfig", "show network interfaces", usage: "ifconfig" do
    links(ctx, true)
  end

  defp links(ctx, with_addr) do
    leases = Net.leases()

    for {iface, i} <- Enum.with_index(Net.interfaces(), 1) do
      read = fn f -> case File.read("/sys/class/net/#{iface}/#{f}") do
          {:ok, v} -> String.trim(v)
          _ -> "?"
        end end

      IO.puts(ctx, "#{i}: #{iface}: <#{String.upcase(read.("operstate"))}> mtu #{read.("mtu")}")
      IO.puts(ctx, "    link/ether #{read.("address")}  rx #{read.("statistics/rx_bytes")} bytes  tx #{read.("statistics/tx_bytes")} bytes")

      if with_addr do
        cond do
          iface == "lo" -> IO.puts(ctx, "    inet 127.0.0.1/8 scope host lo")
          lease = leases[iface] -> IO.puts(ctx, "    inet #{Net.format_ip(lease.ip)}/#{lease.prefix} scope global dynamic #{iface}")
          true -> :ok
        end
      end
    end

    0
  end

  defp routes(ctx) do
    case File.read("/proc/net/route") do
      {:ok, text} ->
        for line <- text |> String.split("\n", trim: true) |> tl() do
          [iface, dest, gw, _flags, _, _, _, mask | _] = String.split(line)
          d = hex_ip(dest)
          g = hex_ip(gw)
          prefix = Net.mask_to_prefix(hex_ip(mask))
          target = if d == {0, 0, 0, 0} and prefix == 0, do: "default", else: "#{Net.format_ip(d)}/#{prefix}"
          via = if g == {0, 0, 0, 0}, do: "", else: " via #{Net.format_ip(g)}"
          IO.puts(ctx, "#{target}#{via} dev #{iface}")
        end

        0

      _ ->
        IO.err(ctx, "ip: routing table unavailable")
        1
    end
  end

  defp hex_ip(hex) do
    <<d, c, b, a>> = <<String.to_integer(hex, 16)::32>>
    {a, b, c, d}
  end

  defcmd "dhclient", "configure an interface with DHCP", aliases: ["udhcpc", "dhcpcd"], usage: "dhclient [IFACE]", root: true do
    ifaces = if args == [], do: Net.ethernet_interfaces(), else: Enum.reject(args, &String.starts_with?(&1, "-"))

    Enum.reduce(ifaces, 0, fn iface, st ->
      IO.puts(ctx, "#{iface}: sending DHCPDISCOVER...")

      case Net.configure(iface) do
        {:ok, l} -> IO.puts(ctx, "#{iface}: bound to #{Net.format_ip(l.ip)}/#{l.prefix}, router #{Net.format_ip(l.router)}, dns #{Enum.map_join(l.dns, " ", &Net.format_ip/1)}"); st
        {:error, e} -> IO.err(ctx, "#{iface}: #{inspect(e)}"); 1
      end
    end)
  end

  defcmd "dns", "the DNS servers the system asks: DHCP's, or your own (kept across reboots)",
    usage: "dns [set SERVER... | dhcp]" do
    alias Lepton.Net.DNS

    case args do
      [] ->
        dns_show(ctx, DNS.current())

      ["show"] ->
        dns_show(ctx, DNS.current())

      ["set" | servers] when servers != [] ->
        case Enum.reject(servers, &DNS.parse/1) do
          [] ->
            if Lepton.Users.root?(ctx), do: dns_show(ctx, DNS.set(Enum.map(servers, &DNS.parse/1))), else: Lepton.Users.denied(ctx, "dns set")

          bad ->
            IO.err(ctx, "dns: not an IP address: #{Enum.join(bad, ", ")} (servers are given by address: dns set 1.1.1.1 9.9.9.9)")
            1
        end

      [back] when back in ["dhcp", "auto", "reset"] ->
        if Lepton.Users.root?(ctx), do: dns_show(ctx, DNS.use_dhcp()), else: Lepton.Users.denied(ctx, "dns dhcp")

      _ ->
        IO.err(ctx, "usage: dns [set SERVER... | dhcp]")
        2
    end
  end

  defp dns_show(ctx, cur) do
    servers = if cur.servers == [], do: "(none yet)", else: Enum.map_join(cur.servers, " ", &Lepton.Net.DNS.format/1)
    from =
      case cur.source do
        :custom -> "yours (dns set; dns dhcp goes back to DHCP's)"
        :vpn -> "the VPN's, while it's up (vpn; vpn down goes back to " <> if(Lepton.Net.DNS.custom(), do: "yours)", else: "DHCP's)")
        _ -> "from DHCP"
      end
    IO.puts(ctx, "servers: #{servers}\n         #{from}")
    if cur.search != [], do: IO.puts(ctx, "search:  #{Enum.join(cur.search, " ")}")
    0
  end

  defcmd "nslookup", "query DNS", usage: "nslookup NAME", aliases: ["host"] do
    case args do
      [name | _] ->
        case :inet.getaddrs(String.to_charlist(name), :inet) do
          {:ok, ips} ->
            for ip <- ips, do: IO.puts(ctx, "#{name} has address #{Net.format_ip(ip)}")
            0

          {:error, e} ->
            IO.err(ctx, "#{name}: #{e}")
            1
        end

      [] ->
        1
    end
  end

  defcmd "ping", "send ICMP ECHO_REQUEST to a host", usage: "ping [-c COUNT] HOST" do
    {opts, hosts} = getopt(args, "c:")
    count = Lepton.Args.int(opts, "c", 4)

    with [host | _] <- hosts,
         {:ok, ip} <- :inet.getaddr(String.to_charlist(host), :inet),
         {:ok, sock} <- :socket.open(:inet, :dgram, :icmp) do
      IO.puts(ctx, "PING #{host} (#{Net.format_ip(ip)}) 56 data bytes")

      received =
        Enum.count(1..count, fn seq ->
          payload = :crypto.strong_rand_bytes(56)
          pkt = icmp(seq, payload)
          t0 = System.monotonic_time(:microsecond)
          :socket.sendto(sock, pkt, %{family: :inet, addr: ip, port: 0})

          result =
            case :socket.recvfrom(sock, 0, 2000) do
              {:ok, {_, <<0, 0, _::16, _id::16, ^seq::16, _::binary>>}} ->
                ms = (System.monotonic_time(:microsecond) - t0) / 1000
                IO.puts(ctx, "64 bytes from #{Net.format_ip(ip)}: icmp_seq=#{seq} time=#{:erlang.float_to_binary(ms, decimals: 2)} ms")
                true

              _ ->
                IO.puts(ctx, "Request timeout for icmp_seq #{seq}")
                false
            end

          if seq < count, do: Process.sleep(1000)
          result
        end)

      :socket.close(sock)
      IO.puts(ctx, "--- #{host} ping statistics ---\n#{count} packets transmitted, #{received} received, #{div((count - received) * 100, count)}% packet loss")
      if received > 0, do: 0, else: 1
    else
      [] -> IO.err(ctx, "usage: ping [-c COUNT] HOST"); 2
      {:error, e} -> IO.err(ctx, "ping: #{inspect(e)}"); 2
    end
  end

  defp icmp(seq, payload) do
    import Bitwise
    base = <<8, 0, 0::16, 0::16, seq::16>> <> payload
    sum = for(<<w::16 <- pad_even(base)>>, reduce: 0, do: (acc -> acc + w))
    sum = (sum &&& 0xFFFF) + (sum >>> 16)
    sum = (sum &&& 0xFFFF) + (sum >>> 16)
    csum = bnot(sum) &&& 0xFFFF
    <<8, 0, csum::16, 0::16, seq::16>> <> payload
  end

  defp pad_even(b) when rem(byte_size(b), 2) == 1, do: b <> <<0>>
  defp pad_even(b), do: b

  defcmd "curl", "transfer a URL (HTTP/HTTPS)", usage: "curl [-L] [-o FILE | -O] [-C -] [-I] [-s] [-k] [-d DATA] [-H HEADER]... [-X METHOD] [-m SECONDS] [-x PROXY] [-w FORMAT] URL" do
    args = curl_long_values(args)
    {opts, urls} = getopt(args, "o:OIsLkX:H:d:x:m:w:C:")

    opts =
      opts
      |> Map.put_new("o", opts["output"])
      |> Map.put("O", opts["O"] || opts["remote-name"])
      |> Map.put("H", curl_headers(args))
      |> Map.put("m", opts["m"] || opts["max-time"])
      |> Map.put("X", opts["X"] || opts["request"])
      |> Map.put("d", opts["d"] || opts["data"])
      |> Map.put("w", opts["w"] || opts["write-out"])
      |> Map.put("C", opts["C"] || opts["continue-at"])

    case urls do
      [url | _] ->
        url = if String.contains?(url, "://"), do: url, else: "http://" <> url
        curl(url, opts, ctx)

      [] ->
        IO.err(ctx, "curl: try 'curl URL'")
        2
    end
  end

  defcmd "wget", "download a URL to a file (HTTP/HTTPS)", aliases: ["fetch"], usage: "wget [-c] [-O FILE] [-q] [-k] URL..." do
    {opts, urls} = getopt(args, "O:o:qkc")

    case urls do
      [] ->
        IO.err(ctx, "wget: missing URL")
        2

      urls ->
        # As wget: saved under the URL's name (index.html for a folder);
        # -O FILE names it, "-O -" prints it.
        Enum.reduce(urls, 0, fn url, status ->
          url = if String.contains?(url, "://"), do: url, else: "http://" <> url

          dest =
            case opts["O"] || opts["output-document"] do
              nil -> url |> URI.parse() |> Map.get(:path) |> Kernel.||("") |> Path.basename() |> then(&if(&1 == "", do: "index.html", else: &1))
              "-" -> nil
              file -> file
            end

          curl_opts = %{"s" => opts["q"] || opts["quiet"], "k" => opts["k"] || opts["no-check-certificate"], "o" => if(dest == nil, do: "-"), "L" => true, "C" => if(opts["c"] || opts["continue"], do: "-")}
          max(status, curl(url, dest, curl_opts, ctx))
        end)
    end
  end

  @curl_long_values ~w(output header request max-time proxy noproxy data write-out continue-at)

  @doc false
  # `--output FILE` as `--output=FILE` (curl takes both).
  def curl_long_values(["--" <> long, v | rest]) when long in @curl_long_values, do: ["--#{long}=#{v}" | curl_long_values(rest)]
  def curl_long_values([a | rest]), do: [a | curl_long_values(rest)]
  def curl_long_values([]), do: []

  @doc false
  # -w FORMAT, after the transfer: %{http_code}, %{size_download},
  # %{content_type}, %{url_effective}; \n and \t; %% for a %.
  def curl_write_out(format, info) do
    format
    |> String.replace(~r/%\{(\w+)\}|%%|\\n|\\t|\\r/, fn
      "%%" -> "%"
      "\\n" -> "\n"
      "\\t" -> "\t"
      "\\r" -> "\r"
      "%{" <> name -> to_string(Map.get(info, String.trim_trailing(name, "}"), ""))
    end)
  end

  defp write_out(ctx, opts, info) do
    if is_binary(opts["w"]), do: IO.write(ctx, curl_write_out(opts["w"], info))
  end

  @doc false
  # Every -H (curl takes several): `-H "Name: value"`, `-H"..."`, `--header=...`.
  def curl_headers(args) do
    args
    |> Enum.chunk_every(2, 1, [nil])
    |> Enum.flat_map(fn
      ["-H", v] when is_binary(v) -> [v]
      ["--header=" <> v, _] -> [v]
      ["-H" <> v, _] when v != "" -> [v]
      _ -> []
    end)
    |> Enum.flat_map(fn h ->
      case String.split(h, ":", parts: 2) do
        [k, v] -> [{String.trim(k), String.trim(v)}]
        _ -> []
      end
    end)
  end

  @methods %{"GET" => :get, "POST" => :post, "PUT" => :put, "DELETE" => :delete, "PATCH" => :patch, "HEAD" => :head, "OPTIONS" => :options}

  defp curl(url, opts, ctx) do
    # -O: the file named as the URL's last part, in this folder.
    dest =
      cond do
        opts["o"] && opts["o"] != "-" -> opts["o"]
        opts["O"] -> url |> URI.parse() |> Map.get(:path) |> Kernel.||("") |> Path.basename()
        true -> nil
      end

    if dest == "" do
      IO.err(ctx, "curl: remote file name has no length (use -o FILE)")
      23
    else
      curl(url, dest, opts, ctx)
    end
  end

  defp curl(url, dest, opts, ctx) do
    path = dest && Ctx.path(ctx, dest)

    cond do
      path && File.dir?(path) ->
        IO.err(ctx, "curl: (23) #{dest} is a folder")
        23

      path && Lepton.Users.check_write(ctx, path) != :ok ->
        IO.err(ctx, "curl: (23) can't write #{dest}: permission denied")
        23

      true ->
        case resume_at(opts["C"], path) do
          {:ok, from} -> curl(url, dest, path, from, opts, ctx)
          {:error, why} -> IO.err(ctx, "curl: #{why}"); 2
        end
    end
  end

  # -C -: from where the file ends; -C N: from byte N. (nil: from the start)
  defp resume_at(nil, _path), do: {:ok, nil}

  defp resume_at("-", path) when is_binary(path) do
    case File.stat(path) do
      {:ok, %{type: :regular, size: n}} when n > 0 -> {:ok, n}
      _ -> {:ok, nil}
    end
  end

  defp resume_at(c, _path) do
    case Integer.parse(c) do
      {0, ""} -> {:ok, nil}
      {n, ""} when n > 0 -> {:ok, n}
      _ -> {:error, "-C takes - (go on where the file ends; give it with -o or -O) or a number of bytes"}
    end
  end

  defp curl(url, dest, path, from, opts, ctx) do
    :inets.start()
    :ssl.start()
    ssl = if opts["k"], do: Lepton.Git.Remote.ssl_opts(insecure: true), else: Lepton.Git.Remote.ssl_opts([])
    method =
      cond do
        opts["I"] -> :head
        is_binary(opts["X"]) -> Map.get(@methods, String.upcase(opts["X"]), :get)
        opts["d"] -> :post
        true -> :get
      end

    # -H: the request's headers (a User-Agent or Content-Type of yours wins).
    own = for {k, v} <- opts["H"] || [], do: {String.downcase(k), v}
    own = if from, do: [{"range", "bytes=#{from}-"} | List.keydelete(own, "range", 0)], else: own
    type = Enum.find_value(own, ~c"application/x-www-form-urlencoded", fn {k, v} -> if k == "content-type", do: String.to_charlist(v) end)
    headers = for({k, v} <- own, k != "content-type", do: {String.to_charlist(k), String.to_charlist(v)})
    headers = if List.keymember?(headers, ~c"user-agent", 0), do: headers, else: [{~c"user-agent", ~c"curl/8.0 (lepton)"} | headers]
    req = if opts["d"] || method in [:post, :put, :patch], do: {String.to_charlist(url), headers, type, opts["d"] || ""}, else: {String.to_charlist(url), headers}

    # -x/--proxy wins over the environment and the system's; --noproxy '*' goes direct.
    env =
      cond do
        opts["noproxy"] -> Map.put(ctx.env, "no_proxy", opts["noproxy"])
        px = opts["x"] || opts["proxy"] -> %{"all_proxy" => px}
        true -> ctx.env
      end

    # Written as it arrives, to a file or a pipe (neither an ISO nor
    # Wikipedia need fit in memory); a download takes as long as it
    # takes, unless -m says how long (a radio stream never ends).
    # Redirects are followed with -L only, as curl (wget always follows them).
    http = [ssl: ssl, connect_timeout: 30_000, autoredirect: opts["L"] == true || opts["location"] == true]
    profile = Lepton.Proxy.httpc_profile(url, env)
    sink = %{ctx: ctx, path: path, dest: dest, from: from, plain: opts["o"] == "-", quiet: opts["s"]}

    result =
      if method == :head do
        :httpc.request(method, req, [timeout: curl_timeout(opts["m"])] ++ http, [body_format: :binary], profile)
      else
        fetch = fn -> curl_fetch(method, req, http, profile, curl_timeout(opts["m"]), sink) end
        if path, do: Lepton.Users.own_new(ctx, path, fetch), else: fetch.()
      end

    info = %{"url_effective" => url, "http_code" => "000", "size_download" => 0, "content_type" => ""}

    case result do
      {:streamed, code, n, hdrs} ->
        size = if path, do: (from || 0) + n
        if size && !opts["s"], do: IO.err(ctx, "saved #{size} bytes to #{dest}")
        write_out(ctx, opts, %{info | "http_code" => code, "size_download" => n, "content_type" => content_type(hdrs)})
        0

      {:ok, {{_, code, reason}, hdrs, body}} ->
        status = if code < 400, do: 0, else: 22
        info = %{info | "http_code" => code, "size_download" => byte_size(body), "content_type" => content_type(hdrs)}

        out =
          cond do
            # (a file being gone on with keeps what it has: the answer isn't the rest of it)
            from && code == 416 && complete?(hdrs, from) ->
              unless opts["s"], do: IO.err(ctx, "#{dest || url} is complete already (#{from} bytes)")
              0

            from && code >= 400 ->
              IO.err(ctx, "curl: (22) the server answered #{code} #{reason}#{if path, do: "; #{dest} is as it was"}")
              22

            true ->
              curl_result(ctx, opts, path, dest, code, reason, hdrs, body, status)
          end

        write_out(ctx, opts, info)
        out

      {:error, e} ->
        {code, msg} = curl_error(e)
        IO.err(ctx, "curl: (#{code}) #{msg}")
        write_out(ctx, opts, info)
        code
    end
  end

  defp content_type(hdrs), do: header(hdrs, "content-type") || ""
  defp header(hdrs, name), do: Enum.find_value(hdrs, fn {k, v} -> if String.downcase(to_string(k)) == name, do: to_string(v) end)

  # (416: "bytes */SIZE" says how long the file is)
  defp complete?(hdrs, from), do: header(hdrs, "content-range") == "bytes */#{from}"

  # A request whose 200 (or 206: the rest of a file) is written as it
  # comes, a piece at a time, so a slow disk or pipe holds the server up
  # rather than filling memory: `{:streamed, code, bytes, headers}`.
  # Another answer, as :httpc.request gives it.
  defp curl_fetch(method, req, http, profile, timeout, sink) do
    case :httpc.request(method, req, http, [sync: false, stream: {:self, :once}, body_format: :binary], profile) do
      {:ok, ref} ->
        # (stopped, by Ctrl-C or a closed pipe: the connection ends too)
        me = self()
        watch = spawn(fn ->
          mon = Process.monitor(me)
          receive do
            :done -> :ok
            {:DOWN, ^mon, _, _, _} -> :httpc.cancel_request(ref, profile)
          end
        end)

        deadline = if timeout == :infinity, do: :infinity, else: now_ms() + timeout

        case curl_head(ref, deadline, sink) do
          {:ok, st} ->
            result = curl_body(ref, deadline, st)
            if st.file, do: :file.close(st.file)
            if match?({:streamed, _, _, _}, result), do: send(watch, :done), else: cancel(ref, profile, watch)
            result

          {:error, _} = e ->
            cancel(ref, profile, watch)
            e

          {:answer, answer} ->
            send(watch, :done)
            {:ok, answer}
        end

      {:error, _} = e ->
        e
    end
  end

  defp cancel(ref, profile, watch) do
    :httpc.cancel_request(ref, profile)
    send(watch, :done)
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
  defp left(:infinity), do: :infinity
  defp left(deadline), do: max(deadline - now_ms(), 0)

  # The answer's start: where its body goes.
  defp curl_head(ref, deadline, sink) do
    receive do
      {:http, {^ref, :stream_start, hdrs, pid}} ->
        range = header(hdrs, "content-range")
        st = Map.merge(sink, %{hdrs: hdrs, pid: pid, n: 0, file: nil, code: if(range, do: 206, else: 200), size: content_length(hdrs), started: now_ms(), shown: nil})

        cond do
          sink.from && !(range && String.starts_with?(range, "bytes #{sink.from}-")) -> {:error, :no_ranges}
          sink.path == nil -> {:ok, st}
          true -> open_sink(st)
        end

      {:http, {^ref, {:error, reason}}} -> {:error, reason}
      {:http, {^ref, {status, hdrs, body}}} -> {:answer, {status, hdrs, body}}
    after
      left(deadline) -> {:error, :timeout}
    end
  end

  defp open_sink(st) do
    case :file.open(String.to_charlist(st.path), [:raw, :binary, if(st.from, do: :append, else: :write)]) do
      {:ok, f} -> {:ok, %{st | file: f}}
      {:error, why} -> {:error, {:write, st.dest, why}}
    end
  end

  defp content_length(hdrs) do
    case Integer.parse(header(hdrs, "content-length") || "") do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp curl_body(ref, deadline, st) do
    :httpc.stream_next(st.pid)

    receive do
      {:http, {^ref, :stream, data}} ->
        case put_body(st, data) do
          :ok -> curl_body(ref, deadline, curl_progress(%{st | n: st.n + byte_size(data)}))
          {:error, _} = e -> end_progress(st); e
        end

      {:http, {^ref, :stream_end, _}} ->
        end_progress(st)
        # (cut short: not to be taken for the whole)
        if st.size && st.n < st.size, do: {:error, {:partial, st.size - st.n}}, else: {:streamed, st.code, st.n, st.hdrs}

      {:http, {^ref, {:error, reason}}} ->
        end_progress(st)
        {:error, if(reason in [:socket_closed_remotely, :session_remotely_closed, {:shutdown, :server_closed}] && st.size, do: {:partial, st.size - st.n}, else: reason)}
    after
      left(deadline) -> end_progress(st); {:error, :timeout}
    end
  end

  defp put_body(%{file: f} = st, data) when f != nil do
    case :file.write(f, data) do
      :ok -> :ok
      {:error, why} -> {:error, {:write, st.dest, why}}
    end
  end

  # (binary on the terminal would garble it, or end a tmux session: as curl, refuse)
  defp put_body(st, data) do
    if st.n == 0 and not st.plain and Lepton.TTY.tty?(st.ctx.stdout) and binary?(data, true), do: {:error, :binary}, else: IO.write(st.ctx, data)
  end

  # A download to a file says how it goes, on a terminal, once it has
  # taken a second: "1.2 GB of 118.7 GB (1%), 9.1 MB/s, 3 h 35 min left".
  defp curl_progress(%{file: f, quiet: q, ctx: %{tty: tty}} = st) when f == nil or q == true or tty == nil, do: st

  defp curl_progress(st) do
    now = now_ms()

    if now - (st.shown || st.started + 500) >= 500 do
      IO.write(st.ctx.stderr, "\r\e[K" <> progress_line(st.from || 0, st.n, st.size, now - st.started))
      %{st | shown: now}
    else
      st
    end
  end

  defp end_progress(st), do: if(st.shown, do: IO.write(st.ctx.stderr, "\r\e[K"))

  @doc false
  def progress_line(from, n, size, ms) do
    rate = n * 1000 / max(ms, 1)
    have = from + n

    if size do
      all = from + size
      left = if rate > 0, do: ", #{time_left(round((size - n) / rate))} left"
      "#{gb(have)} of #{gb(all)} (#{div(have * 100, max(all, 1))}%), #{gb(rate)}/s#{left}"
    else
      "#{gb(have)}, #{gb(rate)}/s"
    end
  end

  defp gb(n) when n >= 1.0e9, do: "#{:erlang.float_to_binary(n / 1.0e9, decimals: 1)} GB"
  defp gb(n) when n >= 1.0e6, do: "#{:erlang.float_to_binary(n / 1.0e6, decimals: 1)} MB"
  defp gb(n), do: "#{round(n / 1000)} kB"

  defp time_left(s) when s >= 3600, do: "#{div(s, 3600)} h #{div(rem(s, 3600), 60)} min"
  defp time_left(s) when s >= 60, do: "#{div(s, 60)} min"
  defp time_left(s), do: "#{s} s"

  defp curl_result(ctx, opts, path, dest, code, reason, hdrs, body, status) do
    cond do
      opts["I"] ->
        IO.puts(ctx, "HTTP/1.1 #{code} #{reason}")
        for {k, v} <- hdrs, do: IO.puts(ctx, "#{k}: #{v}")
        status

      path ->
        Lepton.Users.own_new(ctx, path, fn -> File.write!(path, body) end)
        unless opts["s"], do: IO.err(ctx, "saved #{byte_size(body)} bytes to #{dest}")
        status

      # (binary on the terminal would garble it, or end a tmux session: as curl, refuse)
      Lepton.TTY.tty?(ctx.stdout) and opts["o"] != "-" and binary?(body) ->
        IO.err(ctx, "curl: binary output can mess up your terminal: save it with -o FILE (or -O), or use \"-o -\" to print it anyway")
        23

      true ->
        IO.write(ctx, body)
        status
    end
  end

  defp curl_timeout(s) when is_binary(s) do
    case Float.parse(s) do
      {n, ""} when n > 0 -> round(n * 1000)
      _ -> :infinity
    end
  end

  defp curl_timeout(_), do: :infinity

  @doc false
  # httpc's error, as curl says it: `{exit status, message}` (curl's codes:
  # 6 can't resolve, 7 can't connect, 28 timed out, 35 TLS failed, 60 the
  # server's certificate isn't trusted).
  def curl_error({:failed_connect, info}) do
    {host, port} =
      case List.keyfind(info, :to_address, 0) do
        {_, {h, p}} -> {to_string(h), p}
        _ -> {"the server", nil}
      end

    reason = Enum.find_value(info, fn {:inet, _, r} -> r; _ -> nil end)
    at = "#{host}#{if port, do: " port #{port}"}"

    case reason do
      r when r in [:nxdomain, :einval] -> {6, "Could not resolve host: #{host}"}
      :econnrefused -> {7, "Failed to connect to #{at}: Connection refused"}
      r when r in [:ehostunreach, :enetunreach] -> {7, "Failed to connect to #{at}: No route to host"}
      r when r in [:timeout, :etimedout] -> {28, "Failed to connect to #{at}: Timed out"}
      {:tls_alert, {_, desc}} -> tls_error(at, to_string(desc))
      {:options, _} = o -> {35, "TLS connect error with #{at}: #{inspect(o)}"}
      other -> {7, "Failed to connect to #{at}: #{inspect(other)}"}
    end
  end

  def curl_error(:timeout), do: {28, "Operation timed out"}
  def curl_error(:socket_closed_remotely), do: {52, "Empty reply from server"}
  def curl_error(:no_ranges), do: {33, "the server can't send the rest of a file, only the whole (without -C, it starts again)"}
  def curl_error({:partial, left}), do: {18, "the connection ended with #{left} bytes to come (go on with -C -, or wget -c)"}
  def curl_error({:write, dest, why}), do: {23, "can't write #{dest}: #{:file.format_error(why)}"}
  def curl_error(:binary), do: {23, "binary output can mess up your terminal: save it with -o FILE (or -O), or use \"-o -\" to print it anyway"}
  def curl_error(other), do: {56, "Failure receiving data: #{inspect(other)}"}

  # Our own check of the server's certificate failed (we sent the alert),
  # or the server ended the handshake (it sent one).
  defp tls_error(at, desc) do
    text = desc |> String.split(" - ", parts: 2) |> List.last() |> String.trim()

    if desc =~ "CLIENT ALERT" do
      {60, "SSL certificate problem: #{text} (#{at}). To connect anyway, unverified: curl -k"}
    else
      {35, "TLS connect error: #{at} ended the handshake: #{text}"}
    end
  end

  @doc false
  # Binary, not text: a NUL byte, or not UTF-8, in its first 64 KiB.
  # (`cut`: more comes after it)
  def binary?(body, cut \\ false) do
    head = binary_part(body, 0, min(byte_size(body), 65_536))
    head = if cut or byte_size(body) > 65_536, do: trim_partial(head), else: head
    String.contains?(head, <<0>>) or not String.valid?(head)
  end

  # (cut at 64 KiB: it may end inside a character)
  defp trim_partial(head) do
    Enum.reduce_while(0..3, head, fn n, _ ->
      h = binary_part(head, 0, max(byte_size(head) - n, 0))
      if String.valid?(h), do: {:halt, h}, else: {:cont, head}
    end)
  end

  defcmd "proxy", "the internet proxy (or chain of proxies) for web and SSH connections",
    usage: "proxy [status] | set URL... | off | no-proxy HOST,... | test [URL]" do
    proxy(args, ctx)
  end

  defp proxy(args, ctx) when args in [[], ["status"]] do
    sys = Lepton.Proxy.system()

    case sys.chain do
      [] -> IO.puts(ctx, "No proxy: connections go directly.")
      chain ->
        IO.puts(ctx, "Through #{if length(chain) > 1, do: "a chain of #{length(chain)} proxies", else: "a proxy"}, for web and SSH connections:")
        for {u, i} <- Enum.with_index(chain, 1), {:ok, hop} <- [Lepton.Proxy.parse(u)], do: IO.puts(ctx, "  #{i}. #{Lepton.Proxy.show(hop)}")
    end

    IO.puts(ctx, "Directly: #{Enum.join(sys.no_proxy, ", ")} (no_proxy)")

    vars = for v <- ~w(http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY), val = ctx.env[v], val not in [nil, ""], do: "#{v}=#{val}"
    if vars != [], do: IO.puts(ctx, "This shell's variables take precedence: " <> Enum.join(vars, " "))
    0
  end

  defp proxy(["test" | rest], ctx) do
    url = List.first(rest) || "https://trylepton.app/"
    uri = URI.parse(url)
    hops = Lepton.Proxy.chain(uri.host || "", if(uri.scheme == "https", do: :https, else: :http), ctx.env)
    IO.puts(ctx, if(hops == [], do: "#{uri.host}: directly (no proxy applies)", else: "#{uri.host}: through " <> Enum.map_join(hops, " -> ", &Lepton.Proxy.show/1)))

    with {:ok, sock} <- Lepton.Proxy.connect(uri.host, uri.port || 443, hops) do
      :gen_tcp.close(sock)
      IO.puts(ctx, "connected to #{uri.host}:#{uri.port}")
      :inets.start()
      :ssl.start()

      case :httpc.request(:head, {String.to_charlist(url), []}, [ssl: Lepton.Git.Remote.ssl_opts([]), timeout: 20_000], [], Lepton.Proxy.httpc_profile(url, ctx.env)) do
        {:ok, {{_, code, reason}, _, _}} -> IO.puts(ctx, "#{url}: HTTP #{code} #{reason}"); 0
        {:error, e} -> IO.err(ctx, "proxy: #{url}: #{inspect(e)}"); 1
      end
    else
      {:error, msg} -> IO.err(ctx, "proxy: #{msg}"); 1
    end
  end

  defp proxy([cmd | _], ctx) when cmd in ~w(set off no-proxy) and ctx.user != "root", do: Lepton.Users.denied(ctx, "proxy #{cmd}")

  defp proxy(["set" | urls], ctx) when urls != [] do
    case Lepton.Proxy.set(urls) do
      :ok -> proxy([], ctx)
      {:error, msg} -> IO.err(ctx, "proxy: #{msg}"); 1
    end
  end

  defp proxy(["off"], ctx) do
    :ok = Lepton.Proxy.set([])
    proxy([], ctx)
  end

  defp proxy(["no-proxy" | hosts], ctx) when hosts != [] do
    list = hosts |> Enum.join(",") |> String.split([",", " "], trim: true)
    :ok = Lepton.Proxy.set(Lepton.Proxy.system().chain, list)
    proxy([], ctx)
  end

  defp proxy(_, ctx) do
    IO.err(ctx, "usage: proxy [status] | set URL... | off | no-proxy HOST,... | test [URL]")
    2
  end

  @vpn_usage "usage: vpn [status] | list | add [--up] [NAME] [FILE | -] | up NAME | down | remove NAME"

  defcmd "vpn", "a VPN (WireGuard): every connection through it, from your VPN provider's file",
    usage: "vpn [status] | list | add [--up] [NAME] [FILE | -] | up NAME | down | remove NAME" do
    vpn(args, ctx)
  end

  defp vpn(args, ctx) when args in [[], ["status"]] do
    alias Lepton.VPN

    case VPN.status() do
      nil ->
        IO.puts(ctx, "No VPN: connections go directly#{if Lepton.Proxy.proxied?(), do: " (or through the proxy: proxy)", else: ""}.")

      st ->
        what =
          case st.full do
            [] -> "only to the networks it routes"
            [:inet] -> "every IPv4 connection (IPv6 turned away: this VPN doesn't carry it)"
            [:inet6] -> "every IPv6 connection (IPv4 turned away: this VPN doesn't carry it)"
            _ -> "every connection"
          end

        IO.puts(ctx, "Connected to #{st.name}: #{what}.")

        for p <- st.peers do
          seen = if p.handshake, do: "last handshake #{Lepton.Torrent.eta(p.handshake)} ago", else: "no handshake yet"
          IO.puts(ctx, "  server #{vpn_endpoint(p.endpoint)}: #{seen}; received #{Lepton.Torrent.human(p.rx)}, sent #{Lepton.Torrent.human(p.tx)}")
        end

        IO.puts(ctx, "  your public key: #{Base.encode64(st.public_key || "")}")
        dns = Lepton.Net.DNS.current()
        if dns.source == :vpn, do: IO.puts(ctx, "  DNS: #{Enum.map_join(dns.servers, " ", &Lepton.Net.DNS.format/1)} (the VPN's)")
    end

    case {VPN.active(), VPN.connected()} do
      {name, nil} when name != nil -> IO.puts(ctx, "#{name} is chosen but not connected yet (vpn up #{name} tries again).")
      _ -> :ok
    end

    saved = VPN.saved()
    IO.puts(ctx, if(saved == [], do: "No saved VPNs: sudo vpn add FILE saves your provider's WireGuard file.", else: "Saved: #{Enum.join(saved, ", ")}"))
    0
  end

  defp vpn(["list"], ctx) do
    s = Lepton.VPN.summary()

    for name <- Lepton.VPN.saved() do
      mark = cond do
        name == s.connected -> "  (connected)"
        name == Lepton.VPN.active() -> "  (chosen; connecting)"
        true -> ""
      end

      IO.puts(ctx, name <> mark)
    end

    0
  end

  defp vpn([cmd | _], ctx) when cmd in ~w(add up connect down off disconnect remove rm) and ctx.user != "root", do: Lepton.Users.denied(ctx, "vpn #{cmd}")

  defp vpn(["add" | rest], ctx) do
    {up?, rest} = {"--up" in rest, rest -- ["--up"]}

    source =
      case rest do
        [name, "-"] -> {:ok, name, "-"}
        [name, file] -> {:ok, name, file}
        [file] -> {:ok, Lepton.VPN.name_for(file), file}
        [] when ctx.tty != nil -> vpn_ask(ctx)
        _ -> :usage
      end

    with {:ok, name, file} <- source,
         {:ok, text} <- vpn_read(ctx, file),
         {:ok, cfg} <- Lepton.VPN.add(name, text) do
      servers = for(%{endpoint: {h, port}} <- cfg.peers, do: "#{vpn_host(h)}:#{port}") |> Enum.join(", ")

      what =
        case Lepton.VPN.full(cfg) do
          [] -> "for " <> (cfg.peers |> Enum.flat_map(& &1.allowed) |> Enum.map_join(", ", fn {ip, len} -> "#{Lepton.Net.DNS.format(ip)}/#{len}" end))
          _ -> "for every connection"
        end

      IO.puts(ctx, "Saved #{name}: through #{servers}, #{what}.")
      if cfg.ignored != [], do: IO.puts(ctx, "Not used: #{Enum.join(cfg.ignored, ", ")} (Lepton runs no commands from a VPN's file, and sets up its routes itself).")
      if up?, do: vpn(["up", name], ctx), else: (IO.puts(ctx, "sudo vpn up #{name} connects it."); 0)
    else
      :usage -> IO.err(ctx, @vpn_usage); 2
      :cancel -> IO.err(ctx, "vpn: cancelled"); 1
      {:error, why} -> IO.err(ctx, "vpn: #{why}"); 1
    end
  end

  defp vpn([up, name], ctx) when up in ["up", "connect"] do
    IO.puts(ctx, "Connecting to #{name}...")

    case Lepton.VPN.up(name) do
      :ok ->
        IO.puts(ctx, "Connected: every connection the VPN carries goes through #{name}, and again after a restart (vpn down to stop).")
        vpn_handshake(ctx, 50)

      {:error, why} ->
        IO.err(ctx, "vpn: #{name}: #{why}")
        1
    end
  end

  defp vpn([down], ctx) when down in ["down", "off", "disconnect"] do
    was = Lepton.VPN.connected() || Lepton.VPN.active()
    :ok = Lepton.VPN.down()
    IO.puts(ctx, if(was, do: "Disconnected from #{was}: connections go directly.", else: "No VPN was connected."))
    0
  end

  defp vpn([rm, name], ctx) when rm in ["remove", "rm"] do
    case Lepton.VPN.remove(name) do
      :ok -> IO.puts(ctx, "Removed #{name}."); 0
      {:error, why} -> IO.err(ctx, "vpn: #{why}"); 1
    end
  end

  defp vpn(_, ctx) do
    IO.err(ctx, @vpn_usage)
    2
  end

  # (WireGuard says nothing until it hears from the server: wait a little
  # for the first handshake, so a wrong key shows)
  defp vpn_handshake(ctx, 0) do
    IO.err(ctx, "vpn: no answer from the server yet: check the file's keys and that its server is reachable (vpn shows the status).")
    0
  end

  defp vpn_handshake(ctx, n) do
    case Lepton.VPN.status() do
      %{peers: peers} when peers != [] ->
        if Enum.any?(peers, & &1.handshake), do: (IO.puts(ctx, "The server answered."); 0), else: (Process.sleep(200); vpn_handshake(ctx, n - 1))

      _ ->
        0
    end
  end

  defp vpn_ask(ctx) do
    Elixir.IO.write(ctx.stdout, "Your VPN provider's WireGuard file (as ~/Downloads/vpn.conf): ")

    case IO.read_line(ctx) do
      :eof -> :cancel
      line ->
        case String.trim(line) do
          "" -> :cancel
          file ->
            default = Lepton.VPN.name_for(file)
            Elixir.IO.write(ctx.stdout, "A name for it [#{default}]: ")

            case IO.read_line(ctx) do
              :eof -> :cancel
              name -> {:ok, (case String.trim(name) do "" -> default; n -> n end), file}
            end
        end
    end
  end

  defp vpn_read(ctx, "-"), do: {:ok, IO.read_all(ctx.stdin)}

  defp vpn_read(ctx, file) do
    path = file |> String.replace_prefix("~/", Lepton.Ctx.home(ctx) <> "/") |> Path.expand(ctx.cwd)

    case File.read(path) do
      {:ok, text} -> {:ok, text}
      {:error, e} -> {:error, "#{file}: #{:file.format_error(e)}"}
    end
  end

  defp vpn_host(h) when is_tuple(h), do: Lepton.Net.DNS.format(h)
  defp vpn_host(h), do: h

  defp vpn_endpoint({ip, port}) when tuple_size(ip) == 8, do: "[#{Lepton.Net.DNS.format(ip)}]:#{port}"
  defp vpn_endpoint({ip, port}), do: "#{Lepton.Net.DNS.format(ip)}:#{port}"
  defp vpn_endpoint(nil), do: "(no address yet)"

  # -- firewall ---------------------------------------------------------------------------------

  @firewall_usage "usage: firewall [status] | allow PORT[/udp]... | deny PORT[/udp]... | watch | rules | server"

  defcmd "firewall", "turn away connections from other machines but to the ports you allow (off until you turn it on)",
    usage: "firewall [status] | allow PORT[/udp]... | deny PORT[/udp]... | watch | rules | server" do
    firewall(args, ctx)
  end

  defp firewall([cmd | _], ctx) when cmd in ~w(allow deny watch server) and ctx.user != "root", do: Lepton.Users.denied(ctx, "firewall #{cmd}")

  defp firewall(args, ctx) when args in [[], ["status"]] do
    alias Lepton.Firewall

    on? = Firewall.running?() or Lepton.Firewall.Nft.table?() == true
    allowed = Firewall.allowed()
    svc = Lepton.Services.status("firewall")
    state = if is_map(svc), do: svc.state, else: :inactive
    boot = if Lepton.Services.enabled?("firewall"), do: "starts at boot", else: "not started at boot"

    if on? do
      IO.puts(ctx, "Firewall: on. Other machines can connect only to the ports allowed.")
    else
      IO.puts(ctx, "Firewall: off. Other machines can connect to every port a program listens on.")
    end

    IO.puts(ctx, "  service:  firewall, #{state}, #{boot}")
    IO.puts(ctx, "  allowed:  #{Firewall.describe(allowed)}#{if on?, do: "", else: " (once it's on)"}")
    IO.puts(ctx, "  always:   answers to this machine's own connections, itself (loopback), ICMP (ping), DHCP, mDNS answers")

    listening = Firewall.listening()
    owners = if listening == [], do: %{}, else: Lepton.Net.Sockets.owners()

    if listening == [] do
      IO.puts(ctx, "No program listens for other machines.")
    else
      IO.puts(ctx, "Listening for other machines:")

      for l <- listening do
        who = l.inodes |> Enum.find_value(&(case owners[&1] do
          [{name, _pid, _fd} | _] -> name
          _ -> nil
        end)) || "?"

        port = "#{l.port}/#{l.proto}"
        spec = if l.proto == :udp, do: port, else: "#{l.port}"

        verdict =
          cond do
            Firewall.covers?(allowed, l.proto, l.port) -> if on?, do: "let in", else: "open (and allowed)"
            on? -> "turned away (sudo firewall allow #{spec} lets them in)"
            true -> "open (turned away once it's on, unless you allow it: sudo firewall allow #{spec})"
          end

        IO.puts(ctx, "  " <> String.pad_trailing(port, 12) <> String.pad_trailing(who, 12) <> verdict)
      end
    end

    unless on?, do: IO.puts(ctx, "Turn it on with: sudo svc enable --now firewall (now and at every boot)")
    if on?, do: 0, else: 3
  end

  defp firewall([cmd | specs], ctx) when cmd in ~w(allow deny) do
    alias Lepton.Firewall

    parsed = Enum.map(specs, &Firewall.parse/1)

    case {specs, Enum.find(parsed, &match?({:error, _}, &1))} do
      {[], _} ->
        IO.err(ctx, @firewall_usage)
        2

      {_, {:error, why}} ->
        IO.err(ctx, "firewall: #{why}")
        2

      _ ->
        specs = Enum.map(parsed, &elem(&1, 1))
        result = if cmd == "allow", do: Firewall.allow(specs), else: Firewall.deny(specs)
        on? = Firewall.running?()

        case {cmd, result} do
          {_, {:error, why}} ->
            IO.err(ctx, "firewall: #{why}")
            1

          {"allow", {:ok, added, already}} ->
            if already != [], do: IO.puts(ctx, "Already allowed: #{Firewall.describe(already)}.")

            if added != [] do
              IO.puts(ctx, "Allowed: #{Firewall.describe(added)}. " <>
                if(on?, do: "Other machines can connect to it now.", else: "(The firewall is off: sudo svc enable --now firewall turns it on.)"))
            end

            0

          {"deny", {:ok, removed, absent}} ->
            if absent != [], do: IO.puts(ctx, "Not allowed already: #{Firewall.describe(absent)}.")

            if removed != [] do
              IO.puts(ctx, "No longer allowed: #{Firewall.describe(removed)}. " <>
                if(on?, do: "New connections from other machines are turned away now (those open stay open).",
                  else: "(The firewall is off: sudo svc enable --now firewall turns it on.)"))
            end

            0
        end
    end
  end

  defp firewall(["watch"], ctx) do
    alias Lepton.Firewall

    case Firewall.watch() do
      :ok ->
        IO.puts(ctx, "What the firewall turns away, as it comes (at most 20 packets a second); Ctrl-C to stop:")
        {_, since} = Firewall.dropped(Firewall.kernel_log(), -1.0)
        firewall_watch(ctx, since)

      :off ->
        IO.err(ctx, "firewall: the firewall is off: nothing is turned away (sudo svc start firewall turns it on)")
        1

      {:error, why} ->
        IO.err(ctx, "firewall: #{why}")
        1
    end
  end

  defp firewall(["rules"], ctx) do
    alias Lepton.Firewall

    unless Firewall.running?(), do: IO.puts(ctx, "# The firewall is off; when it's on, these are its rules:")
    IO.write(ctx, Firewall.ruleset_text(Firewall.allowed()))
    0
  end

  defp firewall(["server"], ctx) do
    case Lepton.Firewall.serve(&IO.write(ctx, &1)) do
      {:error, why} -> IO.err(ctx, "firewall: #{why}"); 1
      _ -> 0
    end
  end

  defp firewall(_, ctx) do
    IO.err(ctx, @firewall_usage)
    2
  end

  defp firewall_watch(ctx, since) do
    Process.sleep(500)
    {packets, since} = Lepton.Firewall.dropped(Lepton.Firewall.kernel_log(), since)
    time = Calendar.strftime(Lepton.Time.local(), "%H:%M:%S")
    for p <- packets, do: IO.puts(ctx, "#{time}  " <> Lepton.Firewall.format_dropped(p))
    firewall_watch(ctx, since)
  end

  defcmd "nc", "connect to a TCP port and pass standard input and output (netcat), optionally through a proxy",
    usage: "nc [-x PROXY[:PORT]] [-X 4|5|connect] [-w SECONDS] [-z] [-v] HOST PORT" do
    {opts, operands} = getopt(args, "x:X:w:zvN")
    timeout = Lepton.Args.int(opts, "w", 20) * 1000

    hops =
      case opts["x"] do
        nil ->
          {:ok, []}

        px ->
          scheme = case opts["X"] do
            "connect" -> "http"
            "4" -> "socks4a"
            _ -> "socks5h"
          end

          with {:ok, hop} <- Lepton.Proxy.parse("#{scheme}://#{px}"), do: {:ok, [hop]}
      end

    with [host, port] <- operands,
         {p, ""} <- Integer.parse(port),
         {:ok, hops} <- hops,
         {:ok, sock} <- Lepton.Proxy.connect(host, p, hops, timeout) do
      if opts["v"] || opts["z"], do: IO.err(ctx, "Connection to #{host} port #{port} succeeded!")

      if opts["z"] do
        :gen_tcp.close(sock)
        0
      else
        nc_session(ctx, sock)
      end
    else
      {:error, msg} -> IO.err(ctx, "nc: #{msg}"); 1
      _ -> IO.err(ctx, "usage: nc [-x PROXY[:PORT]] [-X 4|5|connect] [-w SECONDS] [-z] [-v] HOST PORT"); 1
    end
  end

  defp nc_session(ctx, sock) do
    me = self()
    reader = spawn_link(fn -> nc_out(sock, ctx); send(me, :closed) end)
    :gen_tcp.controlling_process(sock, reader)
    nc_in(ctx, sock)

    receive do
      :closed -> 0
    end
  end

  defp nc_in(ctx, sock) do
    case Elixir.IO.binread(ctx.stdin, 65_536) do
      data when is_binary(data) -> :gen_tcp.send(sock, data); nc_in(ctx, sock)
      _ -> :gen_tcp.shutdown(sock, :write)
    end
  end

  defp nc_out(sock, ctx) do
    case :gen_tcp.recv(sock, 0) do
      {:ok, data} -> Elixir.IO.binwrite(ctx.stdout, data); nc_out(sock, ctx)
      _ -> :ok
    end
  end

  defcmd "sshfs", "mount a directory of another machine over SSH (SFTP)",
    usage: "sshfs [USER@]HOST:[DIR] MOUNTPOINT [-p PORT] [-o OPTION=VALUE]..." do
    sshfs(args, ctx)
  end

  defp sshfs(args, ctx) do
    {opts, operands} = getopt(args, "p:o:fh")
    settings = for v <- List.wrap(opts["o"]), kv <- String.split(v, ","), [k, val] <- [String.split(kv, "=", parts: 2) ++ [""]] |> Enum.map(&Enum.take(&1, 2)), into: %{}, do: {String.downcase(k), val}

    case operands do
      [remote, mountpoint] ->
        dir = Ctx.path(ctx, mountpoint)
        account = Lepton.Users.lookup(ctx.user) || %Lepton.Users{uid: 0, gid: 0}

        cond do
          not String.contains?(remote, ":") ->
            IO.err(ctx, "sshfs: #{remote}: write it as [USER@]HOST:[DIR]")
            1

          not File.dir?(dir) ->
            IO.err(ctx, "sshfs: #{mountpoint}: no such directory (create it first: mkdir #{mountpoint})")
            1

          Lepton.Users.check_write(ctx, dir) != :ok ->
            IO.err(ctx, "sshfs: #{mountpoint}: permission denied (mount in your home)")
            1

          true ->
            sopts =
              [home: Ctx.home(ctx), env: ctx.env, local_user: ctx.user, uid: account.uid, gid: account.gid,
               on_unknown: if(ctx.tty, do: &sshfs_confirm(ctx, &1, &2))] ++
                if(opts["p"], do: [port: String.to_integer(opts["p"])], else: []) ++
                if(settings["port"], do: [port: String.to_integer(settings["port"])], else: []) ++
                if(settings["identityfile"], do: [identity: [Ctx.path(ctx, settings["identityfile"])]], else: []) ++
                if(settings["proxyjump"], do: [jump: settings["proxyjump"]], else: []) ++
                if(settings["proxycommand"], do: [proxy_command: settings["proxycommand"]], else: []) ++
                if(settings["stricthostkeychecking"], do: [strict: String.downcase(settings["stricthostkeychecking"])], else: [])

            case Lepton.SSHFS.mount(remote, dir, sopts) do
              {:ok, pid} ->
                Lepton.Proc.register(pid, "sshfs #{remote} #{Ctx.tildify(ctx, dir)}", user: ctx.user)
                0

              {:error, msg} ->
                IO.err(ctx, "sshfs: #{msg}")
                1
            end
        end

      _ ->
        IO.err(ctx, "usage: sshfs [USER@]HOST:[DIR] MOUNTPOINT [-p PORT] [-o OPTION=VALUE]...")
        2
    end
  end

  defp sshfs_confirm(ctx, name, key) do
    IO.write(ctx.stderr, "The authenticity of host '#{name}' can't be established.\n#{Lepton.SSH.kind(key)} key fingerprint is #{Lepton.SSH.fingerprint(key)}.\nAre you sure you want to continue connecting (yes/no)? ")

    case IO.read_line(ctx.stdin) do
      line when is_binary(line) -> String.trim(line) in ["yes", "y"]
      _ -> false
    end
  end

  defcmd "fusermount", "unmount a FUSE filesystem (sshfs) you mounted", usage: "fusermount -u MOUNTPOINT" do
    case getopt(args, "uqz") do
      {%{"u" => true}, [mountpoint]} ->
        dir = Ctx.path(ctx, mountpoint)
        fuse? = Enum.any?(Lepton.Sys.mounts(), &(&1.dir == dir and String.starts_with?(&1.type, "fuse")))

        cond do
          not fuse? -> IO.err(ctx, "fusermount: #{mountpoint}: not a FUSE mount"); 1
          Lepton.Users.check_write(ctx, dir) != :ok -> IO.err(ctx, "fusermount: #{mountpoint}: permission denied"); 1
          true ->
            case Lepton.SSHFS.unmount(dir) do
              :ok -> 0
              {:error, msg} -> IO.err(ctx, "fusermount: #{msg}"); 1
            end
        end

      _ ->
        IO.err(ctx, "usage: fusermount -u MOUNTPOINT")
        2
    end
  end

  defcmd "www", "text-mode web browser (preview of the Lepton browser)", aliases: ["lynx", "browse"], usage: "www URL" do
    case args do
      [url | _] -> Lepton.Browser.run(ctx, url)
      [] -> IO.err(ctx, "usage: www URL"); 2
    end
  end

  # -- SSH ------------------------------------------------------------------------------------

  defcmd "ssh", "OpenSSH-compatible client: remote shells and commands, keys from ~/.ssh",
    usage: "ssh [-p PORT] [-i KEY] [-l USER] [-J JUMP] [-o OPTION=VALUE] [-W HOST:PORT] [-T|-t] [-v] [USER@]HOST [COMMAND...]" do
    Lepton.SSH.CLI.ssh(args, ctx)
  end

  defcmd "ssh-keygen", "create an SSH key, show fingerprints, forget a host",
    usage: "ssh-keygen [-t ed25519] [-f FILE] [-C COMMENT] | -l -f FILE | -y -f FILE | -R HOST" do
    Lepton.SSH.CLI.keygen(args, ctx)
  end

  defcmd "rsync", "copy and synchronise files, locally or with another machine over SSH, sending only what changed",
    usage: "rsync [-avrlptnczuh] [--delete] [--exclude PATTERN] [-e 'ssh OPTIONS'] SOURCE... DEST" do
    Lepton.Rsync.run(args, ctx)
  end

  defcmd "scp", "copy files to and from another machine over SSH (SFTP)",
    usage: "scp [-rpq] [-P PORT] [-i KEY] [-J JUMP] [-o OPTION] SOURCE... TARGET" do
    Lepton.Scp.run(args, ctx)
  end

  defcmd "ssh-keyscan", "print a host's SSH public keys (known_hosts lines)", usage: "ssh-keyscan [-p PORT] [-t TYPES] HOST..." do
    Lepton.SSH.CLI.keyscan(args, ctx)
  end

  # -- ss --------------------------------------------------------------------------------------------

  @ss_long %{"tcp" => "t", "udp" => "u", "unix" => "x", "raw" => "w", "listening" => "l", "all" => "a", "numeric" => "n",
             "processes" => "p", "extended" => "e", "ipv4" => "4", "ipv6" => "6", "summary" => "s", "no-header" => "H", "resolve" => "r"}

  defp ss(args, ctx) do
    {o, rest} = Lepton.Args.getopt(args, "tuxwlanpe46sHrO")
    o = Map.new(o, fn {k, v} -> {Map.get(@ss_long, k, k), v} end)

    case ss_filter(rest) do
      {:error, msg} ->
        IO.err(ctx, "ss: " <> msg)
        1

      filter ->
        kinds = for {f, k} <- [{"t", :tcp}, {"u", :udp}, {"w", :raw}, {"x", :unix}], o[f], do: k
        # (none named: TCP, UDP and Unix; -4 or -6 alone: TCP and UDP)
        kinds = cond do
          kinds != [] -> kinds
          o["4"] || o["6"] -> [:tcp, :udp]
          true -> [:tcp, :udp, :unix]
        end

        socks =
          Lepton.Net.Sockets.list(kinds)
          |> Enum.filter(fn s ->
            cond do
              o["4"] && !o["6"] && s.family == :inet6 -> false
              o["6"] && !o["4"] && s.family == :inet -> false
              true -> true
            end
          end)

        if o["s"], do: ss_summary(socks, ctx), else: ss_table(socks, o, filter, ctx)
    end
  end

  # state STATE, sport = :N, dport = :N (also sport :N, sport eq :N)
  defp ss_filter(args), do: ss_filter(args, %{})
  defp ss_filter([], acc), do: acc
  defp ss_filter(["state", st | rest], acc), do: ss_filter(rest, Map.put(acc, :state, String.downcase(st)))
  defp ss_filter(["exclude", st | rest], acc), do: ss_filter(rest, Map.put(acc, :exclude, String.downcase(st)))
  defp ss_filter([k, op, v | rest], acc) when k in ["sport", "dport"] and op in ["=", "==", "eq"], do: ss_port(k, v, rest, acc)
  defp ss_filter([k, v | rest], acc) when k in ["sport", "dport"], do: ss_port(k, v, rest, acc)
  defp ss_filter([other | _], _acc), do: {:error, "can't read the filter at \"#{other}\" (state STATE, sport = :PORT, dport = :PORT)"}

  defp ss_port(k, v, rest, acc) do
    case Integer.parse(String.trim_leading(v, ":")) do
      {n, ""} -> ss_filter(rest, Map.put(acc, String.to_atom(k), n))
      _ -> {:error, "#{k}: #{v} isn't a port (:22)"}
    end
  end

  @ss_states %{"established" => ["ESTAB"], "syn-sent" => ["SYN-SENT"], "syn-recv" => ["SYN-RECV"], "fin-wait-1" => ["FIN-WAIT-1"],
               "fin-wait-2" => ["FIN-WAIT-2"], "time-wait" => ["TIME-WAIT"], "closed" => ["UNCONN"], "close-wait" => ["CLOSE-WAIT"],
               "last-ack" => ["LAST-ACK"], "listening" => ["LISTEN", "UNCONN"], "listen" => ["LISTEN"], "closing" => ["CLOSING"],
               "all" => :all, "connected" => :connected, "synchronized" => :synchronized}

  defp ss_wanted?(s, o, filter) do
    listening = s.state == "LISTEN" or (s.state == "UNCONN" and s.netid != "tcp")

    by_flags =
      cond do
        o["a"] -> true
        o["l"] -> listening
        # (by default: connected ones, as ss)
        true -> not listening and s.state != "UNCONN"
      end

    state_ok = fn st ->
      case Map.get(@ss_states, st) do
        :all -> true
        :connected -> s.state not in ["LISTEN", "UNCONN"]
        :synchronized -> s.state not in ["LISTEN", "UNCONN", "SYN-SENT"]
        nil -> String.upcase(st) == s.state
        list -> s.state in list
      end
    end

    # (a state asked for decides, rather than -l/-a)
    (if filter[:state], do: state_ok.(filter.state), else: by_flags) and
      (filter[:exclude] == nil or not state_ok.(filter.exclude)) and
      (filter[:sport] == nil or (s.family != :unix and s.local_port == filter.sport)) and
      (filter[:dport] == nil or (s.family != :unix and s.peer_port == filter.dport))
  end

  defp ss_table(socks, o, filter, ctx) do
    socks = Enum.filter(socks, &ss_wanted?(&1, o, filter))
    owners = if o["p"], do: Lepton.Net.Sockets.owners(), else: %{}
    numeric = o["n"] == true

    rows =
      for s <- socks do
        {local, lport} = ss_endpoint(s.local, s.local_port, s, numeric)
        {peer, pport} = if s.family == :unix, do: {"*", if(s.peer_port == 0, do: "0", else: to_string(s.peer_port))}, else: ss_endpoint(s.peer, s.peer_port, s, numeric, true)

        process =
          case Map.get(owners, s.inode, []) do
            [] -> ""
            users -> "users:(" <> Enum.map_join(Enum.uniq(users), ",", fn {name, pid, fd} -> "(\"#{name}\"" <> if(pid, do: ",pid=#{pid}", else: "") <> ",fd=#{fd})" end) <> ")"
          end

        extra = if o["e"], do: " uid:#{s.uid} ino:#{s.inode}", else: ""
        [s.netid, s.state, to_string(s.recv_q), to_string(s.send_q), local, lport, peer, pport, process <> extra]
      end

    header = ["Netid", "State", "Recv-Q", "Send-Q", "Local Address", "Port", "Peer Address", "Port", if(o["p"], do: "Process", else: "")]
    all = if o["H"], do: rows, else: [header | rows]
    widths = for i <- 0..7, do: all |> Enum.map(&String.length(Enum.at(&1, i))) |> Enum.max(fn -> 0 end)

    for row <- all do
      [n, st, rq, sq, la, lp, pa, pp, pr] = row
      w = fn i -> Enum.at(widths, i) end

      line =
        String.pad_trailing(n, w.(0)) <> " " <> String.pad_trailing(st, w.(1)) <> " " <> String.pad_leading(rq, w.(2)) <> " " <>
          String.pad_leading(sq, w.(3)) <> " " <> String.pad_leading(la, w.(4)) <> ":" <> String.pad_trailing(lp, w.(5)) <> " " <>
          String.pad_leading(pa, w.(6)) <> ":" <> String.pad_trailing(pp, w.(7)) <> " " <> pr

      IO.puts(ctx, String.trim_trailing(line))
    end

    0
  end

  # An address as ss prints it ([::] for IPv6) and its port (a service name unless -n; * for no peer)
  defp ss_endpoint(addr, port, s, numeric, peer? \\ false) do
    addr = if s.family == :inet6, do: "[" <> addr <> "]", else: addr

    port =
      cond do
        peer? and port == 0 -> "*"
        numeric or s.family == :unix -> to_string(port)
        true -> Lepton.Net.Sockets.service(port, if(s.netid == "udp", do: "udp", else: "tcp"))
      end

    {addr, port}
  end

  # ss -s
  defp ss_summary(socks, ctx) do
    count = fn pred -> Enum.count(socks, pred) end
    tcp = &(&1.netid == "tcp")
    IO.puts(ctx, "Total: #{length(socks)}")
    IO.puts(ctx, "TCP:   #{count.(tcp)} (estab #{count.(&(tcp.(&1) and &1.state == "ESTAB"))}, closed #{count.(&(tcp.(&1) and &1.state in ["UNCONN", "CLOSE-WAIT", "LAST-ACK", "CLOSING"]))}, orphaned 0, timewait #{count.(&(tcp.(&1) and &1.state == "TIME-WAIT"))})")
    IO.puts(ctx, "")
    IO.puts(ctx, "Transport Total     IP        IPv6")

    for {label, netid} <- [{"RAW", "raw"}, {"UDP", "udp"}, {"TCP", "tcp"}] do
      v4 = count.(&(&1.netid == netid and &1.family == :inet))
      v6 = count.(&(&1.netid == netid and &1.family == :inet6))
      IO.puts(ctx, String.pad_trailing(label, 10) <> String.pad_trailing(to_string(v4 + v6), 10) <> String.pad_trailing(to_string(v4), 10) <> to_string(v6))
    end

    unix = count.(&(&1.family == :unix))
    if unix > 0, do: IO.puts(ctx, String.pad_trailing("UNIX", 10) <> to_string(unix))
    0
  end
end
