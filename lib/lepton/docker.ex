defmodule Lepton.Docker do
  @moduledoc """
  Docker: Alpine's Docker Engine (`dockerd`, containerd, runc), installed
  as an app (`Lepton.Apps`, `docker`; `sudo app install docker`), run as
  the `docker` service, and its `docker` command (with Compose and
  Buildx).

  What a Linux distribution's packaging would do, Lepton does here:

    * **cgroups**: `runc` puts each container in a control group, so
      cgroup v2 is mounted at `/sys/fs/cgroup` (Lepton mounts none of
      its own).
    * **The root in memory**: Lepton always runs from its initramfs,
      where `pivot_root`, which runc changes a container's root with,
      can't work. `DOCKER_RAMDISK=true` has it move the root and
      `chroot` instead.
    * **Images and containers on disk**: the data root is
      `/var/lib/lepton/docker`, the data partition of an installed system
      (in memory on the live ISO, as everything else there).
    * **Networks**: the kernel modules for the bridge, veth pairs,
      overlayfs and NAT are loaded, and IP forwarding is on (containers
      reach the network through `docker0`). Lepton has no firewall of its
      own for Docker's rules to collide with.
    * **Who may use it**: Docker's socket lets anyone who can write to it
      be root, as `sudo` does, so it belongs to the `sudo` group, and
      Lepton runs `docker` for the members of that group with that group
      (`Lepton.RunAs` drops supplementary groups). Others are told so.

  `serve/1` runs `dockerd` (the `dockerd server` command, which the
  `docker` service runs); `prepare/0` does the above first.
  """

  alias Lepton.{Apps, Persist}

  @app "docker"
  @socket "/run/docker.sock"

  # The kernel's parts Docker uses, loaded before it starts (the kernel
  # would ask for some itself, through modprobe; not all of them).
  # (Alpine's iptables is iptables-nft: nftables underneath, through nft_compat.)
  @modules ~w(overlay bridge br_netfilter veth nfnetlink nf_conntrack nf_nat nf_tables nft_compat nft_chain_nat nft_ct nft_masq nft_nat
              xt_MASQUERADE xt_addrtype xt_conntrack xt_nat xt_comment xt_mark xt_tcpudp ipt_REJECT ip6t_REJECT)

  def app, do: @app
  def socket, do: @socket
  def installed?, do: Apps.installed?(@app)
  def version, do: Apps.version(@app)
  def prefix, do: Apps.dir(@app)
  def data_root, do: Persist.state_path("docker")

  @bin_dirs ~w(usr/bin usr/sbin bin sbin usr/libexec/docker)

  @doc "The app's programs first, then the system's."
  def path(prefix \\ prefix()), do: Enum.map_join(@bin_dirs, ":", &Path.join(prefix, &1)) <> ":/bin:/sbin:/usr/bin:/usr/sbin"

  @doc "`dockerd`'s arguments."
  def daemon_args do
    ["--data-root", data_root(), "--exec-root", "/run/docker", "--pidfile", "/run/docker.pid", "-H", "unix://" <> @socket, "--group", Integer.to_string(Lepton.Users.group_id("sudo") || 27)]
  end

  @doc "`dockerd`'s environment."
  # (XTABLES_LIBDIR: iptables's extensions, -m addrtype and the like, are in the app, not /usr/lib/xtables)
  def daemon_env(prefix \\ prefix()), do: %{"PATH" => path(prefix), "DOCKER_RAMDISK" => "true", "HOME" => "/root", "XTABLES_LIBDIR" => Path.join(prefix, "usr/lib/xtables")}

  # -- getting the system ready ------------------------------------------------------------------

  @doc """
  Get the system ready for `dockerd` (each start): cgroup v2, the kernel
  modules, IP forwarding, `/var/run`, the data root, and the CLI's
  plugins where it looks for them. `:ok`, or `{:error, why}`.
  """
  def prepare do
    with :ok <- cgroups() do
      for m <- @modules, do: Lepton.Kmod.modprobe(m)
      File.write("/proc/sys/net/ipv4/ip_forward", "1")
      File.write("/proc/sys/net/ipv6/conf/all/forwarding", "1")
      run_link()
      File.mkdir_p!(data_root())
      File.chmod(data_root(), 0o710)
      File.mkdir_p("/etc/docker")
      plugins()
      :ok
    end
  end

  @doc "Is cgroup v2 mounted at `/sys/fs/cgroup`?"
  def cgroups? do
    case File.read("/proc/self/mounts") do
      {:ok, text} -> Regex.match?(~r{^\S+ /sys/fs/cgroup cgroup2 }m, text)
      _ -> false
    end
  end

  defp cgroups do
    if cgroups?() do
      :ok
    else
      File.mkdir_p("/sys/fs/cgroup")

      case Lepton.Sys.shim("mount", ["-t", "cgroup2", "-o", "nsdelegate", "cgroup2", "/sys/fs/cgroup"]) do
        {_, 0} -> :ok
        {out, _} -> {:error, "can't mount cgroup2 on /sys/fs/cgroup: #{String.trim(out)}"}
      end
    end
  end

  # /var/run: where programs (Docker's CLI and containerd among them) look
  # for /run's sockets.
  defp run_link do
    case File.read_link("/var/run") do
      {:ok, _} -> :ok
      _ -> unless File.exists?("/var/run"), do: File.ln_s("/run", "/var/run")
    end
  end

  @doc """
  The CLI's plugins (Compose, Buildx) where `docker` looks for them:
  `/usr/libexec/docker/cli-plugins`, a link to the app's (on a native
  system; the root is in memory, so each boot).
  """
  def plugins(prefix \\ prefix()) do
    if Lepton.Sys.native?() do
      link = "/usr/libexec/docker/cli-plugins"
      target = Path.join(prefix, "usr/libexec/docker/cli-plugins")

      if File.dir?(target) and File.read_link(link) != {:ok, target} do
        File.mkdir_p("/usr/libexec/docker")
        File.rm(link)
        File.ln_s(target, link)
      end
    end

    :ok
  end

  @doc """
  Just installed (`app install docker`): the `docker` service enabled
  (it starts at boot) and started. `{:ok, how}`, `how` saying whether
  it's running.
  """
  def installed do
    Lepton.Services.set_enabled("docker", true)

    case Lepton.Services.start("docker") do
      {:ok, _} ->
        # (it answers on its socket within a few seconds)
        up? = Enum.any?(1..100, fn _ -> running?() || (Process.sleep(200) && false) end)
        {:ok, if(up?, do: :running, else: :starting)}

      {:error, e} ->
        {:error, e}
    end
  end

  @doc "Being removed (`app remove docker`): the service stopped and no longer started at boot. Images stay."
  def removed do
    Lepton.Services.stop("docker")
    Lepton.Services.set_enabled("docker", false)
    File.rm("/usr/libexec/docker/cli-plugins")
    :ok
  catch
    _, _ -> :ok
  end

  # -- the daemon ------------------------------------------------------------------------------------

  @doc """
  Run `dockerd` until it exits, `out` getting its output (the `dockerd
  server` command, which the `docker` service runs). Returns its exit
  status; if the calling process ends first (the service stopped),
  dockerd is told to stop, and given 30 s to stop its containers.
  """
  def serve(out) do
    with true <- installed?() || {:error, "Docker isn't installed (sudo app install docker)"},
         :ok <- prepare() do
      if Lepton.Sys.native?(), do: Apps.musl_path(prefix())
      exe = Path.join(prefix(), "usr/bin/dockerd")
      port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: daemon_args(), cd: "/", env: charlists(daemon_env())])
      Lepton.Sys.guard(port, self(), 30_000)
      out.("Docker #{version()} is starting: #{@socket}, data in #{data_root()}\n")
      relay(port, out)
    end
  end

  defp relay(port, out) do
    receive do
      {^port, {:data, d}} ->
        out.(d)
        relay(port, out)

      {^port, {:exit_status, s}} ->
        s
    end
  end

  defp charlists(env), do: for({k, v} <- env, do: {String.to_charlist(k), String.to_charlist(v)})

  @doc "Is dockerd answering on its socket?"
  def running? do
    case :gen_tcp.connect({:local, String.to_charlist(@socket)}, 0, [:binary, active: false], 500) do
      {:ok, s} ->
        :gen_tcp.send(s, "GET /_ping HTTP/1.0\r\n\r\n")
        reply = :gen_tcp.recv(s, 0, 2000)
        :gen_tcp.close(s)
        match?({:ok, "HTTP/1." <> _}, reply)

      _ ->
        false
    end
  end

  # -- the docker command ----------------------------------------------------------------------------

  @doc """
  Who may use Docker: root, and the members of the `sudo` group (its
  socket lets them be root anyway). `{:ok, account}` to run the CLI as
  (with the `sudo` group, for the socket), or `{:error, why}`.
  """
  def client_account(name) do
    cond do
      name == "root" ->
        {:ok, Lepton.Users.get("root")}

      Lepton.Users.sudoer?(name) ->
        case Lepton.Users.lookup(name) do
          nil -> {:error, "no account #{name}"}
          user -> {:ok, %{user | gid: Lepton.Users.group_id("sudo")}}
        end

      true ->
        {:error, "only root and the sudo group can use Docker (its socket gives root's rights): sudo docker ..."}
    end
  end

  @doc "Run the `docker` CLI with `args` for `ctx`; the exit status."
  def cli(args, ctx) do
    with true <- installed?() || {:error, "Docker isn't installed: sudo app install docker"},
         {:ok, user} <- client_account(ctx.user) do
      prefix = prefix()
      if Lepton.Sys.native?(), do: Apps.musl_path(prefix)
      plugins(prefix)
      env = ctx.env |> Map.put("HOME", ctx.env["HOME"] || user.home) |> Map.put("PATH", path(prefix) <> ":" <> (ctx.env["PATH"] || "/bin")) |> Map.put_new("DOCKER_HOST", "unix://" <> @socket)
      exe = Path.join(prefix, "usr/bin/docker")
      Lepton.Apps.Terminal.run(Lepton.Chroot.script() || Path.join(Apps.dir("docker"), "usr/bin/script"), [exe | args], ctx, user, env)
    else
      {:error, why} ->
        Lepton.IO.err(ctx, "docker: " <> why)
        1
    end
  end
end
