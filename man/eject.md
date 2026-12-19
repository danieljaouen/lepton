## DESCRIPTION

Unmount a USB drive or SD card, flushing everything written to it, so
that it is safe to remove. Name it by its device (`sdb`, `/dev/sdb1`)
or by its mount point or a directory in it (`/media/USB`). With no
argument, eject the only removable drive that is mounted.

All the mounted partitions of the drive are unmounted, and it isn't
mounted again until it is plugged in again. A USB disk is also detached
from the system; a card reader (removable media: an SD slot, a USB
stick) is not, so a card taken out and put back, or another card, is
mounted again at once. Wikipedia, if it's read from the drive
(wikipedia(1)), is stopped first.

A virtual machine's shared folder (UTM's Shared Directory, mounted at
`/media/share`) is unmounted too, named by its mount point or its tag
(`eject share`); it isn't mounted again until the machine starts again.

## EXIT STATUS

0 on success, 1 if nothing could be ejected (for example when several
drives are mounted and none was named).

## EXAMPLES

    eject
    eject /media/SANDISK
    eject share

## SEE ALSO

lsblk(1), umount(1), mount(1)
