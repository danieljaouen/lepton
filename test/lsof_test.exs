defmodule Lepton.LsofTest do
  use ExUnit.Case
  import Lepton.TestHelpers
  alias Lepton.{Lsof, Proc}

  # A Lepton process of `user`'s holding what `open` opens, until the test ends.
  defp holder(cmd, user, open) do
    me = self()

    {pid, beam} =
      Proc.spawn(cmd, [user: user], fn pid ->
        held = open.()
        send(me, {:holding, pid, held})
        Process.sleep(:infinity)
      end)

    assert_receive {:holding, ^pid, held}, 5000
    on_exit(fn -> Process.exit(beam, :kill) end)
    {pid, held}
  end

  test "a file a Lepton process has open: its PID, program and user, through an io server or raw" do
    dir = tmp_dir("lsof")
    file = Path.join(dir, "notes.org")
    raw = Path.join(dir, "raw.log")
    File.write!(file, "* notes\n")
    File.write!(raw, "")
    {pid, _} = holder("tail -f notes.org", "alicel", fn -> {File.open!(file, [:read]), :file.open(raw, [:raw, :append])} end)

    assert {out, 0} = sh("lsof #{file}")
    assert [head, line] = String.split(out, "\n", trim: true)
    assert head =~ ~r/^COMMAND\s+PID\s+USER\s+FD\s+TYPE\s+DEVICE\s+SIZE\/OFF\s+NODE\s+NAME$/
    assert line =~ ~r/^tail\s+#{pid}\s+alicel\s+\d+r\s+REG\s+\d+,\d+\s+8\s+\d+ #{Regex.escape(file)}$/

    # A raw file (as File.stream! and :file.open(_, [:raw]) open them), written: w.
    assert {out, 0} = sh("lsof #{raw}")
    assert out =~ ~r/^tail\s+#{pid}\s+alicel\s+\d+w\s+REG .* #{Regex.escape(raw)}$/m

    # -t: the PIDs only, for kill $(lsof -t FILE); -p, -c, +D, +d select; -a ANDs.
    assert {"#{pid}\n", 0} == sh("lsof -t #{file}")
    assert {out, 0} = sh("lsof -p #{pid}")
    assert out =~ file and out =~ raw
    assert {out, 0} = sh("lsof -c tail +D #{dir} -a")
    assert out =~ file and out =~ raw
    assert {"", 1} = sh("lsof -a -c nosuch +D #{dir}")
    assert {out, 0} = sh("lsof +d #{dir}")
    assert out =~ file
    assert {out, 0} = sh("lsof -u alicel -a +D #{dir}")
    assert out =~ file

    # Closed (as an editor does once it has read it): nothing, status 1.
    closed = Path.join(dir, "closed")
    File.write!(closed, "x")
    assert {"", 1} = sh("lsof #{closed}")
    assert {"", 1} = sh("lsof #{Path.join(dir, "nosuch")}")
  end

  test "without root, only your own processes" do
    dir = tmp_dir("lsof")
    a = Path.join(dir, "a")
    b = Path.join(dir, "b")
    File.write!(a, "")
    File.write!(b, "")
    {pa, _} = holder("le a", "alicel", fn -> File.open!(a) end)
    {pb, _} = holder("le b", "bobl", fn -> File.open!(b) end)

    assert {out, 0} = sh("lsof +D #{dir}", user: "alicel")
    assert out =~ ~r/^le\s+#{pa}\s+alicel/m and not (out =~ "bobl")
    assert {"", 1} = sh("lsof #{b}", user: "alicel")
    assert {out, 0} = sh("lsof +D #{dir}")
    assert out =~ ~r/^le\s+#{pa}\s/m and out =~ ~r/^le\s+#{pb}\s/m
  end

  test "-i: a Lepton process's sockets, by protocol, address and port" do
    {pid, {:ok, listen}} = holder("httpd -p 0", "alicel", fn -> :gen_tcp.listen(0, ip: {127, 0, 0, 1}) end)
    {:ok, port} = :inet.port(listen)

    assert {out, 0} = sh("lsof -i :#{port}")
    assert out =~ ~r/^httpd\s+#{pid}\s+alicel\s+\d+u\s+IPv4\s+.*TCP 127\.0\.0\.1:#{port} \(LISTEN\)$/m
    assert {^out, 0} = sh("lsof -i tcp@127.0.0.1:#{port}")
    assert {^out, 0} = sh("lsof -i4TCP:#{port}")
    assert {"", 1} = sh("lsof -i udp:#{port}")
    assert {"", 1} = sh("lsof -i 6:#{port}")
    assert {"#{pid}\n", 0} == sh("lsof -t -i :#{port}")
    assert {"lsof: unknown network address: :nosuchservice\n", 1} = sh("lsof -i :nosuchservice 2>&1")
  end

  test "options: errors, the ones that change nothing, a missing file" do
    assert {"lsof: -p needs a value\n", 1} = sh("lsof -p 2>&1")
    assert {"lsof: +D needs a directory\n", 1} = sh("lsof +D 2>&1")
    assert {"lsof: status error on /nosuch/file: no such file or directory\n", 1} = sh("lsof /nosuch/file 2>&1")

    # Without the lsof package, an option only it has is an error.
    if Lepton.Apps.Packages.command("lsof") == :error do
      assert {out, 1} = sh("lsof -F 2>&1")
      assert out =~ "lsof: unknown option -F\nusage: lsof"
    end

    dir = tmp_dir("lsof")
    f = Path.join(dir, "f")
    File.write!(f, "")
    {pid, _} = holder("cat", "alicel", fn -> File.open!(f) end)
    assert {"#{pid}\n", 0} == sh("lsof -nPlwt #{f}")
  end

  test "the VM's own descriptors and Linux processes: cwd, txt, numbered, with modes" do
    entries = Lsof.entries()
    me = "k" <> System.pid()
    vm = Enum.filter(entries, &(&1.pid == me))
    assert Enum.any?(vm, &(&1.fd == "cwd" and &1.type == "DIR"))
    assert Enum.any?(vm, &(&1.fd == "txt" and &1.type == "REG"))
    assert Enum.all?(vm, &(&1.command == "beam.smp"))
    assert Enum.all?(entries, &(&1.fd in ["cwd", "txt"] or &1.fd =~ ~r/^\d+[rwu]?$/))
  end

  test "parsing: /proc/net sockets, addresses, -i specs, device numbers, program names" do
    net = tmp_dir("net")

    File.write!(Path.join(net, "tcp"), """
      sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
       0: 00000000:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 1001 1 0000000000000000 100 0 0 10 0
       1: 0100007F:1F90 0100007F:D431 01 00000000:00000000 00:00000000 00000000  1000        0 1002 1 0000000000000000 20 4 30 10 -1
    """)

    File.write!(Path.join(net, "udp6"), """
      sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode ref pointer drops
     1: 00000000000000000000000000000000:14E9 00000000000000000000000000000000:0000 07 00000000:00000000 00:00000000 00000000   100        0 1003 2 0000000000000000 0
    """)

    File.write!(Path.join(net, "unix"), """
    Num       RefCount Protocol Flags    Type St Inode Path
    0000000000000000: 00000002 00000000 00010000 0001 01 1004 /run/dbus/system_bus_socket
    0000000000000000: 00000003 00000000 00000000 0001 03 1005
    """)

    s = Lsof.sockets(net)
    assert %{proto: "TCP", family: 4, local: "*:22", remote: nil, state: "LISTEN"} = s[1001]
    assert %{local: "127.0.0.1:8080", remote: "127.0.0.1:54321", state: "ESTABLISHED"} = s[1002]
    assert %{proto: "UDP", family: 6, local: "*:5353", remote: nil, state: nil} = s[1003]
    assert %{proto: "unix", path: "/run/dbus/system_bus_socket"} = s[1004]
    assert %{proto: "unix", path: ""} = s[1005]
    assert Lsof.describe(s[1002]) == "127.0.0.1:8080->127.0.0.1:54321 (ESTABLISHED)"
    assert Lsof.describe(s[1003]) == "*:5353"

    assert Lsof.address("0000000000000000FFFF00000100007F:0050", 6) == "127.0.0.1:80"
    assert Lsof.address("B80D0120000000000000000001000000:01BB", 6) == "[2001:db8::1]:443"

    assert {:ok, %{family: nil, proto: nil, host: nil, port: nil}} = Lsof.net_spec(nil)
    assert {:ok, %{family: 4, proto: "TCP", host: "127.0.0.1", port: "8080"}} = Lsof.net_spec("4tcp@127.0.0.1:8080")
    assert {:ok, %{family: 6, proto: nil, host: "::1", port: "22"}} = Lsof.net_spec("6@[::1]:ssh")
    assert {:ok, %{proto: "UDP", port: nil}} = Lsof.net_spec("udp")
    assert :error = Lsof.net_spec(":nosuchservice")
    assert :error = Lsof.net_spec("bogus")

    assert Lsof.dev_split(0xFC01) == {252, 1}
    assert Lsof.dev_split(259) == {1, 3}
    assert Lsof.dev_split(0x10301) == {259, 1}

    assert Lsof.command("svc cron") == "svc:cron"
    assert Lsof.command("/usr/bin/tail -f x") == "tail"
    assert Lsof.command("-lsh") == "-lsh"
  end

  test "each process's user: given, inherited, sudo's for a while; kill only your own" do
    me = self()
    {parent, pb} = Proc.spawn("-lsh", [user: "alicel"], fn _ -> Process.sleep(:infinity) end)
    {child, cb} = Proc.spawn("le", [ppid: parent], fn _ -> Process.sleep(:infinity) end)
    {other, ob} = Proc.spawn("le", [user: "bobl"], fn _ -> Process.sleep(:infinity) end)
    on_exit(fn -> Enum.each([pb, cb, ob], &Process.exit(&1, :kill)) end)

    assert Proc.user(parent) == "alicel"
    assert Proc.user(child) == "alicel"
    assert Proc.user(1) == "root"

    # sudo: root's while its command runs, then theirs again
    Proc.as_user(child, "root", fn -> send(me, {:during, Proc.user(child)}) end)
    assert_receive {:during, "root"}
    assert Proc.user(child) == "alicel"

    ref = Process.monitor(ob)
    assert {"kill: (#{other}) - Operation not permitted\n", 1} == sh("kill #{other} 2>&1", user: "alicel")
    assert Process.alive?(ob)
    # pkill passes over what isn't yours
    assert {"", 1} = sh("pkill le", user: "carol")
    assert Process.alive?(ob) and Process.alive?(cb)
    assert {"", 0} = sh("kill #{other}", user: "bobl")
    assert_receive {:DOWN, ^ref, :process, _, _}, 5000
    ref = Process.monitor(cb)
    assert {"", 0} = sh("kill -9 #{child}")
    assert_receive {:DOWN, ^ref, :process, _, :killed}, 5000
  end
end
