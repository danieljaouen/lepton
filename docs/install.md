---
title: Installing in detail
order: 2
section: start
summary: Install beside another system or without questions, what is put on the disk, and giving Lepton more room later.
---

# Installing in detail

[Getting started](getting-started.html#install-to-a-disk) has the usual
steps. This page covers the rest.

## What is put on the disk

| Partition | What it holds |
|---|---|
| `LEPTON-OS` (512 MiB) | Lepton itself: GRUB, the kernel and the initramfs. An [update](updating.html) replaces it |
| `LEPTON-DATA` (the rest) | what you make: `/home`, `/root`, `/srv`, and the accounts, apps, settings and logs |

Lepton runs from memory, so the installer can replace the system it is
running on. [What is kept](persistence.html) says which folders survive a
restart.

## Beside other systems

A disk that already has partitions keeps them. `lepton-install` lists
them and offers the places where Lepton fits:

```text
/dev/vda (64 GiB) has:
  /dev/vda1    200 MiB  EFI System Partition (vfat)
  /dev/vda2     40 GiB  Macintosh HD (apfs)
  /dev/vda3     24 GiB  empty
Where should Lepton go?
  1) /dev/vda3: empty, 24 GiB (recommended)
  2) erase the whole disk (everything on it is lost)
```

It offers empty partitions, free space of 1 GiB or more, and, last,
erasing the disk. It never offers EFI, Apple or Microsoft system
partitions, or a partition with files in it.

This is for a VM's disk or an external drive. For a Mac's own SSD, see
[Macs with Apple silicon](apple-silicon.html#install-lepton).

## Options

| Command | What it does |
|---|---|
| `lepton-install` | install, or ask whether to upgrade or erase |
| `lepton-install /dev/vda3` | install into that partition |
| `lepton-install --encrypt` | encrypt the data partition |
| `lepton-install --upgrade` | upgrade without asking |
| `lepton-install --iso FILE` | install or upgrade from a downloaded ISO |
| `lepton-install --erase` | erase the disk and start over |

For an install without questions:

```sh
echo PASSWORD | lepton-install -y -u NAME --password-stdin /dev/vda
```

To erase a disk that has Lepton on it, start the ISO with **live: leave
installed disks alone** in the boot menu, then run
`lepton-install --erase`.

## More room later

Make the disk bigger and start Lepton again: `LEPTON-DATA` grows into the
new space, and your files stay.

1. `sudo poweroff`. In UTM, you can **Clone** the VM first, to have a copy.
2. In the VM's settings: **Drives** → the disk → **Resize**. (QEMU:
   `qemu-img resize disk.qcow2 64G`.)
3. Start Lepton. `df -h /home` shows the new size.

This needs `LEPTON-DATA` to be the last partition on the disk, as the
installer makes it.

## With QEMU

```sh
qemu-img create -f qcow2 disk.qcow2 8G
mix lepton.qemu --disk disk.qcow2            # start the ISO with the disk, to install
mix lepton.qemu --no-cd --disk disk.qcow2    # start the installed system
```

<!-- commands: lepton-install -->
