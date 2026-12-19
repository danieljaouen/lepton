---
title: USB drives and SD cards
order: 14
section: hardware
summary: Plug in a USB drive, stick or SD card and it's mounted under /media (repaired first if it wasn't ejected); eject it before you unplug it.
---

# USB drives and SD cards

Plug in a USB drive or stick, or insert an SD card (in a card slot or a
USB card reader), and Lepton mounts it within a second or two, under
`/media`. Its folder is named after the drive's label (`/media/CAMERA`),
or after the device (`/media/sdb1`) when it has none.

```sh
lsblk                     # disks, partitions, filesystems and mount points
ls /media/CAMERA          # use the files like any others
eject /media/CAMERA       # ...then unplug it
```

Another machine's files can be mounted too, over SSH: see
[sshfs](ssh.html#mounting-another-machine-sshfs).

To back up to a drive, [rsync](rsync.html) copies only what changed since
last time: `rsync -av ~/notes/ /media/BACKUP/notes/`. FAT and exFAT
drives keep times only to the nearest two seconds, so if unchanged files
are sent again each time, add `--size-only` (or `-c`, to compare
contents).

**Filesystems**: FAT (FAT12, FAT16, FAT32: most sticks and SD cards),
exFAT (large SD cards), NTFS (Windows drives), ext2/3/4 (Linux drives) and
ISO 9660 (CD images written to a stick). FAT, exFAT and NTFS have no
owners or permissions, so every user can read and write them; on ext4,
your own folders, and those everyone may write. A
filesystem the kernel won't write, such as an NTFS drive that Windows
left hibernated, is mounted read-only. A Mac's own formats, APFS and
HFS+ (Mac OS Extended), aren't mounted: Linux can't read them here. To
use a drive with both your Mac and Lepton, format it as **exFAT** (in Disk
Utility, choose View → Show All Devices, select the drive itself rather
than its volume, then Erase: exFAT, GUID Partition Map; this erases it).
A drive that isn't mounted says why when it is plugged in: a notice on
the desktop, and a line in `/var/log/messages` (`lsblk` shows its
format too).

**Several partitions** on a drive are each mounted in their own folder.
A drive with no partition table, as many sticks and cards are, is
mounted whole.

**On the classic desktop**, each mounted drive gets an icon below the
others. Double-click it to open a terminal in the drive's folder.

## Eject before you unplug

Lepton writes to drives in the background, so pulling one out too soon
can lose what you just saved. `eject` writes everything out and unmounts
the drive, so it's safe to remove (a USB disk is also detached from the
system), and it isn't mounted again until you plug it back in. An SD
card ejected from a card reader (a Mac's SD slot, a USB hub's or
dongle's reader) is mounted again as soon as you take it out and put it
back, or put in another one: the reader stays.

```sh
eject                 # the only drive that is mounted
eject /media/BACKUP   # by folder (or any folder inside it)
eject sdb             # by device: every partition of the drive
```

`eject` fails while a program has a file on the drive open; close it
first ([Wikipedia](wikipedia.html), read from it, is stopped for you). A drive pulled out without ejecting is unmounted anyway, and its
folder disappears.

`poweroff` and `reboot` unmount the drives (and sshfs mounts) themselves,
after writing everything out, so you can switch off with a drive still
plugged in. One a program still has open is made read-only instead.

## Repairs

A drive pulled out without ejecting, or one in a computer that lost
power, is left marked "not put away cleanly", and may have half-written
files. Lepton notices when it's plugged in and repairs it before
mounting it, with the tool for its file system:

| File system | Repaired with |
|---|---|
| FAT | `fsck.fat -a` (dosfstools) |
| exFAT | `fsck.exfat -p`, then `-y` for what that leaves (exfatprogs) |
| ext2/3/4 | `e2fsck -p`, then `-fy` |
| NTFS | `ntfsfix`, when the kernel won't mount it for writing |

A clean drive is mounted at once. A repair runs in the background, with
a notice on the desktop when it starts and when it's done; a big drive
can take a minute. What the tools said is in the log, `/var/log/messages`.
`lsblk` shows the drive once it's mounted. An NTFS drive Windows left
hibernated (Fast Startup) isn't touched: it's mounted read-only, and
shutting Windows down fully (or turning Fast Startup off) frees it.

A drive you unmount by hand (`sudo umount /media/BACKUP`) also stays
unmounted until it's plugged in again. To mount one somewhere else, use
`sudo mount /dev/sdb1 /mnt/backup`.

## Writing an ISO to a USB drive

To make a bootable USB stick (an installer, a live system, Lepton's own
ISO), use **Burn ISO** on the desktop (or `burn` in a terminal). It
goes a step at a time:

1. Choose the image: the `.iso` and `.img` files in your home folder
   and on USB drives are listed, newest first; `/` finds one anywhere in
   your home folder (or `burn ~/Downloads/some.iso` starts with it).
2. Choose the drive: the USB drives and SD cards plugged in, with their
   size and name. Plug one in and it appears. One that's too small,
   Lepton's own disk, or one the system is using can't be chosen.
3. Say yes: everything on the drive is erased. An ISO made only for CDs
   (no partition table) gets a warning: it may not boot from USB.
4. It's written, then read back and compared, so a bad stick is found
   now rather than when you try to boot from it. A bar shows how far
   along it is, the speed and the time left.

The drive's filesystems are unmounted first and not mounted again while
it's written. When it's done it's safe to unplug (`e` ejects it first).
You don't need to be root for this.

`dd` does the same by hand (it's how you'd do it on other systems), but
it needs root to write to a device, and nothing stops it writing to the
wrong disk: find the drive with `lsblk`, unmount its filesystems
(`sudo umount /media/STICK`), then write the whole drive, not a
partition (`/dev/sdb`, not `/dev/sdb1`):

```sh
sudo dd if=lepton.iso of=/dev/sdb bs=4M conv=fsync status=progress
```

## In UTM

Turn on **Input → USB Sharing** in the VM's settings, then click the
**USB** icon in the toolbar while the VM runs and pick the drive or card
reader. macOS lets go of it and Lepton mounts it. To give the drive back
to the Mac, eject it in Lepton first, then pick it again in the USB menu.
Eject it in the Finder first (without unplugging it), so macOS isn't
using it. See [USB, hubs and displays](usb.html).

**Fast USB SSDs** (a Samsung T7, most USB 3 SSDs) normally use UAS, a
protocol that doesn't survive UTM's USB passthrough: the drive drops out
at once and UTM says it was rejected by the host. In UTM (QEMU) Lepton
uses such drives with usb-storage instead, the protocol USB sticks use:
a little slower, but they work. Nothing changes on a real machine.

Some Macs' passthrough doesn't carry such a drive either way: Lepton
sees it arrive (`usb` lists it), but it never answers, and the kernel
resets it every 20 seconds or so (`dmesg`). In UTM's **USB 2.0** mode a
drive plugged in at USB 3 is refused outright ("Invalid ep0 maxpacket:
9"), so that doesn't help either. Then let macOS have the drive and
share it with Lepton instead.

### Shared folders

UTM's **Sharing → Shared Directory** (in VirtFS mode, the default for
Linux VMs) gives Lepton a folder of the Mac's: a drive's volume
(`/Volumes/T7`), or any other folder. Lepton mounts it at
`/media/share` as the VM starts or as it is shared, and it appears on
the desktop with the drives. `eject share` unmounts it until the VM
starts again. Files keep the Mac's names, and what Lepton writes there
is on the Mac at once.

Lepton's own disk (where an installed Lepton keeps your files) is never
mounted under `/media`.

<!-- commands: lsblk eject mount burn dd -->
