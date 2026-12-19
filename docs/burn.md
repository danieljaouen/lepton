---
title: Writing an ISO to a USB drive
order: 4
section: hardware
summary: Make a bootable USB stick from an ISO, with Burn ISO or dd.
---

# Writing an ISO to a USB drive

**Burn ISO**, on the desktop, or `burn` in a terminal, makes a bootable
USB stick. You don't need to be root.

1. Choose the image. The `.iso` and `.img` files in your home and on USB
   drives are listed, newest first; `/` finds one anywhere in your home.
   Or start with one: `burn ~/Downloads/some.iso`.
2. Choose the drive. Lepton's own disk can't be chosen.
3. Say yes. **Everything on the drive is erased.**
4. Wait while it's written, read back and compared.

When it's done, it's safe to unplug.

## By hand, with dd

Nothing stops `dd` from writing to the wrong disk, so check the name with
`lsblk` first. Name the whole drive (`/dev/sdb`), not a partition
(`/dev/sdb1`):

```sh
sudo umount /media/STICK
sudo dd if=lepton.iso of=/dev/sdb bs=4M conv=fsync status=progress
```

<!-- commands: burn dd -->
