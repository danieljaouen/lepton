## DESCRIPTION

Keep a home encrypted. `home encrypt` copies your home into an
encrypted disk image, `/var/lib/lepton/homes/NAME.img`, which opens with
your password: logging in on the console, `su` and `sudo` with your
password unlock it, and it stays unlocked until `home lock` or the
machine stops. Locked, your home is an empty folder that nobody may
write to; without your password or the recovery key, what is in the
image can't be read, by root either.

The image is an ext2 filesystem encrypted with the kernel's dm-crypt
(AES-256-XTS). Its key is random, and stored only wrapped (AES-256-GCM)
by a key derived from your password (PBKDF2-SHA512) and by a recovery
key, which `home encrypt` shows once: write it down, and keep it apart
from the computer. It is 32 letters and digits in groups of four, with
none that look like another (no B, 8, O, 0, I, L or 1); typed back,
case, dashes and spaces don't matter. Changing your password with `passwd` wraps the key
again; the image isn't rewritten.

Unlocking checks the image's file system first when it needs it (left
open when the machine stopped, or marked by the kernel as having an
error), and repairs it (`e2fsck`), as the data partition is checked at
boot.

SSH logins (keys only) can't open a locked home: a session with a
terminal asks for your password first, and a command or SFTP without
one is refused until the home is unlocked. The keys that may log in are
read from a copy of `~/.ssh/authorized_keys` kept beside the image.

With no arguments, `home` says whether your home is encrypted, and
whether it is unlocked. root may run every subcommand for another user.

`home encrypt`
:   Encrypt the home (you are asked for the password). The image's size
    defaults to what the home holds and half the free space; it is
    sparse, so it takes room only as files are written to it, and a file
    deleted gives its room back. Nothing keeps that room for it: `home`
    shows what the image takes on the disk and what is free outside it,
    and warns (as does a notification, checked every 10 minutes) when the
    free room can't hold what the image may still take. A full disk
    makes writing in the home fail with I/O errors. Close the programs
    using the home (Firefox) first.

`home unlock`
:   Unlock it with the password, or with the recovery key: after the
    recovery key, you are asked for your account's password, which opens
    it from then on.

`home lock`
:   Unmount it now (nothing may be using it: `cd /` first).

`home recovery`
:   Make a new recovery key, after the password (or the current recovery
    key), and show it once. The old key no longer opens the home. The
    home may be locked or unlocked.

`home decrypt`
:   Copy the home out of the image into a plain folder again, and delete
    the image and its keys. It must be unlocked, and no program may be
    using it (Firefox, Claude Code, a terminal's native program in it):
    it says which are, before copying anything. If it stops half-way,
    the home stays encrypted as it was, and running it again starts
    over. Files a program wrote in the home's folder while it was locked
    (hidden while it was open) are kept, in `/home/.USER.while-locked`.

## OPTIONS

- `--size SIZE`: the image's size, for `home encrypt`: `8G`, `500M` or a
  number of MiB. It can't grow later: `home decrypt`, then encrypt again.
- `--password-stdin`: read the password (or recovery key) from standard
  input.

## FILES

- `/var/lib/lepton/homes/NAME.img`: the encrypted image.
- `/var/lib/lepton/homes/NAME.key`: its key, wrapped by the password and
  by the recovery key (root's only).
- `/var/lib/lepton/homes/NAME.authorized_keys`: the copy SSH reads while
  the home is locked.

## EXAMPLES

    home encrypt
    home encrypt --size 20G
    home
    home lock
    home recovery
    sudo home unlock bob

## SEE ALSO

passwd(1), useradd(1), sshd(8), su(1), https://trylepton.app/docs/users.html#encrypted-homes
