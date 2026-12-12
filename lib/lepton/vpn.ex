defmodule Lepton.VPN do
  @moduledoc """
  A VPN: WireGuard, from the configuration files VPN providers give
  (`wg-quick`'s format: `[Interface]` and `[Peer]` sections).

  Saved VPNs live in `/var/lib/lepton/vpn` (`NAME.conf`, root's only);
  `up/1` connects one, and Lepton connects it again after a restart
  until `down/0`. While one is up:

    * a WireGuard interface (`vpn0`) carries what its peers' `AllowedIPs`
      cover. When that's everything (`0.0.0.0/0`, `::/0`), every
      connection goes through it, UDP included, as `wg-quick` does it:
      the tunnel's own packets are marked, and a routing rule sends
      everything unmarked to a table whose only route is the tunnel. So
      it keeps working as you move between networks, and local networks
      stay reachable. An address family the VPN doesn't carry is turned
      away rather than going around it (IPv6, with most providers).
    * its `DNS` servers are the system's (`Lepton.Net.DNS`).

  `summary/0` is what the desktop's Wi-Fi applet shows.
  """

  require Logger

  alias Lepton.VPN.WireGuard, as: WG

  @iface "vpn0"
  @table 51820
  @mark 51820
  # (the rules' priorities: main without its default routes first, then
  # everything unmarked to the tunnel's table)
  @suppress_prio 32_760
  @tunnel_prio 32_761

  def iface, do: @iface

  # -- saved VPNs -------------------------------------------------------------------------------

  @doc "Where saved VPNs are kept."
  def dir, do: Lepton.Persist.state_path("vpn")

  defp active_file, do: Path.join(dir(), "active")

  @doc "A saved VPN's file."
  def path(name), do: Path.join(dir(), name <> ".conf")

  @doc "The saved VPNs' names, sorted."
  def saved do
    case File.ls(dir()) do
      {:ok, files} -> for(f <- files, String.ends_with?(f, ".conf"), do: Path.rootname(f)) |> Enum.sort()
      _ -> []
    end
  end

  @doc "A name a VPN can be saved as: letters, digits, `-`, `_` and `.`, up to 32."
  def valid_name?(name), do: is_binary(name) and name =~ ~r/^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$/

  @doc "A name for a VPN from its file's name: `mullvad-se1.conf` -> `mullvad-se1`."
  def name_for(file) do
    file |> Path.basename() |> Path.rootname() |> String.replace(~r/[^A-Za-z0-9_.-]+/, "-") |> String.trim_leading("-") |> String.trim_leading(".") |> String.slice(0, 32)
  end

  @doc "Save a VPN from its configuration's text: `{:ok, config}` or `{:error, why}`."
  def add(name, text) do
    with true <- valid_name?(name) || {:error, "#{inspect(name)} can't be a VPN's name: use letters, digits, -, _ and ."},
         {:ok, cfg} <- parse(text) do
      File.mkdir_p!(dir())
      File.chmod(dir(), 0o700)
      tmp = path(name) <> ".tmp"
      File.write!(tmp, text)
      File.chmod!(tmp, 0o600)
      File.rename!(tmp, path(name))
      refresh()
      {:ok, cfg}
    end
  end

  @doc "Forget a saved VPN (disconnecting it first if it's the one in use)."
  def remove(name) do
    if name in saved() do
      if active() == name or connected() == name, do: down()
      File.rm(path(name))
      refresh()
      :ok
    else
      {:error, "no VPN named #{inspect(name)}"}
    end
  end

  @doc "A saved VPN's configuration."
  def read(name) do
    case File.read(path(name)) do
      {:ok, text} -> parse(text)
      _ -> {:error, "no VPN named #{inspect(name)} (vpn list shows the saved ones)"}
    end
  end

  @doc "The VPN that's chosen (connected at boot), or nil."
  def active do
    case File.read(active_file()) do
      {:ok, name} -> if valid_name?(String.trim(name)), do: String.trim(name)
      _ -> nil
    end
  end

  @doc "The VPN that's connected now, or nil."
  def connected, do: (:persistent_term.get({__MODULE__, :up}, nil) || %{})[:name]

  @doc "The VPN's DNS while it's up: `%{servers: [ip], search: [domain]}`, or nil (none, or it gives none)."
  def dns do
    case :persistent_term.get({__MODULE__, :up}, nil) do
      %{dns: [_ | _] = servers, search: search} -> %{servers: servers, search: search}
      _ -> nil
    end
  end

  # -- connecting ------------------------------------------------------------------------------

  @doc """
  Connect `name` (disconnecting another first), and again after each
  restart until `down/0`. `:ok` or `{:error, why}`.
  """
  def up(name) do
    locked(fn ->
      with {:ok, cfg} <- read(name) do
        disconnect()

        case connect(name, cfg) do
          :ok ->
            File.mkdir_p!(dir())
            File.write!(active_file(), name <> "\n")
            refresh()
            :ok

          err ->
            disconnect()
            refresh()
            err
        end
      end
    end)
  end

  @doc "Disconnect, and stay disconnected after a restart."
  def down do
    locked(fn ->
      disconnect()
      File.rm(active_file())
      refresh()
      :ok
    end)
  end

  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])

  @doc """
  At boot: connect the chosen VPN, trying again until the network is up
  (its server's name must resolve, and the interface exist).
  """
  def boot do
    refresh()

    if name = active() do
      spawn(fn -> boot_loop(name, 120) end)
    end

    :ok
  end

  defp boot_loop(name, 0), do: Logger.warning("vpn: #{name}: couldn't connect at boot; vpn up #{name} tries again")

  defp boot_loop(name, n) do
    case locked(fn -> active() == name && connected() != name && connect_or_clean(name) end) do
      :ok ->
        Logger.info("vpn: #{name} connected")

      {:error, why} ->
        if n == 120, do: Logger.info("vpn: #{name}: #{why}; trying again")
        Process.sleep(5000)
        boot_loop(name, n - 1)

      _ ->
        :ok
    end
  end

  defp connect_or_clean(name) do
    with {:ok, cfg} <- read(name) do
      case connect(name, cfg) do
        :ok -> refresh(); :ok
        err -> disconnect(); err
      end
    end
  end

  defp connect(name, cfg) do
    Lepton.Kmod.modprobe("wireguard")
    full = full(cfg)

    with {:ok, peers} <- resolve(cfg.peers),
         :ok <- step("the interface", WG.new_link(@iface, cfg.mtu || 1420)),
         :ok <- step("WireGuard", WG.set_device(@iface, cfg.private_key, cfg.listen_port, if(full != [], do: @mark, else: 0), peers)),
         :ok <- each(cfg.addresses, fn {ip, len} -> step("the address", WG.add_address(@iface, ip, len)) end),
         :ok <- step("the interface", Lepton.Net.Netlink.link_up(@iface)),
         :ok <- routes(cfg, full) do
      :persistent_term.put({__MODULE__, :up}, %{name: name, dns: cfg.dns, search: cfg.search, full: full})
      Lepton.Net.DNS.apply()
      :ok
    end
  end

  defp step(_what, :ok), do: :ok
  defp step(what, {:error, {:netlink, errno}}), do: {:error, "#{what}: #{errno_text(errno)}"}
  defp step(what, {:error, why}), do: {:error, "#{what}: #{inspect(why)}"}

  defp errno_text(1), do: "not permitted (vpn up is for root)"
  defp errno_text(17), do: "already exists"
  defp errno_text(19), do: "no WireGuard in this kernel"
  defp errno_text(22), do: "invalid argument"
  defp errno_text(95), do: "not supported by this kernel"
  defp errno_text(n), do: "error #{n}"

  defp each(list, fun), do: Enum.reduce_while(list, :ok, fn x, :ok -> case fun.(x) do :ok -> {:cont, :ok}; e -> {:halt, e} end end)

  # The peers' endpoints as addresses (looked up before the tunnel takes
  # the routes, and so the DNS).
  defp resolve(peers) do
    Enum.reduce_while(peers, {:ok, []}, fn p, {:ok, acc} ->
      case p.endpoint do
        nil ->
          {:cont, {:ok, acc ++ [p]}}

        {host, port} ->
          case lookup(host) do
            {:ok, ip} -> {:cont, {:ok, acc ++ [%{p | endpoint: {ip, port}}]}}
            :error -> {:halt, {:error, "can't find the VPN server #{host} (is the network up?)"}}
          end
      end
    end)
  end

  defp lookup(host) when is_tuple(host), do: {:ok, host}

  defp lookup(host) do
    with {:error, _} <- :inet.getaddr(String.to_charlist(host), :inet),
         {:error, _} <- :inet.getaddr(String.to_charlist(host), :inet6) do
      :error
    end
  end

  @doc "The address families whose every address the VPN carries (`[:inet, :inet6]`, either, or none)."
  def full(cfg) do
    allowed = Enum.flat_map(cfg.peers, & &1.allowed)
    for f <- [:inet, :inet6], Enum.any?(allowed, fn {ip, len} -> len == 0 and family(ip) == f end), do: f
  end

  defp family(ip) when tuple_size(ip) == 4, do: :inet
  defp family(_), do: :inet6

  # Everything (a family it carries all of): the tunnel's table, and the
  # rules that send everything unmarked there; the other family turned
  # away (its table's only route unreachable). Else only its AllowedIPs.
  defp routes(cfg, []) do
    allowed = cfg.peers |> Enum.flat_map(& &1.allowed) |> Enum.uniq()
    each(allowed, fn {ip, len} -> step("the routes", WG.route(:add, family(ip), ip, len, oif: @iface)) end)
  end

  defp routes(cfg, full) do
    File.write("/proc/sys/net/ipv4/conf/all/src_valid_mark", "1")
    allowed = cfg.peers |> Enum.flat_map(& &1.allowed) |> Enum.uniq()

    with :ok <- each(allowed, fn {ip, len} -> if len == 0, do: :ok, else: step("the routes", WG.route(:add, family(ip), ip, len, oif: @iface)) end) do
      each([:inet, :inet6], fn f ->
        route = if f in full, do: WG.route(:add, f, zero(f), 0, oif: @iface, table: @table), else: WG.route(:add, f, zero(f), 0, table: @table, unreachable: true)

        with :ok <- step("the routes", route),
             :ok <- step("the routing rules", WG.rule(:add, f, @suppress_prio, :suppress)),
             do: step("the routing rules", WG.rule(:add, f, @tunnel_prio, {:unmarked, @mark, @table}))
      end)
    end
  end

  defp zero(:inet), do: {0, 0, 0, 0}
  defp zero(:inet6), do: {0, 0, 0, 0, 0, 0, 0, 0}

  # (all of it, whatever is there: after a failed start too)
  defp disconnect do
    for f <- [:inet, :inet6] do
      WG.rule(:del, f, @tunnel_prio, {:unmarked, @mark, @table})
      WG.rule(:del, f, @suppress_prio, :suppress)
      WG.route(:del, f, zero(f), 0, table: @table, unreachable: true)
    end

    WG.del_link(@iface)
    was = :persistent_term.get({__MODULE__, :up}, nil)
    :persistent_term.erase({__MODULE__, :up})
    if was, do: Lepton.Net.DNS.apply()
    :ok
  end

  # -- what's there ---------------------------------------------------------------------------

  @doc """
  The connection now: nil (none), or `%{name, full, peers: [%{endpoint,
  handshake, rx, tx}], public_key}` (`handshake`: seconds since the
  last, or nil).
  """
  def status do
    with name when name != nil <- connected(),
         {:ok, dev} <- WG.get_device(@iface) do
      now = System.os_time(:second)
      peers = for p <- dev.peers, do: %{p | handshake: p.handshake && max(now - p.handshake, 0)}
      %{name: name, full: :persistent_term.get({__MODULE__, :up}, %{})[:full] || [], public_key: dev.public_key, peers: peers}
    else
      _ -> nil
    end
  end

  @doc "For the desktop's applet: `%{saved: [name], active: name | nil, connected: name | nil}`."
  def summary do
    case :persistent_term.get({__MODULE__, :summary}, nil) do
      nil -> refresh()
      s -> s
    end
  end

  @doc false
  def refresh do
    s = %{saved: saved(), active: active(), connected: connected()}
    :persistent_term.put({__MODULE__, :summary}, s)
    s
  end

  # -- the configuration file -----------------------------------------------------------------

  @doc """
  Parse a WireGuard configuration (`wg-quick`'s format):
  `{:ok, %{private_key, public_key, addresses, dns, search, mtu,
  listen_port, peers: [%{public_key, preshared_key, allowed, endpoint,
  keepalive}], ignored}}` or `{:error, why}`. `ignored` names what
  Lepton doesn't do (`PostUp` and the like: commands to run).
  """
  def parse(text) do
    lines =
      text
      |> String.split(~r/\r?\n/)
      |> Enum.with_index(1)
      |> Enum.map(fn {l, n} -> {l |> String.split("#", parts: 2) |> hd() |> String.trim(), n} end)
      |> Enum.reject(fn {l, _} -> l == "" end)

    init = %{section: nil, iface: %{}, peers: [], ignored: []}

    result =
      Enum.reduce_while(lines, {:ok, init}, fn {line, n}, {:ok, st} ->
        case line_kind(line) do
          {:section, s} when s in ["interface", "peer"] ->
            st = if s == "peer", do: %{st | peers: st.peers ++ [%{}]}, else: st
            {:cont, {:ok, %{st | section: s}}}

          {:section, s} ->
            {:halt, {:error, "line #{n}: unknown section [#{s}]"}}

          {:key, k, _v} when st.section == nil ->
            {:halt, {:error, "line #{n}: #{k} is outside a section ([Interface] or [Peer])"}}

          {:key, k, v} ->
            case set_key(st, String.downcase(k), k, v) do
              {:ok, st} -> {:cont, {:ok, st}}
              {:error, why} -> {:halt, {:error, "line #{n}: #{why}"}}
            end

          :bad ->
            {:halt, {:error, "line #{n}: not \"Key = value\" nor a [Section]"}}
        end
      end)

    with {:ok, st} <- result, do: finish(st)
  end

  defp line_kind("[" <> rest) do
    if String.ends_with?(rest, "]"), do: {:section, rest |> String.trim_trailing("]") |> String.trim() |> String.downcase()}, else: :bad
  end

  defp line_kind(line) do
    case String.split(line, "=", parts: 2) do
      [k, v] when k != "" -> {:key, String.trim(k), String.trim(v)}
      _ -> :bad
    end
  end

  defp list(v), do: v |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  defp set_key(%{section: "interface"} = st, key, k, v) do
    put = fn field, value -> {:ok, %{st | iface: Map.put(st.iface, field, value)}} end

    case key do
      "privatekey" -> with {:ok, key} <- key(v, k), do: put.(:private_key, key)
      "address" -> with {:ok, addrs} <- cidrs(v, k, false), do: put.(:addresses, Map.get(st.iface, :addresses, []) ++ addrs)
      "dns" -> dns(st, v)
      "mtu" -> with {:ok, n} <- int(v, k, 576..9000), do: put.(:mtu, n)
      "listenport" -> with {:ok, n} <- int(v, k, 0..65535), do: put.(:listen_port, n)
      _ -> {:ok, %{st | ignored: st.ignored ++ [k]}}
    end
  end

  defp set_key(%{section: "peer"} = st, key, k, v) do
    {peer, rest} = List.pop_at(st.peers, -1)
    put = fn field, value -> {:ok, %{st | peers: rest ++ [Map.put(peer, field, value)]}} end

    case key do
      "publickey" -> with {:ok, key} <- key(v, k), do: put.(:public_key, key)
      "presharedkey" -> with {:ok, key} <- key(v, k), do: put.(:preshared_key, key)
      "allowedips" -> with {:ok, ips} <- cidrs(v, k, true), do: put.(:allowed, Map.get(peer, :allowed, []) ++ ips)
      "endpoint" -> with {:ok, ep} <- endpoint(v), do: put.(:endpoint, ep)
      "persistentkeepalive" -> if v == "off", do: put.(:keepalive, nil), else: with({:ok, n} <- int(v, k, 0..65535), do: put.(:keepalive, n))
      _ -> {:ok, %{st | ignored: st.ignored ++ [k]}}
    end
  end

  defp dns(st, v) do
    # (as wg-quick: addresses are servers, names search domains)
    {ips, names} = Enum.split_with(list(v), &Lepton.Net.DNS.parse/1)
    servers = Map.get(st.iface, :dns, []) ++ Enum.map(ips, &Lepton.Net.DNS.parse/1)
    search = Map.get(st.iface, :search, []) ++ names
    {:ok, %{st | iface: st.iface |> Map.put(:dns, servers) |> Map.put(:search, search)}}
  end

  defp key(v, k) do
    case Base.decode64(v) do
      {:ok, <<_::binary-32>> = key} -> {:ok, key}
      _ -> {:error, "#{k} isn't a WireGuard key (44 characters of base64)"}
    end
  end

  defp int(v, k, range) do
    case Integer.parse(v) do
      {n, ""} -> if n in range, do: {:ok, n}, else: {:error, "#{k} = #{v}: out of range"}
      _ -> {:error, "#{k} = #{v}: not a number"}
    end
  end

  defp cidrs(v, k, network?) do
    Enum.reduce_while(list(v), {:ok, []}, fn item, {:ok, acc} ->
      case cidr(item, network?) do
        {:ok, c} -> {:cont, {:ok, acc ++ [c]}}
        :error -> {:halt, {:error, "#{k}: #{inspect(item)} isn't an address (as 10.0.0.2/32 or fd00::2/128)"}}
      end
    end)
  end

  @doc false
  # An address and its prefix length; `network?`: the network's address
  # (10.0.0.7/24 -> 10.0.0.0/24, as routes want), else as given (an
  # interface's address).
  def cidr(text, network? \\ true) do
    {addr, len} =
      case String.split(text, "/", parts: 2) do
        [a, l] -> {a, Integer.parse(l)}
        [a] -> {a, nil}
      end

    with ip when ip != nil <- Lepton.Net.DNS.parse(addr),
         max = if(tuple_size(ip) == 4, do: 32, else: 128),
         len = (case len do nil -> {max, ""}; other -> other end),
         {n, ""} when n >= 0 and n <= max <- len do
      {:ok, {if(network?, do: mask(ip, n), else: ip), n}}
    else
      _ -> :error
    end
  end

  defp mask(ip, n) when n in [32, 128], do: ip
  defp mask(ip, n) do
    bits = if tuple_size(ip) == 4, do: 32, else: 128
    <<v::size(^bits)>> = ip_bin(ip)
    import Bitwise
    m = if n == 0, do: 0, else: (1 <<< bits) - (1 <<< (bits - n))
    bin_ip(<<(v &&& m)::size(bits)>>)
  end

  @doc false
  def ip_bin({a, b, c, d}), do: <<a, b, c, d>>
  def ip_bin(ip6) when tuple_size(ip6) == 8, do: for(x <- Tuple.to_list(ip6), into: <<>>, do: <<x::16>>)

  defp bin_ip(<<a, b, c, d>>), do: {a, b, c, d}
  defp bin_ip(<<_::128>> = b), do: List.to_tuple(for(<<x::16 <- b>>, do: x))

  defp endpoint(v) do
    {host, port} =
      case Regex.run(~r/^\[([^\]]+)\]:(\d+)$/, v) || Regex.run(~r/^([^:]+):(\d+)$/, v) do
        [_, h, p] -> {h, String.to_integer(p)}
        _ -> {nil, nil}
      end

    cond do
      host == nil or port not in 1..65535 -> {:error, "Endpoint = #{v}: not HOST:PORT"}
      ip = Lepton.Net.DNS.parse(host) -> {:ok, {ip, port}}
      host =~ ~r/^[A-Za-z0-9.-]+$/ -> {:ok, {host, port}}
      true -> {:error, "Endpoint = #{v}: not HOST:PORT"}
    end
  end

  defp finish(st) do
    i = st.iface

    peers =
      for p <- st.peers do
        %{public_key: p[:public_key], preshared_key: p[:preshared_key], allowed: p[:allowed] || [], endpoint: p[:endpoint], keepalive: p[:keepalive]}
      end

    cond do
      i[:private_key] == nil -> {:error, "no PrivateKey in [Interface]"}
      (i[:addresses] || []) == [] -> {:error, "no Address in [Interface] (the address the VPN gives you)"}
      peers == [] -> {:error, "no [Peer] (the VPN's server)"}
      Enum.any?(peers, &(&1.public_key == nil)) -> {:error, "a [Peer] without its PublicKey"}
      Enum.all?(peers, &(&1.endpoint == nil)) -> {:error, "no Endpoint in [Peer] (the server's address, as vpn.example.com:51820)"}
      true ->
        {:ok,
         %{
           private_key: i.private_key,
           public_key: public_key(i.private_key),
           addresses: i.addresses,
           dns: i[:dns] || [],
           search: i[:search] || [],
           mtu: i[:mtu],
           listen_port: i[:listen_port],
           peers: peers,
           ignored: Enum.uniq(st.ignored)
         }}
    end
  end

  @doc "A WireGuard private key's public key (X25519)."
  def public_key(private) do
    {pub, _} = :crypto.generate_key(:ecdh, :x25519, private)
    pub
  end
end

defmodule Lepton.VPN.WireGuard do
  @moduledoc """
  WireGuard and policy routing over netlink: the interface (rtnetlink
  `RTM_NEWLINK` of kind `wireguard`), its keys and peers (the
  `wireguard` generic netlink family: what `wg set` and `wg show` do),
  addresses, routes in a table of their own, and routing rules (what
  `ip addr`, `ip route` and `ip rule` do).
  """

  import Bitwise

  @af_netlink 16
  @netlink_route 0
  @netlink_generic 16

  @request 1
  @ack 4
  @dump 0x300
  @replace 0x100
  @excl 0x200
  @create 0x400

  @nested 0x8000

  # -- rtnetlink ----------------------------------------------------------------------------

  @doc "Create the WireGuard interface `name`."
  def new_link(name, mtu) do
    body = <<0, 0, 0::little-16, 0::little-signed-32, 0::little-32, 0::little-32>> <> attr(3, name <> <<0>>) <> attr(4, <<mtu::little-32>>) <> nest(18, attr(1, "wireguard"))
    call(@netlink_route, 16, @ack ||| @create ||| @excl, body) |> ok()
  end

  @doc "Remove the interface `name` (and so its routes). `:ok` if it isn't there."
  def del_link(name) do
    case call(@netlink_route, 17, @ack, <<0, 0, 0::little-16, 0::little-signed-32, 0::little-32, 0::little-32>> <> attr(3, name <> <<0>>)) |> ok() do
      {:error, {:netlink, 19}} -> :ok
      other -> other
    end
  end

  @doc "Give interface `name` the address `ip`/`len`."
  def add_address(name, ip, len) do
    idx = Lepton.Net.ifindex(name) || 0
    {fam, flags} = if tuple_size(ip) == 4, do: {2, 0}, else: {10, 0x02}
    raw = Lepton.VPN.ip_bin(ip)
    body = <<fam, len, flags, 0, idx::little-32>> <> attr(2, raw) <> attr(1, raw)

    case call(@netlink_route, 20, @ack ||| @create ||| @replace, body) |> ok() do
      {:error, {:netlink, 17}} -> :ok
      other -> other
    end
  end

  @doc """
  Add or remove (`op`: `:add`, `:del`) a route to `ip`/`len` of family
  `fam`. `opts`: `:oif` (an interface's name), `:table` (else main),
  `unreachable: true` (a route that turns packets away).
  """
  def route(op, fam, ip, len, opts \\ []) do
    table = opts[:table] || 254
    unreachable = opts[:unreachable] == true
    {f, scope} = if fam == :inet, do: {2, if(unreachable, do: 0, else: 253)}, else: {10, 0}
    type = if unreachable, do: 7, else: 1
    table_byte = if table < 256, do: table, else: 0
    dst = if len > 0, do: attr(1, Lepton.VPN.ip_bin(ip)), else: ""

    oif =
      case opts[:oif] do
        nil -> ""
        name -> attr(4, <<(Lepton.Net.ifindex(name) || 0)::little-32>>)
      end

    body = <<f, len, 0, 0, table_byte, 3, scope, type, 0::little-32>> <> dst <> oif <> attr(15, <<table::little-32>>)

    case op do
      :add -> call(@netlink_route, 24, @ack ||| @create ||| @replace, body) |> ok()
      :del -> call(@netlink_route, 25, @ack, body) |> ok() |> gone()
    end
  end

  @doc """
  Add or remove a routing rule of family `fam` at priority `prio`:
  `:suppress` (the main table without its default routes, so local
  networks stay as they are) or `{:unmarked, mark, table}` (everything
  without the tunnel's mark to `table`).
  """
  def rule(op, fam, prio, kind) do
    f = if fam == :inet, do: 2, else: 10

    {table, flags, attrs} =
      case kind do
        :suppress -> {254, 0, attr(14, <<0::little-32>>)}
        # (FIB_RULE_INVERT: not this mark)
        {:unmarked, mark, table} -> {table, 2, attr(10, <<mark::little-32>>) <> attr(16, <<0xFFFFFFFF::little-32>>)}
      end

    table_byte = if table < 256, do: table, else: 0
    # fib_rule_hdr: family dst_len src_len tos table res1 res2 action(to table) flags
    body = <<f, 0, 0, 0, table_byte, 0, 0, 1, flags::little-32>> <> attr(6, <<prio::little-32>>) <> attr(15, <<table::little-32>>) <> attrs

    case op do
      :add ->
        case call(@netlink_route, 32, @ack ||| @create ||| @excl, body) |> ok() do
          {:error, {:netlink, 17}} -> :ok
          other -> other
        end

      :del ->
        call(@netlink_route, 33, @ack, body) |> ok() |> gone()
    end
  end

  @doc "The routing rules of family `fam`: `[%{priority, table, fwmark, invert, suppress}]`."
  def rules(fam) do
    f = if fam == :inet, do: 2, else: 10

    case call(@netlink_route, 34, @dump, <<f, 0, 0, 0, 0, 0, 0, 0, 0::little-32>>) do
      {:ok, msgs} ->
        for {32, <<_f, _d, _s, _t, tbyte, _, _, _action, flags::little-32, rest::binary>>} <- msgs do
          a = Map.new(attrs(rest))
          %{
            priority: u32(a[6]) || 0,
            table: u32(a[15]) || tbyte,
            fwmark: u32(a[10]),
            invert: (flags &&& 2) != 0,
            suppress: u32(a[14])
          }
        end

      err ->
        err
    end
  end

  defp gone({:error, {:netlink, e}}) when e in [2, 3, 19], do: :ok
  defp gone(other), do: other

  # -- the wireguard family ------------------------------------------------------------------

  @doc "The `wireguard` generic netlink family's id."
  def family do
    case :persistent_term.get({__MODULE__, :family}, nil) do
      nil ->
        with {:ok, msgs} <- call(@netlink_generic, 0x10, 0, <<3, 1, 0::16>> <> attr(2, "wireguard" <> <<0>>)),
             [{_, <<_::binary-4, rest::binary>>} | _] <- Enum.reject(msgs, &match?({2, _}, &1)),
             <<id::little-16>> <- Map.new(attrs(rest))[1] do
          :persistent_term.put({__MODULE__, :family}, id)
          {:ok, id}
        else
          {:error, _} = err -> err
          _ -> {:error, {:netlink, 2}}
        end

      id ->
        {:ok, id}
    end
  end

  @doc """
  Set interface `name`'s private key, listening port (nil: any), mark
  (0: none) and peers (replacing any): `[%{public_key, preshared_key,
  endpoint: {ip, port} | nil, keepalive, allowed: [{ip, len}]}]`.
  """
  def set_device(name, private_key, port, mark, peers) do
    peer_attrs =
      for {p, i} <- Enum.with_index(peers), into: <<>> do
        allowed =
          for {{ip, len}, j} <- Enum.with_index(p.allowed), into: <<>> do
            fam = if tuple_size(ip) == 4, do: 2, else: 10
            nest(j, attr(1, <<fam::little-16>>) <> attr(2, Lepton.VPN.ip_bin(ip)) <> attr(3, <<len>>))
          end

        nest(
          i,
          attr(1, p.public_key) <>
            if(p.preshared_key, do: attr(2, p.preshared_key), else: "") <>
            if(p.endpoint, do: attr(4, sockaddr(p.endpoint)), else: "") <>
            if(p.keepalive, do: attr(5, <<p.keepalive::little-16>>), else: "") <>
            attr(3, <<2::little-32>>) <>
            nest(9, allowed)
        )
      end

    body =
      <<1, 1, 0::16>> <>
        attr(2, name <> <<0>>) <>
        attr(3, private_key) <>
        if(port, do: attr(6, <<port::little-16>>), else: "") <>
        attr(7, <<mark::little-32>>) <>
        attr(5, <<1::little-32>>) <>
        nest(8, peer_attrs)

    with {:ok, fam} <- family(), do: call(@netlink_generic, fam, @ack, body) |> ok()
  end

  @doc """
  What interface `name` is doing (as `wg show`): `{:ok, %{public_key,
  listen_port, fwmark, peers: [%{public_key, endpoint, handshake, rx,
  tx}]}}`, `handshake` in Unix seconds or nil.
  """
  def get_device(name) do
    with {:ok, fam} <- family(),
         {:ok, msgs} <- call(@netlink_generic, fam, @dump, <<0, 1, 0::16>> <> attr(2, name <> <<0>>)) do
      parts = for {^fam, <<_::binary-4, rest::binary>>} <- msgs, do: Map.new(attrs(rest), fn {k, v} -> {k, v} end) |> Map.put(:peers, peers(rest))

      case parts do
        [] ->
          {:error, {:netlink, 19}}

        [first | _] ->
          {:ok,
           %{
             public_key: first[4],
             listen_port: (case first[6] do <<p::little-16>> -> p; _ -> nil end),
             fwmark: u32(first[7]),
             peers: Enum.flat_map(parts, & &1.peers)
           }}
      end
    end
  end

  defp peers(rest) do
    case for({8, v} <- attrs(rest), do: v) do
      [list | _] ->
        for {_, peer} <- attrs(list) do
          a = Map.new(attrs(peer))

          %{
            public_key: a[1],
            endpoint: endpoint(a[4]),
            handshake: (case a[6] do <<s::little-signed-64, _::binary>> when s > 0 -> s; _ -> nil end),
            rx: u64(a[7]) || 0,
            tx: u64(a[8]) || 0
          }
        end

      [] ->
        []
    end
  end

  defp endpoint(<<2::little-16, port::16, a, b, c, d, _::binary>>), do: {{a, b, c, d}, port}
  defp endpoint(<<10::little-16, port::16, _flow::32, ip::binary-16, _::binary>>), do: {List.to_tuple(for(<<x::16 <- ip>>, do: x)), port}
  defp endpoint(_), do: nil

  defp sockaddr({ip, port}) when tuple_size(ip) == 4, do: <<2::little-16, port::16>> <> Lepton.VPN.ip_bin(ip) <> <<0::64>>
  defp sockaddr({ip, port}), do: <<10::little-16, port::16, 0::32>> <> Lepton.VPN.ip_bin(ip) <> <<0::32>>

  defp u32(<<n::little-32>>), do: n
  defp u32(_), do: nil
  defp u64(<<n::little-64>>), do: n
  defp u64(_), do: nil

  # -- messages ------------------------------------------------------------------------------

  defp attr(type, data) do
    len = 4 + byte_size(data)
    <<len::little-16, type::little-16>> <> data <> :binary.copy(<<0>>, rem(4 - rem(len, 4), 4))
  end

  defp nest(type, data), do: attr(type ||| @nested, data)

  @doc false
  def attrs(<<len::little-16, type::little-16, rest::binary>>) when len >= 4 and byte_size(rest) >= len - 4 do
    <<data::binary-size(^len - 4), rest::binary>> = rest
    pad = rem(4 - rem(len, 4), 4)
    rest = if byte_size(rest) >= pad, do: binary_part(rest, pad, byte_size(rest) - pad), else: <<>>
    [{type &&& 0x3FFF, data} | attrs(rest)]
  end

  def attrs(_), do: []

  defp ok({:ok, _}), do: :ok
  defp ok(err), do: err

  # One request; its answer's messages (`{type, payload}`), until the
  # ACK, or the end of a dump. `{:error, {:netlink, errno}}` on an error.
  defp call(proto, type, flags, body) do
    with {:ok, sock} <- :socket.open(@af_netlink, :raw, proto) do
      try do
        seq = :erlang.unique_integer([:positive]) &&& 0xFFFFFFFF
        msg = <<16 + byte_size(body)::little-32, type::little-16, (flags ||| @request)::little-16, seq::little-32, 0::little-32>> <> body
        :ok = :socket.send(sock, msg)
        mode =
          cond do
            (flags &&& @dump) == @dump -> :dump
            (flags &&& @ack) != 0 -> :ack
            true -> :one
          end

        collect(sock, seq, mode, [])
      after
        :socket.close(sock)
      end
    end
  end

  # (`mode`: a dump ends with NLMSG_DONE, a request with an ACK; without
  # one asked for, the one reply is all)
  defp collect(sock, seq, mode, acc) do
    case :socket.recv(sock, 65_536, 3000) do
      {:ok, data} ->
        case split(data, seq, acc) do
          {:done, acc} -> {:ok, Enum.reverse(acc)}
          {:error, _} = err -> err
          {:more, [_ | _] = acc} when mode == :one -> {:ok, Enum.reverse(acc)}
          {:more, acc} -> collect(sock, seq, mode, acc)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp split(<<len::little-32, type::little-16, _f::little-16, s::little-32, _pid::little-32, rest::binary>>, seq, acc) when len >= 16 and byte_size(rest) >= len - 16 do
    <<payload::binary-size(^len - 16), rest::binary>> = rest
    pad = rem(4 - rem(len, 4), 4)
    rest = if byte_size(rest) >= pad, do: binary_part(rest, pad, byte_size(rest) - pad), else: <<>>

    cond do
      s != seq -> split(rest, seq, acc)
      # NLMSG_ERROR: 0 is the ACK
      type == 2 ->
        <<err::little-signed-32, _::binary>> = payload
        if err == 0, do: {:done, acc}, else: {:error, {:netlink, -err}}

      # NLMSG_DONE
      type == 3 -> {:done, acc}
      true -> split(rest, seq, [{type, payload} | acc])
    end
  end

  defp split(_, _seq, acc), do: {:more, acc}
end
