defmodule LeptonBuild.ToolchainTest do
  use ExUnit.Case

  alias LeptonBuild.{Sources, Toolchain}

  # The build tooling lives in the repository only.
  @moduletag :docs

  @otp_builds """
  OTP-29.0-rc1 aaa 2026-01-01T00:00:00Z 11
  OTP-29.1.3 bbb 2026-11-01T00:00:00Z 22
  OTP-29.2 ccc 2026-12-01T00:00:00Z 33
  OTP-30.0-rc1 ddd 2026-12-02T00:00:00Z 44
  maint-29 eee 2026-12-09T00:00:00Z 55
  """

  test "builds.hex.pm's lists: a build's checksum, and the names" do
    assert Sources.build_sha(@otp_builds, "OTP-29.2") == "33"
    assert Sources.build_sha(@otp_builds, "OTP-29.1") == nil
    assert Sources.build_names(@otp_builds) == ~w(OTP-29.0-rc1 OTP-29.1.3 OTP-29.2 OTP-30.0-rc1 maint-29)
  end

  test "the newest OTP and Elixir that go together, release candidates left out" do
    otp = Sources.build_names(@otp_builds) ++ ["OTP-28.4.1"]
    elixir = ~w(v1.20.5 v1.20.5-otp-28 v1.20.5-otp-29 v1.21 v1.21-otp-29 v1.21.0-rc.0 v1.21.0-rc.0-otp-30)
    assert Mix.Tasks.Lepton.Versions.hex_latest(otp, elixir) == {"OTP-29.2", "1.20.5"}

    # (Elixir not yet built for the newest OTP: the newest it is built for)
    assert Mix.Tasks.Lepton.Versions.hex_latest(otp, ~w(v1.20.5 v1.20.5-otp-28)) == {"OTP-28.4.1", "1.20.5"}
    assert Mix.Tasks.Lepton.Versions.hex_latest(otp, ~w(v1.21.0-rc.0-otp-29)) == nil
  end

  test "Elixir's build for an OTP, and where a toolchain goes" do
    assert Toolchain.otp_major("OTP-29.2") == "29"
    assert Toolchain.elixir_build("1.20.5", "OTP-29.1.3") == "v1.20.5-otp-29"
    assert Toolchain.dir(%{"otp" => "OTP-29.2", "elixir" => "1.20.5"}) =~ ~r{_build/lepton/toolchain/OTP-29\.2-elixir-1\.20\.5$}
  end

  test "mix under a toolchain: its erlexec, started as bin/elixir would, with no shell" do
    otp = Path.join(System.tmp_dir!(), "lepton-toolchain-test-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(otp) end)
    File.mkdir_p!(Path.join([otp, "erts-17.2", "bin"]))
    File.mkdir_p!(Path.join([otp, "releases", "29"]))
    File.write!(Path.join([otp, "releases", "start_erl.data"]), "")

    {exe, args, env} = Toolchain.command(%{otp: otp, elixir: "/ex", build: "/b"}, ["lepton.iso", "--out", "o"])
    assert exe == Path.join([otp, "erts-17.2", "bin", "erlexec"])
    assert {"ROOTDIR", otp} in env and {"BINDIR", Path.join([otp, "erts-17.2", "bin"])} in env
    assert ["-elixir_root", "/ex/lib", "-pa", "/ex/lib/elixir/ebin"] == Enum.slice(args, 2, 4)
    assert Enum.join(args, " ") =~ "-boot #{otp}/releases/29/start_clean -s elixir start_cli -extra -e Mix.CLI.main() -- lepton.iso --out o"
  end

  test "the running toolchain is the one versions.toml names: nothing to run again" do
    v = %{"otp" => "OTP-" <> Sources.host_otp_version(), "elixir" => System.version()}
    assert Toolchain.current?(v)
    refute Toolchain.rerun(["lepton.iso"], v)
    refute Toolchain.current?(%{v | "elixir" => "0.0.1"})
  end
end
