defmodule Lepton.TracerouteTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Traceroute

  # (Linux: unprivileged ICMP sockets)
  @tag :native
  test "this machine: one hop, answered, no root needed" do
    me = self()
    assert {:ok, true} = Traceroute.trace({127, 0, 0, 1}, max: 3, wait: 2000, hop: &send(me, {:hop, &1}))
    assert_received {:hop, {1, [{{127, 0, 0, 1}, ms, nil}, {{127, 0, 0, 1}, _, nil}, {{127, 0, 0, 1}, _, nil}]}}
    assert ms >= 0 and ms < 1000
    refute_received {:hop, {2, _}}

    assert {out, 0} = sh("traceroute -n 127.0.0.1")
    assert out =~ "traceroute to 127.0.0.1 (127.0.0.1), 30 hops max, 60 byte packets\n"
    assert out =~ ~r/^ 1  127\.0\.0\.1  \d+\.\d{3} ms  \d+\.\d{3} ms  \d+\.\d{3} ms$/m
  end

  test "the error queue's messages: which probe, which router, and an unreachable's mark" do
    probe = <<8, 0, 0x12, 0x34, 0x48, 0x1B, 0, 42>>
    err = fn type, code -> %{level: :ip, type: :recverr, value: %{origin: :icmp, type: type, code: code, offender: %{family: :inet, port: 0, addr: {10, 0, 0, 1}}}} end
    assert Traceroute.classify(%{iov: [probe], ctrl: [err.(:time_exceeded, 0)]}) == {42, {10, 0, 0, 1}, nil}
    assert Traceroute.classify(%{iov: [probe], ctrl: [err.(:dest_unreach, 1)]}) == {42, {10, 0, 0, 1}, "!H"}
    assert Traceroute.classify(%{iov: [probe], ctrl: [err.(:dest_unreach, 13)]}) == {42, {10, 0, 0, 1}, "!X"}
    # (not one of ours: not an echo request)
    assert Traceroute.classify(%{iov: [<<0, 0, 0::48>>], ctrl: [err.(:time_exceeded, 0)]}) == nil
    assert Traceroute.classify(%{iov: [probe], ctrl: []}) == nil
  end

  test "a hop's line: a name once per router, its times, stars for silence" do
    name = fn {a, b, c, d} -> "r#{d}.test (#{a}.#{b}.#{c}.#{d})" end
    assert Traceroute.line({3, [{{10, 0, 0, 1}, 1.5, nil}, :timeout, {{10, 0, 0, 1}, 2.25, nil}]}, name) == " 3  r1.test (10.0.0.1)  1.500 ms  *  2.250 ms"
    assert Traceroute.line({12, [{{10, 0, 0, 1}, 1.0, nil}, {{10, 0, 0, 2}, 3.0, "!H"}, :timeout]}, name) == "12  r1.test (10.0.0.1)  1.000 ms  r2.test (10.0.0.2)  3.000 ms !H  *"
    assert Traceroute.line({4, [:timeout, :timeout, :timeout]}, name) == " 4  *  *  *"
  end

  test "usage: one host, numbers in range; a name that isn't found" do
    assert {_, 2} = sh("traceroute 2>&1")
    assert {_, 2} = sh("traceroute -m 0 127.0.0.1 2>&1")
    assert {_, 2} = sh("traceroute -f 9 -m 3 127.0.0.1 2>&1")
    assert {out, 2} = sh("traceroute no-such-host.invalid 2>&1")
    assert out =~ "name not found"
  end
end
