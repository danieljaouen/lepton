defmodule Lepton.FirewallTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Firewall
  alias Lepton.Firewall.Nft

  setup do
    System.put_env("LEPTON_STATE_DIR", tmp_dir("fwstate"))
    on_exit(fn -> System.delete_env("LEPTON_STATE_DIR") end)
    :ok
  end

  test "ports: a number (TCP), /udp, a range; what isn't one" do
    assert Firewall.parse("80") == {:ok, {:tcp, 80, 80}}
    assert Firewall.parse("443/TCP") == {:ok, {:tcp, 443, 443}}
    assert Firewall.parse("53/udp") == {:ok, {:udp, 53, 53}}
    assert Firewall.parse("6881-6889") == {:ok, {:tcp, 6881, 6889}}
    assert Firewall.parse("6881-6889/udp") == {:ok, {:udp, 6881, 6889}}
    assert {:error, "0: a port is" <> _} = Firewall.parse("0")
    assert {:error, "70000: a port is" <> _} = Firewall.parse("70000")
    assert {:error, "90-80: the range ends" <> _} = Firewall.parse("90-80")
    assert {:error, "http: not a port" <> _} = Firewall.parse("http")
    assert {:error, _} = Firewall.parse("80/sctp")
    assert Firewall.format({:udp, 6881, 6889}) == "6881-6889/udp" and Firewall.format({:tcp, 22, 22}) == "22/tcp"
    assert Firewall.covers?([{:udp, 6881, 6889}], :udp, 6885)
    refute Firewall.covers?([{:udp, 6881, 6889}], :tcp, 6885)
  end

  test "the ports allowed: SSH at first, then the file's, kept in order" do
    assert Firewall.allowed() == [{:tcp, 22, 22}]
    assert {:ok, [{:tcp, 80, 80}, {:udp, 6881, 6889}], [{:tcp, 22, 22}]} = Firewall.allow([{:tcp, 80, 80}, {:udp, 6881, 6889}, {:tcp, 22, 22}])
    assert Firewall.allowed() == [{:tcp, 22, 22}, {:tcp, 80, 80}, {:udp, 6881, 6889}]
    assert File.read!(Firewall.path()) =~ ~r/^# .*\n# .*\n22\/tcp\n80\/tcp\n6881-6889\/udp\n$/
    assert {:ok, [{:tcp, 22, 22}], [{:tcp, 443, 443}]} = Firewall.deny([{:tcp, 22, 22}, {:tcp, 443, 443}])
    assert Firewall.allowed() == [{:tcp, 80, 80}, {:udp, 6881, 6889}]
    # (lines it can't read are left out)
    File.write!(Firewall.path(), "# mine\n\n8080\nnonsense\n 53/udp \n")
    assert Firewall.allowed() == [{:tcp, 8080, 8080}, {:udp, 53, 53}]
  end

  test "the rules: what always comes in, then the ports allowed, as nft shows them" do
    text = Firewall.ruleset_text([{:udp, 6881, 6889}, {:tcp, 22, 22}])

    assert text == """
           table inet lepton {
           \tchain input {
           \t\ttype filter hook input priority filter; policy drop;
           \t\tct state established,related accept
           \t\tiifname "lo" accept
           \t\tmeta l4proto icmp accept
           \t\tmeta l4proto ipv6-icmp accept
           \t\tct state invalid drop
           \t\tudp sport 67 udp dport 68 accept
           \t\tudp sport 5353 ip ttl 255 accept
           \t\tudp sport 5353 ip6 hoplimit 255 accept
           \t\ttcp dport 22 accept
           \t\tudp dport 6881-6889 accept
           \t}
           }
           """

    refute Enum.any?(Firewall.rules([], lo: false), fn {t, _} -> t =~ "lo" end)
    # each rule's expressions, as nft --debug netlink lists them
    names = fn rule -> Enum.map(elem(rule, 1), &elem(&1, 0)) end
    [est, lo | _] = Firewall.rules([])
    assert names.(est) == ~w(ct bitwise cmp immediate)
    assert names.(lo) == ~w(meta cmp immediate)
    assert names.(List.last(Firewall.rules([{:tcp, 6881, 6889}]))) == ~w(meta cmp payload cmp cmp immediate)
  end

  test "watching: logging rules before the invalid drop and at the end, and the log lines read back" do
    texts = for {t, _} <- Firewall.rules([{:tcp, 22, 22}], log: true), do: t
    i = Enum.find_index(texts, &(&1 == "ct state invalid drop"))
    assert Enum.at(texts, i - 1) == ~s(ct state invalid limit rate 20/second burst 40 packets log prefix "lepton-firewall: invalid: " level debug)
    assert List.last(texts) == ~s(limit rate 20/second burst 40 packets log prefix "lepton-firewall: " level debug)
    assert length(texts) == length(Firewall.rules([{:tcp, 22, 22}])) + 2
    {_, last} = List.last(Firewall.rules([], log: true))
    assert Enum.map(last, &elem(&1, 0)) == ~w(limit log)

    dmesg = """
    [  100.000000] usb 1-1: new device
    [  101.500000] lepton-firewall: IN=wlan0 OUT= MAC=aa:bb:cc:dd:ee:ff:11:22:33:44:55:66:08:00 SRC=104.16.124.96 DST=192.168.1.23 LEN=1252 TOS=0x00 PREC=0x00 TTL=57 ID=0 DF PROTO=UDP SPT=443 DPT=39787 LEN=1232
    [  102.250000] lepton-firewall: invalid: IN=wlan0 OUT= MAC=aa:bb SRC=2606:4700::6810:7c60 DST=2001:db8::5 LEN=72 TC=0 HOPLIMIT=57 FLOWLBL=0 PROTO=TCP SPT=443 DPT=50000 WINDOW=0 RES=0x00 RST URGP=0
    """

    assert {[udp, tcp], 102.25} = Firewall.dropped(dmesg, 100.0)
    assert {[_tcp], _} = Firewall.dropped(dmesg, 101.5)
    assert udp == %{proto: "UDP", from: "104.16.124.96", from_port: "443", to: "192.168.1.23", port: "39787", iface: "wlan0", type: nil, invalid: false}
    assert Firewall.format_dropped(udp) == "UDP from 104.16.124.96 port 443 to port 39787 (wlan0)"
    assert Firewall.format_dropped(tcp) == "TCP from 2606:4700::6810:7c60 port 443 to port 50000 (wlan0, not part of a connection the kernel knows: invalid)"
  end

  test "the batch: begin, the table (made, deleted, made with the owner flag), the chain, the rules in order, end" do
    rules = Firewall.rules([{:tcp, 22, 22}])
    {data, seqs} = Nft.batch(rules, 100)
    msgs = Nft.messages(data)

    assert length(msgs) == 4 + length(rules) + 2
    assert seqs == Enum.to_list(101..(100 + 4 + length(rules)))
    assert [{0x10, 1, 100, <<0, 0, 10::16>>} | _] = msgs
    end_seq = 105 + length(rules)
    assert {0x11, 1, ^end_seq, _} = List.last(msgs)

    [_, t1, del, t2, chain | rest] = msgs
    rules_msgs = Enum.drop(rest, -1)
    assert {0x0A00, f1, _, <<1, 0, 0::16, a1::binary>>} = t1
    assert Bitwise.band(f1, 0x405) == 0x405
    assert Nft.attrs(a1) == [{1, "lepton\0"}]
    assert {0x0A02, _, _, <<1, 0, 0::16, da::binary>>} = del
    assert Nft.attrs(da) == [{1, "lepton\0"}]
    assert {0x0A00, _, _, <<1, 0, 0::16, a2::binary>>} = t2
    assert Nft.attrs(a2) == [{1, "lepton\0"}, {2, <<2::32>>}]

    {0x0A03, _, _, <<1, 0, 0::16, ca::binary>>} = chain
    ca = Nft.attrs(ca)
    assert {3, "input\0"} in ca and {5, <<0::32>>} in ca and {7, "filter\0"} in ca
    {4, hook} = List.keyfind(ca, 4, 0)
    assert Nft.attrs(hook) == [{1, <<1::32>>}, {2, <<0::32>>}]

    # rules append (NLM_F_APPEND), each with its expressions
    for {{0x0A06, flags, _, <<1, 0, 0::16, ra::binary>>}, {_, exprs}} <- Enum.zip(rules_msgs, rules) do
      assert Bitwise.band(flags, 0xC05) == 0xC05
      {4, list} = ra |> Nft.attrs() |> List.keyfind(4, 0)
      got = for {1, e} <- Nft.attrs(list), do: e |> Nft.attrs() |> List.keyfind(1, 0) |> elem(1)
      assert got == Enum.map(exprs, &(elem(&1, 0) <> "\0"))
    end

    # an accept: immediate's verdict register, NF_ACCEPT
    {"immediate", imm} = Nft.accept()
    assert [{1, <<0::32>>}, {2, data}] = Nft.attrs(imm)
    assert [{2, verdict}] = Nft.attrs(data)
    assert Nft.attrs(verdict) == [{1, <<1::32>>}]
  end

  test "tracking from boot: a table of its own, without the owner flag, whose chain accepts" do
    {data, _} = Nft.batch([Nft.ct_state([:established])], 1, table: "lepton-track", owner: false, policy: :accept)
    [_, _, _, t2, chain, rule, _] = Nft.messages(data)
    {0x0A00, _, _, <<1, 0, 0::16, ta::binary>>} = t2
    assert Nft.attrs(ta) == [{1, "lepton-track\0"}]
    {0x0A03, _, _, <<1, 0, 0::16, ca::binary>>} = chain
    assert {5, <<1::32>>} in Nft.attrs(ca) and {1, "lepton-track\0"} in Nft.attrs(ca)
    {0x0A06, _, _, <<1, 0, 0::16, ra::binary>>} = rule
    {4, list} = ra |> Nft.attrs() |> List.keyfind(4, 0)
    # (a match and no verdict: it decides nothing)
    assert (for {1, e} <- Nft.attrs(list), do: e |> Nft.attrs() |> List.keyfind(1, 0) |> elem(1)) == ["ct\0", "bitwise\0", "cmp\0"]
  end

  test "listening for other machines: TCP listeners and UDP below the ephemeral ports, not loopback" do
    s = fn netid, state, local, port, inode -> %{netid: netid, state: state, local: local, local_port: port, peer_port: 0, inode: inode} end

    sockets = [
      s.("tcp", "LISTEN", "0.0.0.0", 22, 1),
      s.("tcp", "LISTEN", "::", 22, 2),
      s.("tcp", "LISTEN", "127.0.0.1", 5432, 3),
      s.("tcp", "LISTEN", "::1", 5432, 4),
      s.("tcp", "ESTAB", "192.168.1.5", 40000, 5),
      s.("udp", "UNCONN", "0.0.0.0", 59687, 6),
      s.("udp", "UNCONN", "0.0.0.0", 5353, 7),
      s.("tcp", "LISTEN", "192.168.1.5", 80, 8)
    ]

    assert Firewall.listening(sockets) == [
             %{proto: :tcp, port: 22, inodes: [1, 2]},
             %{proto: :tcp, port: 80, inodes: [8]},
             %{proto: :udp, port: 5353, inodes: [7]}
           ]
  end

  test "the firewall command: status, allow and deny (root), rules; what it refuses" do
    {out, status} = sh("firewall")
    assert out =~ "Firewall: off." and out =~ "allowed:  22/tcp (once it's on)" and out =~ "sudo svc enable --now firewall"
    assert status == 3

    assert {out, 1} = sh("firewall allow 80 2>&1", user: "alice")
    assert out =~ "permission denied" and out =~ "sudo"

    assert {out, 0} = sh("firewall allow 80 6881-6889/udp 22")
    assert out =~ "Already allowed: 22/tcp." and out =~ "Allowed: 80/tcp, 6881-6889/udp." and out =~ "The firewall is off"
    assert Firewall.allowed() == [{:tcp, 22, 22}, {:tcp, 80, 80}, {:udp, 6881, 6889}]

    assert {out, 0} = sh("firewall deny 22 443")
    assert out =~ "Not allowed already: 443/tcp." and out =~ "No longer allowed: 22/tcp."

    assert {out, 0} = sh("firewall rules")
    assert out =~ "# The firewall is off" and out =~ "\t\ttcp dport 80 accept\n" and out =~ "udp dport 6881-6889 accept"
    refute out =~ "dport 22 "

    assert {out, 2} = sh("firewall allow 70000 2>&1")
    assert out =~ "70000: a port is a number"
    assert {_, 2} = sh("firewall allow 2>&1")
    assert {out, 1} = sh("firewall watch 2>&1", user: "alice")
    assert out =~ "permission denied"
    assert {out, 1} = sh("firewall watch 2>&1")
    assert out =~ "the firewall is off"
    assert {out, 2} = sh("firewall open 80 2>&1")
    assert out =~ "usage: firewall"
    assert Firewall.allowed() == [{:tcp, 80, 80}, {:udp, 6881, 6889}]
  end

  test "its service is shipped, off until it is turned on" do
    assert "firewall" in Lepton.Services.names()
    refute "firewall" in Lepton.Services.defaults()
    assert {:ok, unit} = Lepton.Services.Unit.load("firewall")
    assert unit.exec_start == "firewall server"
  end

  # The kernel's nftables, for real: rules made through one socket, which
  # owns the table; another can't change it; it goes with the socket.
  # (Without loopback's rule, so that connections to 127.0.0.1 show what
  # is let in; the suite runs one test at a time inside Lepton.)
  @tag :native
  test "nftables: the ports allowed are let in, the rest turned away; the table goes with its owner" do
    {:ok, la} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
    {:ok, pa} = :inet.port(la)
    {:ok, lb} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
    {:ok, pb} = :inet.port(lb)

    connect = fn port ->
      case :gen_tcp.connect({127, 0, 0, 1}, port, [], 1000) do
        {:ok, s} -> :gen_tcp.close(s); :ok
        {:error, e} -> e
      end
    end

    for m <- ~w(nf_tables nft_ct), do: Lepton.Kmod.modprobe(m)
    test = self()

    owner =
      spawn(fn ->
        {:ok, sock} = Nft.open()
        send(test, {:applied, Nft.apply(sock, Firewall.rules([{:tcp, pa, pa}], lo: false))})
        receive do: (:swap -> send(test, {:applied, Nft.apply(sock, Firewall.rules([{:tcp, pb, pb}], lo: false))}))
        receive do: (:stop -> :ok)
      end)

    try do
      assert_receive {:applied, :ok}, 5000
      assert Nft.table?() == true
      assert Nft.rule_count() == {:ok, 8}
      assert connect.(pa) == :ok and connect.(pb) == :timeout

      send(owner, :swap)
      assert_receive {:applied, :ok}, 5000
      assert connect.(pa) == :timeout and connect.(pb) == :ok

      {:ok, other} = Nft.open()
      assert Nft.apply(other, Firewall.rules([])) == {:error, {:netlink, 1}}
      :socket.close(other)
    after
      Process.exit(owner, :kill)
      Process.sleep(200)
    end

    assert Nft.table?() == false
    assert connect.(pa) == :ok and connect.(pb) == :ok
  end
  # The kernel's log of what is turned away (firewall watch), for real.
  @tag :native
  test "nftables: watching logs what is turned away; a watcher's end stops the logging" do
    for m <- ~w(nf_tables nft_ct nft_limit nft_log nf_log_syslog), do: Lepton.Kmod.modprobe(m)
    {:ok, closed} = :gen_udp.open(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(closed)
    test = self()

    owner =
      spawn(fn ->
        {:ok, sock} = Nft.open()
        send(test, {:applied, Nft.apply(sock, Firewall.rules([], lo: false, log: true))})
        receive do: (:stop -> :ok)
      end)

    try do
      assert_receive {:applied, :ok}, 5000
      {_, since} = Firewall.dropped(Firewall.kernel_log(), -1.0)
      {:ok, s} = :gen_udp.open(0, ip: {127, 0, 0, 1})
      :ok = :gen_udp.send(s, {127, 0, 0, 1}, port, "knock")
      Process.sleep(300)
      {packets, _} = Firewall.dropped(Firewall.kernel_log(), since)
      assert Enum.any?(packets, &(&1.proto == "UDP" and &1.port == "#{port}" and &1.iface == "lo"))
    after
      Process.exit(owner, :kill)
      Process.sleep(200)
    end

    # through the service: a watcher adds the two logging rules, its end takes them away
    server = spawn(fn -> Firewall.serve(fn _ -> :ok end) end)

    try do
      assert Enum.any?(1..50, fn _ -> Firewall.running?() || (Process.sleep(100) && false) end)
      {:ok, plain} = Nft.rule_count()
      watcher = spawn(fn -> send(test, {:watch, Firewall.watch()}); receive do: (:stop -> :ok) end)
      assert_receive {:watch, :ok}, 5000
      assert Nft.rule_count() == {:ok, plain + 2}
      Process.exit(watcher, :kill)
      assert Enum.any?(1..50, fn _ -> Nft.rule_count() == {:ok, plain} || (Process.sleep(100) && false) end)
    after
      Process.exit(server, :kill)
      Process.sleep(200)
    end
  end
  # (Lepton tracks connections from boot: Lepton.Net runs Firewall.track/0)
  @tag :native
  test "nftables: a connection under way before the firewall comes on goes on" do
    assert Nft.table?("lepton-track") == true
    assert Firewall.track() == :ok
    {:ok, server} = :gen_udp.open(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, sport} = :inet.port(server)
    {:ok, client} = :gen_udp.open(0, [:binary, ip: {0, 0, 0, 0}, active: false])
    :ok = :gen_udp.send(client, {127, 0, 0, 1}, sport, "request")
    {:ok, {cip, cport, _}} = :gen_udp.recv(server, 0, 1000)
    test = self()

    owner =
      spawn(fn ->
        {:ok, sock} = Nft.open()
        send(test, {:applied, Nft.apply(sock, Firewall.rules([{:udp, sport, sport}], lo: false))})
        receive do: (:stop -> :ok)
      end)

    try do
      assert_receive {:applied, :ok}, 5000
      # the server answers after the firewall came on, the client silent meanwhile
      :ok = :gen_udp.send(server, cip, cport, "answer")
      assert {:ok, {_, _, "answer"}} = :gen_udp.recv(client, 0, 1000)
      {:ok, stranger} = :gen_udp.open(0, [:binary, ip: {127, 0, 0, 1}])
      :ok = :gen_udp.send(stranger, cip, cport, "stranger")
      assert {:error, :timeout} = :gen_udp.recv(client, 0, 1000)
    after
      Process.exit(owner, :kill)
      Process.sleep(200)
    end
  end
end
