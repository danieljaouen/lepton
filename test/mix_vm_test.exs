defmodule Lepton.MixVMTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  test "mix runs in a VM of its own" do
    {out, status} = sh("mix --version")
    assert status == 0
    assert out =~ "Mix #{System.version()}"
  end

  test "outside a project, Mix itself says so" do
    {out, status} = sh("cd #{tmp_dir("nomix")} && mix compile 2>&1")
    assert status != 0
    assert out =~ "mix.exs"
  end

  test "input is read only when Mix stops at a question" do
    assert Lepton.MixVM.prompt?("Shall I install Hex? (if running non-interactively, use \"mix local.hex --force\") [Yn] ")
    assert Lepton.MixVM.prompt?("Fetch and install dependencies? [Yn]")
    assert Lepton.MixVM.prompt?("Are you sure? ")
    refute Lepton.MixVM.prompt?("Compiling 12 files (.ex)")
    refute Lepton.MixVM.prompt?("")
  end

  # The Phoenix guide's production setup, in small: a project with a Hex
  # dependency, built as root, run by a service as www-data. www-data has
  # no Hex of its own until `sudo -u www-data mix local.hex --force`; the
  # service's log says so until then, and runs the project after.
  @tag :native
  @tag :network
  @tag timeout: 900_000
  test "a Mix project as a www-data service: Hex for www-data, through sudo -u" do
    alias Lepton.Services
    units = tmp_dir("mixsvc-units")
    System.put_env("LEPTON_SERVICE_PATH", units)
    on_exit(fn -> Services.stop("mixapp"); System.delete_env("LEPTON_SERVICE_PATH") end)
    www = Lepton.Users.lookup("www-data").home
    File.rm_rf(Path.join(www, ".mix"))

    app = Path.join("/srv", "lepton-mixapp-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(app, "lib"))
    on_exit(fn -> File.rm_rf(app) end)

    File.write!(Path.join(app, "mix.exs"), """
    defmodule MixApp.MixProject do
      use Mix.Project
      def project, do: [app: :mix_app, version: "0.1.0", deps: [{:jason, "~> 1.4"}]]
    end
    """)

    root_home = tmp_dir("mixsvc-root")
    as_root = fn cmd -> sh(cmd <> " 2>&1", cwd: app, home: root_home) end
    assert {_, 0} = as_root.("mix local.hex --force")
    assert {_, 0} = as_root.("mix deps.get")
    assert {_, 0} = as_root.("MIX_ENV=prod mix compile")
    assert {_, 0} = sh("chown -R www-data #{app}")

    File.write!(Path.join(units, "mixapp.service"), """
    [Service]
    ExecStart=mix run -e 'IO.puts("encoded: " <> Jason.encode!(%{ok: 1}))'
    WorkingDirectory=#{app}
    User=www-data
    Environment=MIX_ENV=prod
    """)

    run_service = fn ->
      {:ok, _} = Services.start("mixapp")
      Enum.find_value(1..600, fn _ -> Services.status("mixapp").state in [:inactive, :failed] || (Process.sleep(200) && nil) end)
      Enum.join(Services.logs("mixapp", 40), "\n")
    end

    logs = run_service.()
    assert logs =~ "Mix requires the Hex package manager"
    assert logs =~ "sudo -u www-data mix local.hex --force"

    assert {_, 0} = sh("sudo -u www-data mix local.hex --force 2>&1", cwd: app)
    assert File.dir?(Path.join(www, ".mix/archives"))
    logs = run_service.()
    assert logs =~ ~s(encoded: {"ok":1}), logs
    assert Services.status("mixapp").state == :inactive
  end

  @tag :native
  test "the VM is stopped when its Lepton process ends, however it ends" do
    port = Port.open({:spawn_executable, "/bin/busybox"}, [:binary, :exit_status, args: ["sleep", "60"]])
    {:os_pid, os_pid} = Port.info(port, :os_pid)
    owner = spawn(fn -> receive do: (:go -> :ok) end)
    Lepton.MixVM.guard(os_pid, owner, 2000)
    Process.exit(owner, :kill)
    assert_receive {^port, {:exit_status, _}}, 5000
  end
end
