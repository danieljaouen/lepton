defmodule LeptonBuild.Toolchain do
  @moduledoc """
  The Erlang and Elixir an image is built with, fetched by the build
  itself, so that Lepton can build an image with a newer OTP or Elixir
  than its own.

  Lepton's modules are compiled by the build machine and run on the
  image's OTP, and the image's Elixir is a copy of the build machine's:
  so `versions.toml` must name the OTP and Elixir that run the build
  (`LeptonBuild.Sources`). On a Mac they are Homebrew's. On Linux on
  arm64, Lepton itself included, the build can fetch them instead:
  builds.hex.pm's OTP for the image (`LeptonBuild.Sources.otp_url/0`),
  which runs here as it runs on Lepton, and builds.hex.pm's Elixir
  compiled for that OTP, both checked against the sha256 builds.hex.pm
  lists. They go in `_build/lepton/toolchain/OTP-X-elixir-Y`, with a
  build directory of their own (`build/`), and `mix lepton.iso` runs
  itself again under them when the running OTP or Elixir isn't the one
  `versions.toml` names (`rerun/2`).
  """

  alias LeptonBuild.Sources

  @elixir_url "https://builds.hex.pm/builds/elixir"

  def elixir_url, do: @elixir_url

  @doc "Where the toolchain for `versions` (default: `versions.toml`) goes."
  def dir(v \\ Sources.versions()), do: Path.join([Sources.cache_dir() |> Path.dirname(), "toolchain", "#{v["otp"]}-elixir-#{v["elixir"]}"])

  @doc "Is the running OTP and Elixir the one `versions` names?"
  def current?(v \\ Sources.versions()), do: "OTP-" <> Sources.host_otp_version() == v["otp"] and System.version() == v["elixir"]

  @doc "Can this machine run a fetched toolchain (builds.hex.pm's are Linux, arm64, glibc)?"
  def supported?, do: :os.type() == {:unix, :linux} and String.starts_with?(to_string(:erlang.system_info(:system_architecture)), "aarch64")

  @doc "OTP's major release in a version: `OTP-29.2` -> `29`."
  def otp_major("OTP-" <> v), do: v |> String.split(".") |> hd()

  @doc "The name builds.hex.pm gives Elixir `version` compiled for OTP `otp`: `v1.20.5-otp-29`."
  def elixir_build(version, otp), do: "v#{version}-otp-#{otp_major(otp)}"

  @doc """
  Fetch the toolchain `versions` names, once. Returns
  `%{otp: dir, elixir: dir, build: dir}`.
  """
  def fetch!(v \\ Sources.versions()) do
    unless supported?(), do: Mix.raise("builds.hex.pm's OTP runs on Linux on arm64 only: on this machine, install OTP #{v["otp"]} and Elixir #{v["elixir"]} (brew upgrade erlang elixir)")
    :inets.start()
    :ssl.start()
    top = dir(v)
    File.mkdir_p!(top)
    Sources.fetch_otp!(v["otp"], Path.join(top, "otp"))
    otp = Path.join([top, "otp", v["otp"]])
    elixir = fetch_elixir!(v["elixir"], v["otp"], Path.join(top, "elixir"))
    paths(top, otp, elixir)
  end

  defp paths(top, otp, elixir), do: %{otp: otp, elixir: elixir, build: Path.join(top, "build")}

  @doc "builds.hex.pm's Elixir `version` for OTP `otp`, extracted into `dir`."
  def fetch_elixir!(version, otp, dir) do
    name = elixir_build(version, otp)
    builds = Sources.http_get!("#{@elixir_url}/builds.txt")
    sha = Sources.build_sha(builds, name) || Mix.raise("Elixir #{version} for OTP #{otp_major(otp)} isn't on builds.hex.pm (#{@elixir_url}/builds.txt has no #{name})")
    zip = Sources.download!("#{@elixir_url}/#{name}.zip", "elixir-#{name}.zip", sha256: sha)
    stamp = dir <> ".from"

    unless File.dir?(dir) and File.read(stamp) == {:ok, Path.basename(zip)} do
      tmp = dir <> ".tmp"
      File.rm_rf!(tmp)
      File.mkdir_p!(tmp)
      {:ok, _} = :zip.unzip(String.to_charlist(zip), cwd: String.to_charlist(tmp))
      File.rm_rf!(dir)
      File.rename!(tmp, dir)
      File.write!(stamp, Path.basename(zip))
    end

    dir
  end

  @doc """
  The program and arguments that run `mix ARGS` under a toolchain: its
  `erlexec`, started as Elixir's `bin/elixir` starts it, but without a
  shell (Lepton has none for it).
  """
  def command(%{otp: otp, elixir: elixir}, args) do
    erts = otp |> File.ls!() |> Enum.find(&String.starts_with?(&1, "erts-")) || Mix.raise("no ERTS in #{otp}")
    release = otp |> Path.join("releases") |> File.ls!() |> Enum.find(&(&1 =~ ~r/^\d+$/))
    bin = Path.join([otp, erts, "bin"])
    lib = Path.join(elixir, "lib")

    erl =
      ["+fnu", "-noshell", "-elixir_root", lib, "-pa", Path.join([lib, "elixir", "ebin"]),
       "-kernel", "standard_io_encoding", "unicode",
       "-boot", Path.join([otp, "releases", release, "start_clean"]),
       "-s", "elixir", "start_cli", "-extra", "-e", "Mix.CLI.main()", "--" | args]

    env = [{"ROOTDIR", otp}, {"BINDIR", bin}, {"EMU", "beam"}, {"PROGNAME", "erl"}]
    {Path.join(bin, "erlexec"), erl, env}
  end

  @doc """
  Run `mix ARGS` under the toolchain `versions.toml` names, when the
  running OTP or Elixir isn't that one, and this machine can fetch it.
  Returns true when it ran it (and it succeeded: a failure raises), false
  when the running toolchain is the one, or this machine can't fetch
  one (`Sources` then says what to install).
  """
  def rerun(args, v \\ Sources.versions()) do
    cond do
      current?(v) -> false
      not supported?() -> false
      System.get_env("LEPTON_TOOLCHAIN") -> Mix.raise("the toolchain in #{dir(v)} isn't #{v["otp"]} and Elixir #{v["elixir"]}: rm -rf it, and run this again")
      true -> run!(fetch!(v), args, v)
    end
  end

  @doc "Run `mix ARGS` under the toolchain `paths`, its output passed on; raises if it fails."
  def run!(paths, args, v \\ Sources.versions()) do
    {exe, argv, env} = command(paths, args)
    Mix.shell().info("  toolchain  #{v["otp"]}, Elixir #{v["elixir"]}: mix #{Enum.join(args, " ")}")

    env =
      env ++
        [{"MIX_BUILD_ROOT", paths.build}, {"LEPTON_TOOLCHAIN", "1"},
         {"MIX_BUILD_PATH", nil}, {"ERL_LIBS", nil}, {"ERL_FLAGS", nil}, {"ERL_AFLAGS", nil}, {"ERL_ZFLAGS", nil}]

    case System.cmd(exe, argv, env: env, into: IO.stream(:stdio, :line), stderr_to_stdout: true) do
      {_, 0} -> true
      {_, status} -> Mix.raise("mix #{Enum.join(args, " ")} under #{v["otp"]}, Elixir #{v["elixir"]} failed (status #{status})")
    end
  end
end
