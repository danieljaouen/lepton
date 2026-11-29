defmodule Lepton.DigTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Dig

  # A DNS server on this machine, UDP and TCP on the same port: `zone` maps
  # {name, type} to records' data; anything else is NXDOMAIN. Over UDP,
  # names in `big` come back truncated (TC), whole over TCP.
  defp dns_server(test, zone, big \\ []) do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: 2, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)
    me = self()

    # (the UDP socket opened by the process that reads it)
    spawn_link(fn ->
      {:ok, u} = :gen_udp.open(port, [:binary, active: false, ip: {127, 0, 0, 1}])
      send(me, :udp_ready)

      Stream.repeatedly(fn -> :gen_udp.recv(u, 0, 30_000) end)
      |> Stream.take_while(&match?({:ok, _}, &1))
      |> Enum.each(fn {:ok, {ip, p, q}} -> :gen_udp.send(u, ip, p, answer(test, q, zone, big, :udp)) end)
    end)

    spawn_link(fn ->
      Stream.repeatedly(fn -> :gen_tcp.accept(l, 30_000) end)
      |> Stream.take_while(&match?({:ok, _}, &1))
      |> Enum.each(fn {:ok, s} ->
        {:ok, q} = :gen_tcp.recv(s, 0, 5000)
        :gen_tcp.send(s, answer(test, q, zone, big, :tcp))
        :gen_tcp.close(s)
      end)
    end)

    assert_receive :udp_ready, 5000
    port
  end

  defp answer(test, packet, zone, big, proto) do
    {:ok, msg} = :inet_dns.decode(packet)
    h = :inet_dns.header(:inet_dns.msg(msg, :header))
    [q] = :inet_dns.msg(msg, :qdlist)
    name = to_string(:inet_dns.dns_query(q, :domain))
    type = :inet_dns.dns_query(q, :type)
    send(test, {:dns, proto, name, type, h[:rd]})
    data = Map.get(zone, {name, type})
    truncate = proto == :udp and name in big

    {rcode, an, ns} =
      cond do
        truncate -> {0, [], []}
        data -> {0, for(d <- List.wrap(data), do: :inet_dns.make_rr(domain: String.to_charlist(name), type: type, class: :in, ttl: 300, data: d)), []}
        true -> {3, [], [:inet_dns.make_rr(domain: ~c"test", type: :soa, class: :in, ttl: 900, data: {~c"ns.test", ~c"admin.test", 7, 3600, 600, 86400, 300})]}
      end

    header = :inet_dns.make_header(id: h[:id], qr: true, opcode: :query, aa: true, tc: truncate, rd: h[:rd], ra: true, rcode: rcode)
    :inet_dns.encode(:inet_dns.make_msg(header: header, qdlist: [q], anlist: an, nslist: ns))
  end

  @zone %{
    {"lepton.test", :a} => [{10, 0, 0, 7}, {10, 0, 0, 8}],
    {"lepton.test", :aaaa} => {0xFD00, 0, 0, 0, 0, 0, 0, 7},
    {"lepton.test", :mx} => {10, ~c"mail.lepton.test"},
    {"lepton.test", :txt} => [[~c"v=spf1 -all"], [~c"say \"hi\""]],
    {"7.0.0.10.in-addr.arpa", :ptr} => [~c"host.lepton.test"],
    {"big.test", :txt} => [[String.duplicate("x", 200) |> String.to_charlist()]],
    {"svc.test", 65} => <<0, 1, 0>>
  }

  defp dig(port, args), do: sh("dig @127.0.0.1 -p #{port} " <> args <> " 2>&1")

  test "the whole answer, as dig shows it: header, flags, sections, stats" do
    port = dns_server(self(), @zone)
    assert {out, 0} = dig(port, "lepton.test")
    assert out =~ "; <<>> Lepton dig <<>> @127.0.0.1 -p #{port} lepton.test"
    assert out =~ ~r/;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: \d+/
    assert out =~ ";; flags: qr aa rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 0"
    assert out =~ ";; QUESTION SECTION:\n;lepton.test.\t\t\tIN\tA\n"
    assert out =~ ";; ANSWER SECTION:\nlepton.test.\t\t300\tIN\tA\t10.0.0.7\nlepton.test.\t\t300\tIN\tA\t10.0.0.8\n"
    assert out =~ ~r/;; Query time: \d+ msec\n;; SERVER: 127\.0\.0\.1##{port}\(127\.0\.0\.1\) \(UDP\)\n;; WHEN: .+\n;; MSG SIZE  rcvd: \d+/
    assert_received {:dns, :udp, "lepton.test", :a, true}
  end

  test "types: +short's data, each as dig writes it" do
    port = dns_server(self(), @zone)
    assert {"10 mail.lepton.test.\n", 0} = dig(port, "lepton.test MX +short")
    assert {"fd00::7\n", 0} = dig(port, "-t aaaa lepton.test +short")
    assert {"\"v=spf1 -all\"\n\"say \\\"hi\\\"\"\n", 0} = dig(port, "lepton.test txt +short")
    assert {"\\# 3 000100\n", 0} = dig(port, "svc.test HTTPS +short")
    assert {"\\# 3 000100\n", 0} = dig(port, "svc.test TYPE65 +short")
    # -x: the PTR question for the address
    assert {"host.lepton.test.\n", 0} = dig(port, "-x 10.0.0.7 +short")
    assert_received {:dns, :udp, "7.0.0.10.in-addr.arpa", :ptr, _}
  end

  test "NXDOMAIN with the zone's SOA; +noall +answer; +norecurse; a truncated answer again over TCP" do
    port = dns_server(self(), @zone, ["big.test"])
    assert {out, 0} = dig(port, "nothing.test")
    assert out =~ "status: NXDOMAIN" and out =~ ";; AUTHORITY SECTION:\ntest.\t\t\t900\tIN\tSOA\tns.test. admin.test. 7 3600 600 86400 300\n"
    assert {"lepton.test.\t\t300\tIN\tMX\t10 mail.lepton.test.\n", 0} = dig(port, "lepton.test mx +noall +answer")
    assert {_, 0} = dig(port, "lepton.test +norecurse +short")
    assert_received {:dns, :udp, "lepton.test", :mx, true}
    assert_received {:dns, :udp, "lepton.test", :a, false}
    assert {out, 0} = dig(port, "big.test txt")
    assert out =~ String.duplicate("x", 200) and out =~ "(TCP)"
    assert_received {:dns, :udp, "big.test", :txt, _}
    assert_received {:dns, :tcp, "big.test", :txt, _}
    assert {out, 0} = dig(port, "lepton.test +tcp")
    assert out =~ "(TCP)"
  end

  test "no answer: exit 9; bad arguments: 1" do
    {:ok, u} = :gen_udp.open(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, silent} = :inet.port(u)
    assert {out, 9} = sh("dig @127.0.0.1 -p #{silent} +time=1 lepton.test 2>&1")
    assert out =~ ";; communications error to 127.0.0.1##{silent}(127.0.0.1): timed out"
    :gen_udp.close(u)
    assert {out, 1} = sh("dig +frobnicate x.test 2>&1")
    assert out =~ "+frobnicate"
    assert {_, 1} = sh("dig -t NOTATYPE x.test 2>&1")
    assert {_, 1} = sh("dig -x not-an-ip 2>&1")
  end

  @tag :network
  test "the system's resolver, for real: an address, over UDP and over TCP" do
    assert {out, 0} = sh("dig trylepton.app +short")
    assert out =~ ~r/^\d+\.\d+\.\d+\.\d+$/m
    assert {out, 0} = sh("dig trylepton.app +tcp")
    assert out =~ "status: NOERROR" and out =~ "(TCP)"
  end

  test "names, types and reverse names" do
    assert Dig.type("mx") == :mx and Dig.type("HTTPS") == 65 and Dig.type("TYPE257") == 257 and Dig.type("nope") == nil
    assert Dig.type_name(65) == "HTTPS" and Dig.type_name(999) == "TYPE999" and Dig.type_name(:aaaa) == "AAAA"
    assert Dig.reverse("8.8.4.4") == {:ok, "4.4.8.8.in-addr.arpa"}
    assert {:ok, "1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa"} = Dig.reverse("2001:db8::1")
    resolv = Path.join(tmp_dir("digresolv"), "resolv.conf")
    File.write!(resolv, "search lan\nnameserver 192.168.1.1\nnameserver ::1\n")
    assert Dig.system_servers(resolv) == [{{192, 168, 1, 1}, 53}, {{0, 0, 0, 0, 0, 0, 0, 1}, 53}]
  end
end
