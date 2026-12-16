defmodule Lepton.Persist do
  @moduledoc """
  Persistent storage for an installed system.

  Lepton always runs from its initramfs; an installed disk adds a GPT
  partition named `LEPTON-DATA` (ext2). At boot it is mounted on
  `/persist` and bind-mounted over:

    * `/root`            <- `/persist/root`   (root's home)
    * `/home`            <- `/persist/home`   (users' homes, from the installer)
    * `/var/lib/lepton`  <- `/persist/lepton` (accounts, Wi-Fi, packages, flags)
    * `/srv`             <- `/persist/srv`    (what's served: web apps, sites)
    * `/var/www`         <- `/persist/www`    (www-data's home: Mix's Hex for web apps)

  and `/etc` gets the changes kept in `/persist/etc` layered over it
  (`Lepton.Persist.Etc`).

  On the first boot after installation `/persist/root` is seeded from the
  image's `/root`.

  An encrypted partition (`lepton-install --encrypt`, `Lepton.Persist.Crypt`)
  is opened first, with the password every console asks for, and its
  file system mounted from the device-mapper device.
  """

  require Logger
  alias Lepton.Sys

  @state "/var/lib/lepton"

  # LEPTON_STATE_DIR relocates state for tests and hosted mode.
  def state_dir, do: System.get_env("LEPTON_STATE_DIR") || @state
  def state_path(name), do: Path.join(state_dir(), name)
  def installed?, do: :persistent_term.get({__MODULE__, :installed}, false)
  def first_boot?, do: :persistent_term.get({__MODULE__, :first_boot}, false)

  def flag?(name), do: File.exists?(state_path(name))
  def set_flag(name, contents \\ "") do
    File.mkdir_p!(state_dir())
    File.write!(state_path(name), contents)
  end

  @doc """
  Find and mount the data partition. Returns :installed | :live. The
  `lepton.live=1` boot option (the boot menu's "live" entry) leaves it
  alone, as on a machine without one: to erase that disk, say.
  """
  def mount do
    File.mkdir_p!(@state)

    case (not Sys.cmdline_flag?("lepton.live=1")) && data_partition() do
      v when v in [nil, false] ->
        :live

      dev ->
        Lepton.Kmod.modprobe("ext4")
        grow? = not Sys.cmdline_flag?("lepton.nogrow=1")
        # A disk made bigger: the partition grows into it (Lepton.Persist.Grow).
        if grow?, do: grown(Lepton.Persist.Grow.run(dev, only: :partition))

        # (encrypted: opened with the password every console asks for, Lepton.Persist.Crypt)
        case open_data(dev) do
          {:ok, fs, unlocked} -> mount_data(fs, unlocked, grow?)
          {:error, why} -> Logger.error("persist: cannot open #{dev}: #{why}"); :live
        end
    end
  end

  defp grown(steps) do
    for {what, from, to} <- steps do
      Logger.info("persist: grew the data #{what} from #{Lepton.Install.Disk.human(from)} to #{Lepton.Install.Disk.human(to)}")
    end
  end

  # The file system's device: the partition, or its encrypted data opened.
  defp open_data(dev) do
    alias Lepton.Persist.Crypt

    cond do
      Crypt.encrypted?(dev) ->
        with {:ok, header} <- Crypt.read_header(dev) |> ok_or("its header can't be read"),
             {master, who, secret} = Crypt.ask(header) do
          open_encrypted(dev, header, master, who, secret)
        end

      # (encrypting it where it is stopped half-way: carried on, Lepton.Persist.Convert)
      match?({:ok, _}, Lepton.Persist.Convert.in_progress(dev)) ->
        {:ok, state} = Lepton.Persist.Convert.in_progress(dev)

        with {:ok, header} <- Crypt.parse(state.header) |> ok_or("the waiting header can't be read"),
             {master, who, secret} = Crypt.ask(header, "encrypting the data partition stopped half-way: type the disk password to finish it."),
             :ok <- convert(fn -> Lepton.Persist.Convert.resume(dev, master, state, progress: &converting/1) end) do
          open_encrypted(dev, header, master, who, secret)
        end

      true ->
        {:ok, dev, nil}
    end
  end

  defp open_encrypted(dev, header, master, who, secret) do
    alias Lepton.Persist.Crypt

    with {:ok, node} <- Crypt.open(dev, master, 0, Crypt.sectors(dev), Crypt.mapper(), header.offset) do
      Crypt.remember(dev, master)
      Logger.info("persist: #{dev} is encrypted: opened (#{if who == :recovery, do: "the recovery key", else: who})")
      {:ok, node, {who, secret}}
    end
  end

  # `data encrypt` scheduled it: the password, then the conversion, before
  # anything else uses the partition. `{:ok, node, unlocked}`, or
  # `{:error, why}` (nothing was encrypted: it is mounted as it was).
  defp convert_pending(dev, text) do
    alias Lepton.Persist.Crypt

    with {:ok, header} <- Crypt.parse(text) |> ok_or("the scheduled header can't be read"),
         {master, who, secret} = Crypt.ask(header, "encrypting the data partition, as `data encrypt` asked: type the disk password to begin. It rewrites the whole partition: keep the power on."),
         :ok <- convert(fn -> Lepton.Persist.Convert.run(dev, text, master, progress: &converting/1) end) do
      open_encrypted(dev, header, master, who, secret)
    end
  end

  defp convert(fun) do
    Lepton.Init.say("Encrypting the data partition...")
    t0 = System.monotonic_time(:second)
    result = fun.()
    if result == :ok, do: Lepton.Init.say("The data partition is encrypted (#{System.monotonic_time(:second) - t0} s).")
    result
  end

  # Every 5%, on the consoles.
  defp converting(fraction) do
    pct = trunc(fraction * 100)
    last = :persistent_term.get({__MODULE__, :converting}, -5)

    if pct >= last + 5 do
      :persistent_term.put({__MODULE__, :converting}, pct)
      Lepton.Init.say("Encrypting the data partition: #{pct}%")
    end
  end

  defp ok_or(:error, why), do: {:error, why}
  defp ok_or(ok, _why), do: ok

  defp mount_data(dev, unlocked, grow?) do
    # Not left cleanly (a crash, the VM stopped from outside) or marked
    # with errors: checked and repaired first (Lepton.Persist.Check).
    case Lepton.Persist.Check.run(dev) do
      {:failed, status, _} -> Logger.error("persist: e2fsck couldn't repair #{dev} (status #{status}): see the lines above")
      {:error, why} -> Logger.warning("persist: not checked: #{why}")
      _ -> :ok
    end

    # The file system grows into a bigger partition, before it's mounted.
    if grow?, do: grown(Lepton.Persist.Grow.run(dev, only: :filesystem))

    case Sys.mount_ext2(dev, "/persist") do
      :ok when unlocked == nil ->
        # (`data encrypt` scheduled encrypting it: now, unmounted again)
        case File.read(Lepton.Persist.Convert.pending_path("/persist/lepton")) do
          {:ok, text} ->
            Sys.umount("/persist")

            case convert_pending(dev, text) do
              {:ok, node, unlocked} ->
                mount_data(node, unlocked, false)

              {:error, why} ->
                Logger.error("persist: encrypting #{dev} failed: #{why}")
                Lepton.Init.say("Encrypting the data partition failed (#{why}): nothing was encrypted; it starts as it was.")
                :ok = Sys.mount_ext2(dev, "/persist")
                File.rm(Lepton.Persist.Convert.pending_path("/persist/lepton"))
                Sys.umount("/persist")
                mount_data(dev, :plain, false)
            end

          _ ->
            mounted(unlocked)
        end

      :ok ->
        mounted(unlocked)

      {:error, reason} ->
        Logger.error("persist: cannot mount #{dev}: #{reason}")
        :live
    end
  end

  defp mounted(unlocked) do
    # (`backup restore` staged a rollback: swapped in before anything uses the partition)
    Lepton.Backup.Rollback.at_boot("/persist")
    first = not File.dir?("/persist/root")
    if first, do: File.cp_r!("/root", "/persist/root")
    File.mkdir_p!("/persist/lepton")
    File.mkdir_p!("/persist/home")
    File.mkdir_p!("/persist/srv")
    File.mkdir_p!("/persist/www")
    bind("/persist/root", "/root")
    bind("/persist/home", "/home")
    bind("/persist/srv", "/srv")
    bind("/persist/www", "/var/www")
    bind("/persist/lepton", @state)
    # /etc: the release's, with your changes over it (Lepton.Persist.Etc)
    if not Sys.cmdline_flag?("lepton.etc=reset"), do: Lepton.Persist.Etc.mount()
    :persistent_term.put({__MODULE__, :installed}, true)
    :persistent_term.put({__MODULE__, :first_boot}, first or not flag?("booted"))
    set_flag("booted")
    unlock_home(unlocked)

    if Lepton.Persist.Crypt.active?() do
      # (encrypted where it was: the header that waited for it, done with)
      File.rm(Lepton.Persist.Convert.pending_path())
      # (unlocking over SSH: the accounts' keys, as they are now)
      spawn(fn -> Lepton.Persist.Crypt.refresh_ssh() end)
    end

    :installed
  end

  # The disk's password opens that account's encrypted home too.
  defp unlock_home({who, secret}) when is_binary(who) do
    spawn(fn ->
      case Lepton.Home.unlock_on_login(who, secret) do
        :ok -> :ok
        {:error, why} -> Logger.info("persist: #{who}'s home stays locked: #{why}")
      end
    end)
  end

  defp unlock_home(_), do: :ok

  defp bind(from, to) do
    File.mkdir_p!(to)
    Sys.shim("mount", ["-o", "bind", from, to])
  end

  @doc "The block device of the partition named LEPTON-DATA, if any."
  def data_partition do
    with {:ok, names} <- File.ls("/sys/class/block") do
      Enum.find_value(names, fn n ->
        case File.read("/sys/class/block/#{n}/uevent") do
          {:ok, text} -> if text =~ ~r/^PARTNAME=LEPTON-DATA$/m, do: "/dev/" <> n
          _ -> nil
        end
      end)
    else
      _ -> nil
    end
  end

  @doc "Flush and make the data partition read-only (before power off)."
  def shutdown do
    if installed?() do
      # The log is kept there (/var/log): a file open for writing would keep it writable.
      :logger.remove_handler(:lepton_file)
      # (the overlay on /etc writes to the data partition: off it first)
      Lepton.Persist.Etc.unmount()
      Sys.sync()
      remount_ro(3)
    end

    :ok
  end

  # A file still open for writing there (a program not yet gone) makes
  # the remount fail: tried again a moment later; if it still fails, said
  # on the console. (Its data is written out either way; the next boot
  # checks the partition, "not cleanly unmounted".)
  defp remount_ro(tries) do
    case Sys.shim("mount", ["-o", "remount,ro", "/persist"]) do
      {_, 0} ->
        :ok

      {out, _} when tries > 1 ->
        require Logger
        Logger.warning("shutdown: /persist busy (#{String.trim(out)}), trying again")
        Process.sleep(1_000)
        Sys.sync()
        remount_ro(tries - 1)

      {out, _} ->
        require Logger
        Logger.warning("shutdown: /persist stays writable (#{String.trim(out)}); the next boot checks it")
        :error
    end
  end
end

defmodule Lepton.Installer do
  @moduledoc """
  `lepton-install`: installs Lepton from the boot ISO onto a disk, or
  upgrades the Lepton already there.

  Layout written (all in Elixir - no partitioning or mkfs tools):

      GPT  ┌──────────────┬──────────────────────────────────────┐
           │ LEPTON-OS    │ LEPTON-DATA  (rest of the disk)      │
           │ 512 MiB      │ ext2                                 │
           │ FAT16 (ESP)  │ /home, /root and /var/lib/lepton:    │
           │ GRUB, kernel │ your files, accounts, apps and       │
           │ initramfs    │ settings                             │
           └──────────────┴──────────────────────────────────────┘

  The OS partition is everything Lepton is (it runs from its initramfs);
  the data partition is everything you made. So an **upgrade** rewrites
  the OS partition from a newer ISO and leaves the data partition as it
  is: boot the new ISO and run `lepton-install` (it finds the install and
  offers to upgrade), or, on the installed system, `sudo lepton-install
  --iso lepton.iso` with a downloaded ISO (it runs from memory, so it can
  rewrite its own OS partition; the next boot starts the new release).
  Disks installed before the OS partition was named have a 200 MiB "EFI
  System" partition, which is upgraded the same way while releases fit.

  **Alongside** other systems (`places/1`, `install_into/4`): on a disk
  with partitions, Lepton goes into an empty partition (no filesystem,
  or an empty one) or into free space, never into a system partition
  (EFI, Apple's, Microsoft's) or one with files. LEPTON-OS and LEPTON-DATA
  are made there; every other partition table entry is kept as it was
  (number, IDs, attributes), as is the MBR, and nothing else is written.
  The firmware boots LEPTON-OS: it's the EFI system partition with a boot
  loader in it.

  In UTM: add a VirtIO (or NVMe) drive to the VM, boot the ISO, run
  `lepton-install`, power off, clear the CD/DVD drive, boot again.
  """

  alias Lepton.IO
  alias Lepton.Install.{Disk, Ext2, FAT16, GPT}
  alias Lepton.Media.FS
  alias Lepton.Persist.Crypt

  @os_mib 512
  @install_mapper "lepton-install"
  @media "/run/install/media"

  def run(args, ctx) do
    {opts, rest} = Lepton.Args.getopt(join_iso(args), "yu:")
    yes = opts["y"] == true || opts["yes"] == true

    with {:ok, media} <- mount_media(ctx, opts["iso"]),
         {:ok, disk, partition} <- choose_disk(ctx, rest),
         {:ok, mode} <- mode(ctx, disk, partition, opts, yes) do
      case mode do
        {:upgrade, existing} -> run_upgrade(ctx, disk, existing, media, opts["iso"] != nil)
        :install -> run_install(ctx, disk, :disk, media, opts, yes)
        {:into, place} -> run_install(ctx, disk, place, media, opts, yes)
      end
    else
      error -> finish(ctx, error)
    end
  end

  # `--iso FILE` as `--iso=FILE` (long options take values after `=`).
  defp join_iso(["--iso", file | rest]), do: ["--iso=" <> file | join_iso(rest)]
  defp join_iso([a | rest]), do: [a | join_iso(rest)]
  defp join_iso([]), do: []

  # `place` is :disk (all of it) or a place on it (`places/1`).
  defp run_install(ctx, disk, place, media, opts, yes) do
    with :ok <- confirm(ctx, disk, place, yes),
         {:ok, account} <- account(ctx, opts),
         {:ok, crypt} <- encryption(ctx, opts, account, yes) do
      if place == :disk, do: install(ctx, disk, media, crypt), else: install_into(ctx, disk, place, media, crypt)
      create_account(ctx, disk, account, crypt)
      mac = mac_internal?(disk) && mac_boot(ctx, disk, media)
      where = if place == :disk, do: disk.path, else: "#{disk.path}, alongside the partitions already there"

      start =
        case mac do
          :ok -> "2. Unplug the USB drive. Start the Mac holding the power button and choose\n     the icon Asahi's installer added (it starts Lepton from the SSD from now on)."
          m when is_binary(m) -> "2. The Mac can't start Lepton from its SSD yet: #{m}"
          _ -> "2. In UTM: remove the ISO (CD/DVD -> Clear), then start the VM again.\n     With QEMU: boot without -cdrom."
        end

      IO.puts(ctx, """

      \e[1;32mLepton is installed on #{where}.\e[0m

      Next steps:
        1. poweroff
        #{start}
        3. Log in as #{account.name}. Use sudo for administration (sudo poweroff).
           On first boot you'll be offered a short tutorial.

      To upgrade to a newer release later, boot its ISO and run lepton-install
      again: it replaces Lepton and keeps your files, apps and accounts.
      """)

      if crypt, do: IO.puts(ctx, recovery_text(crypt.recovery, account.name))
      0
    else
      error -> finish(ctx, error)
    end
  end

  # From an ISO file on the installed system, a restart starts the new
  # release; from a booted ISO, the ISO has to go first.
  defp run_upgrade(ctx, disk, existing, media, iso_file?) do
    case upgrade(ctx, disk, existing, media) do
      {:ok, from, to} ->
        # (a Mac's SSD: GRUB in Asahi's EFI partition, this release's)
        if mac_internal?(disk), do: mac_boot(ctx, disk, media)

        next =
          cond do
            iso_file? -> "Restart (sudo reboot) to start the new release."
            mac_internal?(disk) -> "Power off (sudo poweroff), unplug the USB drive and start the Mac again."
            true -> "Power off (sudo poweroff), remove the ISO (in UTM: CD/DVD -> Clear) and start the VM again."
          end

        IO.puts(ctx, """

        \e[1;32mLepton on #{disk.path} is upgraded#{if from != to, do: " (build #{from} -> #{to})", else: " (build #{to}, reinstalled)"}.\e[0m
        Your files, apps, accounts and settings were kept.
        #{next}
        """)

        0

      error ->
        finish(ctx, error)
    end
  end

  defp finish(ctx, {:error, msg}) do
    IO.err(ctx, "lepton-install: #{msg}")
    1
  end

  defp finish(ctx, :cancelled) do
    IO.puts(ctx, "Cancelled; nothing was written.")
    1
  end

  # -- install media ---------------------------------------------------------------------

  # The ISO Lepton booted from (a CD, a USB stick), or an ISO file (`--iso`).
  defp mount_media(ctx, iso) when is_binary(iso) do
    path = Lepton.Ctx.path(ctx, iso)
    clear_media()
    Enum.each(~w(loop isofs), &Lepton.Kmod.modprobe/1)
    File.mkdir_p(@media)
    mounted = File.regular?(path) and Lepton.Sys.mount("iso9660", path, @media, "ro,loop") == :ok

    cond do
      not File.regular?(path) ->
        {:error, "#{iso}: no such file"}

      mounted and not File.exists?(Path.join(@media, ".disk/info")) ->
        Lepton.Sys.umount(@media)
        {:error, "#{iso} isn't a Lepton ISO"}

      mounted ->
        IO.puts(ctx, "Install media: #{iso}")
        {:ok, @media}

      # (a kernel without ISO 9660: the Asahi kernel on a Mac)
      copy_media(ctx, path) == :ok ->
        IO.puts(ctx, "Install media: #{iso}")
        {:ok, @media}

      true ->
        {:error, "#{iso}: can't be read as a Lepton ISO"}
    end
  end

  defp mount_media(ctx, _iso) do
    if File.exists?(Path.join(@media, ".disk/info")) do
      {:ok, @media}
    else
      for m <- ~w(sr_mod usb-storage uas sd_mod isofs), do: Lepton.Kmod.modprobe(m)
      Process.sleep(300)

      candidates =
        case File.ls("/sys/block") do
          {:ok, names} -> Enum.filter(names, &Regex.match?(~r/^(sr\d+|sd[a-z]+|vd[a-z]+)$/, &1))
          _ -> []
        end

      found =
        Enum.find_value(candidates, fn name ->
          dev = "/dev/" <> name

          with {:ok, fd} <- :file.open(dev, [:read, :raw, :binary]),
               {:ok, <<1, "CD001", _::binary>>} <- (try do :file.pread(fd, 32768, 64) after :file.close(fd) end),
               true <- mounted_media?(dev) or copy_media(ctx, dev) == :ok do
            IO.puts(ctx, "Install media: #{dev}")
            @media
          else
            _ -> nil
          end
        end)

      if found,
        do: {:ok, found},
        else: {:error, "install media not found (boot from the Lepton ISO, or give a downloaded one: lepton-install --iso lepton.iso)"}
    end
  end

  # -- target disk ---------------------------------------------------------------------------

  # `{:ok, disk, partition}`: a disk, and a partition number when one was named.
  defp choose_disk(ctx, rest) do
    case pick_disk(ctx, rest) do
      {:ok, disk} -> {:ok, disk, nil}
      other -> other
    end
  end

  defp pick_disk(ctx, rest) do
    media_dev = media_device()
    # (a Mac's internal SSD is offered too, but only its free space and
    # empty partitions: mode/5 and where/3 never erase it)
    disks = Disk.disks() |> Enum.reject(&(&1.path == media_dev or &1.bytes < 512 * 1024 * 1024))

    case {rest, disks} do
      {[path | _], _} ->
        case {Enum.find(Disk.disks(), &(&1.path == path)), partition_of(path)} do
          {nil, {disk_name, index}} -> {:ok, Enum.find(Disk.disks(), &(&1.name == disk_name)), index}
          {nil, nil} -> {:error, "no such disk or partition: #{path}"}
          {d, _} -> {:ok, d}
        end

      {[], []} ->
        if Lepton.Asahi.mac?(),
          do: {:error, "no drive found to install to: Lepton goes into free space on this Mac's SSD (made by Asahi's installer), or on a USB drive or SSD"},
          else: {:error, "no suitable disk found. In UTM add a drive (Drives -> New -> VirtIO, 4 GB or more), then boot again."}

      {[], [only]} ->
        {:ok, only}

      {[], many} ->
        # A disk with Lepton on it is the likely one: upgrading it.
        case Enum.filter(many, &existing(&1)) do
          [one] ->
            {:ok, one}

          _ ->
            IO.puts(ctx, "Available disks:")

            Enum.with_index(many, 1)
            |> Enum.each(fn {d, i} ->
              note = cond do
                existing(d) -> "  (Lepton is installed)"
                mac_internal?(d) -> "  (this Mac's SSD: its free space only; macOS stays)"
                true -> ""
              end

              IO.puts(ctx, "  #{i}) #{d.path}  #{Disk.human(d.bytes)}  #{d.model}#{note}")
            end)

            case ask(ctx, "Install to which disk? [1-#{length(many)}]: ") do
              nil ->
                :cancelled

              answer ->
                case Integer.parse(answer) do
                  {i, _} when i >= 1 and i <= length(many) -> {:ok, Enum.at(many, i - 1)}
                  _ -> :cancelled
                end
            end
        end
    end
  end

  # /dev/vda3 -> {"vda", 3}, from sysfs.
  defp partition_of("/dev/" <> name) do
    with {:ok, n} <- File.read("/sys/class/block/#{name}/partition"),
         {:ok, link} <- File.read_link("/sys/class/block/#{name}") do
      {link |> Path.dirname() |> Path.basename(), n |> String.trim() |> String.to_integer()}
    else
      _ -> nil
    end
  end

  defp partition_of(_), do: nil

  defp mounted_media?(dev) do
    with :ok <- Lepton.Sys.mount("iso9660", dev, @media, "ro") do
      if File.exists?(Path.join(@media, ".disk/info")) do
        true
      else
        Lepton.Sys.umount(@media)
        false
      end
    else
      _ -> false
    end
  end

  # Before looking for media again: nothing mounted, nothing copied.
  defp clear_media do
    Lepton.Sys.umount(@media)

    unless Enum.any?(Lepton.Sys.mounts(), &(&1.dir == @media)) do
      File.rm_rf(@media)
      File.rm(@media <> ".device")
    end
  end

  # What the installer takes from the media (os_files/2), read without the
  # kernel's ISO 9660 driver (Lepton.ISO9660), which the Asahi kernel on a
  # Mac doesn't have: copied into RAM under @media, with the drive they
  # came from remembered (media_device/0), so it isn't offered as a target.
  @media_files ~w(.disk/info boot/grub/grub.cfg boot/vmlinuz boot/initrd.img boot/asahi boot/asahi.img EFI/BOOT/BOOTAA64.EFI)
  @optional_media_files ~w(boot/asahi boot/asahi.img)

  defp copy_media(ctx, source) do
    with {:ok, read, close} <- Lepton.ISO9660.reader(source) do
      try do
        if Lepton.ISO9660.iso?(read) and match?({:ok, _, _}, Lepton.ISO9660.locate(read, ".disk/info")) do
          IO.puts(ctx, "Reading #{source} (this kernel can't mount ISO 9660; copying Lepton's files to memory)...")
          File.rm_rf(@media)
          File.mkdir_p!(@media)

          result =
            Enum.reduce_while(@media_files, :ok, fn f, :ok ->
              case Lepton.ISO9660.extract(read, f, Path.join(@media, f)) do
                :ok -> {:cont, :ok}
                {:error, _} when f in @optional_media_files -> {:cont, :ok}
                error -> {:halt, error}
              end
            end)

          if result == :ok, do: File.write!(@media <> ".device", source), else: File.rm_rf(@media)
          result
        else
          {:error, :not_lepton}
        end
      after
        close.()
      end
    end
  end

  defp media_device do
    Enum.find_value(Lepton.Sys.mounts(), fn m -> if m.dir == @media, do: m.device end) ||
      case File.read(@media <> ".device") do
        {:ok, dev} -> if File.exists?(Path.join(@media, ".disk/info")), do: dev
        _ -> nil
      end
  end

  @doc """
  The Lepton installed on `disk`, if any: `%{os, data}` (GPT entries: the
  OS partition, an EFI system partition, and LEPTON-DATA after it).
  """
  def existing(disk) do
    case Disk.open_read(disk.path) do
      {:ok, fd} ->
        try do
          parts = GPT.read(fd, Disk.sector(disk))
          data = Enum.find(parts, &(&1.name == "LEPTON-DATA"))

          # LEPTON-OS; on disks from before it was named, the EFI system
          # partition just before the data (another system's comes earlier).
          os =
            data &&
              (Enum.find(parts, &(&1.name == "LEPTON-OS")) ||
                 parts |> Enum.filter(&(&1.type == GPT.guid(GPT.esp_type()) and &1.last < data.first)) |> Enum.max_by(& &1.last, fn -> nil end))

          if os && data, do: %{os: os, data: data}
        after
          :file.close(fd)
        end

      _ ->
        nil
    end
  end

  # Upgrade, install alongside, or erase: `--upgrade`, a partition named
  # on the command line and `--erase` say; otherwise a disk with Lepton is
  # upgraded when asked (and with -y), and on one without, Lepton goes
  # where there's room (an empty partition, free space), or on the whole
  # disk when there's nothing on it.
  defp mode(ctx, disk, partition, opts, yes) do
    found = existing(disk)
    own? = own_disk?(disk)
    internal? = mac_internal?(disk)

    cond do
      internal? and opts["erase"] -> {:error, "#{disk.path} is this Mac's SSD, where macOS lives: Lepton never erases it, it only goes into free space there (or an empty partition)"}
      opts["upgrade"] && found == nil -> {:error, "Lepton isn't installed on #{disk.path} (to install it: lepton-install #{disk.path})"}
      opts["upgrade"] -> {:ok, {:upgrade, found}}
      (opts["erase"] || partition) && own? -> {:error, "#{disk.path}'s data partition is in use (Lepton mounted it at boot), so it can only be upgraded. To erase it, start the ISO again and choose \"live: leave installed disks alone\" in the boot menu"}
      partition -> into_partition(disk, partition)
      opts["erase"] -> {:ok, :install}
      found != nil and (yes or own?) -> {:ok, {:upgrade, found}}
      found != nil -> ask_mode(ctx, disk, found)
      true -> where(ctx, disk, yes, internal?)
    end
  end

  @doc false
  # A Mac's internal SSD (Apple's NVMe), where macOS lives.
  def mac_internal?(disk), do: Lepton.Asahi.mac?() and Lepton.Asahi.internal_disk?(Path.basename(disk.path))

  defp into_partition(disk, index) do
    layout = places(disk)

    case Enum.find(layout.places, &(&1[:index] == index)) do
      nil ->
        what = Enum.find(layout.parts, &(&1.index == index))
        {:error, "#{part_name(disk, index)} can't take Lepton: #{(what && what.why) || "no such partition"}"}

      place ->
        {:ok, {:into, place}}
    end
  end

  # A disk without Lepton: where to put it.
  defp where(ctx, disk, yes, internal?) do
    layout = places(disk)

    cond do
      # (a Mac's SSD whose partition table can't be read is never taken for blank)
      internal? and layout.parts == [] -> {:error, "#{disk.path}'s partition table (this Mac's SSD) can't be read, so Lepton leaves it alone"}
      internal? and layout.places == [] -> {:error, "#{disk.path} (this Mac's SSD) has no free space for Lepton (1 GiB or more). Make room with Asahi's installer in macOS (\"UEFI environment only\"), then run lepton-install again"}
      layout.parts == [] and not layout.mbr -> {:ok, :install}
      yes and layout.places != [] -> {:ok, {:into, hd(layout.places)}}
      yes -> {:error, "#{disk.path} has no empty partition or free space for Lepton (1 GiB or more). To erase the whole disk: lepton-install --erase #{disk.path}"}
      true -> ask_place(ctx, disk, layout, internal?)
    end
  end

  defp ask_place(ctx, disk, layout, internal?) do
    IO.puts(ctx, "\n#{disk.path} (#{Disk.human(disk.bytes)}, #{disk.model}) has:")

    if layout.mbr and layout.parts == [],
      do: IO.puts(ctx, "  an MBR partition table (Lepton installs alongside GPT ones only)"),
      else: for(p <- layout.parts, do: IO.puts(ctx, "  #{part_name(disk, p.index)}  #{String.pad_leading(Disk.human(p.bytes), 9)}  #{p.what}"))

    choices = Enum.map(layout.places, &{:into, &1}) ++ if(internal?, do: [], else: [:erase])

    IO.puts(ctx, "\nWhere should Lepton go?")

    Enum.with_index(choices, 1)
    |> Enum.each(fn
      {{:into, %{kind: :partition} = pl}, i} -> IO.puts(ctx, "  #{i}) #{part_name(disk, pl.index)}: #{pl.what}, #{Disk.human(pl.bytes)}#{if i == 1, do: " (recommended)"}")
      {{:into, pl}, i} -> IO.puts(ctx, "  #{i}) free space, #{Disk.human(pl.bytes)}#{if i == 1, do: " (recommended)"}")
      {:erase, i} -> IO.puts(ctx, "  #{i}) erase the whole disk (everything on it is lost)")
    end)

    IO.puts(ctx, "Every other partition is left as it is.")

    case ask(ctx, "Choose [1-#{length(choices)}, Enter for 1]: ") do
      nil ->
        :cancelled

      answer ->
        case Integer.parse(if answer == "", do: "1", else: answer) do
          {i, ""} when i >= 1 and i <= length(choices) ->
            case Enum.at(choices, i - 1) do
              :erase -> {:ok, :install}
              choice -> {:ok, choice}
            end

          _ ->
            :cancelled
        end
    end
  end

  defp part_name(disk, index) do
    sep = if disk.path =~ ~r/\d$/, do: "p", else: ""
    "#{disk.path}#{sep}#{index}"
  end

  defp ask_mode(ctx, disk, found) do
    IO.puts(ctx, """

    Lepton is already installed on #{disk.path}#{case installed_build(disk, found) do
      nil -> ""
      b -> " (build #{b})"
    end}.
      u) Upgrade it: replace Lepton with this release, keep your files, apps,
         accounts and settings (the data partition, #{Disk.human((found.data.last - found.data.first + 1) * Disk.sector(disk))})
      e) Erase the disk and install from scratch
    """)

    case ask(ctx, "Upgrade or erase? [U/e]: ") do
      a when a in ["", "u", "U", "upgrade"] -> {:ok, {:upgrade, found}}
      a when a in ["e", "E", "erase"] -> {:ok, :install}
      _ -> :cancelled
    end
  end

  # The disk the running system keeps its data on (it can't be erased under it).
  defp own_disk?(disk) do
    # (encrypted, /persist is a device-mapper device: the partition under it)
    String.starts_with?(Crypt.device() || "-", disk.path) or
      Enum.any?(Lepton.Sys.mounts(), &(&1.dir == "/persist" and String.starts_with?(&1.device, disk.path)))
  end

  defp confirm(_ctx, _disk, _place, true), do: :ok

  defp confirm(ctx, disk, :disk, false) do
    IO.puts(ctx, "\n\e[1;31mThis will ERASE everything on #{disk.path} (#{Disk.human(disk.bytes)}, #{disk.model}).\e[0m")
    if ask(ctx, "Type 'yes' to continue: ") == "yes", do: :ok, else: :cancelled
  end

  defp confirm(ctx, disk, place, false) do
    target = if place.kind == :partition, do: "#{part_name(disk, place.index)} (#{place.what})", else: "the free space"
    IO.puts(ctx, "\nLepton will be installed in #{target} on #{disk.path}, #{Disk.human(place.bytes)}. The disk's other partitions are left as they are.")
    if ask(ctx, "Type 'yes' to continue: ") == "yes", do: :ok, else: :cancelled
  end

  defp ask(ctx, prompt) do
    Elixir.IO.write(ctx.stdout, prompt)
    case IO.read_line(ctx.stdin) do
      :eof -> nil
      line -> String.trim(line)
    end
  end

  # -- your account ----------------------------------------------------------------------------

  # The account the installed system logs in with (it may use sudo):
  # asked for, or `-u NAME --password-stdin` for unattended installs.
  defp account(ctx, opts) do
    name = opts["u"] || opts["user"]

    cond do
      is_binary(name) and opts["password-stdin"] ->
        password = case IO.read_line(ctx.stdin) do
          line when is_binary(line) -> String.trim_trailing(line, "\n")
          _ -> ""
        end

        check_account(name, password, name)

      ctx.tty ->
        IO.puts(ctx, "\n\e[1mCreate your user account\e[0m (it can run administrative commands with sudo)")
        ask_account(ctx)

      true ->
        {:error, "a user account is needed: run interactively, or pass -u NAME --password-stdin"}
    end
  end

  defp ask_account(ctx) do
    with name when is_binary(name) and name != "" <- ask(ctx, "User name: "),
         gecos when is_binary(gecos) <- ask(ctx, "Full name (optional): "),
         pass when is_binary(pass) <- Lepton.Setup.read_secret(ctx, "Password: "),
         again when is_binary(again) <- Lepton.Setup.read_secret(ctx, "Password again: ") do
      cond do
        pass != again -> IO.puts(ctx, "The passwords don't match. Try again."); ask_account(ctx)
        true ->
          case check_account(name, pass, if(gecos == "", do: name, else: gecos)) do
            {:error, msg} -> IO.puts(ctx, msg <> ". Try again."); ask_account(ctx)
            ok -> ok
          end
      end
    else
      _ -> :cancelled
    end
  end

  defp check_account(name, password, gecos) do
    cond do
      not Lepton.Users.valid_name?(name) -> {:error, "'#{name}' can't be a user name (lowercase letters, digits, - and _; not a system name)"}
      String.length(password) < 4 -> {:error, "Use a password of at least 4 characters"}
      true -> {:ok, %{name: name, password: password, gecos: gecos}}
    end
  end

  # Mount the new data partition and create the account and its home there.
  defp create_account(ctx, disk, account, crypt) do
    step(ctx, "Creating user #{account.name}")
    Lepton.Sys.shim("blockdev", ["--rereadpt", disk.path])
    part = wait_for_partition(Path.basename(disk.path), 40) || raise "the new data partition did not appear"
    Lepton.Kmod.modprobe("ext2")
    target = "/run/install/data"
    File.mkdir_p!(target)
    {:ok, dev} = if crypt, do: Crypt.open(part, crypt.master, 0, Crypt.sectors(part), @install_mapper), else: {:ok, part}
    :ok = Lepton.Sys.mount("ext2", dev, target)

    try do
      {:ok, _} = Lepton.Users.create(account.name, account.password, gecos: account.gecos, state_dir: Path.join(target, "lepton"), home_root: Path.join(target, "home"))
    after
      Lepton.Sys.umount(target)
      if crypt, do: Crypt.close(@install_mapper)
    end
  end

  # -- encrypting the data partition -----------------------------------------------------------

  # `--encrypt`, or asked (not with -y): `{:ok, nil}` or `{:ok, %{master, header, recovery}}`,
  # the disk's key wrapped with the account's password and a new recovery key.
  defp encryption(ctx, opts, account, yes) do
    wanted =
      cond do
        opts["encrypt"] == true -> true
        yes or !ctx.tty -> false
        true ->
          IO.puts(ctx, """

          \e[1mEncrypt the data partition?\e[0m Your files, accounts, Wi-Fi passwords and apps
          are then unreadable from the disk without your password, which Lepton asks for
          at every start (before anything else: no network or SSH until it's typed).
          """)

          ask(ctx, "Encrypt it? [y/N]: ") in ["y", "Y", "yes"]
      end

    if wanted do
      master = Crypt.new_master()
      recovery = Lepton.Home.new_recovery_key()
      {:ok, %{master: master, recovery: recovery, header: Crypt.header(master, [{account.name, account.password}], recovery)}}
    else
      {:ok, nil}
    end
  end

  @doc false
  def recovery_text(recovery, name, lead \\ "The data partition is encrypted.") do
    """
    \e[1;33m#{lead}\e[0m At every start Lepton asks for the disk
    password: #{name}'s password. If it is ever lost, this recovery key opens it:

        \e[1m#{recovery}\e[0m

    Write it down now and keep it apart from the computer: it isn't shown again,
    and without the password or this key nobody can read the disk, not even you.
    """
  end

  # The new data partition's file system: on the partition, or, encrypted,
  # behind its header, through a dm-crypt mapping of the disk (the
  # partition's own device appears only once the table is read again).
  defp format_data(fd, _disk, offset, bytes, nil), do: Ext2.format(fd, offset, bytes)

  defp format_data(fd, disk, offset, bytes, crypt) do
    Crypt.write_header(fd, offset, crypt.header)
    :file.sync(fd)
    {:ok, dev} = Crypt.open(disk.path, crypt.master, div(offset, 512), div(bytes, 512), @install_mapper)

    try do
      {:ok, dfd} = Disk.open(dev)

      try do
        Ext2.format(dfd, 0, bytes - Crypt.header_bytes())
        :file.sync(dfd)
      after
        :file.close(dfd)
      end
    after
      Crypt.close(@install_mapper)
    end
  end

  # A Mac's SSD: Lepton's GRUB goes in the EFI partition Asahi's installer
  # made, which is where the Mac starts other systems from (the one m1n1
  # names first). :ok, or why it couldn't (Lepton is installed all the same).
  defp mac_boot(ctx, disk, media), do: mac_boot_grub(ctx, disk, Path.join(media, "EFI/BOOT/BOOTAA64.EFI"))

  @doc false
  # GRUB (the file `grub`) in the EFI partition Asahi's installer made, to start the OS partition.
  def mac_boot_grub(ctx, disk, grub) do
    with %{os: os} <- existing(disk) do
      {:ok, fd} = Disk.open_read(disk.path)
      parts = try do GPT.read(fd, Disk.sector(disk)) after :file.close(fd) end
      want = Lepton.Asahi.boot_esp_guid()
      esps = parts |> Enum.filter(&(&1.type == GPT.guid(GPT.esp_type()) and &1.index != os.index)) |> Enum.sort_by(&(&1.guid != want))
      dir = "/run/install/asahi-esp"
      File.mkdir_p!(dir)

      result =
        Enum.reduce_while(esps, {:error, :not_asahi}, fn p, acc ->
          dev = partition_device(disk, p.index)

          if dev && Lepton.Sys.mount("vfat", dev, dir, "rw") == :ok do
            r = try do Lepton.Asahi.install_boot(dir, os.index, grub) after Lepton.Sys.umount(dir) end
            if r == {:error, :not_asahi}, do: {:cont, acc}, else: {:halt, {r, dev}}
          else
            {:cont, acc}
          end
        end)

      case result do
        {:ok, dev} ->
          step(ctx, "The Mac starts Lepton from its SSD: GRUB is in the EFI partition Asahi's installer made (#{dev})")
          :ok

        {{:error, why}, _dev} ->
          IO.err(ctx, "lepton-install: #{why}")
          why

        {:error, :not_asahi} ->
          why = "no EFI partition from Asahi's installer was found on #{disk.path} (run it in macOS: \"UEFI environment only\")"
          IO.err(ctx, "lepton-install: #{why}")
          why
      end
    else
      _ -> "Lepton's partitions weren't found on #{disk.path}"
    end
  end

  defp wait_for_partition(_disk, 0), do: nil

  defp wait_for_partition(disk, tries) do
    found =
      Enum.find_value(Path.wildcard("/sys/class/block/#{disk}/#{disk}*/uevent"), fn uevent ->
        if File.read!(uevent) =~ ~r/^PARTNAME=LEPTON-DATA$/m, do: "/dev/" <> Path.basename(Path.dirname(uevent))
      end)

    found || (Process.sleep(100); wait_for_partition(disk, tries - 1))
  end

  # -- writing ------------------------------------------------------------------------------

  @doc "Install afresh: partition `disk`, write the OS partition and format the data partition."
  def install(ctx, disk, media, crypt \\ nil) do
    ss = Disk.sector(disk)
    mib = div(1024 * 1024, ss)
    sectors = div(disk.bytes, ss)
    os_first = mib
    os_last = os_first + @os_mib * mib - 1
    data_first = os_last + 1
    # (the backup table: its entries, then its header)
    data_last = sectors - div(16_384, ss) - 1 - 1
    data_last = data_last - rem(data_last - data_first + 1, per_block(ss))

    {:ok, fd} = Disk.open(disk.path)

    try do
      step(ctx, "Writing GPT partition table")
      # Clear old signatures at the start of the disk first.
      Disk.zero(fd, 0, 4 * 1024 * 1024)

      for {off, data} <- GPT.build(sectors, [
            %{type: GPT.esp_type(), name: "LEPTON-OS", first: os_first, last: os_last},
            %{type: GPT.linux_type(), name: "LEPTON-DATA", first: data_first, last: data_last}
          ], GPT.random_guid(), sector: ss),
          do: Disk.pwrite(fd, off, data)

      step(ctx, "Writing Lepton to LEPTON-OS (FAT16 EFI system partition: GRUB, kernel and initramfs)")
      write_os(fd, os_first, os_last - os_first + 1, os_files(media), ss)

      step(ctx, "Formatting LEPTON-DATA (ext2#{if crypt, do: ", encrypted"}, #{Disk.human((data_last - data_first + 1) * ss)})")
      format_data(fd, disk, data_first * ss, (data_last - data_first + 1) * ss, crypt)
      :file.sync(fd)
      step(ctx, "Done")
    after
      :file.close(fd)
    end
  end

  # -- alongside other systems ----------------------------------------------------------------

  @min_bytes 1024 * 1024 * 1024

  # Partition types that are never Lepton's to take, whatever is in them:
  # EFI system, BIOS boot, Microsoft reserved and recovery, and Apple's
  # (APFS, HFS+, boot, recovery, Core Storage; and on Macs with Apple
  # silicon, the iBoot system and recovery containers).
  @system_types [
    "C12A7328-F81F-11D2-BA4B-00A0C93EC93B",
    "21686148-6449-6E6F-744E-656564454649",
    "E3C9E316-0B5C-4DB8-817D-F92DF00215AE",
    "DE94BBA4-06D1-4D40-A16A-BFD50179D6AC",
    "7C3457EF-0000-11AA-AA11-00306543ECAC",
    "48465300-0000-11AA-AA11-00306543ECAC",
    "426F6F74-0000-11AA-AA11-00306543ECAC",
    "5265636F-7665-11AA-AA11-00306543ECAC",
    "53746F72-6167-11AA-AA11-00306543ECAC",
    "69646961-6700-11AA-AA11-00306543ECAC",
    "52637672-7900-11AA-AA11-00306543ECAC"
  ]

  @doc """
  What is on `disk`, and where Lepton could go without touching anything
  else: `%{parts, places, mbr}`. `parts` are the partitions (`%{index,
  bytes, what, why}`: what it holds, and why Lepton won't take it);
  `places` are, best first, partitions with nothing in them (none of the
  types above, no filesystem, or an empty one) and free space, of 1 GiB
  or more: `%{kind: :partition | :free, index, first, last, bytes, what}`.
  `mbr` says the disk has an old-style (MBR) partition table instead.
  """
  def places(disk) do
    {:ok, fd} = Disk.open_read(disk.path)
    ss = Disk.sector(disk)

    try do
      header = GPT.header(fd, ss)
      parts = if header, do: GPT.read(fd, ss), else: []

      described =
        for p <- parts do
          {fs, label} = FS.detect(fn off, len -> read_at(fd, p.first * ss + off, len) end)
          bytes = (p.last - p.first + 1) * ss
          system? = Enum.any?(@system_types, &(GPT.guid(&1) == p.type))

          {what, why} =
            cond do
              system? -> {describe(p, fs, label), "it's a system partition (#{p.name})"}
              bytes < @min_bytes -> {describe(p, fs, label), "it's smaller than 1 GiB"}
              fs == nil -> {"empty", nil}
              FS.mountable?(fs) and fs_empty?(disk, p, fs) -> {"empty #{fs}" <> if(label, do: " \"#{label}\"", else: ""), nil}
              true -> {describe(p, fs, label), "it holds a #{fs} filesystem with files in it"}
            end

          Map.merge(p, %{bytes: bytes, what: what, why: why})
        end

      free = if header, do: free_space(header, parts, ss), else: []
      takeable = for p <- described, p.why == nil, do: %{kind: :partition, index: p.index, first: p.first, last: p.last, bytes: p.bytes, what: p.what}

      %{parts: described, places: Enum.sort_by(takeable, &(-&1.bytes)) ++ Enum.sort_by(free, &(-&1.bytes)), mbr: header == nil and mbr_partitions?(fd)}
    after
      :file.close(fd)
    end
  end

  defp describe(p, fs, label) do
    [p.name, fs && "(#{fs}#{if label, do: " \"#{label}\"", else: ""})"] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ") |> then(&if(&1 == "", do: "a partition", else: &1))
  end

  defp read_at(fd, off, len) do
    case :file.pread(fd, off, len) do
      {:ok, data} -> data
      _ -> ""
    end
  end

  # Gaps between partitions (aligned to 1 MiB) of 1 GiB or more.
  defp free_space(header, parts, ss) do
    used = parts |> Enum.map(&{&1.first, &1.last}) |> Enum.sort()

    {gaps, at} =
      Enum.reduce(used, {[], header.first_usable}, fn {first, last}, {gaps, at} ->
        {[{at, first - 1} | gaps], max(at, last + 1)}
      end)

    for {first, last} <- Enum.reverse([{at, header.last_usable} | gaps]),
        first = align(first, div(1024 * 1024, ss)),
        (last - first + 1) * ss >= @min_bytes,
        do: %{kind: :free, index: nil, first: first, last: last, bytes: (last - first + 1) * ss, what: "free space"}
  end

  defp align(n, a), do: div(n + a - 1, a) * a

  # Sectors in one of ext2's 4 KiB blocks (the data partition holds whole ones).
  defp per_block(ss), do: max(div(4096, ss), 1)

  # An MBR (not a protective one) with partitions in it.
  defp mbr_partitions?(fd) do
    case :file.pread(fd, 446, 66) do
      {:ok, <<entries::binary-64, 0x55, 0xAA>>} -> Enum.any?(for(<<_::binary-4, type, _::binary-11 <- entries>>, do: type), &(&1 not in [0, 0xEE]))
      _ -> false
    end
  end

  # A filesystem with nothing in it but what systems leave in new ones.
  @leftovers [".fseventsd", ".Spotlight-V100", ".Trashes", ".TemporaryItems", ".DS_Store", "System Volume Information", "lost+found", "$RECYCLE.BIN"]

  defp fs_empty?(disk, part, fs) do
    with dev when dev != nil <- partition_device(disk, part.index),
         _ <- Enum.each(Map.get(%{"vfat" => ~w(nls_cp437 nls_iso8859-1 nls_ascii vfat), "exfat" => ~w(exfat), "ntfs3" => ~w(ntfs3), "ext4" => ~w(ext4)}, fs, []), &Lepton.Kmod.modprobe/1),
         dir = "/run/install/check",
         :ok <- Lepton.Sys.mount(fs, dev, dir, "ro") do
      try do
        case File.ls(dir) do
          {:ok, names} -> Enum.all?(names, &(&1 in @leftovers or String.starts_with?(&1, "._")))
          _ -> false
        end
      after
        Lepton.Sys.umount(dir)
      end
    else
      _ -> false
    end
  end

  @doc """
  Install into one place on `disk` (`places/1`): LEPTON-OS and LEPTON-DATA
  are made there, and the partition table keeps every other partition as
  it was (its number, IDs, attributes); nothing else on the disk is written.
  """
  def install_into(ctx, disk, place, media, crypt \\ nil) do
    {:ok, fd} = Disk.open(disk.path)
    ss = Disk.sector(disk)
    mib = div(1024 * 1024, ss)
    sectors = div(disk.bytes, ss)

    try do
      header = GPT.header(fd, ss) || raise("#{disk.path}'s partition table can't be read")
      kept = Enum.reject(GPT.read(fd, ss), &(&1.index == place[:index]))
      first = align(place.first, mib)
      os_last = first + @os_mib * mib - 1
      data_first = os_last + 1
      data_last = place.last - rem(place.last - data_first + 1, per_block(ss))
      if data_last - data_first + 1 < 256 * mib, do: raise("not enough room for Lepton there")

      # LEPTON-OS takes the partition's number; LEPTON-DATA the first free one.
      taken = MapSet.new(kept, & &1.index)
      os_index = place[:index] || Enum.find(1..128, &(not MapSet.member?(taken, &1)))
      data_index = Enum.find(1..128, &(not MapSet.member?(taken, &1) and &1 != os_index))

      partitions =
        kept ++
          [
            %{index: os_index, type: GPT.esp_type(), name: "LEPTON-OS", first: first, last: os_last},
            %{index: data_index, type: GPT.linux_type(), name: "LEPTON-DATA", first: data_first, last: data_last}
          ]

      step(ctx, "Writing the partition table (keeping #{length(kept)} partition#{if length(kept) == 1, do: "", else: "s"} as they are)")

      # (the MBR stays: the disk's other systems may rely on theirs)
      for {off, data} <- GPT.build(sectors, partitions, header.disk_guid, sector: ss, first_usable: header.first_usable), off != 0, do: Disk.pwrite(fd, off, data)

      step(ctx, "Writing Lepton to LEPTON-OS (FAT16 EFI system partition: GRUB, kernel and initramfs)")
      write_os(fd, first, os_last - first + 1, os_files(media), ss)

      step(ctx, "Formatting LEPTON-DATA (ext2#{if crypt, do: ", encrypted"}, #{Disk.human((data_last - data_first + 1) * ss)})")
      format_data(fd, disk, data_first * ss, (data_last - data_first + 1) * ss, crypt)
      :file.sync(fd)
      step(ctx, "Done")
    after
      :file.close(fd)
    end

    # The kernel reads the new table only with nothing on the disk mounted.
    for m <- Lepton.Sys.mounts(), String.starts_with?(m.device, disk.path), String.starts_with?(m.dir, "/media/"), do: Lepton.Sys.umount(m.dir)
    :ok
  end

  @doc """
  Upgrade: write this release to the OS partition of `existing` and leave
  every other byte of the disk alone. `{:ok, old_build, new_build}`.
  """
  def upgrade(ctx, disk, existing, media) do
    %{os: os} = existing
    ss = Disk.sector(disk)
    sectors = os.last - os.first + 1
    files = os_files(media)

    # An OS partition from before (200 MiB) may not hold the Asahi kernel
    # as well: then it is left out (only the "on a Mac" entries need it).
    files =
      if FAT16.fits?(sectors, files, ss) != :ok and FAT16.fits?(sectors, os_files(media, false), ss) == :ok do
        step(ctx, "(the Asahi kernel, for Macs with Apple silicon, doesn't fit in #{disk.path}'s OS partition: left out)")
        os_files(media, false)
      else
        files
      end

    case FAT16.fits?(sectors, files, ss) do
      {:error, need, free} ->
        {:error,
         "this release (#{Disk.human(need)}) doesn't fit in #{disk.path}'s OS partition (#{Disk.human(free)}). " <>
           "Copy your files elsewhere, then install afresh: lepton-install --erase #{disk.path}"}

      :ok ->
        from = installed_build(disk, existing) || "unknown"
        {_, info} = List.keyfind(files, "BOOT/INFO", 0)
        to = info |> elem(1) |> build_of()
        # (the release it replaces, kept to go back to: `backup os`)
        if own_disk?(disk), do: Lepton.Backup.CLI.keep_release(ctx, disk, existing)
        step(ctx, "Upgrading Lepton on #{disk.path} (build #{from} -> #{to}); your data partition is not touched")
        {:ok, fd} = Disk.open(disk.path)

        try do
          write_os(fd, os.first, sectors, files, ss)
          :file.sync(fd)
        after
          :file.close(fd)
        end

        step(ctx, "Done")
        {:ok, from, to}
    end
  end

  defp write_os(fd, first, sectors, files, ss), do: FAT16.format(fd, first * ss, sectors, first, files, ss)

  @doc """
  The disk this Lepton was started from (its data partition is the one
  mounted): `{disk, existing}`, or nil (running live).
  """
  def installed do
    Enum.find_value(Disk.disks(), fn d ->
      with true <- own_disk?(d), %{} = e <- existing(d), do: {d, e}, else: (_ -> nil)
    end)
  end

  @doc """
  The files on `disk`'s OS partition, as `lepton-install` wrote them:
  `{:ok, [{"BOOT/INFO", data}, ...]}` or `{:error, why}`.
  """
  def read_os(disk, %{os: os}) do
    dir = "/run/backup/os"

    with dev when is_binary(dev) <- partition_device(disk, os.index) || {:error, "#{disk.path}'s OS partition has no device"},
         _ <- Enum.each(~w(nls_cp437 nls_iso8859-1 nls_ascii vfat), &Lepton.Kmod.modprobe/1),
         :ok <- Lepton.Sys.mount("vfat", dev, dir, "ro") do
      try do
        files =
          for path <- Path.wildcard(Path.join(dir, "**"), match_dot: true), File.regular?(path),
              do: {Path.relative_to(path, dir), File.read!(path)}

        {:ok, Enum.sort(files)}
      after
        Lepton.Sys.umount(dir)
      end
    end
  end

  @doc """
  Write `files` (`[{name, data}]`, an OS partition's: `read_os/2`) to
  `disk`'s OS partition, in place of what is there: going back to a
  release kept by `backup` (the data partition isn't touched). On a
  Mac's SSD, its GRUB goes to Asahi's EFI partition too. `{:ok, build}`
  or `{:error, why}`.
  """
  def write_os_files(ctx, disk, %{os: os}, files) do
    ss = Disk.sector(disk)
    sectors = os.last - os.first + 1
    fat = for {name, data} <- files, do: {name, {:data, data}}

    case FAT16.fits?(sectors, fat, ss) do
      {:error, need, free} ->
        {:error, "that release (#{Disk.human(need)}) doesn't fit in #{disk.path}'s OS partition (#{Disk.human(free)})"}

      :ok ->
        {:ok, fd} = Disk.open(disk.path)

        try do
          write_os(fd, os.first, sectors, fat, ss)
          :file.sync(fd)
        after
          :file.close(fd)
        end

        with true <- mac_internal?(disk), {_, grub} <- List.keyfind(files, "EFI/BOOT/BOOTAA64.EFI", 0) do
          tmp = Path.join(System.tmp_dir!(), "lepton-grub-#{System.unique_integer([:positive])}.efi")
          File.write!(tmp, grub)
          try do mac_boot_grub(ctx, disk, tmp) after File.rm(tmp) end
        end

        info = case List.keyfind(files, "BOOT/INFO", 0) do {_, i} -> i; nil -> "" end
        {:ok, build_of(info)}
    end
  end

  # What the OS partition holds: GRUB, its configuration, the kernel and
  # initramfs, and BOOT/INFO (the release and its build: a hash of the
  # kernel and initramfs, the same for the same release).
  # The Asahi kernel and its modules (Macs with Apple silicon: GRUB's "on
  # a Mac" entries) go along when the ISO has them (1.71 and later).
  defp os_files(media, asahi? \\ true) do
    grub_cfg = File.read!(Path.join(media, "boot/grub/grub.cfg"))
    kernel = Path.join(media, "boot/vmlinuz")
    initrd = Path.join(media, "boot/initrd.img")
    asahi = for {name, file} <- [{"BOOT/ASAHI", "boot/asahi"}, {"BOOT/ASAHI.IMG", "boot/asahi.img"}], asahi?, path = Path.join(media, file), File.exists?(path), do: {name, path}
    info = String.trim(File.read!(Path.join(media, ".disk/info"))) <> "\nbuild #{build([kernel, initrd | Enum.map(asahi, &elem(&1, 1))])}\n"

    [
      {"EFI/BOOT/BOOTAA64.EFI", {:path, Path.join(media, "EFI/BOOT/BOOTAA64.EFI")}},
      {"EFI/BOOT/GRUB.CFG", {:data, grub_cfg}},
      {"BOOT/GRUB/GRUB.CFG", {:data, grub_cfg}},
      {"BOOT/VMLINUZ", {:path, kernel}},
      {"BOOT/INITRD.IMG", {:path, initrd}}
    ] ++ Enum.map(asahi, fn {name, path} -> {name, {:path, path}} end) ++ [{"BOOT/INFO", {:data, info}}]
  end

  @doc "A release's build id: the first 12 hex digits of SHA-256 over its files."
  def build(paths) do
    paths
    |> Enum.reduce(:crypto.hash_init(:sha256), fn p, h -> File.stream!(p, 1_048_576) |> Enum.reduce(h, &:crypto.hash_update(&2, &1)) end)
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
    |> binary_part(0, 12)
  end

  defp build_of(info) do
    case Regex.run(~r/^build (\w+)$/m, info) do
      [_, b] -> b
      _ -> nil
    end
  end

  # The build on the disk's OS partition (BOOT/INFO; older installs have no build line).
  defp installed_build(disk, %{os: os}) do
    with dev when dev != nil <- partition_device(disk, os.index),
         # (vfat's default character sets too)
         _ <- Enum.each(~w(nls_cp437 nls_iso8859-1 nls_ascii vfat), &Lepton.Kmod.modprobe/1),
         dir = "/run/install/os",
         :ok <- Lepton.Sys.mount("vfat", dev, dir, "ro") do
      try do
        # (uppercase 8.3 names, which the kernel matches only as written)
        case File.read(Path.join(dir, "BOOT/INFO")) do
          {:ok, info} -> build_of(info) || "from before builds were recorded"
          _ -> nil
        end
      after
        Lepton.Sys.umount(dir)
      end
    else
      _ -> nil
    end
  end

  # /dev/vda1, /dev/nvme0n1p1: the partition numbered `index` of `disk`.
  defp partition_device(disk, index) do
    name = Path.basename(disk.path)

    Enum.find_value(Path.wildcard("/sys/class/block/#{name}/#{name}*/partition"), fn f ->
      if String.trim(File.read!(f)) == to_string(index), do: "/dev/" <> Path.basename(Path.dirname(f))
    end)
  end

  defp step(ctx, text), do: IO.puts(ctx, "\e[1;36m==>\e[0m " <> text)
end
