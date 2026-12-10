defmodule Mix.Tasks.Lepton.Versions do
  @shortdoc "Compare Lepton's kernel, OTP and Elixir with the newest available"
  @moduledoc """
  Compares `versions.toml` with what is available now:

    * the kernel: Alpine's `linux-lts` on Lepton's branch;
    * the Asahi kernel (Macs with Apple silicon): postmarketOS's
      `linux-postmarketos-asahi` for that Alpine release;
    * OTP and Elixir: on a Mac, Homebrew's `erlang` (when builds.hex.pm
      has the same release for the image: the two must match) and
      `elixir`; on Linux on arm64 (Lepton itself), builds.hex.pm's newest
      Elixir and the newest OTP it has a build of Elixir for, which
      `mix lepton.toolchain` fetches.

  Options:

    * `--check`: exit with status 1 when one is newer (for scripts such as tools/daily-update);
    * `--write`: record the newest in `versions.toml`.

  Upgrading the build machine itself (`brew upgrade erlang elixir`) is
  left to the caller; on Lepton, `mix lepton.iso` fetches the new
  toolchain itself.
  """

  use Mix.Task
  alias LeptonBuild.Sources

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [check: :boolean, write: :boolean])
    :inets.start()
    :ssl.start()
    Sources.cache_dir() |> File.mkdir_p!()

    now = Sources.versions()
    hex_otp = Sources.build_names(Sources.http_get!("#{Sources.otp_url()}/builds.txt"))
    {otp, elixir} = toolchain_latest(now, hex_otp)

    latest = %{
      "kernel" => Sources.alpine_latest("main", "linux-lts") || now["kernel"],
      "asahi_kernel" => Sources.asahi_latest() || now["asahi_kernel"],
      "otp" => otp,
      "elixir" => elixir
    }

    newer =
      for k <- ~w(kernel asahi_kernel otp elixir) do
        mark = if latest[k] != now[k], do: "  <- newer", else: ""
        Mix.shell().info(String.pad_trailing(k, 13) <> String.pad_trailing(now[k], 16) <> latest[k] <> mark)
        if latest[k] != now[k], do: k
      end
      |> Enum.reject(&is_nil/1)

    if opts[:write] && newer != [] do
      text = File.read!("versions.toml")
      text = Enum.reduce(newer, text, fn k, t -> String.replace(t, ~s(#{k} = "#{now[k]}"), ~s(#{k} = "#{latest[k]}")) end)
      File.write!("versions.toml", text)
      Mix.shell().info("versions.toml: #{Enum.join(newer, ", ")} updated")
    end

    if opts[:check] && newer != [], do: exit({:shutdown, 1})
  end

  defp brew_versions do
    case System.cmd("brew", ["info", "--json=v2", "erlang", "elixir"], stderr_to_stdout: false) do
      {json, 0} -> Map.new(JSON.decode!(json)["formulae"], &{&1["name"], &1["versions"]["stable"]})
      _ -> %{}
    end
  rescue
    _ -> %{}
  end

  # On a machine that fetches its toolchain (Lepton): builds.hex.pm's
  # newest. Elsewhere: Homebrew's, OTP once builds.hex.pm has it.
  defp toolchain_latest(now, hex_otp) do
    if LeptonBuild.Toolchain.supported?() do
      elixir = Sources.build_names(Sources.http_get!("#{LeptonBuild.Toolchain.elixir_url()}/builds.txt"))
      hex_latest(hex_otp, elixir) || {now["otp"], now["elixir"]}
    else
      brew = brew_versions()

      if "OTP-#{brew["erlang"]}" not in hex_otp and brew["erlang"],
        do: Mix.shell().info("(Homebrew has OTP #{brew["erlang"]}, not yet on builds.hex.pm: waiting for it)")

      otp = if "OTP-#{brew["erlang"]}" in hex_otp, do: "OTP-#{brew["erlang"]}", else: now["otp"]
      {otp, brew["elixir"] || now["elixir"]}
    end
  end

  @doc """
  The newest release of OTP and of Elixir on builds.hex.pm that go
  together, from its lists of OTP and Elixir builds: the newest Elixir
  (no release candidates), and the newest OTP it has a build for. nil
  when there is none.
  """
  def hex_latest(otp_names, elixir_names) do
    otps = otp_names |> Enum.filter(&(&1 =~ ~r/^OTP-\d+(\.\d+)*$/)) |> Enum.sort_by(&parts/1, :desc)
    elixirs = elixir_names |> Enum.filter(&(&1 =~ ~r/^v\d+\.\d+\.\d+$/)) |> Enum.sort_by(&parts/1, :desc)

    Enum.find_value(elixirs, fn "v" <> e ->
      otp = Enum.find(otps, &(LeptonBuild.Toolchain.elixir_build(e, &1) in elixir_names))
      otp && {otp, e}
    end)
  end

  defp parts(name), do: name |> String.replace(~r/^(OTP-|v)/, "") |> String.split(".") |> Enum.map(&String.to_integer/1)
end
