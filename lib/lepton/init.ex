defmodule Lepton.Init do
  @moduledoc """
  PID 1.

  The kernel executes ERTS directly as `/init` (see the kernel command line
  in `LeptonBuild.Image`), and ERTS calls `main/0`. From here:

    1. mount the virtual filesystems (`/proc`, `/sys`, `/dev`, `/run`)
    2. quiet the kernel log, set the hostname
    3. load drivers (display, keyboard, network)
    4. start the Lepton application (process table, services)
    5. bring up networking in the background
    6. start a login session on every available console
  """

  require Logger

  alias Lepton.Sys

  @consoles ["/dev/tty1", "/dev/ttyAMA0", "/dev/hvc0"]

  # Bus drivers every virtio device needs (modules in linux-lts).
  @transports ["virtio_pci", "virtio_mmio"]

  @drivers [
    # display: see load_display/0
    # consoles: hvc0 under Apple Virtualization
    "virtio_console",
    # keyboards: USB (UTM/QEMU default) and virtio-input (Apple Virtualization)
    "xhci-pci",
    "ehci-pci",
    "ohci-pci",
    "usbhid",
    "hid-generic",
    "virtio_input",
    "evdev",
    # network, entropy, disks
    "virtio_net",
    "af_packet",
    "virtio_rng",
    "virtio_blk",
    "virtio_scsi",
    "sr_mod",
    "isofs",
    # installed systems: USB / SCSI / NVMe disks, ext2 data partition
    "usb-storage",
    "uas",
    "mmc_block",
    "sd_mod",
    "nvme",
    "ext4",
    "ext2"
  ]

  def main do
    # `-s` runs us inside init's boot sequence; return promptly.
    spawn(fn -> boot() end)
    :ok
  end

  def boot do
    t0 = System.monotonic_time(:millisecond)
    Application.load(:lepton)

    if Sys.pid1?() do
      early_mounts()
      mac = Lepton.Asahi.mac?()
      # On a Mac, until its display driver runs, only the kernel's early
      # console is on the screen: what Lepton says goes to the kernel log
      # too, and the log stays loud enough to show it, and the kernel's
      # errors, but not its warnings: a Mac's drivers always have some, and
      # `dmesg` and a verbose boot show them (quiet_console/0).
      if mac, do: :persistent_term.put({__MODULE__, :kmsg}, true)
      cond do
        not mac -> File.write("/proc/sys/kernel/printk", "1 4 1 7")
        verbose?() -> :ok
        true -> File.write("/proc/sys/kernel/printk", "4 4 1 7")
      end
      Sys.set_hostname(hostname())
      configure_logger()
      say("Lepton OS #{version()} booting on Linux #{Sys.kernel_release()}")

      # A verbose boot names each driver before it loads, so one that hangs
      # the machine is the last name on the screen.
      if verbose?() do
        Lepton.Kmod.announce_with(fn mod ->
          say("loading #{mod}")
          # (on a Mac, time for the early console to draw it)
          if mac, do: Process.sleep(20)
        end)
      end

      load_drivers(mac)
      # A Mac with Apple silicon: its Wi-Fi and Bluetooth firmware, from its EFI partition
      Lepton.Asahi.setup()
      Lepton.Kmod.announce_with(nil)
      # The GPU (a Mac's): every user's programs may draw with it (Lepton.GPU)
      Lepton.GPU.open_render_nodes()
      # (a display whose driver waited for others the rounds brought)
      if mac and :persistent_term.get({__MODULE__, :kmsg}, false) and display?(), do: on_screen()
    end

    {:ok, _} = Application.ensure_all_started(:lepton)

    if Sys.pid1?() do
      wait_for_data_partition()
      verbose("storage: #{Lepton.Persist.mount()}")
      if Lepton.Persist.installed?(), do: keep_log()
      # Services that started before the data partition read their settings again.
      Lepton.Sound.reload()
      Lepton.Keyboard.reload()
      Lepton.Look.reload()
      Lepton.Wifi.reload()
      Lepton.Users.sync_etc()
      # Packages installed as apps: their settings files /etc lacks (Lepton.Apps.Packages)
      Lepton.Apps.Packages.restore_etc()
      # (once: what an older Lepton left root's in people's homes, theirs)
      spawn(fn -> Lepton.Users.repair_homes_once() end)
      # Each user's socket for Lepton's commands from native programs.
      Lepton.Bridge.start_all()
      Lepton.Pkg.load_installed()
      Lepton.Power.start()
      # A MacBook Pro's Touch Bar: brightness and volume (only on Macs that have one)
      Lepton.TouchBar.start()
      Lepton.Net.start_background()
      # (the VPN chosen with vpn up, once the network is)
      Lepton.VPN.boot()
      Lepton.Services.boot()
      wait_for_consoles()
      ms = System.monotonic_time(:millisecond) - t0
      say("userland up in #{ms} ms")
      start_consoles()

      if Sys.cmdline_flag?("lepton.selftest=1") do
        spawn(fn -> selftest_on_boot() end)
      end
    end
  rescue
    e ->
      say("init: boot failed: " <> Exception.format(:error, e, __STACKTRACE__))
      emergency_shell()
  end

  def version, do: Application.spec(:lepton, :vsn) |> to_string()

  defp hostname do
    case File.read("/etc/hostname") do
      {:ok, name} -> String.trim(name)
      _ -> "lepton"
    end
  end

  @mounts [
    {"proc", "proc", "/proc", nil},
    {"sysfs", "sysfs", "/sys", nil},
    {"devtmpfs", "devtmpfs", "/dev", nil},
    {"devpts", "devpts", "/dev/pts", nil},
    {"tmpfs", "tmpfs", "/run", "mode=0755"},
    {"tmpfs", "tmpfs", "/dev/shm", "mode=1777"}
  ]

  defp early_mounts do
    for {type, src, dir, opts} <- @mounts do
      case Sys.mount(type, src, dir, opts) do
        :ok -> :ok
        {:error, reason} -> say("mount #{dir}: #{reason}")
      end
    end
  end

  defp load_drivers(mac) do
    Enum.each(@transports, &modprobe/1)
    if mac, do: load_mac_display(), else: load_display()
    # (not UAS in QEMU: USB drives use usb-storage there, Lepton.USB.Storage)
    Enum.each(if(Sys.qemu?(), do: @drivers -- ["uas"], else: @drivers), &modprobe/1)
    # Drivers by hardware ID: USB/SDIO Wi-Fi and Ethernet adapters, USB
    # displays (Lepton.USB does this for devices plugged in later).
    Lepton.Kmod.load_for_hardware()
  end

  # The console must live on the device the VM window shows. With a virtio
  # GPU (QEMU's virtio-gpu-pci, UTM's virtio-ramfb, Apple Virtualization)
  # that is the GPU: loading simpledrm first would put the console on the
  # firmware framebuffer, and UTM's virtio-ramfb, which switches to the GPU
  # once its driver starts, would then show "Display output is not active".
  # Without one (plain ramfb, or another firmware framebuffer) simpledrm
  # drives what the firmware set up.
  defp load_display do
    if virtio_gpu?() do
      modprobe("virtio-gpu")
      # If the GPU driver doesn't come up, fall back to the framebuffer.
      unless wait_for(fn -> Path.wildcard("/sys/class/drm/card*") != [] end, 20), do: modprobe("simpledrm")
    else
      modprobe("simpledrm")
    end
  end

  # A Mac with Apple silicon: appledrm and what it needs, before any other
  # driver (Lepton.Asahi.display_modules/0), then a few seconds for DCP to
  # come up. Once the display has a driver the console is on it: Lepton
  # stops copying its messages to the kernel log, and quiets the log.
  defp load_mac_display do
    Enum.each(Lepton.Asahi.display_modules(), &modprobe/1)

    if wait_for(&display?/0, 200) do
      on_screen()
    else
      say("display: the Mac's screen has no driver yet (appledrm is waiting, or failed); going on")
    end
  end

  defp display?, do: Path.wildcard("/sys/class/drm/card?") != []

  defp on_screen do
    verbose("display: #{Enum.map_join(Path.wildcard("/sys/class/drm/card?"), ", ", &Path.basename/1)}")
    :persistent_term.erase({__MODULE__, :kmsg})
    quiet_console()
  end

  # The kernel's console log level after boot: only emergencies, unless a
  # verbose boot asked to see everything.
  defp quiet_console do
    unless verbose?(), do: File.write("/proc/sys/kernel/printk", "1 4 1 7")
  end

  defp verbose?, do: Sys.cmdline_flag?("lepton.verbose=1")

  # PCI vendor 0x1af4 (virtio), device 0x1050 (virtio-gpu).
  defp virtio_gpu? do
    Enum.any?(Path.wildcard("/sys/bus/pci/devices/*"), fn dev ->
      read = fn f -> case File.read(Path.join(dev, f)) do
          {:ok, v} -> String.trim(v)
          _ -> nil
        end end

      read.("vendor") == "0x1af4" and read.("device") == "0x1050"
    end)
  end

  defp modprobe(mod) do
    case Lepton.Kmod.modprobe(mod) do
      :ok -> :ok
      {:error, reason} -> verbose("modprobe #{mod}: #{reason}")
    end
  end

  defp wait_for(fun, tries) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(50); wait_for(fun, tries - 1)
    end
  end

  defp configure_logger do
    {:ok, _} = Application.ensure_all_started(:logger)
    File.mkdir_p("/var/log")
    :logger.remove_handler(:default)
    log_to_file()
    Logger.configure(level: if(Sys.cmdline_flag?("lepton.verbose=1"), do: :debug, else: :info))
  end

  # (at most 4 MiB: then it moves to messages.0 and a new one starts)
  defp log_to_file do
    :logger.add_handler(:lepton_file, :logger_std_h, %{
      config: %{file: ~c"/var/log/messages", max_no_bytes: 4 * 1024 * 1024, max_no_files: 1},
      formatter: log_formatter()
    })
  end

  @doc """
  How `/var/log/messages` is written: a line a message, without colours,
  and in UTC throughout. (The time zone is only known some way into the
  boot, so local times would jump part way through the log.)
  """
  def log_formatter do
    Logger.default_formatter(format: "$time $metadata[$level] $message\n", colors: [enabled: false], utc_log: true)
  end

  # An installed system keeps /var/log on its data partition, so what led up
  # to a crash is there after the restart: the last boot's log moves to
  # messages.previous, and the BEAM's crash dump (if it dies) goes there too.
  defp keep_log do
    dir = "/persist/log"
    File.mkdir_p!(dir)
    keep_boot_logs(dir)
    :logger.remove_handler(:lepton_file)
    File.cp("/var/log/messages", Path.join(dir, "messages"))
    Sys.shim("mount", ["-o", "bind", dir, "/var/log"])
    log_to_file()
    System.put_env("ERL_CRASH_DUMP", "/var/log/erl_crash.dump")
  end

  @doc """
  At boot, the logs of the last `boots` boots kept in `dir`: the last
  boot's `messages` becomes `messages.previous`, the one before
  `messages.previous.2`, and so on to `messages.previous.5`; the oldest
  goes. A boot's second part (`.0`: its log passed 4 MiB) moves with it.
  (One previous boot wasn't enough to find what a boot that went wrong,
  a few restarts back, had said.)
  """
  def keep_boot_logs(dir, boots \\ 5) do
    name = fn
      0 -> "messages"
      1 -> "messages.previous"
      n -> "messages.previous.#{n}"
    end

    for n <- boots..0//-1, part <- ["", ".0"] do
      from = Path.join(dir, name.(n) <> part)

      cond do
        # (the oldest kept goes, its second part too)
        n == boots -> File.rm(from)
        true -> File.rename(from, Path.join(dir, name.(n + 1) <> part))
      end
    end

    :ok
  end

  # Disks are probed asynchronously; give an installed disk time to appear.
  defp wait_for_data_partition(tries \\ 20) do
    if tries > 0 and Lepton.Persist.data_partition() == nil and Lepton.Install.Disk.disks() != [] do
      Process.sleep(100)
      wait_for_data_partition(tries - 1)
    end
  end

  # Device nodes appear asynchronously as drivers bind.
  defp wait_for_consoles(tries \\ 20) do
    if tries > 0 and not File.exists?("/dev/tty1") do
      Process.sleep(50)
      wait_for_consoles(tries - 1)
    end
  end

  def start_consoles do
    for dev <- @consoles do
      if usable_console?(dev) do
        verbose("starting session on #{dev}")
        Lepton.Session.start_console(dev)
      else
        verbose("no console #{dev}")
      end
    end
  end

  @doc "The consoles a login starts on (waiting a moment for the screen's to appear)."
  def consoles do
    wait_for_consoles()
    Enum.filter(@consoles, &usable_console?/1)
  end

  defp verbose(msg) do
    if verbose?(), do: say(msg)
    Logger.info(msg)
  end

  defp usable_console?(dev) do
    with true <- File.exists?(dev),
         {:ok, fd} <- :file.open(dev, [:write, :raw]) do
      :file.close(fd)
      true
    else
      _ -> false
    end
  end

  # Write to the kernel console directly (before any session exists). On a
  # Mac before its display driver runs, to the kernel log as well: the
  # kernel's early console, all there is on the screen then, shows it. (As
  # an error, <3>: the console shows nothing less severe; see boot/0.)
  def say(msg) do
    if :persistent_term.get({__MODULE__, :kmsg}, false), do: File.write("/dev/kmsg", "<3>lepton: " <> msg)

    case :file.open("/dev/console", [:write, :raw, :binary]) do
      {:ok, fd} ->
        :file.write(fd, "\r[lepton] " <> msg <> "\r\n")
        :file.close(fd)

      _ ->
        IO.puts(msg)
    end
  end

  defp selftest_on_boot do
    Process.sleep(1500)
    {output, status} = Lepton.SelfTest.run_capture()
    say("\r\n" <> output)
    say("SELFTEST #{if status == 0, do: "PASSED", else: "FAILED"}")
  end

  defp emergency_shell do
    say("starting emergency session on /dev/console")
    Application.ensure_all_started(:lepton)
    Lepton.Session.start_console("/dev/console")
  rescue
    _ -> :ok
  end
end
