---
title: Drives and SD cards
order: 3
section: hardware
summary: Plug in a USB drive or SD card, use it under /media, eject it, and share your Mac's folders with a VM.
---

# Drives and SD cards

Plug in a drive or a card, and Lepton mounts it under `/media`, named
after its label:

```sh
lsblk                     # drives, partitions, formats and where they're mounted
ls /media/CAMERA
eject /media/CAMERA       # then unplug it
```

On the [classic desktop](desktop.html), each one gets an icon. Right-click
it for **Eject**.

| Format | |
|---|---|
| FAT, exFAT, NTFS | read and write, by every account |
| ext2, ext3, ext4 | read and write, with owners and permissions |
| ISO 9660 | read only |
| APFS, HFS+ (a Mac's own) | not supported |

To use a drive with both your Mac and Lepton, format it as **exFAT**, in
Disk Utility on the Mac.

## Eject before you unplug

Lepton writes in the background, so a drive pulled out too soon can lose
what you just saved. `eject` writes everything first:

```sh
eject                 # the only drive that is mounted
eject sdb             # by device
```

It fails while a program has a file on the drive open;
[`lsof`](system.html#open-files-lsof) shows which. `poweroff` ejects
drives by itself.

A drive that wasn't ejected is checked and repaired the next time you plug
it in, before it's mounted. An NTFS drive that Windows left hibernated is
mounted read-only: shut Windows down fully to free it.

## When a drive doesn't appear

A notice says why it isn't mounted, and so does `/var/log/messages`. In
UTM, [pass the drive to the VM](usb.html#in-utm), after ejecting it in the
Finder without unplugging it.

Some USB 3 drives don't work through UTM at all: `usb` lists the drive,
but it never answers. Share it from the Mac instead.

## Your Mac's folders, in UTM

UTM's **Sharing → Shared Directory** gives Lepton a folder of the Mac's,
or a drive plugged into it (`/Volumes/T7`). It appears at `/media/share`,
and on the desktop.

Folders of other machines can be mounted over [SSH](ssh.html#mounting-a-folder-sshfs).

## See also

- [Writing an ISO to a USB drive](burn.html) {#writing-an-iso-to-a-usb-drive}
- [Backups](backups.html), and [rsync](rsync.html) for copying to a drive

<!-- commands: lsblk eject mount -->
