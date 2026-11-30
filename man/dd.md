## DESCRIPTION

Copy a file, block by block: from `if=FILE` (standard input if not
given) to `of=FILE` (standard output if not given), as GNU dd does. It
reads blocks of `ibs` bytes, writes blocks of `obs`, and says what it
did on standard error:

```
$ dd if=/dev/zero of=zeros bs=1M count=4
4+0 records in
4+0 records out
4194304 bytes (4.2 MB, 4.0 MiB) copied, 0.0102 s, 411 MB/s
```

`N+M records`: N whole blocks and M partial ones. A partial block is
what was left at the end, or what a pipe had ready (`iflag=fullblock`
waits for whole blocks).

To write an ISO to a USB drive, the Desktop's Burn ISO (`burn`) is
easier and safer: it lists only USB drives and SD cards, never Lepton's
own disk, unmounts the drive first and checks what it wrote. With `dd`,
find the drive with `lsblk`, unmount it (`eject` detaches it too, so use
`umount`), and give the whole drive (`/dev/sdb`, not `/dev/sdb1`):
writing to a device needs root, and `of=` the wrong disk erases it.

## OPERANDS

- `if=FILE`: read FILE instead of standard input.
- `of=FILE`: write FILE instead of standard output. A file is cut short
  where writing starts (after `seek`), unless `conv=notrunc`; a device
  isn't.
- `bs=SIZE`: read and write SIZE bytes at a time (512); `ibs=SIZE` and
  `obs=SIZE` set the two apart.
- `count=N`: copy only N input blocks (bytes, with `iflag=count_bytes`).
- `skip=N`: skip N input blocks first (bytes, with `iflag=skip_bytes`).
- `seek=N`: skip N output blocks first (bytes, with `oflag=seek_bytes`).
- `conv=LIST`: `notrunc` (don't cut the output file short), `fsync` or
  `fdatasync` (write it all out to the disk before finishing), `sync`
  (pad partial input blocks with zeros), `excl` (fail if the output
  exists), `nocreat` (fail if it doesn't).
- `iflag=LIST`, `oflag=LIST`: `fullblock`, `count_bytes`, `skip_bytes`,
  `seek_bytes`; `oflag=sync` is as `conv=fsync`.
- `status=LEVEL`: `progress` (the bytes copied so far, each second),
  `noxfer` (no last line), `none` (nothing).

SIZE and N are numbers with an optional suffix: `c` (1), `w` (2), `b`
(512), `kB` (1000), `K` or `KiB` (1024), `MB`, `M` or `MiB`, `GB`, `G`
or `GiB`, `TB`, `T` or `TiB`; `AxB` multiplies (`2x512`).

## EXIT STATUS

0 when everything was copied; 1 for a bad operand or a file that can't
be opened, read or written.

## EXAMPLES

    dd if=/dev/zero of=disk.img bs=1M count=64
    dd if=lepton.iso of=/dev/sdb bs=4M conv=fsync status=progress
    dd if=/dev/sdb of=mbr.bin bs=512 count=1
    dd if=big.log bs=1 skip=1000 count=200
    head -c 100 /dev/urandom | dd of=random.bin

## SEE ALSO

burn(1), lsblk(1), umount(1), eject(1), cp(1)
