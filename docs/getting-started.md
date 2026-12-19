---
title: Getting started
order: 1
section: start
summary: Download the ISO, start it in UTM or QEMU, install it on a disk and shut it down cleanly.
---

# Getting started

Lepton is a Unix-like operating system for ARM64 whose userland is written
in Elixir. It comes as one bootable ISO for UTM or QEMU on Apple silicon:
run it live from memory, or install it on a virtual disk.

## Download

Get the latest ISO from
[the release page](https://github.com/danieljaouen/lepton.iso/releases/latest),
or in a terminal:

```sh
curl -LO https://github.com/danieljaouen/lepton.iso/releases/latest/download/lepton.iso
shasum -a 256 lepton.iso      # compare with the SHA-256 on trylepton.app
```

## Run it in UTM

1. **Create a New Virtual Machine → Virtualize → Linux**.
2. **Boot ISO Image**: choose `lepton.iso`. Leave "Use Apple
   Virtualization" unchecked.
3. Memory: 2048 MB or more (4096 MB for Firefox). CPU: 2 cores or more.
   Storage: any size; the live system doesn't touch the disk.
4. Start the VM. After GRUB's menu, you are logged in as `root`, and the
   network is up.

Two settings are worth knowing:

- **Sharing → Clipboard Sharing**, on by default, makes Lepton's
  [clipboard](clipboard.html) and your Mac's one.
- **Devices → New → Serial** gives a second login in UTM's terminal
  window, with better colours and Unicode than the display's console.

### On an iPad

UTM on an iPad emulates the CPU, so Lepton works but is many times slower.
Choose **Emulate → Linux**, architecture **ARM64 (aarch64)**, system
**QEMU virt**, and 2048 MB of memory. Use UTM with JIT if you can. The
screen stays still for a while after **Starting Lepton**; the **verbose
boot** entry in GRUB's menu shows what is happening.

## Run it with QEMU

```sh
qemu-system-aarch64 -M virt -accel hvf -cpu host -m 2048 \
  -bios /opt/homebrew/share/qemu/edk2-aarch64-code.fd \
  -cdrom lepton.iso -nographic
```

Without Apple's hypervisor, use `-accel tcg -cpu max`. From a source
checkout, `mix lepton.qemu` does the same.

## Install to a disk

The live ISO keeps everything in memory. To keep your files, install it:

1. With the VM stopped, add a disk: **Drives → New → VirtIO**, 4 GB or
   more.
2. Start the ISO and run `lepton-install`. It asks which disk to use, a
   user name and a password for your account, and whether to
   [encrypt the disk](disk-encryption.html).
3. `poweroff`, then **CD/DVD → Clear** to eject the ISO, and start the VM.
4. Log in with your user name and password.

Your account runs administrative commands with [sudo](users.html). To
install beside another system, without questions, or on a bigger disk
later, see [Installing: the details](install.html).

## First boot

- Lepton offers an interactive tour, `lepton-tutorial`, once. The
  [Tutorial](tutorial.html) here is longer.
- On a machine with a Wi-Fi adapter, it asks for a [network](wifi.html).
- Last, type `classic` on the computer's own screen for
  [the desktop](desktop.html).

## Shut down

Type `sudo poweroff` (on the live ISO, `poweroff`), or use UTM's power
button → **Request power down**. Both save everything first. "Force shut
down" and closing the VM's window pull the plug.

<!-- commands: lepton-install poweroff reboot -->

## See also

- [Updating Lepton](updating.html) {#upgrade-to-a-new-release}
- [Encrypting the disk](disk-encryption.html) {#encrypting-the-data-partition}
- [Macs with Apple silicon](apple-silicon.html), to run Lepton without a VM
