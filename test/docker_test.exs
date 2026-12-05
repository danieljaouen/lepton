defmodule Lepton.DockerTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.{Docker, Services}

  test "the app: Docker Engine, the CLI, Compose and Buildx, without OpenRC; a service, off until installed" do
    app = Lepton.Apps.get_builtin("docker")
    assert app.packages == ["docker", "docker-cli-compose", "docker-cli-buildx"]
    assert Regex.match?(app.exclude, "docker-openrc") and Regex.match?(app.exclude, "openrc") and Regex.match?(app.exclude, "busybox")
    refute Regex.match?(app.exclude, "docker-engine")

    unit = File.read!(Path.join(Services.system_dir(), "docker.service"))
    assert unit =~ "ExecStart=dockerd server"
    # (not started at boot until `app install docker` enables it)
    refute unit =~ "WantedBy"
  end

  test "dockerd's settings: the root in memory, data on the data partition, the socket for the sudo group" do
    args = Docker.daemon_args()
    assert ["--data-root", root | _] = args
    assert root == Path.join(Lepton.Persist.state_dir(), "docker")
    assert Enum.chunk_every(args, 2) |> Enum.member?(["--group", "27"])
    assert Enum.chunk_every(args, 2) |> Enum.member?(["-H", "unix:///run/docker.sock"])
    env = Docker.daemon_env("/apps/docker")
    assert env["DOCKER_RAMDISK"] == "true"
    assert env["XTABLES_LIBDIR"] == "/apps/docker/usr/lib/xtables"
    assert String.starts_with?(env["PATH"], "/apps/docker/usr/bin:/apps/docker/usr/sbin:")
  end

  test "who may use docker: root, and the sudo group (with that group, for the socket); others are told why" do
    assert {:ok, %{uid: 0}} = Docker.client_account("root")
    assert {:error, why} = Docker.client_account("nobody-here")
    assert why =~ "only root and the sudo group"
  end

  test "docker and dockerd, Docker not installed" do
    unless Docker.installed?() do
      assert {"", 1} = sh("docker ps")
      assert {"Docker isn't installed. Install it with: sudo app install docker\n", 1} = sh("dockerd")
    end

    assert {"", 2} = sh("dockerd frob")
  end

  # Inside Lepton: Docker installed from Alpine (the network), its service
  # started, an image made from Lepton's busybox, and containers: run,
  # in a cgroup, on the bridge (reaching Lepton), and a published port.
  @tag :native
  @tag :network
  @tag timeout: 900_000
  test "Docker inside Lepton: installed, started, a container runs, networks and ports work" do
    # Installed here: removed again, with its images, after (on the live
    # system they're all in memory: 300 MB the tests after this one need).
    installed_here = not Docker.installed?()

    on_exit(fn ->
      Services.stop("docker")

      if installed_here do
        Lepton.Apps.remove("docker")
        File.rm_rf(Docker.data_root())
      end
    end)

    if installed_here, do: assert(:ok = Lepton.Apps.install("docker"))

    assert {:ok, _} = Docker.installed()
    assert Enum.any?(1..150, fn _ -> Docker.running?() || (Process.sleep(200) && false) end), "dockerd didn't answer:\n" <> Enum.join(Services.logs("docker", 60), "\n")
    assert Docker.cgroups?()
    assert {out, 0} = sh("dockerd")
    assert out =~ "running, on /run/docker.sock"
    assert out =~ "starts at boot"

    assert {out, 0} = sh("docker version --format '{{.Server.Version}}'")
    assert out =~ ~r/^\d+\.\d+/
    # Compose and Buildx, found where the CLI looks for them.
    assert {out, 0} = sh("docker compose version")
    assert out =~ "Docker Compose"
    assert {_, 0} = sh("docker buildx version")

    # An image of one file: Lepton's (static) busybox.
    dir = tmp_dir("docker-image")
    File.mkdir_p!(Path.join(dir, "bin"))
    File.cp!("/bin/busybox", Path.join(dir, "bin/busybox"))
    File.mkdir_p!(Path.join(dir, "tmp"))
    tar = Path.join(tmp_dir("docker-tar"), "image.tar")
    :ok = :erl_tar.create(String.to_charlist(tar), [{~c"bin/busybox", String.to_charlist(Path.join(dir, "bin/busybox"))}, {~c"tmp", String.to_charlist(Path.join(dir, "tmp"))}])
    assert {_, 0} = sh("docker import #{tar} lepton-busybox:test")

    # A container runs, in its own cgroup, as root inside it, in its own PID namespace.
    assert {"hello from a container\n", 0} = sh("docker run --rm lepton-busybox:test /bin/busybox echo hello from a container")
    assert {"1\n", 0} = sh("docker run --rm lepton-busybox:test /bin/busybox sh -c 'echo $$'")
    assert {cg, 0} = sh("docker run --rm lepton-busybox:test /bin/busybox cat /proc/self/cgroup")
    assert cg =~ ~r/^0::\//
    # Its exit status is docker's.
    assert {"", 3} = sh("docker run --rm lepton-busybox:test /bin/busybox sh -c 'exit 3'")

    # The bridge: a container reaches Lepton at docker0's address.
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, ip: {0, 0, 0, 0}, reuseaddr: true])
    {:ok, port} = :inet.port(listen)
    spawn_link(fn -> {:ok, s} = :gen_tcp.accept(listen, 60_000); :gen_tcp.send(s, "hi from Lepton\n"); :gen_tcp.close(s) end)
    assert {"hi from Lepton\n", 0} = sh("docker run --rm lepton-busybox:test /bin/busybox nc 172.17.0.1 #{port}")

    # A published port: Lepton reaches a server in a container.
    assert {id, 0} = sh("docker run -d -p 18080:80 lepton-busybox:test /bin/busybox sh -c 'echo served from a container | /bin/busybox nc -l -p 80'")
    on_exit(fn -> sh("docker rm -f #{String.trim(id)}") end)

    got =
      Enum.find_value(1..50, fn _ ->
        with {:ok, s} <- :gen_tcp.connect(~c"127.0.0.1", 18080, [:binary, active: false], 1000),
             {:ok, data} <- :gen_tcp.recv(s, 0, 5000) do
          :gen_tcp.close(s)
          data
        else
          _ -> Process.sleep(200); nil
        end
      end)

    assert got == "served from a container\n"
    assert {_, 0} = sh("docker rm -f #{String.trim(id)}")

    # A user in the sudo group uses docker as themselves (with that group,
    # for the socket); one who isn't is told why.
    {:ok, _} = Lepton.Users.create("dockeruser", "a password", sudo: true)
    {:ok, _} = Lepton.Users.create("plainuser", "a password", sudo: false)

    on_exit(fn ->
      Lepton.Users.delete("dockeruser", remove_home: true)
      Lepton.Users.delete("plainuser", remove_home: true)
    end)

    assert {"from a user\n", 0} = sh("docker run --rm lepton-busybox:test /bin/busybox echo from a user", user: "dockeruser", home: "/home/dockeruser")
    assert {"", 1} = sh("docker ps", user: "plainuser", home: "/home/plainuser")

    # An image from Docker Hub (its arm64 build), over TLS.
    assert {out, 0} = sh("docker run --rm hello-world")
    assert out =~ "Hello from Docker!"

    # The images stay on the data root.
    assert {out, 0} = sh("docker images --format '{{.Repository}}:{{.Tag}}'")
    assert out =~ "lepton-busybox:test"
    assert {_, 0} = sh("docker rmi lepton-busybox:test")
  end
end
