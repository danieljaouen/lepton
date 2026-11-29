## DESCRIPTION

Run COMMAND with NEWROOT as its `/`, as coreutils' chroot: a Linux root
file system (Alpine's, Debian's...), whose own programs run there.
Lepton isn't inside it: COMMAND is a program of the root's, found in its
`PATH` (`/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`).
Without COMMAND, the root's `/bin/sh` runs. It runs as root; `chroot`
takes `sudo`.

On a terminal COMMAND gets one of its own (util-linux's `script`), so
shells and full-screen programs work; in a pipe it reads standard input
and writes to standard output. The exit status is COMMAND's; 125 when
`chroot` itself fails, 127 when COMMAND isn't in NEWROOT.

## OPTIONS

- `-m`, `--mount`: bind `/proc`, `/sys`, `/dev` (with `/dev/pts`) and
  `/etc/resolv.conf` into NEWROOT while COMMAND runs; they're taken out
  when it ends.
- `--alpine`: make NEWROOT first (a new or empty folder), from Alpine
  Linux's minimal root file system for Lepton's Alpine release (busybox,
  apk and musl; about 3 MB, its SHA-256 checked).

## EXAMPLES

    sudo chroot -m --alpine ~/alpine
    sudo chroot -m ~/alpine apk add python3
    sudo chroot -m ~/alpine python3 -c 'print(1 + 1)'
    sudo chroot ~/alpine /bin/sh -c 'cat /etc/os-release'

## SEE ALSO

app(1), mount(1), https://trylepton.app/docs/system.html#other-linux-systems-chroot
