defmodule Mix.Tasks.Lepton.Toolchain do
  @shortdoc "Fetch the OTP and Elixir versions.toml names, and run mix under them"
  @moduledoc """
  Fetches the OTP and Elixir that `versions.toml` names, from
  builds.hex.pm (Linux on arm64 only: Lepton itself, say), into
  `_build/lepton/toolchain/OTP-X-elixir-Y` (`LeptonBuild.Toolchain`).

      mix lepton.toolchain              # fetch it, and say where it is
      mix lepton.toolchain test         # run `mix test` under it
      mix lepton.toolchain TASK ARGS... # run any mix task under it

  Lepton's modules are compiled by the OTP and Elixir that run the build,
  and the image's Elixir is a copy of theirs: so to move Lepton to a
  newer OTP or Elixir from Lepton itself,

      mix lepton.versions --write
      mix lepton.toolchain test
      mix lepton.iso && mix lepton.qemu --test

  `mix lepton.iso` runs itself under the toolchain when the running OTP
  or Elixir isn't the one `versions.toml` names, so needs no
  `lepton.toolchain` in front. Under it, Mix builds in the toolchain's
  own directory (`build/`), apart from `_build/`.
  """
  use Mix.Task
  alias LeptonBuild.Toolchain

  @impl true
  def run(args) do
    paths = Toolchain.fetch!()

    case args do
      [] ->
        Mix.shell().info("OTP:    #{paths.otp}\nElixir: #{paths.elixir}\nbuild:  #{paths.build}")

      _ ->
        Toolchain.run!(paths, args)
    end
  end
end
