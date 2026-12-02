defmodule Lepton.SsTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Net.Sockets

  # A /proc with sockets of each kind.
  defp fake_proc do
    dir = tmp_dir("ssproc")
    File.mkdir_p!(Path.join(dir, "net"))

    File.write!(Path.join(dir, "net/tcp"), """
      sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
       0: 00000000:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 1001 1 0 100 0 0 10 0
       1: 0100007F:1538 0100007F:C350 01 00000010:00000020 00:00000000 00000000  1000        0 1002 1 0 20 4 30 10 -1
    """)

    File.write!(Path.join(dir, "net/tcp6"), """
      sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
       0: 00000000000000000000000000000000:0016 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 1003 1 0 100 0 0 10 0
    """)

    File.write!(Path.join(dir, "net/udp"), """
       sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode ref pointer drops
        5: 00000000:0044 00000000:0000 07 00000000:00000000 00:00000000 00000000     0        0 1004 2 0 0
    """)

    File.write!(Path.join(dir, "net/unix"), """
    Num       RefCount Protocol Flags    Type St Inode Path
    0000000000000000: 00000002 00000000 00010000 0001 01 1005 /run/dbus/system_bus_socket
    0000000000000000: 00000003 00000000 00000000 0001 03 1006
    """)

    dir
  end

  test "sockets from /proc/net: addresses (IPv4, IPv6) and ports, states, queues, inodes; Unix ones" do
    proc = fake_proc()
    [listen, estab, listen6] = Sockets.list([:tcp], proc)
    assert %{netid: "tcp", state: "LISTEN", local: "0.0.0.0", local_port: 22, peer_port: 0, inode: 1001, uid: 0} = listen
    assert %{state: "ESTAB", local: "127.0.0.1", local_port: 5432, peer: "127.0.0.1", peer_port: 50000, recv_q: 32, send_q: 16, uid: 1000} = estab
    assert %{local: "::", local_port: 22, family: :inet6} = listen6
    assert [%{netid: "udp", state: "UNCONN", local_port: 68}] = Sockets.list([:udp], proc)
    assert [%{netid: "u_str", state: "LISTEN", local: "/run/dbus/system_bus_socket"}, %{state: "ESTAB", local: "*"}] = Sockets.list([:unix], proc)
    assert Sockets.address("00000000000000000000000001000000:0050", :inet6) == {"::1", 80}
    assert Sockets.address("0000000000000000FFFF00000100007F:01BB", :inet6) == {"::ffff:127.0.0.1", 443}
    assert Sockets.service(22, "tcp") in ["ssh"] and Sockets.service(54321, "tcp") == "54321"
  end

  # (Linux: /proc/net)
  @tag :native
  test "ss -tulnp: this BEAM's listening socket, with its owner; -t -l -n, sport, state, -s, -H, -e" do
    {:ok, l} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(l)
    {:ok, u} = :gen_udp.open(0, ip: {127, 0, 0, 1})
    {:ok, uport} = :inet.port(u)

    {out, 0} = sh("ss -tulnp")
    assert out =~ ~r/^Netid\s+State\s+Recv-Q\s+Send-Q\s+Local Address:Port\s+Peer Address:Port\s+Process$/m
    line = out |> String.split("\n") |> Enum.find(&(&1 =~ "127.0.0.1:#{port} "))
    assert line =~ ~r/^tcp\s+LISTEN\s+0\s+0\s+127\.0\.0\.1:#{port}\s+0\.0\.0\.0:\*\s+users:\(\("[^"]+",(pid=\d+,)?fd=\d+\)\)$/
    assert out =~ ~r/^udp\s+UNCONN .*127\.0\.0\.1:#{uport} /m

    # a port filter, no header
    {out, 0} = sh("ss -Htln sport = :#{port}")
    assert [only] = String.split(out, "\n", trim: true)
    assert only =~ "LISTEN" and only =~ ":#{port}"
    # by default (no -l), listening sockets aren't shown
    {out, 0} = sh("ss -tn")
    refute out =~ ":#{port} "
    # -e: uid and inode
    {out, 0} = sh("ss -tlne sport = :#{port}")
    assert out =~ ~r/uid:\d+ ino:\d+/
    {out, 0} = sh("ss -t state listening")
    assert out =~ ":#{port}" or out =~ "LISTEN"
    {out, 0} = sh("ss -s")
    assert out =~ ~r/^Total: \d+$/m and out =~ ~r/^TCP:\s+\d+ \(estab \d+/m and out =~ "Transport Total"
    assert {_, 1} = sh("ss -t bogus filter")
    :gen_tcp.close(l)
    :gen_udp.close(u)
  end
end
