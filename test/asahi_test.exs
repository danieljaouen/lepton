defmodule Lepton.AsahiTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Asahi

  # A newc cpio archive, as Asahi's installer writes vendorfw/firmware.cpio.
  defp cpio(entries) do
    body =
      Enum.map(entries ++ [{"TRAILER!!!", 0, ""}], fn {name, mode, data} ->
        hdr = ["070701" | Enum.map([1, mode, 0, 0, 1, 0, byte_size(data), 0, 0, 0, 0, byte_size(name) + 1, 0], &(&1 |> Integer.to_string(16) |> String.pad_leading(8, "0")))]
        head = IO.iodata_to_binary([hdr, name, 0])
        [head, pad(byte_size(head)), data, pad(byte_size(data))]
      end)

    IO.iodata_to_binary(body)
  end

  defp pad(n), do: :binary.copy(<<0>>, rem(4 - rem(n, 4), 4))

  test "a Mac with Apple silicon: its device tree says apple,..." do
    dir = tmp_dir("asahidt")
    mac = Path.join(dir, "mac")
    File.write!(mac, "apple,j293\0apple,t8103\0apple,arm-platform\0")
    vm = Path.join(dir, "vm")
    File.write!(vm, "linux,dummy-virt\0")
    assert Asahi.mac?(mac)
    refute Asahi.mac?(vm)
    refute Asahi.mac?(Path.join(dir, "none"))
  end

  test "the Mac's firmware: vendorfw/firmware.cpio unpacked where the kernel looks, nothing outside it" do
    dest = tmp_dir("asahifw")
    blob = :crypto.strong_rand_bytes(1001)

    archive =
      cpio([
        {"vendorfw", 0o040755, ""},
        {"vendorfw/brcm", 0o040755, ""},
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,shikoku.bin", 0o100644, blob},
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,shikoku.txt", 0o100644, "macaddr=00:90:4c:0d:f4:3e\n"},
        {"vendorfw/brcm/alias.bin", 0o120777, "brcmfmac4378b1-pcie.apple,shikoku.bin"},
        {"vendorfw/../escape.bin", 0o100644, "no"},
        {"lib/firmware/apple/aop.bin", 0o100644, "aop"}
      ])

    assert Asahi.unpack(archive, dest) == 3
    assert File.read!(Path.join(dest, "brcm/brcmfmac4378b1-pcie.apple,shikoku.bin")) == blob
    assert File.read!(Path.join(dest, "brcm/brcmfmac4378b1-pcie.apple,shikoku.txt")) =~ "macaddr"
    assert File.read!(Path.join(dest, "brcm/alias.bin")) == blob
    assert File.read!(Path.join(dest, "apple/aop.bin")) == "aop"
    refute File.exists?(Path.join(Path.dirname(dest), "escape.bin"))
    # No partitions with it: nothing to do.
    assert Asahi.install_firmware(dest, []) == :none
  end

  test "devices still without a driver are probed again (they waited for their firmware)" do
    sys = tmp_dir("asahipci")
    File.mkdir_p!(Path.join(sys, "devices/0000:01:00.0"))
    File.mkdir_p!(Path.join(sys, "devices/0000:00:00.0"))
    File.mkdir_p!(Path.join(sys, "drivers/pcieport"))
    File.ln_s!(Path.join(sys, "drivers/pcieport"), Path.join(sys, "devices/0000:00:00.0/driver"))
    assert Asahi.reprobe(sys) == :ok
    assert File.read!(Path.join(sys, "drivers_probe")) == "0000:01:00.0"
  end

  test "the internal disk: the one Apple's NVMe driver runs, which the installer never offers" do
    sys = tmp_dir("asahiblock")

    for {disk, driver} <- [{"nvme0n1", "nvme-apple"}, {"sda", "usb-storage"}] do
      File.mkdir_p!(Path.join(sys, "drivers/#{driver}"))
      File.mkdir_p!(Path.join(sys, "#{disk}/device/device"))
      File.ln_s!(Path.join(sys, "drivers/#{driver}"), Path.join(sys, "#{disk}/device/device/driver"))
    end

    assert Asahi.internal_disk?("nvme0n1", sys)
    refute Asahi.internal_disk?("sda", sys)
    refute Asahi.internal_disk?("vda", sys)
  end
  test "drivers a kernel command line turns away (module_blacklist=, modprobe.blacklist=), and the ones a Mac holds back" do
    assert Lepton.Kmod.blacklist("quiet module_blacklist=apple-isp,aop modprobe.blacklist=sep x=1 -- -noshell") == ["apple_isp", "aop", "sep"]
    assert Lepton.Kmod.blacklist("console=tty0 quiet") == []
    assert "apple_isp" in Asahi.held_back()
    refute "appledrm" in Asahi.held_back()
    # appledrm loads last, after what it needs
    assert List.last(Asahi.display_modules()) == "appledrm"
  end

  test "the camera and the internal microphones: held back from the rounds, started after the firmware, in order" do
    mods = Enum.map(Asahi.media_modules(), &elem(&1, 0))
    # the always-on processor before the microphones' driver behind it
    assert mods == ~w(aop snd_soc_aop apple_isp)
    assert Enum.all?(~w(aop apple_isp), &(&1 in Asahi.held_back()))
    # the microphones record without Asahi's sound server
    assert {"snd_soc_aop", ["mic_check_123=1"]} in Asahi.media_modules()
  end

  test "a verbose boot is told each module's name before it loads" do
    me = self()
    Lepton.Kmod.announce_with(&send(me, {:loading, &1}))

    try do
      # (not found here, so nothing loads and nothing is announced)
      assert {:error, _} = Lepton.Kmod.modprobe("no-such-module-at-all")
      refute_received {:loading, _}
    after
      Lepton.Kmod.announce_with(nil)
    end

    assert :persistent_term.get({Lepton.Kmod, :announce}, nil) == nil
  end

  test "on the Asahi kernel, the display's modules and the held-back ones are all there" do
    dep = Path.join(Lepton.Kmod.modules_dir(), "modules.dep")

    # (runs under the Asahi kernel: mix lepton.qemu --kernel asahi --test)
    if File.exists?(dep) and File.read!(dep) =~ "appledrm" do
      names = MapSet.new(Map.keys(Lepton.Kmod.deps()), &Lepton.Kmod.normalize/1)

      for m <- Asahi.display_modules() ++ Asahi.held_back() do
        assert MapSet.member?(names, Lepton.Kmod.normalize(m)) or Lepton.Kmod.builtin?(m), "#{m} isn't in the Asahi kernel"
      end

      # modules.dep has each module's dependencies (postmarketOS ships it without)
      {_, needs} = Enum.find(Lepton.Kmod.deps(), fn {path, _} -> Lepton.Kmod.normalize(path) == "appledrm" end)
      assert Enum.any?(needs, &(&1 =~ "drm_dma_helper"))
    end
  end
  test "with the Mac's firmware in place, its Wi-Fi and Bluetooth drivers let go of their chips, to start over with it" do
    sys = tmp_dir("asahipci2")

    for {dev, driver} <- [{"0000:01:00.0", "brcmfmac"}, {"0000:01:00.1", "hci_bcm4377"}, {"0000:00:00.0", "pcieport"}] do
      File.mkdir_p!(Path.join(sys, "devices/#{dev}"))
      File.mkdir_p!(Path.join(sys, "drivers/#{driver}"))
      File.ln_s!(Path.join(sys, "drivers/#{driver}"), Path.join(sys, "devices/#{dev}/driver"))
    end

    assert Asahi.restart_devices(sys) == :ok
    assert File.read!(Path.join(sys, "drivers/brcmfmac/unbind")) == "0000:01:00.0"
    assert File.read!(Path.join(sys, "drivers/hci_bcm4377/unbind")) == "0000:01:00.1"
    refute File.exists?(Path.join(sys, "drivers/pcieport/unbind"))
  end

  test "no Wi-Fi interface: the hints say why (the Mac's firmware, a USB device with no driver, what the kernel said)" do
    usb = fn ->
      [
        %Lepton.USB{name: "usb1", vendor: "1d6b", product_id: "0002", class: "09", drivers: []},
        %Lepton.USB{name: "1-1", vendor: "0bda", product_id: "c811", product: "802.11ac NIC", class: "00", drivers: []},
        %Lepton.USB{name: "1-2", vendor: "05ac", product_id: "0274", product: "Keyboard", class: "00", drivers: ["usbhid"]},
        # a USB-C hub's billboard device: never a driver, and nothing wrong
        %Lepton.USB{name: "1-3", vendor: "291a", product_id: "8346", product: "Anker USB-C Hub Device", class: "11", drivers: []}
      ]
    end

    log = fn ->
      [
        "[    5.1] brcmfmac 0000:01:00.0: Direct firmware load for brcm/brcmfmac4378b1-pcie.apple,shikoku.bin failed with error -2",
        "[    5.2] usb 1-1: new high-speed USB device number 2 using xhci-hcd",
        "[    6.0] cfg80211: loaded regulatory.db is malformed or signature is missing/invalid"
      ]
    end

    :persistent_term.put({Asahi, :firmware}, :missing)

    try do
      hints = Lepton.Wifi.hints(log, usb)
      assert Enum.at(hints, 0) =~ "the Mac's Wi-Fi firmware wasn't found"
      assert "USB device 0bda:c811 802.11ac NIC: no driver for it" in hints
      refute Enum.any?(hints, &(&1 =~ "Keyboard" or &1 =~ "1d6b" or &1 =~ "Anker"))
      assert "kernel: brcmfmac 0000:01:00.0: Direct firmware load for brcm/brcmfmac4378b1-pcie.apple,shikoku.bin failed with error -2" in hints
      assert Enum.any?(hints, &(&1 =~ "regulatory.db is malformed"))
      refute Enum.any?(hints, &(&1 =~ "new high-speed"))

      :persistent_term.put({Asahi, :firmware}, {:ok, 12, "/dev/nvme0n1p4"})
      assert hd(Lepton.Wifi.hints(fn -> [] end, fn -> [] end)) == "the Mac's Wi-Fi firmware: 12 files from /dev/nvme0n1p4"
    after
      :persistent_term.erase({Asahi, :firmware})
    end
  end
  # Entries {name, mode, data, ino, nlink}: hard links share an inode.
  defp cpio_links(entries) do
    body =
      Enum.map(entries ++ [{"TRAILER!!!", 0, "", 0, 1}], fn {name, mode, data, ino, nlink} ->
        hdr = ["070701" | Enum.map([ino, mode, 0, 0, nlink, 0, byte_size(data), 0, 0, 0, 0, byte_size(name) + 1, 0], &(&1 |> Integer.to_string(16) |> String.pad_leading(8, "0")))]
        head = IO.iodata_to_binary([hdr, name, 0])
        [head, pad(byte_size(head)), data, pad(byte_size(data))]
      end)

    IO.iodata_to_binary(body)
  end

  test "hard links in the Mac's firmware: every name gets the data, which comes with the group's last" do
    dest = tmp_dir("asahilinks")
    blob = :crypto.strong_rand_bytes(5000)
    bt = :crypto.strong_rand_bytes(300)

    archive =
      cpio_links([
        # honshu's Wi-Fi firmware is shikoku's: one file, two names (the data with the second)
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,honshu.bin", 0o100644, "", 42, 2},
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,shikoku.bin", 0o100644, blob, 42, 2},
        {"vendorfw/brcm/brcmbt4378b1-apple,honshu.ptb", 0o100644, bt, 43, 1},
        # a group that never gets data: empty files, as it is
        {"vendorfw/brcm/empty-a.txt", 0o100644, "", 44, 2},
        {"vendorfw/brcm/empty-b.txt", 0o100644, "", 44, 2}
      ])

    assert Asahi.unpack(archive, dest) == 5
    assert File.read!(Path.join(dest, "brcm/brcmfmac4378b1-pcie.apple,honshu.bin")) == blob
    assert File.read!(Path.join(dest, "brcm/brcmfmac4378b1-pcie.apple,shikoku.bin")) == blob
    assert File.read!(Path.join(dest, "brcm/brcmbt4378b1-apple,honshu.ptb")) == bt
    assert File.read!(Path.join(dest, "brcm/empty-a.txt")) == ""
    assert File.read!(Path.join(dest, "brcm/empty-b.txt")) == ""

    # Asahi's installer writes the data with the group's first name, the
    # links after it with none (its cpio.py: LNKTYPE entries, size 0).
    dest = tmp_dir("asahilinks2")

    archive =
      cpio_links([
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,shikoku.bin", 0o100644, blob, 7, 3},
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,honshu.bin", 0o100644, "", 7, 3},
        {"vendorfw/brcm/brcmbt4378b1-apple,honshu.ptb", 0o100644, bt, 8, 1},
        {"vendorfw/brcm/brcmfmac4378b1-pcie.apple,madagascar.bin", 0o100644, "", 7, 3}
      ])

    assert Asahi.unpack(archive, dest) == 4

    for board <- ~w(shikoku honshu madagascar),
        do: assert(File.read!(Path.join(dest, "brcm/brcmfmac4378b1-pcie.apple,#{board}.bin")) == blob, board)
  end
end
