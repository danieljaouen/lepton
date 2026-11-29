defmodule Lepton.WhoisTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Whois

  # WHOIS servers on this machine: `answers` maps a host name to a function
  # of the line received; `connect` routes each host to its port.
  defp servers(test, answers) do
    ports =
      for {host, fun} <- answers, into: %{} do
        {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :line, reuseaddr: true, ip: {127, 0, 0, 1}])
        {:ok, port} = :inet.port(l)

        spawn_link(fn ->
          Stream.repeatedly(fn -> :gen_tcp.accept(l, 10_000) end)
          |> Stream.take_while(&match?({:ok, _}, &1))
          |> Enum.each(fn {:ok, s} ->
            {:ok, line} = :gen_tcp.recv(s, 0, 5000)
            line = String.trim_trailing(line, "\r\n")
            send(test, {:asked, host, line})
            :gen_tcp.send(s, fun.(line))
            :gen_tcp.close(s)
          end)
        end)

        {host, port}
      end

    fn host, 43 ->
      case ports[host] do
        nil -> {:error, "#{host}: no such host"}
        port -> :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      end
    end
  end

  @iana_com "% IANA WHOIS server\r\n\r\nrefer:        whois.verisign-grs.com\r\n\r\ndomain:       COM\r\n"

  test "a .com name: IANA, then Verisign (asked for the domain, not names containing it), then the registrar" do
    connect =
      servers(self(), %{
        "whois.iana.org" => fn _ -> @iana_com end,
        "whois.verisign-grs.com" => fn _ -> "   Domain Name: EXAMPLE.COM\r\n   Registrar WHOIS Server: whois.registrar.test\r\n   Registrar: Test Registrar\r\n" end,
        "whois.registrar.test" => fn _ -> "Domain Name: example.com\nRegistrant Organization: Example Inc.\n" end
      })

    assert {:ok, [{"whois.verisign-grs.com", v}, {"whois.registrar.test", r}]} = Whois.lookup("example.com", connect: connect)
    assert v =~ "Registrar: Test Registrar" and r =~ "Registrant Organization: Example Inc."
    assert_received {:asked, "whois.iana.org", "example.com"}
    assert_received {:asked, "whois.verisign-grs.com", "domain example.com"}
    assert_received {:asked, "whois.registrar.test", "example.com"}
    # -n: no following, IANA's answer itself
    assert {:ok, [{"whois.iana.org", text}]} = Whois.lookup("example.com", connect: connect, follow: false)
    assert text =~ "refer:"
  end

  test "addresses and AS numbers: ARIN asked its way; a referral to another region followed" do
    connect =
      servers(self(), %{
        "whois.iana.org" => fn _ -> "refer:        whois.arin.net\n" end,
        "whois.arin.net" => fn
          "n + 193.0.6.139" -> "NetRange: 193.0.0.0 - 193.255.255.255\nReferralServer:  whois://whois.ripe.net\n"
          line -> "Asked: #{line}\n"
        end,
        "whois.ripe.net" => fn _ -> "inetnum: 193.0.0.0 - 193.0.7.255\nnetname: RIPE-NCC\n" end
      })

    assert {:ok, [{"whois.arin.net", _}, {"whois.ripe.net", ripe}]} = Whois.lookup("193.0.6.139", connect: connect)
    assert ripe =~ "netname: RIPE-NCC"
    assert_received {:asked, "whois.arin.net", "n + 193.0.6.139"}
    assert {:ok, [{"whois.arin.net", "Asked: a + 13335\n"}]} = Whois.lookup("AS13335", connect: connect)
  end

  @rdap ~S'''
  {"ldhName": "trylepton.app", "status": ["client transfer prohibited"],
   "events": [{"eventAction": "registration", "eventDate": "2026-11-17T02:38:55Z"}, {"eventAction": "expiration", "eventDate": "2027-11-17T02:38:55Z"}],
   "entities": [{"roles": ["registrar"], "publicIds": [{"type": "IANA Registrar ID", "identifier": "1068"}],
                 "vcardArray": ["vcard", [["version", {}, "text", "4.0"], ["fn", {}, "text", "Namecheap Inc."]]]}],
   "nameservers": [{"ldhName": "ns1.example.test"}], "secureDNS": {"delegationSigned": false},
   "links": [{"rel": "self", "href": "https://pubapi.registry.test/rdap/domain/trylepton.app"}]}
  '''

  test "a registry without WHOIS (.app and others): RDAP, summed up; not registered: said so" do
    connect = servers(self(), %{"whois.iana.org" => fn _ -> "refer:        \n\ndomain:       APP\nwhois:        \n" end})
    get = fn url -> send(self(), {:rdap, url}); {:ok, @rdap} end
    assert {:ok, [{"RDAP (rdap.org)", text}]} = Whois.lookup("trylepton.app", connect: connect, rdap_get: get)
    assert_received {:rdap, "https://rdap.org/domain/trylepton.app"}
    assert text =~ ~r/^Domain Name:\s+TRYLEPTON.APP$/m and text =~ ~r/^Registrar:\s+Namecheap Inc.$/m and text =~ ~r/^Registrar IANA ID:\s+1068$/m
    assert text =~ ~r/^Created:\s+2026-11-17/m and text =~ ~r/^Expires:\s+2027-11-17/m and text =~ ~r/^Name Server:\s+NS1.EXAMPLE.TEST$/m and text =~ ~r/^DNSSEC:\s+unsigned$/m

    connect = servers(self(), %{"whois.iana.org" => fn _ -> "refer:        \n" end})
    none = fn _ -> {:error, "no such domain registered (RDAP: not found)"} end
    assert {:ok, [{_, "No such domain registered (RDAP: not found).\n"}]} = Whois.lookup("nothing.app", connect: connect, rdap_get: none)
  end

  test "referrals: the forms servers use" do
    assert Whois.referral("refer:        whois.verisign-grs.com\n") == "whois.verisign-grs.com"
    assert Whois.referral("   Registrar WHOIS Server: whois.markmonitor.com\r\n") == "whois.markmonitor.com"
    assert Whois.referral("ReferralServer:  whois://whois.ripe.net:43\n") == "whois.ripe.net"
    assert Whois.referral("ReferralServer:  rwhois://rwhois.example.net:4321\n") == nil
    assert Whois.referral("refer:        \n\ndomain: APP\n") == nil
    assert Whois.question("whois.verisign-grs.com", "x.com") == "domain x.com"
    assert Whois.question("whois.arin.net", "8.8.8.8") == "n + 8.8.8.8"
    assert Whois.question("whois.ripe.net", "x.eu") == "x.eu"
  end

  test "whois -h SERVER -p PORT: that server alone; bad arguments" do
    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, packet: :line, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    spawn_link(fn ->
      {:ok, s} = :gen_tcp.accept(l, 10_000)
      {:ok, line} = :gen_tcp.recv(s, 0, 5000)
      :gen_tcp.send(s, "You asked: " <> line)
      :gen_tcp.close(s)
    end)

    assert {"You asked: lepton.test\n", 0} = sh("whois -h 127.0.0.1 -p #{port} lepton.test")
    assert {_, 1} = sh("whois 2>&1")
    assert {_, 1} = sh("whois -p notaport x.test 2>&1")
  end
end
