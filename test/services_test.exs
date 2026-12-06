defmodule Lepton.ServicesTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Services
  alias Lepton.Services.Unit

  setup do
    state = tmp_dir("svc-state")
    units = tmp_dir("svc-units")
    System.put_env("LEPTON_STATE_DIR", state)
    System.put_env("LEPTON_SERVICE_PATH", units)

    on_exit(fn ->
      for %{name: n, state: s} <- Services.list(), s != :inactive, do: Services.stop(n)
      System.delete_env("LEPTON_STATE_DIR")
      System.delete_env("LEPTON_SERVICE_PATH")
    end)

    %{units: units}
  end

  defp unit(units, name, body), do: File.write!(Path.join(units, name <> ".service"), body)

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(30); eventually(fun, tries - 1)
    end
  end

  defp running?(fragment), do: Enum.any?(Lepton.Proc.list(), &String.contains?(&1.cmd, fragment))

  test "unit files: systemd syntax, defaults and errors" do
    text = """
    # comment
    [Unit]
    Description=Demo
    [Service]
    ExecStart=echo a \\
      b
    Restart=always
    RestartSec=2s
    Environment=A=1 "B=two words"
    Environment=C=3
    Type=simple
    """

    assert {:ok, u} = Unit.parse("demo", "/x/demo.service", text)
    assert u.description == "Demo"
    assert u.exec_start =~ ~r/^echo a\s+b$/
    assert {u.restart, u.restart_sec, u.timeout_stop_sec} == {"always", 2.0, 5.0}
    assert u.environment == %{"A" => "1", "B" => "two words", "C" => "3"}
    assert u.ignored == ["Service.Type"]

    assert {:error, "d.service: ExecStart= is required"} = Unit.parse("d", "/x/d.service", "[Unit]\nDescription=x\n")
    assert {:error, "d.service:2: Restart= must be" <> _} = Unit.parse("d", "/x/d.service", "[Service]\nRestart=sometimes\n")
    assert {:error, "invalid service name" <> _} = Unit.load("../etc/passwd")
  end

  # A web app as www-data, as behind nginx elsewhere: Lepton's shell runs
  # the command as the account (its rights, HOME, USER).
  test "User=: the service runs as that account; an unknown one fails, saying so", %{units: units} do
    assert {:ok, %{user: "www-data"}} = Unit.parse("w", "/x/w.service", "[Service]\nExecStart=true\nUser=www-data\n")
    assert {:error, "w.service:2: User= is empty"} = Unit.parse("w", "/x/w.service", "[Service]\nUser=\nExecStart=true\n")
    assert %{uid: 82, gid: 82, home: "/var/www"} = Lepton.Users.lookup("www-data")
    assert Lepton.Users.get("www-data") == nil

    unit(units, "webapp", "[Service]\nExecStart=echo as $USER in $HOME at $(pwd); whoami; echo x > /etc/lepton-svc-test || echo refused\nUser=www-data\n")
    {:ok, _} = Services.start("webapp")
    assert eventually(fn -> Services.status("webapp").state == :inactive end)
    logs = Enum.join(Services.logs("webapp", 20), "\n")
    assert logs =~ "as www-data in /var/www at /var/www"
    assert logs =~ ~r/webapp\[\d+\]: www-data$/m
    assert logs =~ "refused"
    refute File.exists?("/etc/lepton-svc-test")
    assert {out, _} = sh("svc status webapp")
    assert out =~ "User: www-data"

    unit(units, "nobody", "[Service]\nExecStart=echo never\nUser=no-such-account\n")
    {:ok, _} = Services.start("nobody")
    assert eventually(fn -> Services.status("nobody").state == :failed end)
    assert Enum.any?(Services.logs("nobody", 10), &(&1 =~ "User=no-such-account: no such account"))
    refute Enum.any?(Services.logs("nobody", 10), &(&1 =~ ~r/nobody\[\d+\]: never/))
  end

  # A WorkingDirectory that's gone (/srv/myapp, before /srv was kept at
  # boot): said once, failed, not restarted over and over.
  test "WorkingDirectory missing: the service fails, saying so, and isn't restarted", %{units: units} do
    unit(units, "nodir", "[Service]\nExecStart=echo never\nWorkingDirectory=/nonexistent/myapp\nRestart=always\nRestartSec=0.1\n")
    {:ok, _} = Services.start("nodir")
    assert eventually(fn -> Services.status("nodir").state == :failed end)
    Process.sleep(500)
    assert %{state: :failed, restarts: 0} = Services.status("nodir")
    logs = Services.logs("nodir", 20)
    assert Enum.count(logs, &(&1 =~ "WorkingDirectory=/nonexistent/myapp: no such directory")) == 1
    assert Enum.any?(logs, &(&1 =~ "nodir failed: its WorkingDirectory, /nonexistent/myapp, doesn't exist (not restarting)"))
    refute Enum.any?(logs, &(&1 =~ ~r/nodir\[\d+\]: never/))
  end

  test "start, status, logs, stop - the whole process tree goes", %{units: units} do
    unit(units, "ticker", "[Unit]\nDescription=Ticks\n[Service]\nExecStart=i=0; while true; do echo tick $i; i=$((i+1)); sleep 0.05; done | cat\nEnvironment=X=1\n")

    assert {"● started ticker (PID " <> _, 0} = sh("svc start ticker")
    assert eventually(fn -> Enum.count(Services.logs("ticker", 100), &(&1 =~ "ticker[")) >= 3 end)
    assert %{state: :active, pid: pid} = Services.status("ticker")
    assert {out, 0} = sh("svc status ticker")
    # (its latest log lines: "tick 0" may have scrolled out already where the CPU is emulated)
    assert out =~ "Active: active" and out =~ ~r/ticker\[\d+\]: tick \d+/
    assert {"active\n", 0} = sh("svc is-active ticker")
    assert {"ticker is already running\n", 0} = sh("svc start ticker")
    assert running?("sleep 0.05") or running?("cat")
    # In ps, the service's own process is `svc NAME`, its command a child of it: not two alike.
    assert Lepton.Proc.lookup(pid).cmd == "svc ticker"
    {ps, 0} = sh("ps auxw")
    assert ps =~ ~r/^\s*#{pid}\s+1\s.*svc ticker$/m

    assert {"stopped ticker\n", 0} = sh("svc stop ticker")
    assert %{state: :inactive, result: :stopped} = Services.status("ticker")
    refute Lepton.Proc.lookup(pid)
    assert eventually(fn -> not running?("sleep 0.05") end)
    assert {"inactive\n", 3} = sh("svc is-active ticker")
    assert Enum.any?(Services.logs("ticker", 5), &(&1 =~ "svc: Stopped ticker."))
  end

  test "failures restart until the start limit; clean exits don't", %{units: units} do
    unit(units, "flaky", "[Service]\nExecStart=echo boom; exit 3\nRestart=on-failure\nRestartSec=0.05\n")
    {:ok, _} = Services.start("flaky")
    assert eventually(fn -> Services.status("flaky").state == :failed end)
    assert %{result: {:exited, 3}, restarts: 4} = Services.status("flaky")
    assert Enum.any?(Services.logs("flaky", 3), &(&1 =~ "start limit hit"))

    unit(units, "oneshot", "[Service]\nExecStart=echo done\nRestart=on-failure\n")
    {:ok, _} = Services.start("oneshot")
    assert eventually(fn -> Services.status("oneshot").state == :inactive end)
    assert %{result: {:exited, 0}, restarts: 0} = Services.status("oneshot")

    unit(units, "crash", "[Service]\nExecStart=exit 1\n")
    assert {out, 1} = sh("svc start crash")
    assert out =~ "crash exited with status 1"
    assert %{state: :failed} = Services.status("crash")

    # A manual start clears the failure and the start limit.
    unit(units, "flaky", "[Service]\nExecStart=sleep 5\n")
    assert {:ok, _} = Services.start("flaky")
    assert %{state: :active, restarts: 4} = Services.status("flaky")
  end

  test "logs -f follows new lines", %{units: units} do
    unit(units, "chatty", "[Service]\nExecStart=while true; do echo chat; sleep 0.05; done\n")
    {:ok, _} = Services.start("chatty")
    :ok = Services.follow("chatty")
    assert_receive {:svc_log, line}, 2000
    assert line =~ "chatty["
  end

  # systemd's ordering: a service run through Docker (cloudflared) waits
  # for Docker at boot, instead of failing until its start limit.
  test "order: After=, Requires=, Wants= and network-online.target", %{units: units} do
    assert {:ok, u} = Unit.parse("t", "/x/t.service", "[Unit]\nAfter=docker.service network-online.target\nAfter=docker.service x.service\nRequires=docker.service\nWants=x\n[Service]\nExecStart=true\n")
    assert {u.after, u.requires, u.wants, u.ignored} == {["docker", "network-online.target", "x"], ["docker"], ["x"], []}

    assert {:ok, %{after: ["docker"]}} = Unit.parse("cloudflared", "/x/c.service", "[Service]\nExecStart=docker run --rm cloudflare/cloudflared tunnel run\n")
    assert {:ok, %{after: []}} = Unit.parse("docker", "/x/docker.service", "[Service]\nExecStart=dockerd server\n")

    sleeper = "[Service]\nExecStart=sleep 30\n"
    unit(units, "base", sleeper)
    unit(units, "app", "[Unit]\nAfter=base.service\n" <> sleeper)
    fast = [timeout: 5000, poll: 20]

    # Waits for what it's after, while that is being started (at boot: enabled)...
    task = Task.async(fn -> Services.start_ordered("app", [starting: MapSet.new(["base", "app"])] ++ fast) end)
    Process.sleep(300)
    assert %{state: :inactive} = Services.status("app")
    assert Enum.any?(Services.logs("app", 5), &(&1 =~ "svc: waiting for base"))
    {:ok, _} = Services.start("base")
    assert {:ok, pid} = Task.await(task)
    assert is_pid(pid) or is_integer(pid)
    assert %{state: :active} = Services.status("app")

    # ... and stops with what it requires; a restart of that starts it again.
    unit(units, "app", "[Unit]\nAfter=base.service\nRequires=base.service\n" <> sleeper)
    assert {_, 0} = sh("svc status app") |> tap(fn {out, _} -> assert out =~ "Requires: base" end)
    assert {out, 0} = sh("svc restart base")
    assert out =~ "started base" and out =~ "started app"
    assert {_, 0} = sh("svc stop base")
    assert %{state: :inactive} = Services.status("app")

    # Requires= starts it first; one that can't start (or fails) means no start.
    assert {:ok, _} = Services.start_ordered("app", fast)
    assert %{state: :active} = Services.status("base")
    Services.stop("base")
    unit(units, "needy", "[Unit]\nRequires=nosuch\n" <> sleeper)
    assert {:error, "not started: nosuch, which it requires, didn't start"} = Services.start_ordered("needy", fast)
    unit(units, "broken", "[Service]\nExecStart=true\nWorkingDirectory=/nonexistent/x\n")
    unit(units, "needy", "[Unit]\nAfter=broken.service\nRequires=broken.service\n" <> sleeper)
    assert {:error, "not started: broken, which it requires, failed"} = Services.start_ordered("needy", fast)
    assert {out, 1} = sh("svc start needy 2>&1")
    assert out =~ "not started: broken"
    # (only After=: it starts anyway, as with a wait that runs out)
    unit(units, "patient", "[Unit]\nAfter=broken.service late.service\nWants=broken\n" <> sleeper)
    unit(units, "late", sleeper)
    assert {:ok, _} = Services.start_ordered("patient", [starting: MapSet.new(["late"]), timeout: 200, poll: 20])
    assert Enum.any?(Services.logs("patient", 10), &(&1 =~ "late isn't up after 0s; starting anyway"))

    # The network: until it has an address.
    {:ok, net} = Agent.start_link(fn -> false end)
    unit(units, "online", "[Unit]\nAfter=network-online.target\n" <> sleeper)
    task = Task.async(fn -> Services.start_ordered("online", [network?: fn -> Agent.get(net, & &1) end] ++ fast) end)
    Process.sleep(200)
    assert %{state: :inactive} = Services.status("online")
    Agent.update(net, fn _ -> true end)
    assert {:ok, _} = Task.await(task)
    assert Enum.any?(Services.logs("online", 5), &(&1 =~ "svc: waiting for the network"))
  end

  test "svc new, cat, enable, boot and disable", %{units: units} do
    assert {out, 0} = sh("svc new greeter 'echo hi; sleep 30'")
    assert out =~ "created"
    assert File.read!(Path.join(units, "greeter.service")) =~ "ExecStart=echo hi; sleep 30"
    assert {out, 0} = sh("svc cat greeter")
    assert out =~ "Restart=on-failure"
    assert {_, 1} = sh("svc new greeter 'true'")

    assert {"enabled greeter (starts at boot)\n", 0} = sh("svc enable greeter")
    assert {"enabled\n", 0} = sh("svc is-enabled greeter")
    :ok = Services.boot()
    assert %{state: :active} = Services.status("greeter")
    assert eventually(fn -> Enum.any?(Services.logs("greeter", 5), &(&1 =~ "greeter[")) end)
    assert {out, 0} = sh("journalctl -u greeter -n 5")
    assert out =~ ": hi"

    assert {_, 0} = sh("svc disable --now greeter")
    assert %{state: :inactive, enabled: false} = Services.status("greeter")
    assert {_, 1} = sh("svc enable nosuch")
  end

  test "httpd serves files as a service and frees its port when stopped", %{units: units} do
    pub = tmp_dir("pub")
    File.write!(Path.join(pub, "index.html"), "hello from svc\n")
    port = 20_000 + :rand.uniform(20_000)
    unit(units, "web", "[Service]\nExecStart=httpd -p #{port} #{pub}\n")

    assert {_, 0} = sh("svc start web")
    assert {"hello from svc\n", 0} = sh("curl -s http://127.0.0.1:#{port}/")
    assert {_, 0} = sh("svc restart web")
    assert {"hello from svc\n", 0} = sh("curl -s http://127.0.0.1:#{port}/")
    assert {_, 0} = sh("svc stop web")
    # (closed: at once on a fast machine, a moment later on an emulated one)
    assert Enum.any?(1..30, fn _ ->
             case :gen_tcp.connect(~c"127.0.0.1", port, [], 500) do
               {:error, _} -> true
               {:ok, s} -> :gen_tcp.close(s); Process.sleep(100); false
             end
           end)
  end

  # A native program that takes a second to exit when told to (as tor does,
  # holding its port meanwhile): svc stop waits for it, so svc restart's
  # start finds it gone; a restart after a crash waits for it too.
  test "stop and restart wait for the service's native programs to exit", %{units: units} do
    if File.exists?("/bin/busybox") do
      marker = "svc-drain-#{System.unique_integer([:positive])}"
      script = Path.join(tmp_dir("svcdrain"), "slow.sh")
      File.write!(script, ": #{marker}; trap '/bin/busybox sleep 1; exit 0' TERM; while :; do /bin/busybox sleep 0.1; done\n")
      # (run as an ELF program by path is: through Lepton.Commands.System.run_native)
      exs = Path.join(Path.dirname(script), "slow.exs")
      File.write!(exs, "Lepton.Commands.System.run_native(\"/bin/busybox\", [\"sh\", #{inspect(script)}], ctx)\n")
      unit(units, "slow", "[Service]\nExecStart=#{exs}\n")
      running = fn -> for(p <- File.ls!("/proc"), p =~ ~r/^\d+$/, {:ok, c} <- [File.read("/proc/#{p}/cmdline")], String.contains?(c, script), Lepton.Sys.os_alive?(String.to_integer(p)), do: p) end

      {:ok, _} = Services.start("slow")
      assert eventually(fn -> running.() != [] end)
      assert Lepton.Proc.natives(Services.status("slow").pid) != []
      t = System.monotonic_time(:millisecond)
      assert :ok = Services.stop("slow")
      assert System.monotonic_time(:millisecond) - t >= 900
      assert running.() == []

      # svc restart: stopped (gone), then started again
      {:ok, _} = Services.start("slow")
      assert eventually(fn -> running.() != [] end)
      [old] = running.()
      assert {out, 0} = sh("svc restart slow")
      assert out =~ "started slow"
      assert eventually(fn -> match?([p] when p != old, running.()) end)
      Services.stop("slow")
    end
  end

  test "stop_all stops every service (power-off)", %{units: units} do
    unit(units, "a", "[Service]\nExecStart=sleep 30\n")
    unit(units, "b", "[Service]\nExecStart=sleep 30\nRestart=always\n")
    {:ok, _} = Services.start("a")
    {:ok, _} = Services.start("b")
    :ok = Services.stop_all()
    assert %{state: :inactive} = Services.status("a")
    assert %{state: :inactive} = Services.status("b")
  end
end
