defmodule Lepton.IRC.Config do
  @moduledoc """
  `irc`'s settings, `~/.config/lepton/irc`: a line per setting, `#`
  comments.

      nick dan
      realname Dan
      network libera irc.libera.chat 6697
      network home 192.168.1.5 6667 plain
      network libera-tor palladium.libera.chat 6697 tor
      autoconnect libera
      autojoin libera #elixir #lepton
      sasl libera dan PASSWORD
      cert oftc ~/.config/lepton/irc-certs/oftc.pem
      highlight lepton elixir
      log on
      logdir ~/irclogs

  `network NAME HOST [PORT] [tls|plain|insecure] [tor]`: TLS unless `plain`
  (`insecure`: TLS without checking the certificate; `tor`: always
  through Tor); the port defaults
  to 6697 (6667 plain). Without any `network` line, Libera.Chat and
  OFTC are there. `log off` keeps no logs (`Lepton.IRC.Log`; on by
  default, in `~/irclogs` unless `logdir` says).
  """

  defstruct nick: nil, user: nil, realname: nil, networks: [], autoconnect: [], autojoin: %{}, sasl: %{}, passwords: %{}, highlight: [], log: true, logdir: nil, certs: %{}

  @defaults [
    %{name: "libera", host: "irc.libera.chat", port: 6697, tls: true, insecure: false},
    %{name: "oftc", host: "irc.oftc.net", port: 6697, tls: true, insecure: false}
  ]

  def file(ctx), do: Path.join(Lepton.Ctx.home(ctx), ".config/lepton/irc")

  @doc "The settings for `ctx`'s user (the nick defaults to the user's name)."
  def load(ctx) do
    text =
      case File.read(file(ctx)) do
        {:ok, t} -> t
        _ -> ""
      end

    c = parse(text)
    nick = c.nick || ctx.env["IRCNICK"] || ctx.user || ctx.env["USER"] || "lepton"
    %{c | nick: nick, user: c.user || nick, realname: c.realname || nick}
  end

  @doc "Parse the file's text."
  def parse(text) do
    c =
      text
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
      |> Enum.reduce(%__MODULE__{}, fn line, c -> setting(String.split(line, " ", trim: true), line, c) end)

    %{c | networks: if(c.networks == [], do: @defaults, else: Enum.reverse(c.networks))}
  end

  defp setting(["nick", n | _], _, c), do: %{c | nick: n}
  defp setting(["user", u | _], _, c), do: %{c | user: u}
  defp setting(["realname" | _], line, c), do: %{c | realname: line |> String.replace_prefix("realname", "") |> String.trim()}
  defp setting(["network", name, host | rest], _, c), do: %{c | networks: [network(name, host, rest) | Enum.reject(c.networks, &(&1.name == name))]}
  defp setting(["autoconnect" | names], _, c), do: %{c | autoconnect: c.autoconnect ++ names}
  defp setting(["autojoin", net | chans], _, c), do: %{c | autojoin: Map.update(c.autojoin, net, chans, &Enum.uniq(&1 ++ chans))}
  defp setting(["sasl", net, user, pass | _], _, c), do: %{c | sasl: Map.put(c.sasl, net, {user, pass})}
  defp setting(["password", net, pass | _], _, c), do: %{c | passwords: Map.put(c.passwords, net, pass)}
  defp setting(["highlight" | words], _, c), do: %{c | highlight: c.highlight ++ words}
  defp setting(["log", v | _], _, c), do: %{c | log: v not in ~w(off no false 0)}
  defp setting(["logdir", d | _], _, c), do: %{c | logdir: d}
  defp setting(["cert", net, path | _], _, c), do: %{c | certs: Map.put(c.certs, net, path)}
  defp setting(_, _, c), do: c

  defp network(name, host, rest) do
    {port, flags} =
      case rest do
        [p | flags] -> if p =~ ~r/^\+?\d+$/, do: {String.to_integer(String.trim_leading(p, "+")), flags}, else: {nil, rest}
        [] -> {nil, []}
      end

    tls = "plain" not in flags
    %{name: name, host: host, port: port || if(tls, do: 6697, else: 6667), tls: tls, insecure: "insecure" in flags, tor: "tor" in flags}
  end

  @doc "The network called `name` (or nil)."
  def network(c, name), do: Enum.find(c.networks, &(String.downcase(&1.name) == String.downcase(name || "")))

  @doc """
  What to connect to for `arg`: a configured network's name, or
  `HOST[:PORT]` (TLS on 6697, or plain when the port is 6667 or `tls:
  false`). Returns a network map.
  """
  def target(c, arg, opts \\ []) do
    case network(c, arg) do
      nil ->
        {host, port} =
          case String.split(arg, ":") do
            [h, p] -> {h, String.to_integer(p)}
            _ -> {arg, nil}
          end

        tls = Keyword.get(opts, :tls, port != 6667)
        %{name: host, host: host, port: port || if(tls, do: 6697, else: 6667), tls: tls, insecure: false}

      n ->
        n
    end
  end

  @doc "Client options for network `n`."
  def client_opts(c, n, env \\ %{}) do
    # (`tor`: always through Tor's SOCKS port, whatever else is set)
    env = if Map.get(n, :tor), do: Map.put(env, "all_proxy", Lepton.Tor.proxy_url()), else: env

    [env: env, host: n.host, port: n.port, tls: n.tls, insecure: n.insecure, nick: c.nick, user: c.user, realname: c.realname, sasl: c.sasl[n.name], password: c.passwords[n.name], cert: cert_path(c, n.name, env)]
  end

  # (~ is the home)
  defp cert_path(c, net, env) do
    case c.certs[net] do
      "~/" <> rest -> Path.join(env["HOME"] || "/", rest)
      p -> p
    end
  end

  @doc "Change the file's lines: `fun` gets them and returns new ones."
  def edit(ctx, fun) do
    path = file(ctx)
    lines = case File.read(path) do
      {:ok, t} -> String.split(String.trim_trailing(t), "\n", trim: true)
      _ -> ["# Lepton IRC (see: man irc)"]
    end

    Lepton.Users.own_new(ctx, path, fn ->
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, Enum.join(fun.(lines), "\n") <> "\n")
    end)

    # (it may hold passwords)
    File.chmod(path, 0o600)
    Lepton.Users.own(ctx, path)
  end
end
