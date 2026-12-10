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
      assert {out, 0} = sh("tor check 2>&1")
      assert out =~ "come out of Tor"
      # restarted: the new tor waits for the old one to let go of the port
      # (it used to fail to bind, then come back on its own 5 s later)
      assert {out, 0} = sh("svc restart tor 2>&1")
      assert out =~ "started tor"
      assert Enum.any?(1..120, fn _ -> Tor.listening?() || (Process.sleep(1000) && false) end)
      assert Lepton.Services.status("tor").restarts == 0
      # stopped (as at power-off): the tor program is gone, of itself, soon after
      assert Tor.pids() != []
      assert {_, 0} = sh("svc stop tor")
      assert Tor.await_stopped(10_000) == :ok and Tor.pids() == []
    after
      sh("svc stop tor")
    end
  end
end

defmodule Lepton.TorFirefoxTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Tor.Firefox

  test "Firefox through Tor: its profile sends everything to Tor (names too), never directly, privately" do
    js = Firefox.user_js()
    for line <- [~s|user_pref("network.proxy.type", 1);|, ~s|user_pref("network.proxy.socks", "127.0.0.1");|, ~s|user_pref("network.proxy.socks_port", 9050);|,
                 ~s|user_pref("network.proxy.socks_remote_dns", true);|, ~s|user_pref("network.proxy.failover_direct", false);|,
                 ~s|user_pref("media.peerconnection.enabled", false);|, ~s|user_pref("browser.privatebrowsing.autostart", true);|,
                 ~s|user_pref("privacy.resistFingerprinting", true);|, ~s|user_pref("network.proxy.no_proxies_on", "");|] do
      assert js =~ line
    end

    assert Firefox.profile("/home/a") == "/home/a/.mozilla/lepton-tor"
  end

  test "firefox --tor says what's missing" do
    if Firefox.problem() do
      assert {out, 1} = sh("firefox --tor 2>&1", env: %{"HOME" => tmp_dir("fftor")})
      assert out =~ "firefox --tor: " <> Firefox.problem()
    end
  end
end

defmodule Lepton.TorShutdownTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  # At power-off: the tor program (the tor account's), waited for until it's gone.
  test "await_stopped: the tor account's tor processes, waited for until they've exited" do
    proc = tmp_dir("torproc")
    status = fn name, uid, state -> "Name:\t#{name}\nState:\t#{state}\nUid:\t#{uid}\t#{uid}\t#{uid}\t#{uid}\n" end

    for {pid, text} <- [{"100", status.("tor", 75, "S (sleeping)")}, {"200", status.("tor", 1000, "S (sleeping)")}, {"300", status.("bash", 75, "S (sleeping)")}, {"400", status.("tor", 75, "Z (zombie)")}] do
      File.mkdir_p!(Path.join(proc, pid))
      File.write!(Path.join([proc, pid, "status"]), text)
    end

    File.mkdir_p!(Path.join(proc, "self"))
    assert Lepton.Tor.pids(proc) == ["100"]
    # it exits a moment later: waited for
    spawn(fn -> Process.sleep(300); File.rm_rf!(Path.join(proc, "100")) end)
    t0 = System.monotonic_time(:millisecond)
    assert Lepton.Tor.await_stopped(5_000, proc) == :ok
    assert System.monotonic_time(:millisecond) - t0 in 250..3000
    assert Lepton.Tor.pids(proc) == []
    assert Lepton.Tor.await_stopped(5_000, tmp_dir("torproc-none")) == :ok
  end
end
