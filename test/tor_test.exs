defmodule Lepton.TorTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Tor

  test "the torrc: SOCKS on this machine only, the log to the service's; written once" do
    rc = Tor.default_torrc()
    assert rc =~ "SocksPort 127.0.0.1:9050" and rc =~ "Log notice stdout" and rc =~ "DataDirectory #{Tor.data_dir()}"
    refute rc =~ ~r/^\s*(RunAsDaemon|User)\b/m
    # Libera.Chat's onion, by the name its guide uses (palladium.libera.chat)
    assert rc =~ "MapAddress palladium.libera.chat libera75jm6of4wxpxt4aynol3xjmbtxgfyjpu34ss4d7r7q2v5zrpyd.onion"
    assert Tor.proxy_url() == "socks5h://127.0.0.1:9050"
  end

  test "how far it got, from its log" do
    log = Path.join(tmp_dir("torlog"), "tor.log")
    File.write!(log, "[notice] Bootstrapped 0% (starting): Starting\n[notice] Bootstrapped 45% (requesting_descriptors): Asking for relay descriptors\n")
    assert Tor.bootstrap(log) == {45, "Asking for relay descriptors"}
    File.write!(log, "x\n[notice] Bootstrapped 100% (done): Done\n", [:append])
    assert Tor.bootstrap(log) == {100, "Done"}
    assert Tor.bootstrap(Path.join(tmp_dir("torlog2"), "none")) == nil
  end

  test "the tor account: a system one (in /etc/passwd's list, not a person)" do
    assert %{uid: 75, gid: 75, name: "tor"} = Tor.user()
    refute Enum.any?(Lepton.Users.list(), &(&1.name == "tor"))
  end

  test "tor without Tor installed says how; setup and server are root's" do
    unless Tor.installed?() do
      assert {out, 1} = sh("tor status")
      assert out =~ "sudo tor setup" and out =~ "off until you start it"
    end

    assert {out, s} = sh("tor setup 2>&1", user: "nobody-tor-test")
    assert s != 0 and out =~ ~r/denied|permission/i
    assert {_, 2} = sh("tor frob 2>&1")
  end

  # Inside Lepton, on the network: installed, off; started, it connects
  # and traffic through it comes out of Tor.
  @tag :native
  @tag :network
  @tag timeout: 900_000
  test "Tor: installs off, starts as the tor account, and carries traffic" do
    assert {out, 0} = sh("tor setup")
    assert out =~ "is installed, and off"
    refute Tor.listening?()
    refute Lepton.Services.enabled?("tor")
    assert {out, 0} = sh("tor status")
    assert out =~ "off" and out =~ "not started at boot"

    try do
      assert {_, 0} = sh("svc start tor")
      assert Enum.any?(1..600, fn _ -> match?({100, _}, Tor.bootstrap()) || (Process.sleep(1000) && false) end)
      # not root: the tor account
      [pid | _] = for p <- File.ls!("/proc"), p =~ ~r/^\d+$/, (File.read("/proc/#{p}/comm") |> elem(1) |> to_string() |> String.trim()) == "tor", do: p
      assert File.read!("/proc/#{pid}/status") =~ ~r/Uid:\s+75\s/
      assert {out, 0} = sh("tor check")
      assert out =~ "come out of Tor"
    after
      sh("svc stop tor")
    end
  end
end
