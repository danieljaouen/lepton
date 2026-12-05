defmodule Lepton.DNSTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Net.DNS

  setup do
    state = tmp_dir("dnsstate")
    System.put_env("LEPTON_STATE_DIR", state)
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    %{state: state}
  end

  @leases %{
    "wlan0" => %{dns: [{192, 168, 12, 1}], domain: "lan"},
    "eth0" => %{dns: [{10, 0, 2, 3}, {192, 168, 12, 1}], domain: nil}
  }

  test "DHCP's servers (every interface's, once each), or yours; the search domain kept" do
    assert %{servers: [{10, 0, 2, 3}, {192, 168, 12, 1}], source: :dhcp, search: ["lan"]} = cur = DNS.current(@leases)
    assert DNS.resolv_conf(cur) == "search lan\nnameserver 10.0.2.3\nnameserver 192.168.12.1\n"
    assert %{servers: [], source: :dhcp} = DNS.current(%{})

    DNS.set([{1, 1, 1, 1}, {9, 9, 9, 9}], leases: @leases)
    assert File.read!(DNS.file()) == "1.1.1.1\n9.9.9.9\n"
    assert %{servers: [{1, 1, 1, 1}, {9, 9, 9, 9}], source: :custom, search: ["lan"]} = cur = DNS.current(@leases)
    assert DNS.resolv_conf(cur) =~ "search lan\nnameserver 1.1.1.1\nnameserver 9.9.9.9\n"
    # IPv6 too
    assert DNS.parse("2606:4700:4700::1111") == {0x2606, 0x4700, 0x4700, 0, 0, 0, 0, 0x1111}
    assert DNS.format({0x2606, 0x4700, 0x4700, 0, 0, 0, 0, 0x1111}) == "2606:4700:4700::1111"
    assert DNS.parse("one.one.one.one") == nil

    DNS.use_dhcp(leases: @leases)
    refute File.exists?(DNS.file())
    assert DNS.current(@leases).source == :dhcp
  end

  # The resolver's servers replaced, not added to: before, every
  # reconnect added DHCP's again.
  test "apply: /etc/resolv.conf and Erlang's resolver, whose servers it replaces" do
    saved = for o <- [:nameservers, :search, :lookup], do: {o, :inet_db.res_option(o)}
    resolv = Path.join(tmp_dir("dnsresolv"), "resolv.conf")

    try do
      for _ <- 1..2, do: DNS.apply(leases: @leases, resolv: resolv, inet: true)
      assert :inet_db.res_option(:nameservers) == [{{10, 0, 2, 3}, 53}, {{192, 168, 12, 1}, 53}]
      assert :inet_db.res_option(:search) == [~c"lan"]
      assert :inet_db.res_option(:lookup) == [:file, :dns]
      assert File.read!(resolv) == "search lan\nnameserver 10.0.2.3\nnameserver 192.168.12.1\n"

      DNS.set([{1, 1, 1, 1}], leases: @leases, resolv: resolv, inet: true)
      assert :inet_db.res_option(:nameservers) == [{{1, 1, 1, 1}, 53}]
      assert File.read!(resolv) =~ "nameserver 1.1.1.1\n"
      refute File.read!(resolv) =~ "192.168.12.1"
    after
      for {o, v} <- saved, do: :inet_db.res_option(o, v)
    end
  end

  test "the dns command: shows, sets (root), goes back to DHCP's; refuses what isn't an address" do
    assert {out, 0} = sh("dns", user: "root")
    assert out =~ "from DHCP"

    assert {out, 1} = sh("dns set 1.1.1.1 2>&1", user: "alice")
    assert out =~ "permission denied" and out =~ "sudo"
    refute File.exists?(DNS.file())

    assert {out, 0} = sh("dns set 1.1.1.1 2606:4700:4700::1111", user: "root")
    assert out =~ "servers: 1.1.1.1 2606:4700:4700::1111" and out =~ "yours"
    assert File.read!(DNS.file()) == "1.1.1.1\n2606:4700:4700::1111\n"
    assert {out, 0} = sh("dns show", user: "alice")
    assert out =~ "1.1.1.1"

    assert {out, 1} = sh("dns set cloudflare 2>&1", user: "root")
    assert out =~ "not an IP address: cloudflare"
    assert {_, 2} = sh("dns set 2>&1", user: "root")

    assert {out, 0} = sh("dns dhcp", user: "root")
    assert out =~ "from DHCP"
    refute File.exists?(DNS.file())
  end
end
