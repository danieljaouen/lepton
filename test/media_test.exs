defmodule Lepton.MediaTest do
  use ExUnit.Case
  import Lepton.TestHelpers
  import Bitwise

  alias Lepton.Media
  alias Lepton.Media.FS

  defp reader(bin), do: fn off, len -> if off >= byte_size(bin), do: "", else: binary_part(bin, off, min(len, byte_size(bin) - off)) end

  test "filesystems and labels from the first sectors: FAT, exFAT, NTFS, ext, ISO 9660" do
    # A FAT16 boot sector, labelled; FAT32 keeps its label further in.
    bpb = <<0xEB, 0x3C, 0x90, "MSDOS5.0", 512::little-16, 4, 1::little-16, 2, 0::size(21 * 8), 0x29, 0::32, "HOLIDAY    ", "FAT16   ">>
    fat = bpb <> :binary.copy(<<0>>, 510 - byte_size(bpb)) <> <<0x55, 0xAA>>
    assert FS.detect(reader(fat)) == {"vfat", "HOLIDAY"}
    <<head::binary-43, _::binary-11, rest::binary>> = fat
    assert FS.detect(reader(head <> "NO NAME    " <> rest)) == {"vfat", nil}

    # ext2 as the installer writes it, labelled.
    dir = tmp_dir("media")
    path = Path.join(dir, "ext.img")
    File.write!(path, :binary.copy(<<0>>, 8 <<< 20))
    {:ok, fd} = Lepton.Install.Disk.open(path)
    Lepton.Install.Ext2.format(fd, 0, 8 <<< 20, "backups")
    :file.close(fd)
    assert FS.probe(path) == {"ext4", "backups"}

    # exFAT: the label is in the root directory (cluster 4, 512-byte sectors, 8 per cluster).
    root = <<0x83, 5, :unicode.characters_to_binary("CARDS", :utf8, {:utf16, :little})::binary, 0::size(20 * 8)>>
    boot = <<0xEB, 0x76, 0x90, "EXFAT   ", 0::size(77 * 8), 64::little-32, 4::little-32, 0::size(12 * 8), 9, 3>>
    exfat = (boot <> :binary.copy(<<0>>, 512 - byte_size(boot))) |> then(&(&1 <> :binary.copy(<<0>>, 64 * 512 + 2 * 4096 - byte_size(&1)))) |> Kernel.<>(root)
    assert FS.detect(reader(exfat)) == {"exfat", "CARDS"}

    assert FS.detect(reader(<<0xEB, 0x52, 0x90, "NTFS    ", 0::size(500 * 8)>>)) == {"ntfs3", nil}

    iso = :binary.copy(<<0>>, 32768) <> <<1, "CD001", 1, 0>> <> :binary.copy(<<0>>, 32) <> String.pad_trailing("LEPTON", 32) <> :binary.copy(<<0>>, 1976)
    assert FS.detect(reader(iso)) == {"iso9660", "LEPTON"}

    assert FS.detect(reader(:binary.copy(<<0>>, 65536))) == {nil, nil}
    assert FS.probe(Path.join(dir, "missing")) == {nil, nil}
  end

  # A sysfs-like /sys/class/block: links into a device tree, as the kernel makes them.
  defp sysfs do
    root = tmp_dir("blocksys")
    devices = Path.join(root, "devices")
    class = Path.join(root, "class")
    File.mkdir_p!(class)

    add = fn path, name, attrs ->
      dir = Path.join(devices, path)
      File.mkdir_p!(dir)
      for {k, v} <- attrs, do: File.write!(Path.join(dir, k), v)
      File.ln_s!(dir, Path.join(class, name))
    end

    usb = "pci0000:00/0000:00:02.0/usb1/1-1/1-1.3/1-1.3:1.0/host0/target0:0:0/0:0:0:0/block"
    add.("#{usb}/sdb", "sdb", %{"size" => "2097152", "removable" => "1"})
    add.("#{usb}/sdb/sdb1", "sdb1", %{"size" => "2095104", "partition" => "1"})
    add.("#{usb}/sdc", "sdc", %{"size" => "65536", "removable" => "1"})
    sd = "platform/fe340000.mmc/mmc_host/mmc0/mmc0:aaaa/block"
    add.("#{sd}/mmcblk0", "mmcblk0", %{"size" => "1000000", "removable" => "0"})
    add.("#{sd}/mmcblk0/mmcblk0p1", "mmcblk0p1", %{"size" => "500000", "partition" => "1"})
    add.("#{sd}/mmcblk0/mmcblk0p2", "mmcblk0p2", %{"size" => "499000", "partition" => "1"})
    add.("#{sd}/mmcblk0boot0", "mmcblk0boot0", %{"size" => "8192"})
    add.("pci0000:00/0000:00:04.0/virtio1/block/vda", "vda", %{"size" => "4000000"})
    add.("pci0000:00/0000:00:04.0/virtio1/block/vda/vda1", "vda1", %{"size" => "3999000", "partition" => "1"})
    class
  end

  test "ejecting: a card reader (removable media) stays, so the next card appears; an empty reader holds nothing" do
    sys = sysfs()
    # (the reader's sdb and sdc: removable; vda: a disk, detached when ejected)
    refute Media.detachable?("sdb", sys)
    refute Media.detachable?("sdc", sys)
    assert Media.detachable?("vda", sys)

    # The card taken out: the reader's sdb is still there, size 0, its partition gone.
    File.rm!(Path.join(sys, "sdb1"))
    File.write!(Path.join(sys, "sdb/size"), "0")
    names = fn -> MapSet.new(Media.present(Media.block_devices(sys)), &elem(&1, 0)) end
    refute MapSet.member?(names.(), "sdb") or MapSet.member?(names.(), "sdb1")
    assert MapSet.member?(names.(), "sdc") and MapSet.member?(names.(), "vda1")

    # Its partition still listed (the kernel drops it later): not there either, nor a candidate.
    File.ln_s!(Path.join(File.read_link!(Path.join(sys, "sdb")), "sdb1"), Path.join(sys, "sdb1"))
    refute MapSet.member?(names.(), "sdb1")
    refute Enum.any?(Media.candidates(Media.block_devices(sys), nil), &(&1.disk == "sdb"))

    # A card swapped for another (the same names, the disk's diskseq one more): present anew.
    File.write!(Path.join(sys, "sdc/diskseq"), "7")
    before = Media.present(Media.block_devices(sys))
    File.write!(Path.join(sys, "sdc/diskseq"), "8")
    assert {"sdc", 7} in before and {"sdc", 8} in Media.present(Media.block_devices(sys))

    # A mounted card is gone only when its name is: not because of its sequence number.
    refute Media.gone?(Media.present(Media.block_devices(sys)), "sdc")
    refute Media.gone?(Media.present(Media.block_devices(sys)), "vda1")
    assert Media.gone?(Media.present(Media.block_devices(sys)), "sdb1")
    assert Media.gone?(Media.present(Media.block_devices(sys)), "sdz1")
  end

  test "block devices: disks and partitions, by bus; what is mounted" do
    devices = Media.block_devices(sysfs())
    assert Enum.map(devices, & &1.name) == ~w(mmcblk0 mmcblk0p1 mmcblk0p2 sdb sdb1 sdc vda vda1)
    by = Map.new(devices, &{&1.name, &1})
    assert %{disk: "sdb", partition?: true, bus: :usb, removable: true, size: 1_072_693_248} = by["sdb1"]
    assert %{bus: :mmc, disk: "mmcblk0"} = by["mmcblk0p2"]
    assert by["vda1"].bus == nil

    # Partitions of USB and SD devices, a USB device without a partition
    # table, and never the disk Lepton runs from (here the SD card).
    assert devices |> Media.candidates(nil) |> Enum.map(& &1.name) == ~w(mmcblk0p1 mmcblk0p2 sdb1 sdc)
    assert devices |> Media.candidates("mmcblk0") |> Enum.map(& &1.name) == ~w(sdb1 sdc)
  end

  test "a drive that isn't mounted says why: a Mac's format, encryption, or nothing Lepton knows" do
    assert Media.not_mounted_message("sdc1", "hfsplus") =~ "sdc1 isn't mounted: it's HFS+ (Mac OS Extended), a Mac's format"
    assert Media.not_mounted_message("sdc1", "hfsplus") =~ "Format it as exFAT"
    assert Media.not_mounted_message("sdc1", "apfs") =~ "it's APFS"
    assert Media.not_mounted_message("sdd1", "crypto_LUKS") =~ "encrypted (LUKS)"
    assert Media.not_mounted_message("sdd1", "bitlocker") =~ "BitLocker"
    assert Media.not_mounted_message("sde", nil) =~ "doesn't recognise its filesystem"
    assert Media.not_mounted_message("sde", "xfs") =~ "can't mount xfs"
  end

  test "mount points: the label made safe, else the device; no clashes" do
    assert Media.mount_point("My Photos", "sdb1", []) == "/media/My_Photos"
    assert Media.mount_point(nil, "sdb1", []) == "/media/sdb1"
    assert Media.mount_point("../..", "sdb1", []) == "/media/sdb1"
    assert Media.mount_point("STICK", "sdc", ["/media/STICK"]) == "/media/STICK-2"
  end

  test "eject and lsblk without removable media" do
    if Process.whereis(Media) == nil or Media.mounted() == [] do
      assert {"", 1} = sh("eject")
    end

    {out, 0} = sh("lsblk")
    assert out =~ "MOUNTPOINT"
    # The columns line up, however long a name or size is (a Mac's
    # "  nvme0n1p10" and "233.8 GiB" ran into each other).
    [head | rows] = String.split(out, "\n", trim: true)
    {at, len} = :binary.match(head, "SIZE")
    for row <- rows, do: assert(String.at(row, at + len - 1) == "B" and String.at(row, at + len) in [" ", nil], row)
  end

  # Inside Lepton: `mix lepton.qemu --test` plugs a FAT USB stick labelled
  # LEPTONSTICK into the hub.
  @tag :native
  test "a USB stick is mounted when it appears, and ejected" do
    assert Enum.find_value(1..50, fn _ -> Enum.find(Media.mounted(), &(&1.dir == "/media/LEPTONSTICK")) || (Process.sleep(200) && nil) end)
    assert File.read!("/media/LEPTONSTICK/HELLO.TXT") == "hello from a USB stick\n"
    # It stays mounted (1.111.2 took it for pulled out a second later, and mounted it again, over and over).
    for _ <- 1..30 do
      Process.sleep(100)
      assert Enum.find(Media.mounted(), &(&1.dir == "/media/LEPTONSTICK")), "the stick was unmounted on its own"
    end
    File.write!("/media/LEPTONSTICK/NOTE.TXT", "written by Lepton\n")
    assert {out, 0} = sh("lsblk")
    assert out =~ ~r/vfat\s+LEPTONSTICK\s+\/media\/LEPTONSTICK/
    assert {"Ejected /media/LEPTONSTICK: it's safe to remove.\n", 0} = sh("eject /media/LEPTONSTICK")
    refute Enum.any?(Lepton.Sys.mounts(), &(&1.dir == "/media/LEPTONSTICK"))
    refute File.exists?("/media/LEPTONSTICK")
  end

  test "powering off unmounts the drives and sshfs, not the data partition, deepest first" do
    m = fn dev, dir, type -> %{device: dev, dir: dir, type: type, options: "rw"} end

    mounts = [
      m.("rootfs", "/", "rootfs"),
      m.("devpts", "/dev/pts", "devpts"),
      m.("tmpfs", "/run", "tmpfs"),
      m.("/dev/vda2", "/persist", "ext2"),
      m.("/dev/vda2", "/home", "ext2"),
      m.("/dev/sdb1", "/media/sdb1", "exfat"),
      m.("/dev/sdc2", "/media/sdb1/inner", "vfat"),
      m.("me@host:", "/home/me/remote", "fuse.sshfs"),
      m.("share", "/media/share", "9p")
    ]

    assert Enum.map(Lepton.Sys.to_unmount(mounts), & &1.dir) == ["/media/sdb1/inner", "/home/me/remote", "/media/sdb1", "/media/share"]
  end

  # (a tmpfs standing in for a drive: unmounted when free, made read-only while a file is open in it;
  # a file open for writing keeps it writable, but what was written is synced first)
  @tag :native
  test "powering off: a drive is unmounted, or made read-only while in use" do
    free = tmp_dir("drive-free")
    busy = tmp_dir("drive-busy")
    for d <- [free, busy], do: assert({_, 0} = Lepton.Sys.shim("mount", ["-t", "tmpfs", "tmpfs", d]))
    File.write!(Path.join(free, "a.txt"), "a")
    File.write!(Path.join(busy, "b.txt"), "b")
    {:ok, f} = File.open(Path.join(busy, "b.txt"), [:read])
    as_drive = fn d -> %{device: "/dev/test", dir: d, type: "tmpfs", options: "rw"} end

    try do
      assert Lepton.Sys.unmount_drives([as_drive.(free), as_drive.(busy)], 5000) |> Enum.sort() == Enum.sort([{free, :ok}, {busy, :read_only}])
      refute Enum.any?(Lepton.Sys.mounts(), &(&1.dir == free))
      assert Enum.find(Lepton.Sys.mounts(), &(&1.dir == busy)).options =~ ~r/^ro\b/
    after
      File.close(f)
      Lepton.Sys.umount(busy, lazy: true)
    end
  end
  test "a drive left unclean: the dirty flags of exFAT, FAT32, FAT12/16 and ext are read; repair tools by type" do
    alias Lepton.Media.Repair
    put = fn bin, off, byte -> binary_part(bin, 0, off) <> <<byte>> <> binary_part(bin, off + 1, byte_size(bin) - off - 1) end
    blank = :binary.copy(<<0>>, 512)
    # exFAT: VolumeFlags at 106, bit 1
    assert Repair.boot_dirty?("exfat", put.(blank, 106, 2))
    refute Repair.boot_dirty?("exfat", put.(blank, 106, 1))
    # FAT32 (no 16-bit FAT size at 22): byte 65; FAT12/16: byte 37
    assert Repair.boot_dirty?("vfat", put.(blank, 65, 1))
    fat16 = put.(blank, 22, 9)
    refute Repair.boot_dirty?("vfat", put.(fat16, 65, 1))
    assert Repair.boot_dirty?("vfat", put.(fat16, 37, 1))
    refute Repair.boot_dirty?("vfat", fat16)
    # on a device (an image file): clean, and with its bit set
    dir = tmp_dir("repair")
    File.write!(Path.join(dir, "clean.img"), fat16)
    File.write!(Path.join(dir, "dirty.img"), put.(fat16, 37, 1))
    assert Repair.dirty?("vfat", Path.join(dir, "clean.img")) == false
    assert Repair.dirty?("vfat", Path.join(dir, "dirty.img")) == true
    assert Repair.dirty?("ntfs3", Path.join(dir, "dirty.img")) == :unknown
    assert Repair.dirty?("ext4", Path.join(dir, "dirty.img")) == :unknown
    assert Path.basename(Repair.tool("exfat")) == "fsck.exfat" and Repair.tool("iso9660") == nil
  end

  # Inside Lepton: `mix lepton.qemu --test` plugs in a second stick,
  # DIRTYSTICK, with FAT's dirty bit set.
  @tag :native
  test "a drive that wasn't ejected is repaired, then mounted" do
    for t <- ~w(fsck.fat fsck.exfat ntfsfix e2fsck), do: assert(File.exists?("/usr/libexec/lepton/" <> t), t)
    m = Enum.find_value(1..100, fn _ -> Enum.find(Media.mounted(), &(&1.dir == "/media/DIRTYSTICK")) || (Process.sleep(200) && nil) end)
    assert m, "DIRTYSTICK wasn't mounted"
    assert m.repaired == "repaired"
    assert File.read!("/media/DIRTYSTICK/DIRTY.TXT") == "repaired\n"
    assert {_, 0} = sh("eject /media/DIRTYSTICK")
  end

  test "a VM's shared folders: 9p devices on virtio, by mount tag" do
    sys = tmp_dir("virtio")
    dev = fn name, type, tag ->
      File.mkdir_p!(Path.join(sys, name))
      File.write!(Path.join([sys, name, "device"]), type <> "\n")
      if tag, do: File.write!(Path.join([sys, name, "mount_tag"]), tag <> <<0>>)
    end

    dev.("virtio0", "0x0001", nil)
    assert Media.share_tags(sys) == [] and not Media.shares?(sys)
    # (its driver not loaded yet: no tag, but there is one)
    dev.("virtio1", "0x0009", nil)
    assert Media.share_tags(sys) == [] and Media.shares?(sys)
    File.write!(Path.join([sys, "virtio1", "mount_tag"]), "share" <> <<0>>)
    dev.("virtio2", "0x0009", "photos")
    assert Media.share_tags(sys) == ["share", "photos"]
  end

  # Inside Lepton: `mix lepton.qemu --test` shares a folder, as UTM's
  # "Shared Directory" does (VirtFS, tag "share").
  @tag :native
  test "a VM's shared folder is mounted at /media/share, and ejected" do
    if Media.shares?() do
      assert Enum.find_value(1..50, fn _ -> Enum.find(Media.mounted(), &(&1.dir == "/media/share")) || (Process.sleep(200) && nil) end)
      assert %{type: "9p", device: "share"} = Enum.find(Media.mounted(), &(&1.dir == "/media/share"))
      assert File.read!("/media/share/hello.txt") == "hello from the host\n"
      File.write!("/media/share/from-lepton.txt", "written by Lepton\n")
      assert File.read!("/media/share/from-lepton.txt") == "written by Lepton\n"
      assert {"Ejected /media/share: it's safe to remove.\n", 0} = sh("eject share")
      refute Enum.any?(Lepton.Sys.mounts(), &(&1.dir == "/media/share"))
      # (not mounted again on its own)
      Process.sleep(2500)
      refute Enum.any?(Media.mounted(), &(&1.dir == "/media/share"))
    end
  end
end
