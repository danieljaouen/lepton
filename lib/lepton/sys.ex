defmodule Lepton.Sys do
  @moduledoc """
  The syscall boundary.

  The BEAM can open/read/write files, sockets and device nodes on its own,
  which covers almost everything an OS userland does. A handful of
  operations need system calls ERTS does not expose (`mount(2)`,
  `finit_module(2)` and the termios/winsize `ioctl(2)`s). For exactly those
  Lepton invokes the static busybox binary shipped in the image as an opaque
  syscall shim - it is never exposed as a userland command. Everything else
  here is plain Elixir talking to procfs/sysfs.
  """

  @busybox "/bin/busybox"

  @doc """
  Is this Erlang VM Lepton itself, the OS? Lepton's VM is the init
  process (`/init` is `erlexec`, so the VM is PID 1). Another VM on a
  running Lepton (Mix, building or documenting Lepton in Lepton) is a
  program, as on a Mac: Lepton's application started there (`mix
  lepton.docs` starts it) must not run a second copy of the system's
  services: the network, USB, the memory guard, users, the bridge.
  """
  def native?, do: pid1?() and File.exists?(@busybox) and os() == :linux

  def os do
    case :os.type() do
      {:unix, :linux} -> :linux
      {:unix, :darwin} -> :darwin
      {_, other} -> other
    end
  end

  def pid1?(pid \\ System.pid()), do: to_string(pid) == "1"

  @doc """
  A ceiling on the calling process's memory (its heap, in MiB): a process
  that goes past it is stopped (and logged) rather than taking all of the
  machine's memory, which, Lepton being one Erlang VM, would take Lepton
  down with it. For terminals and multiplexer sessions, whose screens grow
  with what programs print.
  """
  def limit_memory(mib), do: Process.flag(:max_heap_size, %{size: div(mib * 1024 * 1024, 8), kill: true, error_logger: true})

  @doc """
  Whether Lepton runs in QEMU (UTM's QEMU backend, `mix lepton.qemu`): the
  firmware says so (DMI). USB devices there come through QEMU's
  passthrough (`Lepton.USB.Storage`).
  """
  def qemu? do
    case :persistent_term.get({__MODULE__, :qemu}, nil) do
      nil ->
        v = match?({:ok, "QEMU" <> _}, File.read("/sys/class/dmi/id/sys_vendor"))
        :persistent_term.put({__MODULE__, :qemu}, v)
        v

      v ->
        v
    end
  end

  @doc "Runs a busybox applet: returns {output, exit_status}."
  require Logger

  def shim(applet, args) do
    if File.exists?(@busybox) do
      port =
        Port.open({:spawn_executable, @busybox}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: [applet | args]
        ])

      collect(port, [])
    else
      {"#{applet}: not available on this host\n", 127}
    end
  end

  defp collect(port, acc) do
    receive do
      {^port, {:data, data}} -> collect(port, [acc, data])
      {^port, {:exit_status, status}} -> {IO.iodata_to_binary(acc), status}
    after
      30_000 ->
        Port.close(port)
        {IO.iodata_to_binary(acc), 124}
    end
  end

  @doc "Make a named pipe (mkfifo(3)): `:ok` or `{:error, output}`."
  def mkfifo(path) do
    {out, status} =
      cond do
        File.exists?(@busybox) -> shim("mkfifo", [path])
        exe = System.find_executable("mkfifo") -> System.cmd(exe, [path], stderr_to_stdout: true)
        true -> {"mkfifo: not available", 127}
      end

    if status == 0, do: :ok, else: {:error, out}
  end

  # -- mount(2) ----------------------------------------------------------------

  @doc """
  Mount Lepton's ext2 file system (the data partition, an encrypted
  home) with the ext4 driver where the kernel has it, which reads and
  writes ext2 as it is, and gives room back: holes punched in a file
  (`fallocate`: an encrypted home's image, when a file in it is
  deleted) and discards. The Asahi kernel serves ext2 with it already;
  the lts one has the old ext2 driver too, which can do neither: used
  when ext4's fails.
  """
  def mount_ext2(source, target, opts \\ nil) do
    Lepton.Kmod.modprobe("ext4")

    case mount("ext4", source, target, opts) do
      :ok -> :ok
      {:error, _} -> mount("ext2", source, target, opts)
    end
  end

  def mount(type, source, target, opts \\ nil) do
    File.mkdir_p(target)
    args = ["-t", type] ++ if(opts, do: ["-o", opts], else: []) ++ [source, target]

    case shim("mount", args) do
      {_, 0} -> :ok
      {out, _} -> {:error, String.trim(out)}
    end
  end

  @doc """
  Stop a native program when the Lepton process that started it ends,
  however it ends (`svc stop`, Ctrl-C, killed): `what` is its port or OS
  pid. SIGTERM, then SIGKILL after `grace` ms; nothing if it has exited.
  A port's closing alone only closes the program's input, which a
  server, say, may never read: it would go on running, holding its port.
  """
  def guard(what, owner \\ self(), grace \\ 10_000)

  def guard(port, owner, grace) when is_port(port) do
    case Port.info(port, :os_pid) do
      {:os_pid, os_pid} -> guard(os_pid, owner, grace)
      nil -> :ok
    end
  end

  def guard(os_pid, owner, grace) when is_integer(os_pid) do
    # (part of the owner's process: svc stop waits for it)
    Lepton.Proc.own_native(os_pid, owner)

    spawn(fn ->
      ref = Process.monitor(owner)

      receive do
        {:DOWN, ^ref, _, _, _} ->
          if os_alive?(os_pid) do
            shim("kill", ["-TERM", to_string(os_pid)])
            Enum.find(1..div(grace, 100)//1, fn _ -> not os_alive?(os_pid) || (Process.sleep(100) && false) end)
            if os_alive?(os_pid), do: shim("kill", ["-KILL", to_string(os_pid)])
          end
      end
    end)

    :ok
  end

  @doc """
  Wait (up to `timeout` ms) until the native programs `os_pids` have
  exited; then SIGKILL any still running. `:ok`, or `:killed`.
  """
  def await_exit(os_pids, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait_exit(os_pids, deadline)
  end

  defp wait_exit(os_pids, deadline) do
    case Enum.filter(os_pids, &os_alive?/1) do
      [] ->
        :ok

      left ->
        if System.monotonic_time(:millisecond) < deadline do
          Process.sleep(50)
          wait_exit(left, deadline)
        else
          for p <- left, do: shim("kill", ["-KILL", to_string(p)])
          :killed
        end
    end
  end

  @doc "Whether native program `os_pid` is running (and not a zombie: its parent, the port's helper, reaps it)."
  def os_alive?(os_pid) do
    case File.read("/proc/#{os_pid}/stat") do
      {:ok, stat} -> not String.contains?(stat, ") Z ")
      _ -> false
    end
  end

  # -- Linux processes (`ps -e`, `kill kPID`) ------------------------------------------------------

  @doc """
  The Linux processes under Lepton (from `proc`, /proc): `%{pid, ppid,
  state, uid, comm, cmd}`, by pid. `cmd` is the command line, or
  `[comm]` for a kernel thread (which has none).
  """
  def os_processes(proc \\ "/proc") do
    case File.ls(proc) do
      {:ok, entries} ->
        entries
        |> Enum.flat_map(fn e -> if Regex.match?(~r/^\d+$/, e), do: [String.to_integer(e)], else: [] end)
        |> Enum.sort()
        |> Enum.flat_map(fn pid -> List.wrap(os_process(pid, proc)) end)

      _ ->
        []
    end
  end

  @doc "One Linux process (see `os_processes/1`), or nil."
  def os_process(pid, proc \\ "/proc") do
    dir = Path.join(proc, to_string(pid))

    with {:ok, stat} <- File.read(Path.join(dir, "stat")),
         # (comm may hold spaces and parentheses: it ends at the last ") ")
         [_, comm, rest] <- Regex.run(~r/^\d+ \((.*)\) (.*)$/s, stat),
         [state, ppid | _] <- String.split(rest, " ") do
      cmd =
        case File.read(Path.join(dir, "cmdline")) do
          {:ok, ""} -> "[#{comm}]"
          {:ok, line} -> line |> String.trim_trailing(<<0>>) |> String.replace(<<0>>, " ")
          _ -> "[#{comm}]"
        end

      %{pid: pid, ppid: String.to_integer(ppid), state: state, uid: os_uid(dir), comm: comm, cmd: cmd}
    else
      _ -> nil
    end
  end

  # The real user ID (`Uid:`'s first field).
  defp os_uid(dir) do
    with {:ok, status} <- File.read(Path.join(dir, "status")),
         [_, uid] <- Regex.run(~r/^Uid:\s+(\d+)/m, status) do
      String.to_integer(uid)
    else
      _ -> nil
    end
  end

  @os_signals %{term: "TERM", kill: "KILL", stop: "STOP", cont: "CONT", hup: "HUP"}

  @doc """
  Send `sig` (`:term`, `:kill`, `:stop`, `:cont`, `:hup`) to Linux
  process `pid` on behalf of user ID `uid`: `:ok` or `{:error, :esrch |
  :eperm}`. Lepton's VM runs as root, so this checks what the kernel
  would for the user: root may signal any process, others only their
  own. Lepton's own processes are never signalled: PID 1, the Erlang VM
  and its port helper (every program Lepton runs would go with them),
  and kernel threads.
  """
  def os_signal(pid, sig, uid) do
    case os_process(pid) do
      nil -> {:error, :esrch}
      p -> if os_signal_allowed?(p, uid, own_pids()), do: send_os_signal(pid, sig), else: {:error, :eperm}
    end
  end

  @doc false
  # Whether user `uid` may signal Linux process `p` (`own`: Lepton's own OS pids).
  def os_signal_allowed?(p, uid, own) do
    p.pid not in own and p.state != "Z" and not String.starts_with?(p.cmd, "[") and (uid == 0 or p.uid == uid)
  end

  # PID 1, this VM, and its children that run the ports (erl_child_setup).
  defp own_pids do
    beam = String.to_integer(System.pid())
    helpers = for p <- os_processes(), p.ppid == beam, p.comm in ["erl_child_setup", "inet_gethost"], do: p.pid
    [1, beam | helpers]
  end

  defp send_os_signal(pid, sig) do
    case shim("kill", ["-" <> Map.get(@os_signals, sig, "TERM"), to_string(pid)]) do
      {_, 0} -> :ok
      _ -> if os_alive?(pid), do: {:error, :eperm}, else: {:error, :esrch}
    end
  end

  @doc "Unmount `target`; `lazy: true` detaches it even while busy (a device that is gone)."
  def umount(target, opts \\ []) do
    case shim("umount", if(opts[:lazy], do: ["-l", target], else: [target])) do
      {_, 0} -> :ok
      {out, _} -> {:error, String.trim(out)}
    end
  end

  @doc """
  A file system's size, space used and available to users, in bytes
  (statfs, through the shim's `stat -f`): `{:ok, %{size, used, avail}}`
  or `:error`.
  """
  def statfs(path) do
    case shim("stat", ["-f", "-c", "%S %b %f %a", path]) do
      {out, 0} ->
        case out |> String.split() |> Enum.map(&Integer.parse/1) do
          [{bs, ""}, {blocks, ""}, {free, ""}, {avail, ""}] -> {:ok, %{size: blocks * bs, used: (blocks - free) * bs, avail: avail * bs}}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  def mounts do
    case File.read("/proc/mounts") do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true),
            [dev, dir, type, opts | _] <- [String.split(line)] do
          %{device: dev, dir: dir, type: type, options: opts}
        end

      _ ->
        []
    end
  end

  # -- finit_module(2) ---------------------------------------------------------

  def insmod(path, params \\ []) do
    case shim("insmod", [path | params]) do
      {_, 0} -> :ok
      {out, _} -> {:error, String.trim(out)}
    end
  end

  # -- termios / winsize ioctls -----------------------------------------------

  # Port programs run as session leaders (ERTS calls setsid). A session
  # leader that opens a tty without O_NOCTTY makes it its controlling
  # terminal, and its exit then hangs the line up, turning every other open
  # descriptor into EIO. So stty runs as a *child* of the shim shell, which
  # never opens the device itself (the trailing `:` stops it exec'ing stty).
  defp stty(device, args) do
    # (Applets are invoked through the busybox binary: there are no applet
    # symlinks on PATH, by design.)
    shim("sh", ["-c", ~s(#{@busybox} stty -F "$0" "$@"; s=$?; :; exit $s), device | args])
  end

  def tty_raw(device) do
    case stty(device, ["raw", "-echo", "-ixon", "-icrnl", "-opost"]) do
      {_, 0} -> :ok
      {out, _} -> {:error, String.trim(out)}
    end
  end

  def tty_size(device) do
    with {out, 0} <- stty(device, ["size"]),
         [rows, cols] <- out |> String.trim() |> String.split(),
         {rows, ""} when rows > 0 <- Integer.parse(rows),
         {cols, ""} when cols > 0 <- Integer.parse(cols) do
      {:ok, {rows, cols}}
    else
      _ -> :error
    end
  end

  def set_tty_size(device, {rows, cols}) do
    stty(device, ["rows", to_string(rows), "cols", to_string(cols)])
    :ok
  end

  # -- procfs / sysfs ----------------------------------------------------------

  def hostname do
    case File.read("/proc/sys/kernel/hostname") do
      {:ok, name} -> String.trim(name)
      _ -> :inet.gethostname() |> elem(1) |> to_string()
    end
  end

  def set_hostname(name) do
    if native?(), do: File.write("/proc/sys/kernel/hostname", name), else: {:error, :eperm}
  end

  def cmdline do
    case File.read("/proc/cmdline") do
      {:ok, text} -> String.trim(text)
      _ -> ""
    end
  end

  def cmdline_flag?(flag), do: flag in String.split(cmdline())

  def kernel_release do
    case File.read("/proc/sys/kernel/osrelease") do
      {:ok, v} -> String.trim(v)
      _ -> :os.version() |> Tuple.to_list() |> Enum.join(".")
    end
  end

  def uptime_seconds do
    case File.read("/proc/uptime") do
      {:ok, text} -> text |> String.split() |> hd() |> String.to_float()
      _ -> :erlang.statistics(:wall_clock) |> elem(0) |> Kernel./(1000)
    end
  end

  def meminfo do
    case File.read("/proc/meminfo") do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true),
            [k, v | _] <- [String.split(line, [":", " "], trim: true)],
            into: %{} do
          {k, String.to_integer(v) * 1024}
        end

      _ ->
        total = :erlang.memory(:total)
        %{"MemTotal" => total, "MemFree" => 0, "MemAvailable" => 0}
    end
  end

  def loadavg do
    case File.read("/proc/loadavg") do
      {:ok, text} -> text |> String.split() |> Enum.take(3) |> Enum.join(" ")
      _ -> "0.00 0.00 0.00"
    end
  end

  # -- power -------------------------------------------------------------------

  @doc """
  Write out everything waiting for the disks, and wait until it's
  written (sync(2), through the shim). SysRq's emergency sync, the
  fallback, only starts it.
  """
  def sync do
    case shim("sync", []) do
      {_, 0} -> :ok
      _ -> sysrq("s")
    end
  end

  def poweroff do
    # tmux sessions saved as they are, to come back (Lepton.Mux.Resurrect)
    Lepton.Mux.Resurrect.save_all()
    # and the desktop's app windows, to open again where they were
    Lepton.Photon.save_session()
    # Apps first, so none is cut off by the read-only remount (Firefox's tabs come back).
    Lepton.Apps.quit_all()
    # Then USB drives and sshfs, while the network is still up (an sshfs
    # mount writes its last changes to the server as it goes).
    unmount_drives()
    Lepton.Services.stop_all()
    Lepton.Postgres.await_stopped()
    Lepton.Tor.await_stopped()
    # (encrypted homes closed: their images are on the data partition)
    Lepton.Home.close_all()
    Lepton.Persist.shutdown()
    sync()
    kernel("poweroff", "o")
  end

  def reboot do
    Lepton.Mux.Resurrect.save_all()
    Lepton.Photon.save_session()
    # Apps first, so none is cut off by the read-only remount (Firefox's tabs come back).
    Lepton.Apps.quit_all()
    unmount_drives()
    Lepton.Services.stop_all()
    Lepton.Postgres.await_stopped()
    Lepton.Tor.await_stopped()
    # (encrypted homes closed: their images are on the data partition)
    Lepton.Home.close_all()
    Lepton.Persist.shutdown()
    sync()
    kernel("reboot", "b")
  end

  @doc """
  Before powering off: unmount the drives (USB drives, other disks) and
  sshfs mounts, deepest first, so what was written to them is all there.
  One still in use is made read-only instead (its writes flushed), and a
  mount that doesn't answer in `timeout` ms (an sshfs server gone) is
  let go. The data partition isn't one of them: `Lepton.Persist.shutdown/0`
  makes it read-only. `[{dir, :ok | :read_only | :failed | :let_go}]`.
  """
  def unmount_drives(mounts \\ mounts(), timeout \\ 10_000) do
    # (written out first: one that can't be unmounted or made read-only still has it all)
    if to_unmount(mounts) != [], do: sync()

    for m <- to_unmount(mounts) do
      task =
        Task.async(fn ->
          case umount(m.dir) do
            :ok -> :ok
            {:error, _} -> if elem(shim("mount", ["-o", "remount,ro", m.dir]), 1) == 0, do: :read_only, else: :failed
          end
        end)

      result =
        case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
          {:ok, r} -> r
          nil ->
            umount(m.dir, lazy: true)
            :let_go
        end

      said = %{ok: "unmounted", read_only: "in use: made read-only", failed: "in use: left mounted", let_go: "not answering: let go"}
      Logger.info("shutdown: #{m.dir} (#{m.device}) #{said[result]}")
      {m.dir, result}
    end
  end

  @doc """
  The mounts `unmount_drives/2` takes down: disks' (a device under /dev)
  other than the data partition's, FUSE ones (sshfs) and a VM's shared
  folders (9p), the deepest first.
  """
  def to_unmount(mounts) do
    persist = Enum.find_value(mounts, &(&1.dir == "/persist" && &1.device))

    mounts
    |> Enum.filter(fn m ->
      (String.starts_with?(m.device, "/dev/") and m.device != persist and m.dir != "/") or String.starts_with?(m.type, "fuse") or m.type == "9p"
    end)
    |> Enum.sort_by(&(-length(Path.split(&1.dir))))
  end

  # The kernel's reboot(2), as busybox's `reboot -f` and `poweroff -f`
  # call it: the drivers shut their devices down first (the Wi-Fi's stops
  # its chip), then the machine's handler (a Mac's SMC) restarts or powers
  # off. SysRq-B, used before, is the emergency restart, which shuts no
  # driver down. SysRq stays for when busybox can't (it returns only then).
  defp kernel(applet, key) do
    if native?(), do: shim(applet, ["-f"])
    sysrq(key)
  end

  defp sysrq(key) do
    if native?() do
      File.write("/proc/sys/kernel/sysrq", "1")
      File.write("/proc/sysrq-trigger", key)
    else
      {:error, :not_native}
    end
  end
end
