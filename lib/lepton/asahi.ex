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
  # processor (aop). Asahi's own systems start these on purpose, if at all,
  # and Lepton uses none of them.
  @held_back ~w(apple_isp sep aop)

  @doc "The modules that bring up a Mac's display, in order."
  def display_modules, do: @display

  @doc "Modules never loaded by hardware ID on a Mac (`Lepton.Kmod`)."
  def held_back, do: @held_back

  @doc "Is this a Mac with Apple silicon (its device tree says `apple,...`)?"
  def mac?(compatible \\ "/proc/device-tree/compatible") do
    case File.read(compatible) do
      {:ok, text} -> text |> String.split(<<0>>, trim: true) |> Enum.any?(&String.starts_with?(&1, "apple,"))
      _ -> false
    end
  end

  @doc "At boot, on a Mac: the Mac's firmware into /lib/firmware, then the waiting devices probed again."
  def setup do
    if mac?() do
      # Apple's drivers come up in a longer chain than a VM's (the IOMMU,
      # PCIe, then the disk and Wi-Fi behind it, ...): more rounds of
      # drivers by hardware ID, so the disk with the firmware is there.
      Lepton.Kmod.load_for_hardware()

      case install_firmware() do
        {:ok, n, from} ->
          Logger.info("asahi: #{n} firmware files from #{from}")
          reprobe()

        :none ->
          Logger.warning("asahi: no #{@firmware} on any EFI partition: Wi-Fi and Bluetooth need the Mac's firmware (set up the Mac with Asahi's installer)")
      end
    end

    :ok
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
             {:ok, cpio} <- File.read(Path.join(dir, @firmware)) do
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
  def unpack(cpio, dest), do: unpack(cpio, dest, 0)

  defp unpack(<<"070701", h::binary-size(104), rest::binary>>, dest, n) do
    fields = for <<f::binary-size(8) <- h>>, do: String.to_integer(f, 16)
    [_ino, mode, _uid, _gid, _nlink, _mtime, size, _, _, _, _, namesize, _check] = fields
    name_pad = pad(110 + namesize)
    <<name::binary-size(^namesize - 1), 0, _::binary-size(^name_pad), rest::binary>> = rest
    data_pad = pad(size)
    <<data::binary-size(^size), _::binary-size(^data_pad), rest::binary>> = rest

    case {name, kind(mode), place(name, dest)} do
      {"TRAILER!!!", _, _} ->
        n

      {_, :file, path} when path != nil ->
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, data)
        unpack(rest, dest, n + 1)

      {_, :symlink, path} when path != nil ->
        File.mkdir_p!(Path.dirname(path))
        File.rm(path)
        File.ln_s(data, path)
        unpack(rest, dest, n)

      _ ->
        unpack(rest, dest, n)
    end
  end

  defp unpack(_other, _dest, n), do: n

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

  @doc "Ask the kernel to probe again every PCI device without a driver (Wi-Fi, Bluetooth: they wanted their firmware)."
  def reprobe(sys \\ "/sys/bus/pci") do
    for dev <- Path.wildcard(Path.join(sys, "devices/*")), not File.exists?(Path.join(dev, "driver")) do
      File.write(Path.join(sys, "drivers_probe"), Path.basename(dev))
    end

    :ok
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
