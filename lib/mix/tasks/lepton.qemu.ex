defmodule Mix.Tasks.Lepton.Qemu do
  @shortdoc "Boot out/lepton.iso in QEMU (GUI, serial, or automated test)"
  @moduledoc """
  Boots the ISO in QEMU (`brew install qemu`).

      mix lepton.qemu              # GUI window (display + USB keyboard), like UTM
      mix lepton.qemu --displays 2 # ... with a second display (photon display)
      mix lepton.qemu --displays 2 --run "cmd"  # ... headless, for trying the desktop (photon &)
      mix lepton.qemu --print      # print a command line for a serial-console session
      mix lepton.qemu --test       # headless: boot, run `lepton-test`, report
      mix lepton.qemu --run "cmd"  # headless: boot, run shell commands, print output
      mix lepton.qemu --stick --run "cmd"  # ... with the self-tests' USB sticks plugged in
      mix lepton.qemu --no-cd --disk DISK --login USER:PASS --run "cmd"  # an installed system
      mix lepton.qemu --no-cd --disk DISK --disk-password PASS --login USER:PASS --run "cmd"  # ... its data encrypted
      mix lepton.qemu --ssh-port 2222  # forward the Mac's port 2222 to the VM's sshd (port 22)
      mix lepton.qemu --unlock-port 2223  # ... and this one to the disk's unlock server (2222): without --disk-password, it waits for it
      mix lepton.qemu --vdagent SOCKET # the SPICE agent's port (UTM's clipboard sharing) on a Unix socket
      mix lepton.qemu --nested     # nested virtualization: Lepton's KVM, for VMs inside Lepton (M3 or later)
      mix lepton.qemu --kernel asahi --test  # the Asahi kernel (Macs with Apple silicon: 16K pages), emulated
      mix lepton.qemu --test --test-args=-v  # lepton-test's options: -v names each test

  The machine matches UTM's defaults for ARM64 Linux guests: `virt`,
  UEFI (edk2), virtio-scsi CD-ROM, virtio-net, ramfb/virtio-gpu, xHCI USB
  keyboard and tablet. The keyboard is plugged into a USB hub, as on a
  desk, so hubs are always exercised; `--test` plugs a USB stick into the
  hub too, and records the sound card to `_build/lepton/sound-test.wav`
  (`--run` to `_build/lepton/sound-run.wav`). With `--kernel asahi` those
  files are `usbstick-asahi.img`, `sound-test-asahi.wav` and so on, so an
  lts and an Asahi test run can go at the same time.
  """
  use Mix.Task

  @iso "out/lepton.iso"

  @impl true
  def run(args) do
    {opts, _} =
      OptionParser.parse!(args,
        strict: [print: :boolean, test: :boolean, run: :keep, iso: :string, timeout: :integer, mem: :integer, disk: :string, no_cd: :boolean, login: :string, displays: :integer, ssh_port: :integer, vdagent: :string, nested: :boolean, kernel: :string, test_args: :string, stick: :boolean, disk_password: :string, unlock_port: :integer]
      )

    iso = opts[:iso] || @iso
    unless File.exists?(iso) or opts[:no_cd], do: Mix.raise("#{iso} not found; run `mix lepton.iso` first")

    login = if l = opts[:login], do: l |> String.split(":", parts: 2) |> List.to_tuple()

    cond do
      opts[:print] ->
        Mix.shell().info(Enum.map_join([qemu() | base_args(iso, opts) ++ ["-nographic"]], " ", &if(String.contains?(&1, " "), do: "'#{&1}'", else: &1)))

      opts[:test] ->
        # (--test-args "-v": each test named as it passes, to find one that hangs)
        commands = [String.trim("lepton-test " <> (opts[:test_args] || ""))]
        output = LeptonBuild.QemuHarness.session(qemu(), base_args(iso, opts) ++ usb_stick(opts) ++ test_gpu() ++ sound("wav,path=#{scratch("sound-test.wav", opts)}"), commands, opts[:timeout] || 600_000, login, opts[:disk_password])
        IO.write(output)
        unless output =~ ~r/\d+ tests?, 0 failures/, do: Mix.raise("in-OS test suite failed")

      cmds = Keyword.get_values(opts, :run) |> then(&if(&1 == [], do: nil, else: &1)) ->
        # (--stick: the self-tests' USB sticks, as with --test)
        sticks = if opts[:stick], do: usb_stick(opts), else: []
        output = LeptonBuild.QemuHarness.session(qemu(), base_args(iso, opts) ++ sticks ++ run_displays(opts[:displays] || 0) ++ sound("wav,path=#{Path.join([File.cwd!(), "_build", "lepton", "sound-run.wav"])}"), cmds, opts[:timeout] || 120_000, login, opts[:disk_password])
        IO.write(output)

      true ->
        # Each further display gets a pointer of its own (the first uses the base tablet).
        gpus =
          Enum.flat_map(1..max(opts[:displays] || 1, 1), fn
            1 -> ["-device", "virtio-gpu-pci"]
            n -> ["-device", "virtio-gpu-pci,id=gpu#{n}", "-device", "usb-tablet,bus=xhci.0,port=#{n + 1},display=gpu#{n}"]
          end)
        args = base_args(iso, opts) ++ gpus ++ sound("coreaudio") ++ ["-display", "cocoa", "-serial", "mon:stdio"]
        Mix.shell().info("booting #{iso} (close the window to stop)")
        System.cmd(qemu(), args, into: IO.stream(:stdio, :line))
    end
  end

  def qemu, do: System.find_executable("qemu-system-aarch64") || Mix.raise("qemu-system-aarch64 not found (brew install qemu)")

  # Displays for --run, the second bigger than the first (nothing shows them).
  defp run_displays(n), do: Enum.flat_map(1..n//1, &["-device", "virtio-gpu-pci,xres=#{640 + 640 * &1},yres=#{400 + 400 * &1}"])

  # The self-tests' second display, a virtio-gpu one (headless), for the
  # tests of Photon through DRM (test/drm_test.exs): when this QEMU has
  # the device (Alpine's needs its module, which the qemu app installs).
  defp test_gpu do
    data_dir()
    {help, _} = System.cmd(qemu(), ["-device", "help"], stderr_to_stdout: true)

    if help =~ ~s("virtio-gpu-pci"),
      do: ["-device", "virtio-gpu-pci"],
      else: tap([], fn _ -> Mix.shell().info("(this QEMU has no virtio-gpu: the DRM tests are skipped)") end)
  end

  @doc """
  How to run the guest's CPU: Hypervisor.framework on an Apple Silicon
  Mac, KVM on Linux with `/dev/kvm` (Lepton itself, booted with nested
  virtualization), else emulated.
  """
  def accel({:unix, :darwin}, true, _kvm?), do: ["-accel", "hvf", "-cpu", "host"]
  def accel({:unix, :linux}, true, true), do: ["-accel", "kvm", "-cpu", "host"]
  def accel(_os, _arm?, _kvm?), do: ["-accel", "tcg,thread=multi", "-cpu", "max"]

  # QEMU's own share directory, next to its bin (Homebrew's, or Lepton's
  # qemu app: Alpine's QEMU unpacked away from /usr).
  defp share, do: Path.expand("../share", Path.dirname(qemu()))

  @doc """
  The edk2 firmware: next to the QEMU that runs (Homebrew's, or Lepton's
  qemu app), else where distributions put it.
  """
  def firmware do
    candidates = [
      Path.join(share(), "qemu/edk2-aarch64-code.fd"),
      Path.join(share(), "AAVMF/QEMU_EFI.fd"),
      "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
      "/usr/local/share/qemu/edk2-aarch64-code.fd",
      "/usr/share/qemu/edk2-aarch64-code.fd",
      "/usr/share/AAVMF/AAVMF_CODE.fd"
    ]

    Enum.find(candidates, &File.exists?/1) || Mix.raise("edk2 aarch64 firmware not found")
  end

  def base_args(iso, opts) do
    cd =
      if opts[:no_cd],
        do: [],
        else: ["-device", "virtio-scsi-pci,id=scsi", "-drive", "if=none,id=cd,file=#{iso},media=cdrom,readonly=on", "-device", "scsi-cd,drive=cd,bootindex=0"]

    # --disk attaches a VirtIO drive (UTM's default) for lepton-install. The
    # ISO boots first when both are there (to upgrade the disk's Lepton).
    disk = if d = opts[:disk], do: ["-drive", "if=none,id=hd,file=#{d},format=#{if String.ends_with?(d, ".qcow2"), do: "qcow2", else: "raw"}", "-device", "virtio-blk-pci,drive=hd,bootindex=1"], else: []

    # UTM's clipboard sharing: the port spice-vdagent talks on, here a
    # socket for a test to play the SPICE client.
    vdagent =
      if sock = opts[:vdagent],
        do: ["-device", "virtio-serial-pci", "-chardev", "socket,id=vda,path=#{sock},server=on,wait=off", "-device", "virtserialport,chardev=vda,name=com.redhat.spice.0"],
        else: []

    accel = accel(:os.type(), arm_host?(), File.exists?("/dev/kvm"))

    # --nested: the guest gets EL2, so Lepton's KVM can run VMs of its own
    # at full speed (Apple M3 and later with macOS 15 and later).
    ["-M", if(opts[:nested], do: "virt,virtualization=on", else: "virt")] ++
      accel ++
      data_dir() ++
      [
        "-m",
        to_string(opts[:mem] || 2048),
        "-smp",
        "4"
      ] ++
      boot(opts) ++
      cd ++
      disk ++
      vdagent ++
      [
        "-device",
        "virtio-net-pci,netdev=net0",
        "-netdev",
        "user,id=net0" <> if(opts[:ssh_port], do: ",hostfwd=tcp:127.0.0.1:#{opts[:ssh_port]}-:22", else: "") <>
          if(opts[:unlock_port], do: ",hostfwd=tcp:127.0.0.1:#{opts[:unlock_port]}-:2222", else: ""),
        "-device",
        "virtio-rng-pci",
        "-device",
        "qemu-xhci,id=xhci",
        "-device",
        "usb-hub,bus=xhci.0,port=1",
        "-device",
        "usb-kbd,bus=xhci.0,port=1.1",
        "-device",
        "usb-tablet,bus=xhci.0,port=2",
        "-device",
        "ramfb"
      ]
  end

  # QEMU's data (option ROMs, keymaps) from its own share directory; and
  # its modules (devices built as modules, as Alpine builds them).
  defp data_dir do
    modules = Path.expand("../lib/qemu", Path.dirname(qemu()))
    if File.dir?(modules), do: System.put_env("QEMU_MODULE_DIR", modules)
    if File.dir?(Path.join(share(), "qemu")), do: ["-L", Path.join(share(), "qemu")], else: []
  end

  # UEFI firmware, as UTM boots. With --nested, the kernel instead (with
  # the ISO's own command line): edk2 hangs at EL2 under Hypervisor.framework.
  defp boot(opts) do
    cond do
      opts[:kernel] == "asahi" -> asahi_boot(opts)
      true -> boot_firmware(opts)
    end
  end

  # The Asahi kernel, as GRUB starts it on a Mac (its entry's command line,
  # both RAM disks), on an emulated CPU: QEMU's `max` CPU does 16K pages,
  # and the kernel has the virt machine's devices it needs (PL011, PCI,
  # virtio-blk, -net), though not virtio-gpu, virtio-scsi or HDA sound.
  defp asahi_boot(opts) do
    dir = Path.dirname(opts[:iso] || @iso)
    cfg = File.read!(Path.join(dir, "grub.cfg"))
    [_, cmdline] = Regex.run(~r/linux \/boot\/asahi (.*)/, cfg)
    initrd = Path.join(dir, "initrd-both.img")
    File.write!(initrd, [File.read!(Path.join(dir, "initrd.img")), File.read!(Path.join(dir, "initrd-asahi.img"))])
    ["-kernel", Path.join(dir, "vmlinuz-asahi"), "-initrd", initrd, "-append", cmdline]
  end

  defp boot_firmware(opts) do
    if opts[:nested] do
      dir = Path.dirname(opts[:iso] || @iso)
      cmdline = File.read!(Path.join(dir, "grub.cfg")) |> then(&Regex.run(~r/linux \/boot\/vmlinuz (.*)/, &1)) |> List.last()
      ["-kernel", Path.join(dir, "vmlinuz"), "-initrd", Path.join(dir, "initrd.img"), "-append", cmdline]
    else
      ["-bios", firmware()]
    end
  end

  # Intel HD Audio (UTM's sound device), playing to `backend`: the Mac's
  # speakers, or (for the self-tests) a WAV file.
  defp sound(backend), do: ["-audiodev", "#{backend},id=snd0", "-device", "intel-hda", "-device", "hda-output,audiodev=snd0"]

  # A test run's file in _build/lepton, one per kernel (usbstick.img,
  # usbstick-asahi.img) so an lts and an Asahi run don't share a disk.
  defp scratch(name, opts) do
    name = if opts[:kernel] in [nil, "lts"], do: name, else: Path.rootname(name) <> "-" <> opts[:kernel] <> Path.extname(name)
    path = Path.join([File.cwd!(), "_build", "lepton", name])
    File.mkdir_p!(Path.dirname(path))
    path
  end

  # The self-tests' USB stick, behind the hub: a fresh FAT image labelled
  # LEPTONSTICK with one file (test/media_test.exs mounts and ejects it).
  defp usb_stick(opts) do
    path = scratch("usbstick.img", opts)
    File.write!(path, LeptonBuild.FAT.image([{"HELLO.TXT", "hello from a USB stick\n"}], nil, "LEPTONSTICK"))
    # A second one left dirty (pulled out without ejecting: FAT12's dirty
    # bit, byte 37), which Lepton repairs before mounting it.
    dirty = scratch("dirtystick.img", opts)
    image = LeptonBuild.FAT.image([{"DIRTY.TXT", "repaired\n"}], nil, "DIRTYSTICK")
    File.write!(dirty, binary_part(image, 0, 37) <> <<1>> <> binary_part(image, 38, byte_size(image) - 38))

    # And a shared folder, as UTM's (VirtFS, tag "share"), with one file.
    share = scratch("share", opts)
    File.rm_rf!(share)
    File.mkdir_p!(share)
    File.write!(Path.join(share, "hello.txt"), "hello from the host\n")

    ["-virtfs", "local,path=#{share},mount_tag=share,security_model=none,id=share"] ++
    ["-drive", "if=none,id=stick,format=raw,file=#{path}", "-device", "usb-storage,bus=xhci.0,port=1.2,drive=stick"] ++
      ["-drive", "if=none,id=dirty,format=raw,file=#{dirty}", "-device", "usb-storage,bus=xhci.0,port=1.3,drive=dirty"]
  end

  defp arm_host?, do: :erlang.system_info(:system_architecture) |> to_string() |> String.starts_with?("aarch64")
end

defmodule LeptonBuild.QemuHarness do
  @moduledoc """
  Drives a headless QEMU over its serial console: waits for the Lepton
  prompt, types commands, collects their output, then powers off.
  """

  @prompt_marker "LEPTON-HARNESS-READY"

  # `login`: {user, password} for an installed system's login prompt.
  def session(qemu, args, commands, timeout, login \\ nil, disk_password \\ nil) do
    args = args ++ ["-display", "none", "-serial", "stdio", "-monitor", "none"]
    port = Port.open({:spawn_executable, qemu}, [:binary, :exit_status, :stderr_to_stdout, args: args])
    deadline = System.monotonic_time(:millisecond) + timeout

    try do
      boot_log = wait_for(port, ~r/\$ |# |❯ |SSID[^:]*: $|\[Y\/n\] $|login: $|Disk password: $/, "", deadline)
      boot_log = unlock_disk(port, boot_log, disk_password, deadline)
      boot_log = log_in(port, boot_log, login, deadline)
      boot_log = answer_setup(port, boot_log, deadline)
      # Plain line-oriented terminal (TERM=dumb disables the line editor)
      # and a prompt marker that never appears literally in typed input.
      [head, tail] = String.split(@prompt_marker, "-", parts: 2)
      send_line(port, ~s{export TERM=dumb NO_COLOR=1 PS1="$(echo #{head})-#{tail}$ "})
      _ = wait_for(port, ~r/#{@prompt_marker}\$ $/, "", deadline)

      outputs =
        for cmd <- commands do
          send_line(port, cmd)
          out = wait_for(port, ~r/#{@prompt_marker}\$ $/, "", deadline)
          "$ #{cmd}\n" <> clean(out, cmd)
        end

      # A user powers off with sudo.
      send_line(port, if(login, do: "echo #{elem(login, 1)} | sudo -S poweroff", else: "poweroff"))
      # (the guest powers itself off: poweroff, the kernel's reboot(2))
      if wait_exit(port, 10_000) == :timeout, do: Mix.shell().error("QEMU didn't power off within 10 s of poweroff")
      Enum.join([summarize_boot(boot_log) | outputs], "\n")
    after
      # Still open: QEMU is still running (it closes the port as it
      # exits). Closing its console doesn't stop it, and left running it
      # holds the disk images the next run needs.
      with {:os_pid, pid} <- Port.info(port, :os_pid) do
        stop_os_process(pid)
        Port.close(port)
      end
    end
  end

  defp stop_os_process(pid) do
    cond do
      exe = System.find_executable("kill") -> System.cmd(exe, [to_string(pid)], stderr_to_stdout: true)
      # (inside Lepton: busybox's)
      File.exists?("/bin/busybox") -> System.cmd("/bin/busybox", ["kill", to_string(pid)], stderr_to_stdout: true)
      true -> :ok
    end
  end

  # An encrypted data partition: its password, asked before the login.
  defp unlock_disk(port, log, password, deadline) do
    cond do
      not Regex.match?(~r/Disk password: $/, strip_ansi(log)) ->
        log

      password ->
        send_line(port, password)
        log <> wait_for(port, ~r/\$ |# |❯ |SSID[^:]*: $|\[Y\/n\] $|login: $|Sorry, /, "", deadline)

      # (none given: unlocked another way, over SSH; an installed system's login follows)
      true ->
        log <> wait_for(port, ~r/login: $/, "", deadline)
    end
  end

  defp log_in(_port, log, nil, _deadline), do: log

  defp log_in(port, log, {user, password}, deadline) do
    if Regex.match?(~r/login: $/, strip_ansi(log)) do
      send_line(port, user)
      log = log <> wait_for(port, ~r/Password: $/, "", deadline)
      send_line(port, password)
      log <> wait_for(port, ~r/\$ |# |❯ |SSID[^:]*: $|\[Y\/n\] $|Login incorrect/, "", deadline)
    else
      log
    end
  end

  # Skip the first-run prompts: Wi-Fi (Enter; shown only with Wi-Fi
  # hardware) and, after installation, the tutorial offer ("n").
  defp answer_setup(port, log, deadline) do
    cond do
      Regex.match?(~r/SSID[^:]*: $/, strip_ansi(log)) ->
        send_line(port, "")
        answer_setup(port, log <> wait_for(port, ~r/\$ |# |❯ |\[Y\/n\] $/, "", deadline), deadline)

      Regex.match?(~r/\[Y\/n\] $/, strip_ansi(log)) ->
        send_line(port, "n")
        log <> wait_for(port, ~r/\$ |# |❯ /, "", deadline)

      true ->
        log
    end
  end

  defp send_line(port, line) do
    # Type slowly enough for the 16550/PL011 FIFO.
    for chunk <- String.graphemes(line <> "\r") |> Enum.chunk_every(8) do
      Port.command(port, Enum.join(chunk))
      Process.sleep(5)
    end
  end

  defp wait_for(port, regex, acc, deadline) do
    if Regex.match?(regex, strip_ansi(acc)) do
      acc
    else
      remaining = deadline - System.monotonic_time(:millisecond)
      if remaining <= 0, do: raise("timed out waiting for #{inspect(regex)}; output so far:\n" <> strip_ansi(acc))

      receive do
        {^port, {:data, data}} -> wait_for(port, regex, acc <> data, deadline)
        {^port, {:exit_status, s}} -> raise("qemu exited (#{s}); output:\n" <> strip_ansi(acc))
      after
        remaining -> wait_for(port, regex, acc, deadline)
      end
    end
  end

  defp wait_exit(port, timeout) do
    receive do
      {^port, {:exit_status, _}} -> :ok
      {^port, _} -> wait_exit(port, timeout)
    after
      timeout -> :timeout
    end
  end

  defp clean(out, cmd) do
    out
    |> strip_ansi()
    |> String.replace("\r", "")
    |> String.replace(~r/#{@prompt_marker}\$ $/, "")
    |> String.replace_prefix(cmd <> "\n", "")
    |> String.trim_leading()
  end

  defp summarize_boot(log) do
    lines = log |> strip_ansi() |> String.replace("\r", "") |> String.split("\n")
    "--- boot (last lines) ---\n" <> (lines |> Enum.take(-8) |> Enum.join("\n")) <> "\n---"
  end

  def strip_ansi(s), do: s |> String.replace(~r/\e\[[0-9;?=]*[A-Za-z]|\e\][^\a]*\a|\e[78=>]/, "") |> String.replace(<<0>>, "")
end
