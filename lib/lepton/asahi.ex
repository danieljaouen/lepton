defmodule Lepton.Asahi do
  @moduledoc """
  Lepton on a Mac with Apple silicon, booted with the Asahi kernel (the
  ISO's "on a Mac with Apple silicon" entries; GRUB picks them on a Mac).

  The kernel's drivers load by hardware ID like any other (`Lepton.Kmod`
  matches the device tree's `of:` aliases). What a Mac needs besides:

    * **Its own firmware.** Wi-Fi and Bluetooth (Broadcom chips) need
      files that only macOS has. Asahi's installer, run from macOS to set
      up m1n1 and U-Boot, copies them to the EFI partition it makes:
      `vendorfw/firmware.cpio`. At boot `setup/0` finds that partition
      (FAT, on any disk), mounts it read-only, unpacks the files into
      `/lib/firmware` (the RAM disk; nothing on the Mac changes), and asks
      the kernel to probe again the devices still waiting for a driver,
      which then find their firmware.
    * **Its internal disk left alone.** macOS lives there, and erasing
      it leaves a Mac that starts nothing until it is restored from
      another Mac. `internal_disk?/1` tells the installer which disk that
      is: Lepton installs to an external drive on a Mac.
  """

  require Logger

  @firmware "vendorfw/firmware.cpio"

  # The screen first (Lepton.Init, before any other driver): on a Mac the
  # firmware's framebuffer shows only the kernel's early console (GRUB's
  # earlycon=efifb; the Asahi kernel has no simpledrm), not Lepton's
  # console (tty0), until appledrm drives the display through DCP and
  # the console moves onto it. appledrm needs DCP's IOMMU (apple-dart), the
  # coprocessors' mailbox and RTKit, and SART; the DisplayPort PHY and the
  # display crossbar are for the Macs with HDMI behind them.
  @display ~w(apple-mailbox apple-rtkit apple-sart apple-dart phy-apple-dptx mux-apple-display-crossbar appledrm)

  # Drivers the boot's rounds by hardware ID leave alone on a Mac: the
  # camera (apple-isp), the Secure Enclave (sep) and the always-on
  # processor (aop). Asahi's own systems start these on purpose, if at all.
  # The camera and the always-on processor (the internal microphones are
  # behind it) start later, once the Mac's firmware is in place
  # (`camera_and_mics/0`); the Secure Enclave, Lepton doesn't use.
  @held_back ~w(apple_isp sep aop)

  # The camera and the internal microphones, after the firmware: the
  # always-on processor, its microphones' driver (`mic_check_123`: the
  # microphones record without Asahi's sound server, which Lepton
  # hasn't: a sound card of their own, "High-Power Audio Interface"),
  # and the camera (its tuning files, isp_*.dat, are in the firmware).
  @media [{"aop", []}, {"snd_soc_aop", ["mic_check_123=1"]}, {"apple_isp", []}]

  @doc "The modules that bring up a Mac's display, in order."
  def display_modules, do: @display

  @doc "Modules never loaded by hardware ID on a Mac (`Lepton.Kmod`)."
  def held_back, do: @held_back

  @doc "The camera's and the internal microphones' modules, with their parameters, in order."
  def media_modules, do: @media

  @doc """
  Start the camera and the internal microphones (after the firmware):
  their modules, but for those the kernel command line turns away
  (`module_blacklist=apple_isp`). Returns the modules loaded.
  """
  def camera_and_mics do
    blacklist = Lepton.Kmod.blacklist(Lepton.Sys.cmdline())

    for {mod, params} <- @media, Lepton.Kmod.normalize(mod) not in blacklist, reduce: [] do
      loaded ->
        case Lepton.Kmod.modprobe(mod, params) do
          :ok -> loaded ++ [mod]
          {:error, why} -> Logger.warning("asahi: #{mod}: #{why}"); loaded
        end
    end
  end

  @doc "Is this a Mac with Apple silicon (its device tree says `apple,...`)?"
  def mac?(compatible \\ "/proc/device-tree/compatible") do
    case File.read(compatible) do
      {:ok, text} -> text |> String.split(<<0>>, trim: true) |> Enum.any?(&String.starts_with?(&1, "apple,"))
      _ -> false
    end
  end

  # How long the Mac's firmware is looked for (seconds), and the drivers
  # that ask for it (Wi-Fi, Bluetooth): restarted once it's there.
  @firmware_wait 45
  @firmware_drivers ~w(brcmfmac hci_bcm4377)

  @doc """
  At boot, on a Mac: the Mac's firmware into /lib/firmware, then its Wi-Fi
  and Bluetooth started again with it. The firmware is on the SSD, which
  comes up on its own time (its controller first boots a coprocessor), so
  it's looked for in the background, every second for #{@firmware_wait}
  seconds (`firmware_status/0` says how that went).
  """
  def setup do
    if mac?() do
      # Apple's drivers come up in a longer chain than a VM's (the IOMMU,
      # PCIe, then the disk and Wi-Fi behind it, ...): more rounds of
      # drivers by hardware ID.
      Lepton.Kmod.load_for_hardware()
      :persistent_term.put({__MODULE__, :firmware}, :looking)
      spawn(fn -> firmware_loop(@firmware_wait) end)
    end

    :ok
  end

  @doc "The Mac's firmware: `:looking`, `{:ok, files, partition}`, `:missing`, or nil (not a Mac)."
  def firmware_status, do: :persistent_term.get({__MODULE__, :firmware}, nil)

  defp firmware_loop(0) do
    :persistent_term.put({__MODULE__, :firmware}, :missing)
    # (the microphones need none; the camera won't start without it)
    camera_and_mics()
    Logger.warning("asahi: no #{@firmware} on any EFI partition: Wi-Fi and Bluetooth need the Mac's firmware (set up the Mac with Asahi's installer)")
  end

  defp firmware_loop(n) do
    case install_firmware() do
      {:ok, count, from} ->
        Logger.info("asahi: #{count} firmware files from #{from}")
        :persistent_term.put({__MODULE__, :firmware}, {:ok, count, from})
        # (a chip that came up after the boot's rounds has no driver loaded yet)
        Lepton.Kmod.load_for_hardware()
        restart_devices()
        # A MacBook Pro's Touch Bar (apple-z2, on SPI) gave up without its
        # firmware too (apple/dfrmtfw-*.bin).
        reprobe("/sys/bus/spi")
        # The camera and the microphones, now that the camera's tuning files are here.
        case camera_and_mics() do
          [] -> :ok
          mods -> Logger.info("asahi: camera and microphones: #{Enum.join(mods, ", ")}")
        end

      :none ->
        Process.sleep(1000)
        firmware_loop(n - 1)
    end
  end

  @doc """
  With the firmware in place: the Wi-Fi and Bluetooth chips' drivers let
  go of them (they started without it, and gave up), and every device
  without a driver is probed again, so they start over with it.
  """
  def restart_devices(sys \\ "/sys/bus/pci") do
    for dev <- Path.wildcard(Path.join(sys, "devices/*")),
        {:ok, link} <- [File.read_link(Path.join(dev, "driver"))],
        driver = Path.basename(link),
        driver in @firmware_drivers do
      File.write(Path.join([sys, "drivers", driver, "unbind"]), Path.basename(dev))
    end

    reprobe(sys)
  end

  @doc """
  Find `vendorfw/firmware.cpio` on a FAT partition and unpack it into
  `dest`: `{:ok, files, partition}`, or `:none`.
  """
  def install_firmware(dest \\ "/lib/firmware", partitions \\ partitions()) do
    Enum.find_value(partitions, :none, fn dev ->
      dir = "/run/lepton/esp-" <> Path.basename(dev)
      File.mkdir_p!(dir)

      try do
        with :ok <- Lepton.Sys.mount("vfat", dev, dir, "ro"),
             {:ok, cpio} <- File.read(fat_path(dir, @firmware)) do
          {:ok, unpack(cpio, dest), dev}
        else
          _ -> nil
        end
      after
        Lepton.Sys.umount(dir)
        File.rmdir(dir)
      end
    end)
  end

  # Every partition the kernel knows (FAT ones mount; the rest don't).
  defp partitions do
    for p <- Path.wildcard("/sys/class/block/*/partition"), do: "/dev/" <> Path.basename(Path.dirname(p))
  end

  @doc """
  Unpack a `newc` cpio archive (what Asahi's installer writes) into
  `dest`: its regular files, their leading `vendorfw/` (or
  `lib/firmware/`) left off, so `vendorfw/brcm/x.bin` lands in
  `dest/brcm/x.bin`, where the kernel looks; and symbolic links. Names
  that would leave `dest` are skipped. Returns how many files it wrote.
  """
  def unpack(cpio, dest), do: unpack(cpio, dest, 0, %{})

  # Hard links (one file under several names, as the Mac's firmware has):
  # the data comes with one name of the group, the others with none.
  # GNU cpio puts it with the last name; Asahi's installer (the archive
  # Lepton reads) with the first. So `links` (by device and inode) keeps
  # a group's data once seen ({:data, bytes}), or the names waiting for
  # it ({:waiting, paths}).
  defp unpack(<<"070701", h::binary-size(104), rest::binary>>, dest, n, links) do
    fields = for <<f::binary-size(8) <- h>>, do: String.to_integer(f, 16)
    [ino, mode, _uid, _gid, nlink, _mtime, size, devmajor, devminor, _, _, namesize, _check] = fields
    name_pad = pad(110 + namesize)
    <<name::binary-size(^namesize - 1), 0, _::binary-size(^name_pad), rest::binary>> = rest
    data_pad = pad(size)
    <<data::binary-size(^size), _::binary-size(^data_pad), rest::binary>> = rest
    key = {devmajor, devminor, ino}

    case {name, kind(mode), place(name, dest)} do
      {"TRAILER!!!", _, _} ->
        # (a group that never got data: empty files, as they are)
        n + Enum.reduce(links, 0, fn
          {_, {:waiting, paths}}, k -> Enum.each(paths, &write_file(&1, "")); k + length(paths)
          _, k -> k
        end)

      # A name with no data, in a group: the group's data if it came, else it waits.
      {_, :file, path} when path != nil and size == 0 and nlink > 1 ->
        case Map.get(links, key) do
          {:data, bytes} ->
            write_file(path, bytes)
            unpack(rest, dest, n + 1, links)

          {:waiting, paths} ->
            unpack(rest, dest, n, Map.put(links, key, {:waiting, [path | paths]}))

          nil ->
            unpack(rest, dest, n, Map.put(links, key, {:waiting, [path]}))
        end

      {_, :file, path} when path != nil ->
        waiting = case Map.get(links, key) do
          {:waiting, paths} -> paths
          _ -> []
        end

        Enum.each([path | waiting], &write_file(&1, data))
        links = if nlink > 1, do: Map.put(links, key, {:data, data}), else: links
        unpack(rest, dest, n + 1 + length(waiting), links)

      {_, :symlink, path} when path != nil ->
        File.mkdir_p!(Path.dirname(path))
        File.rm(path)
        File.ln_s(data, path)
        unpack(rest, dest, n, links)

      _ ->
        unpack(rest, dest, n, links)
    end
  end

  defp unpack(_other, _dest, n, _links), do: n

  defp write_file(path, data) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, data)
  end

  defp pad(len), do: rem(4 - rem(len, 4), 4)

  defp kind(mode) do
    case Bitwise.band(mode, 0o170000) do
      0o100000 -> :file
      0o120000 -> :symlink
      _ -> :other
    end
  end

  defp place(name, dest) do
    rel = name |> String.trim_leading("./") |> String.replace_prefix("vendorfw/", "") |> String.replace_prefix("lib/firmware/", "")
    parts = Path.split(rel)
    if rel == "" or ".." in parts or String.starts_with?(rel, "/"), do: nil, else: Path.join(dest, rel)
  end

  @doc "Ask the kernel to probe again every device on a bus (PCI, SPI) without a driver (Wi-Fi, Bluetooth, the Touch Bar: they wanted their firmware)."
  def reprobe(sys \\ "/sys/bus/pci") do
    for dev <- Path.wildcard(Path.join(sys, "devices/*")), not File.exists?(Path.join(dev, "driver")) do
      File.write(Path.join(sys, "drivers_probe"), Path.basename(dev))
    end

    :ok
  end

  # -- starting Lepton from the internal SSD ----------------------------------------------------

  @doc """
  The partition m1n1 starts systems from: its GUID (on-disk bytes), from
  the device tree m1n1 hands the kernel (`chosen/asahi,efi-system-partition`),
  or nil.
  """
  def boot_esp_guid(file \\ "/proc/device-tree/chosen/asahi,efi-system-partition") do
    with {:ok, text} <- File.read(file),
         uuid = text |> String.trim_trailing(<<0>>) |> String.trim(),
         true <- uuid =~ ~r/^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$/ do
      Lepton.Install.GPT.guid(uuid)
    else
      _ -> nil
    end
  end

  @doc "Is the mounted FAT at `dir` an EFI partition Asahi's installer made (m1n1, or the Mac's firmware)?"
  def asahi_esp?(dir), do: File.dir?(fat_path(dir, "m1n1")) or File.exists?(fat_path(dir, @firmware))

  @doc """
  `rel` under `dir` as the FAT there spells it: each part that exists in
  another case (`efi/boot` for `EFI/BOOT`) as it is; the rest as given.
  FAT names ignore case, but Linux mounts them case-sensitively with
  utf8 (linux-lts's default): this keeps one EFI folder, not two.
  """
  def fat_path(dir, rel) do
    rel
    |> Path.split()
    |> Enum.reduce(dir, fn part, at ->
      found =
        case File.ls(at) do
          {:ok, names} -> Enum.find(names, &(String.downcase(&1) == String.downcase(part)))
          _ -> nil
        end

      Path.join(at, found || part)
    end)
  end

  @mark "# Written by lepton-install"

  @doc """
  Make a Mac start Lepton from its internal SSD. A Mac starts other
  systems only from the EFI partition Asahi's installer made (m1n1, then
  U-Boot, which starts `EFI/BOOT/BOOTAA64.EFI` there). Lepton's GRUB
  (`grub_efi`) goes there, with a configuration (`boot_cfg/1`) that hands
  over to Lepton's own, on partition `os_index` of the same disk.

  `dir` is that partition, mounted. `:ok`; `{:error, :not_asahi}` when it
  isn't one Asahi's installer made; or `{:error, reason}` when another
  system's boot loader is already there (it is left as it is).
  """
  def install_boot(dir, os_index, grub_efi) do
    efi = fat_path(dir, "EFI/BOOT/BOOTAA64.EFI")
    cfg = fat_path(dir, "EFI/BOOT/grub.cfg")
    ours? = match?({:ok, @mark <> _}, File.read(cfg))

    cond do
      not asahi_esp?(dir) ->
        {:error, :not_asahi}

      File.exists?(efi) and not ours? ->
        {:error, "another system's boot loader is in the Mac's EFI partition (EFI/BOOT/BOOTAA64.EFI); it was left as it is, so the Mac doesn't start Lepton from its SSD"}

      true ->
        text = boot_cfg(os_index)

        with :ok <- File.mkdir_p(Path.dirname(efi)),
             {:ok, _} <- File.copy(grub_efi, efi),
             :ok <- File.write(cfg, text),
             :ok <- File.mkdir_p(fat_path(dir, "boot/grub")),
             :ok <- File.write(fat_path(dir, "boot/grub/grub.cfg"), text) do
          :ok
        end
    end
  end

  @doc """
  GRUB's configuration in Asahi's EFI partition: Lepton's OS partition is
  partition `os_index` of the disk GRUB started from; its menu follows.
  With a Lepton USB drive plugged in, a short menu first offers that
  drive instead (to upgrade Lepton, or to start it when the SSD's won't).
  """
  def boot_cfg(os_index) do
    """
    #{@mark}: this Mac starts Lepton from partition #{os_index}
    # of this disk (LEPTON-OS). Lepton's own menu comes next.
    if regexp --set=1:lepton_disk '^([^,]+),' "$root"; then
      set lepton_os="${lepton_disk},gpt#{os_index}"
    else
      search --no-floppy --file --set=lepton_os /boot/info
    fi
    export lepton_os

    if search --no-floppy --file --set=lepton_usb /.disk/info; then
      export lepton_usb
      set timeout=5
      set default=0
      menuentry "Lepton on this Mac's SSD" {
        set root="$lepton_os"
        configfile ($root)/boot/grub/grub.cfg
      }
      menuentry "Lepton from the USB drive (to upgrade, or when the SSD's won't start)" {
        set root="$lepton_usb"
        configfile ($root)/boot/grub/grub.cfg
      }
    else
      set root="$lepton_os"
      configfile ($root)/boot/grub/grub.cfg
    fi
    """
  end

  @doc """
  Is block device `name` (`nvme0n1`) a Mac's internal disk, where macOS
  lives? Its controller's driver is Apple's (`nvme-apple`).
  """
  def internal_disk?(name, sys \\ "/sys/block") do
    case File.read_link(Path.join([sys, name, "device/device/driver"])) do
      {:ok, target} -> Path.basename(target) == "nvme-apple"
      _ -> false
    end
  end
end
