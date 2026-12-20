defmodule Lepton.VPNTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.VPN
  alias Lepton.VPN.WireGuard, as: WG
  alias Lepton.Photon.WM.Classic

  # RFC 7748's X25519 test vector: Alice's private and public keys.
  @priv Base.decode16!("77076D0A7318A57D3C16C17251B26645DF4C2F87EBC0992AB177FBA51DB92C2A")
  @pub Base.decode16!("8520F0098930A754748B7DDCB43EF75A0DBF3A0D26381AF4EBA4A98EAA9B4E6A")
  @server_pub :crypto.strong_rand_bytes(32)

  setup do
    state = tmp_dir("vpnstate")
    System.put_env("LEPTON_STATE_DIR", state)

    on_exit(fn ->
      System.delete_env("LEPTON_STATE_DIR")
      :persistent_term.erase({VPN, :summary})
    end)

    VPN.refresh()
    :ok
  end

  defp conf(opts \\ []) do
    """
    # From the provider
    [Interface]
    PrivateKey = #{Base.encode64(opts[:priv] || @priv)}
    Address = #{opts[:address] || "10.64.1.2/32, fc00:bbbb::2/128"}
    DNS = #{opts[:dns] || "10.64.0.1, corp.example"}
    PostUp = iptables -I OUTPUT ...

    [Peer]
    PublicKey = #{Base.encode64(opts[:server] || @server_pub)}
    AllowedIPs = #{opts[:allowed] || "0.0.0.0/0, ::/0"}
    Endpoint = #{opts[:endpoint] || "se-sto.example.net:51820"}
    PersistentKeepalive = 25
    """
  end

  test "a provider's WireGuard file: keys, addresses, DNS, the server; what Lepton doesn't do, named" do
    assert {:ok, cfg} = VPN.parse(conf())
    assert cfg.private_key == @priv and cfg.public_key == @pub
    assert cfg.addresses == [{{10, 64, 1, 2}, 32}, {{0xFC00, 0xBBBB, 0, 0, 0, 0, 0, 2}, 128}]
    assert cfg.dns == [{10, 64, 0, 1}] and cfg.search == ["corp.example"]
    assert [%{public_key: @server_pub, endpoint: {"se-sto.example.net", 51820}, keepalive: 25, allowed: [{{0, 0, 0, 0}, 0}, {{0, 0, 0, 0, 0, 0, 0, 0}, 0}]}] = cfg.peers
    assert cfg.ignored == ["PostUp"]
    assert VPN.full(cfg) == [:inet, :inet6]

    # Only some networks; an address as the endpoint; a network's address, not a host's
    assert {:ok, cfg} = VPN.parse(conf(allowed: "10.20.0.7/16", endpoint: "[2001:db8::1]:443", dns: "9.9.9.9"))
    assert [%{allowed: [{{10, 20, 0, 0}, 16}], endpoint: {{0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}, 443}}] = cfg.peers
    assert VPN.full(cfg) == []
    # (an interface's address keeps its host part)
    assert {:ok, %{addresses: [{{10, 0, 0, 7}, 24}]}} = VPN.parse(conf(address: "10.0.0.7/24"))

    assert {:error, "line 3: PrivateKey isn't a WireGuard key" <> _} = VPN.parse(String.replace(conf(), Base.encode64(@priv), "nope"))
    assert {:error, "no [Peer]" <> _} = VPN.parse(conf() |> String.split("[Peer]") |> hd())
    assert {:error, "line 1: PrivateKey is outside a section" <> _} = VPN.parse("PrivateKey = x\n")
    assert {:error, "line 6: not \"Key = value\"" <> _} = VPN.parse(String.replace(conf(), "PostUp = ", "PostUp "))
    assert {:error, "no Endpoint" <> _} = VPN.parse(String.replace(conf(), ~r/Endpoint = .*\n/, ""))
    assert {:error, "Endpoint = nowhere: not HOST:PORT"} = conf(endpoint: "nowhere") |> VPN.parse() |> then(fn {:error, e} -> {:error, String.replace(e, ~r/^line \d+: /, "")} end)
  end

  test "saved VPNs: root's only, named after their files; the chosen one; forgotten" do
    assert VPN.name_for("/home/alice/Downloads/mullvad se-sto 1.conf") == "mullvad-se-sto-1"
    assert {:ok, _} = VPN.add("home", conf())
    assert {:error, "\"../x\" can't be a VPN's name" <> _} = VPN.add("../x", conf())
    assert {:error, "no PrivateKey" <> _} = VPN.add("bad", "[Interface]\n")
    assert VPN.saved() == ["home"]
    assert File.stat!(VPN.path("home")).mode |> Bitwise.band(0o777) == 0o600
    assert File.stat!(VPN.dir()).mode |> Bitwise.band(0o777) == 0o700
    assert VPN.summary() == %{saved: ["home"], active: nil, connected: nil}
    assert {:error, "no VPN named \"work\"" <> _} = VPN.read("work")

    assert VPN.remove("home") == :ok
    assert VPN.saved() == [] and VPN.summary().saved == []
  end

  test "while a VPN is up, its DNS servers are the system's; after, DHCP's (or yours) again" do
    leases = %{"eth0" => %{dns: [{10, 0, 2, 3}], domain: "lan"}}
    :persistent_term.put({VPN, :up}, %{name: "home", dns: [{10, 64, 0, 1}], search: ["corp.example"], full: [:inet]})

    try do
      assert %{servers: [{10, 64, 0, 1}], source: :vpn, search: ["corp.example", "lan"]} = cur = Lepton.Net.DNS.current(leases)
      assert Lepton.Net.DNS.resolv_conf(cur) =~ "# Lepton: the VPN's servers"
      assert VPN.dns() == %{servers: [{10, 64, 0, 1}], search: ["corp.example"]}
      assert {out, 0} = sh("dns")
      assert out =~ "10.64.0.1" and out =~ "the VPN's, while it's up"
    after
      :persistent_term.erase({VPN, :up})
    end

    assert Lepton.Net.DNS.current(leases).source == :dhcp
    assert VPN.dns() == nil
  end

  test "the vpn command: status and list for anyone; add, up, down and remove for root" do
    dir = tmp_dir("vpnfiles")
    file = Path.join(dir, "se-sto.conf")
    File.write!(file, conf())

    assert {out, 0} = sh("vpn", user: "alice")
    assert out =~ "No VPN: connections go directly" and out =~ "No saved VPNs"

    for cmd <- ["add #{file}", "up se-sto", "down", "remove se-sto"] do
      assert {out, 1} = sh("vpn #{cmd} 2>&1", user: "alice")
      assert out =~ "permission denied" and out =~ "sudo"
    end

    assert {out, 0} = sh("vpn add #{file}")
    assert out =~ "Saved se-sto: through se-sto.example.net:51820, for every connection."
    assert out =~ "Not used: PostUp"
    assert {out, 0} = sh("vpn add work -", stdin: elem(StringIO.open(conf(allowed: "10.20.0.0/16")), 1))
    assert out =~ "Saved work: through se-sto.example.net:51820, for 10.20.0.0/16."
    assert {"se-sto\nwork\n", 0} = sh("vpn list", user: "alice")
    assert {out, 0} = sh("vpn")
    assert out =~ "Saved: se-sto, work"

    assert {out, 1} = sh("vpn up nowhere 2>&1")
    assert out =~ "no VPN named \"nowhere\""
    assert {out, 0} = sh("vpn down")
    assert out =~ "No VPN was connected."
    assert {out, 0} = sh("vpn remove work")
    assert out =~ "Removed work."
    assert {_, 2} = sh("vpn frobnicate 2>&1")
    assert VPN.saved() == ["se-sto"]
  end

  test "the Wi-Fi applet lists the saved VPNs: click one to connect it, the connected one to disconnect; Add VPN..." do
    key = {Lepton.Wifi, :summary}
    wifi = Process.whereis(Lepton.Wifi)
    if wifi, do: :sys.suspend(wifi)

    on_exit(fn ->
      :persistent_term.erase(key)
      if wifi && Process.alive?(wifi), do: :sys.resume(wifi)
    end)

    # (no Wi-Fi hardware: the icon is there for the VPNs alone)
    :persistent_term.put(key, %{iface: nil, state: nil, ssid: nil, ip: nil, signal: nil, networks: [], scanning: false, saved: []})
    s = Classic.init(1024, 768, [{0, 0, 1024, 768}])
    assert Classic.tray(s).wifi == nil

    {:ok, _} = VPN.add("home", conf())
    {:ok, _} = VPN.add("work", conf())
    tray = Classic.tray(s)
    assert tray.wifi != nil
    assert {:handled, %{wifi: true} = s, []} = Classic.click(s, [], {tray.wifi + 4, 760}, 0x110, false)
    assert {_below, [_taskbar, _popup]} = Classic.layers(s, [])

    center = fn {x, y, w, h} -> {x + div(w, 2), y + div(h, 2)} end
    %{vpns: [{"home", home}, {"work", _}], add_vpn: add} = Classic.wifi_layout(s)
    assert {:handled, %{wifi: false}, [{:spawn, opts}]} = Classic.click(s, [], center.(home), 0x110, false)
    assert opts[:vpn] == ["up", "home"]
    assert {:handled, _, [{:spawn, opts}]} = Classic.click(s, [], center.(add), 0x110, false)
    assert opts[:vpn] == ["add", "--up"]

    # Connected: its row disconnects
    :persistent_term.put({VPN, :summary}, %{VPN.summary() | connected: "home", active: "home"})
    assert {_below, [_taskbar, _popup]} = Classic.layers(s, [])
    assert {:handled, _, [{:spawn, opts}]} = Classic.click(s, [], center.(home), 0x110, false)
    assert opts[:vpn] == ["down"]

    # The terminal's command: with sudo, but not for root
    assert Lepton.Commands.Desktop.vpn_command(["up", "home"], false) =~ ~r/^sudo vpn up home && /
    assert Lepton.Commands.Desktop.vpn_command(["down"], true) =~ ~r/^vpn down && /
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100); eventually(fun, tries - 1)
    end
  end

  # Two WireGuard interfaces: a "server" on 127.0.0.1, and the VPN to it,
  # for every connection. Traffic to anywhere goes into the tunnel (the
  # server receives it, decrypted), the rules come and go, and DNS is the
  # VPN's while it's up.
  @tag :native
  test "a real tunnel: every connection through it, by the routing rules; the server answers; down removes it all" do
    server_priv = :crypto.strong_rand_bytes(32)
    server_pub = VPN.public_key(server_priv)
    port = 40_000 + :rand.uniform(10_000)

    :ok = Lepton.Kmod.modprobe("wireguard")
    WG.del_link("wgtest1")
    :ok = WG.new_link("wgtest1", 1420)
    on_exit(fn -> WG.del_link("wgtest1"); VPN.down() end)
    :ok = WG.set_device("wgtest1", server_priv, port, 0, [%{public_key: @pub, preshared_key: nil, endpoint: nil, keepalive: nil, allowed: [{{10, 99, 0, 2}, 32}]}])
    :ok = WG.add_address("wgtest1", {10, 99, 0, 1}, 24)
    :ok = Lepton.Net.Netlink.link_up("wgtest1")

    {:ok, _} = VPN.add("test", conf(server: server_pub, address: "10.99.0.2/32", allowed: "0.0.0.0/0", endpoint: "127.0.0.1:#{port}", dns: "10.99.0.1"))
    assert VPN.up("test") == :ok
    assert VPN.connected() == "test" and VPN.active() == "test"
    assert File.read!(Path.join(VPN.dir(), "active")) == "test\n"

    rules = WG.rules(:inet)
    assert Enum.any?(rules, &match?(%{priority: 32_761, table: 51_820, fwmark: 51_820, invert: true}, &1))
    assert Enum.any?(rules, &match?(%{priority: 32_760, table: 254, suppress: 0}, &1))
    # (IPv6, which this VPN doesn't carry, turned away by the same rules)
    assert Enum.any?(WG.rules(:inet6), &match?(%{priority: 32_761, table: 51_820}, &1))
    assert Lepton.Net.DNS.current().source == :vpn

    # Anywhere: through the tunnel, so the server receives it
    {:ok, sock} = :gen_udp.open(0)
    :gen_udp.send(sock, {192, 0, 2, 1}, 9, "hello")
    :gen_udp.close(sock)

    assert eventually(fn -> match?(%{peers: [%{handshake: h}]} when h != nil, VPN.status()) end)
    assert {:ok, %{peers: [%{rx: rx}]}} = WG.get_device("wgtest1")
    assert rx > 0
    assert {out, 0} = sh("vpn")
    assert out =~ "Connected to test: every IPv4 connection (IPv6 turned away" and out =~ "server 127.0.0.1:#{port}: last handshake"

    assert VPN.down() == :ok
    assert VPN.connected() == nil and VPN.active() == nil
    refute File.exists?("/sys/class/net/vpn0")
    refute Enum.any?(WG.rules(:inet) ++ WG.rules(:inet6), &(&1.priority in [32_760, 32_761]))
    assert Lepton.Net.DNS.current().source != :vpn
  end
end
