## DESCRIPTION

Write an ISO (or another disk image, `.img`) to a USB drive or SD card,
so you can boot from it or install from it: the Desktop's Burn ISO.
It goes a step at a time:

1. **The image.** The `.iso` and `.img` files in your home folder (and
   in Downloads, Desktop and Documents) and on USB drives, newest
   first; `/` (or C-t) finds one anywhere in your home folder by parts
   of its name. `burn FILE` starts with FILE chosen.
2. **The drive.** The USB drives and SD cards plugged in, with their
   size, name and where they're mounted; plug one in and it shows. One
   too small for the image, Lepton's own disk, or one the system uses
   can't be chosen (it says why).
3. **Sure?** Everything on the drive will be erased: `y` (or clicking
   `[ Write ]`) writes, `n` goes back. An ISO without a partition table
   (made for CDs) gets a warning: it may not boot from a USB drive.
4. **Writing.** A bar, how much is done, the speed and the time left:
   the image is written, then read back and compared with the image, so
   a faulty drive is found now rather than at boot. `q` twice stops
   (the drive is left half written).
5. **Done.** It's safe to unplug the drive; `e` ejects it first, `b`
   writes another.

While it's written, the drive's filesystems are unmounted and not
mounted again. You don't need to be root: as with `eject`, USB drives
and SD cards are yours to write (only `dd` to a device needs root).

## KEYS

- C-n, C-p, `j`, `k`, the arrows: move; C-v, M-v: a page; `g`, `G`:
  first, last.
- Enter (or a double click): choose; a click selects; the wheel moves.
- `/`, C-t: find an image (fzf).
- Backspace: back a step; `r`: look for images again.
- `q`: quit.

Messages at the bottom go after a few seconds.

## EXAMPLES

    burn
    burn ~/Downloads/lepton.iso

## SEE ALSO

dd(1), lsblk(1), eject(1), fzf(1)
