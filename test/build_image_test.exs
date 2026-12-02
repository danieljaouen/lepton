defmodule LeptonBuild.ImageTest do
  use ExUnit.Case

  alias LeptonBuild.Image

  # The build tooling lives in the repository only.
  @moduletag :docs

  # Everything after "--" goes to the BEAM, as arguments to Lepton.Init.main:
  # a flag there stops the boot (the verbose entry's did, until 1.16.2).
  test "GRUB's entries: kernel flags before \"--\", the BEAM's arguments after, and what GRUB says meanwhile" do
    cfg = Image.grub_cfg("erts-1.0", "29")
    lines = for line <- String.split(cfg, "\n"), String.contains?(line, "linux /boot/"), do: line
    # (four for linux-lts, three for the Asahi kernel: Macs with Apple silicon)
    assert length(lines) == 7

    for line <- lines do
      [kernel, beam] = String.split(line, " -- ")
      assert beam =~ ~r/-s Elixir\.Lepton\.Init main$/
      refute beam =~ "lepton."
      # (the kernel's messages on the firmware's framebuffer until a display driver loads)
      assert kernel =~ "earlycon=efifb keep_bootcon"
    end

    [_default, verbose, live, selftest, mac, mac_verbose, mac_live] = lines
    assert verbose =~ "lepton.verbose=1" and not (verbose =~ "quiet")
    assert live =~ "lepton.live=1"
    assert selftest =~ "lepton.selftest=1"
    for l <- [mac, mac_verbose, mac_live], do: assert(l =~ "linux /boot/asahi ")
    assert mac_verbose =~ "lepton.verbose=1" and mac_live =~ "lepton.live=1"
    assert length(String.split(cfg, "echo \"Starting Lepton")) == 8
  end

  test "the ISO's GRUB menu: the Asahi kernel's entries, first on a Mac (its EFI partition has the Mac's firmware)" do
    cfg = Image.grub_cfg("erts-17.1.2", "29")
    assert cfg =~ "if search --no-floppy --file --set=lepton_mac_esp /vendorfw/firmware.cpio; then\n  set default=4\nfi"
    entries = Regex.scan(~r/menuentry "([^"]+)"/, cfg) |> Enum.map(&List.last/1)
    assert Enum.at(entries, 4) =~ "on a Mac with Apple silicon"
    assert length(entries) == 7
    assert cfg =~ "linux /boot/asahi "
    assert cfg =~ "initrd /boot/initrd.img /boot/asahi.img"
    # VMs keep linux-lts first
    assert Enum.at(entries, 0) =~ ~r/^Lepton OS [\d.]+$/
  end

  test "modules.alias for a kernel whose package ships it empty: from each module's modinfo, as depmod makes it" do
    mods = %{
      "kernel/drivers/nvme/host/nvme-apple.ko.zst" => "x\0alias=of:N*T*Capple,nvme-ans2C*\0alias=of:N*T*Capple,nvme-ans2\0license=GPL\0",
      "kernel/fs/fuse/fuse.ko.zst" => "alias=fs-fuse\0alias=devname:fuse\0"
    }

    assert Image.module_aliases(mods) ==
             "alias of:N*T*Capple,nvme-ans2C* nvme_apple\nalias of:N*T*Capple,nvme-ans2 nvme_apple\nalias fs-fuse fuse\nalias devname:fuse fuse\n"

    table = Lepton.Kmod.parse_aliases(Image.module_aliases(mods))
    assert Lepton.Kmod.modules_for("of:NnvmeT(null)Capple,t8103-nvme-ans2Capple,nvme-ans2", table) == ["nvme_apple"]
  end

  test "modules.dep for a kernel whose package lists no dependencies: from each module's modinfo depends=, deepest last" do
    mods = %{
      "kernel/drivers/phy/apple/phy-apple-atc.ko.zst" => "license=GPL\0depends=typec,apple-tunable\0name=phy_apple_atc\0",
      "kernel/drivers/usb/typec/typec.ko.zst" => "depends=usb-common\0",
      "kernel/drivers/usb/common/usb-common.ko.zst" => "depends=\0",
      "kernel/drivers/soc/apple/apple-tunable.ko.zst" => "depends=\0",
      # (a built-in dependency has no file: left out)
      "kernel/drivers/gpu/drm/apple/appledrm.ko.zst" => "depends=drm_kms_helper,typec\0"
    }

    dep = Image.module_dep_file(mods)
    assert dep =~ "kernel/drivers/usb/common/usb-common.ko:\n"
    assert dep =~ "kernel/drivers/usb/typec/typec.ko: kernel/drivers/usb/common/usb-common.ko\n"
    assert dep =~ "kernel/drivers/gpu/drm/apple/appledrm.ko: kernel/drivers/usb/typec/typec.ko kernel/drivers/usb/common/usb-common.ko\n"
    [line] = Regex.run(~r/^kernel\/drivers\/phy\/apple\/phy-apple-atc.ko: .*$/m, dep)
    needs = line |> String.split(": ") |> List.last() |> String.split()
    assert Enum.sort(needs) == Enum.sort(~w(kernel/drivers/usb/typec/typec.ko kernel/drivers/usb/common/usb-common.ko kernel/drivers/soc/apple/apple-tunable.ko))
    # Kmod loads them last first: usb-common before typec.
    order = Enum.reverse(needs)
    assert Enum.find_index(order, &(&1 =~ "usb-common")) < Enum.find_index(order, &(&1 =~ "typec"))
  end
end
