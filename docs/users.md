---
title: Users and sudo
order: 10
section: system
summary: Your account, logging in, sudo for administration, and managing accounts.
---

# Users and sudo

An installed Lepton has your own account. `lepton-install` asks for a user
name and a password, and every console then starts at a login prompt:

```
lepton login: alice
Password: ********
```

A YubiKey or another security key can stand in for the password: see
[Security keys](security-keys.html).

You log in to your home, `/home/NAME`, which starts with the image's
dotfiles. Your files are yours to change; the rest of the system needs
root. The live ISO has no accounts and logs `root` in automatically, as
before.

## sudo

Administrative commands run as root through `sudo`, which asks for **your**
password:

```sh
sudo poweroff
sudo svc start httpd
sudo lpm install jason
sudo le /etc/hosts
[sudo] password for alice:
```

After you've typed it, `sudo` remembers it for 5 minutes on that terminal.

With a [security key](security-keys.html) such as a YubiKey, a touch
does instead of typing your password: at the login prompt, for `sudo`,
and for `su`. Add one with `security-key add`.

| Command | What it does |
|---|---|
| `sudo COMMAND…` | run one command as root |
| `sudo su -` | a root login shell (in `/root`); `exit` or `C-d` takes you back to your own shell |
| `sudo -i` | the same |
| `sudo -s` | a root shell, staying where you are |
| `sudo -u USER COMMAND…` | run it as USER instead of root, a system account such as `www-data` too |
| `sudo -k` | forget the password now |
| `sudo -v` | ask for the password now, to start the 5 minutes |
| `sudo -l` | may you use sudo? |
| `sudo -S …` | read the password from standard input (scripts) |
| `sudo -n …` | never ask; fail instead |

Members of the `sudo` group may use sudo; the installer puts your account
in it.

Services run as system accounts (`www-data` for web apps, `postgres`,
`tor`), which have no password: no one logs in as them, and only root
may `su` to them. `sudo -u www-data COMMAND` runs a command as one, for
what it keeps in its home (`/var/www`, made the first time), such as
Mix's Hex: `sudo -u www-data mix local.hex --force`.

## What needs root

Without sudo, these are refused with "permission denied":

- **Commands that change the system:** `poweroff`, `reboot`, `lepton-install`,
  `mount` (to mount), `umount`, `modprobe`, `rmmod`, `dhclient`,
  `hostname NAME`, `chown`, `useradd`, `userdel`, `sshd` and `crond`
  (`crontab` is for everyone: each user has their own; `crontab -u` is
  root's).
- **Changing services, packages and Wi-Fi:** `svc start|stop|restart|enable|disable|new|edit`,
  `lpm install|remove|update|upgrade|revert`, and `wifi connect|forget|setup`.
  Looking (`svc`, `svc logs`, `lpm list`, `wifi`, `wifi scan`) is for everyone.
- **Writing outside your home** and the temporary directories (`/tmp`,
  `/var/tmp`): the file commands (`touch`, `mkdir`, `rm`, `cp`, `mv`, `ln`,
  `chmod`, `tee`), shell redirections (`>`, `>>`) and saving in `le`.

Who you are comes from your login, not from `$USER`: `export USER=root`
changes nothing.

## Managing accounts

```sh
passwd                      # change your password
sudo useradd --sudo bob     # add an account (asks for its password); --sudo lets it use sudo
sudo passwd bob             # set someone's password
sudo userdel -r bob         # delete an account (-r: and its home)
id                          # who you are and your groups
```

Accounts are stored in `/var/lib/lepton` as `passwd`, `group` and `shadow`.
Passwords are kept only as salted PBKDF2-SHA512 hashes, in `shadow` (mode
600). `/etc/passwd` and `/etc/group` are rebuilt from them
at every boot.

## Encrypted homes

Your home can be kept encrypted, so that what is in it can't be read
from the disk (a stolen laptop) without your password:

```sh
home encrypt                # encrypt your home; shows a recovery key
home                        # encrypted? unlocked?
home lock                   # lock it now (cd / first)
home unlock                 # unlock it: the password, or the recovery key
home recovery               # a new recovery key (the old one stops working)
home decrypt                # back to a plain folder
sudo useradd --encrypt bob  # a new account with an encrypted home
```

`home encrypt` copies your home into an encrypted disk image,
`/var/lib/lepton/homes/NAME.img`, encrypted by the kernel's dm-crypt
(AES-256-XTS). Its key is random, and kept only wrapped by your password
and by a **recovery key** that `home encrypt` shows once: write it down,
and keep it apart from the computer. It has no characters that look
like others (no B, 8, O, 0, I, L or 1), and case, dashes and spaces
don't matter when you type it back. Without the password or the
recovery key, nobody can open the home: not even root can reset it.
Lost it, or want one without B/8 or O/0 (homes encrypted before 1.114)?
`home recovery` makes a new one, after your password; the old one stops
working.

Logging in with your password unlocks the home: on the console, with
`su`, or with `sudo`. It stays unlocked until `home lock`, or until the
machine stops. Locked, your home is an empty folder that nobody may
write to (a shell still open keeps the commands you type in its own
history, not in `~/.lsh_history`, until the home is unlocked). `passwd` wraps the key with the new password; if root sets a
new password while the home is locked, the home still opens with the old
one (or the recovery key: `home unlock`).

[SSH](ssh.html) logins are keys only, and a key can't open a locked
home: a session with a terminal (`ssh alice@lepton`) asks for your
password before the shell starts, and a command or SFTP without one is
refused until the home is unlocked. The keys that may log in are read
from a copy of `~/.ssh/authorized_keys` kept beside the image, made each
time the home is unlocked or locked.

The image is sparse: it takes room on the disk only as files are written
to it, up to its size (by default, what your home holds and half the
free space; `home encrypt --size 20G` chooses one). It can't grow later:
`home decrypt` and encrypt it again. Root's home isn't encrypted (it
holds what Lepton needs at boot).

When a home is unlocked, its file system is checked first if it needs
it: one left open when the machine stopped, or one the kernel found an
error in, is repaired (`e2fsck`, as the data partition is at boot), and
the log says what was done (`/var/log/messages`: see [Logs](system.html#logs)).

The whole data partition can be encrypted as well, from the installer
(`lepton-install --encrypt`: see [Getting started](getting-started.html#encrypting-the-data-partition)):
then the accounts, Wi-Fi passwords, apps and logs are encrypted too,
and the password typed at the start opens your home with them. Home
encryption on top still matters there: your files stay locked while
the machine runs and you aren't logged in, from other accounts and from
root.

Nothing keeps that room for the image: what is outside your home (apps,
Docker images, updates) takes from the same free space. If the disk
fills before the image has reached its size, writing in your home fails
with I/O errors, not "disk full", and a file being written is lost. So
`home` shows what the image takes on the disk and what is free outside
it, and warns when the free room can't hold what the image may still
take:

```
alice: encrypted, unlocked (80.0 GiB image, 12.4 GiB used)
  on the disk: 13.1 GiB of 80.0 GiB; 76.2 GiB free outside it
```

Lepton checks every 10 minutes too, and shows a notification ("Disk
nearly full") once, until there is room again: then free room outside
the home (`sudo app remove NAME`, `docker image prune`). A file you
delete in the home gives its room back to the disk: Lepton mounts its
ext2 file systems (the data partition and the homes) with the kernel's
ext4 driver, which can (since 1.118.0, from the first start with it;
what was deleted before comes back at the next unlock). That shows
which parts of the image are free, which its holes showed already.

## How far this goes

Accounts and sudo are enforced by Lepton's own commands, not by the
kernel. Lepton's whole userland is one Erlang VM running as root, and
its commands check what you may do.

What runs as you, with the kernel saying what you may do, is everything
that isn't a Lepton command: native programs (Firefox, apps and
packages, Claude Code, `chroot`'s programs run as root by design), `mix`,
and Elixir you run yourself: `elixir`, `iex` and `.exs` scripts start an
Erlang VM of their own, as you, so they can't write the system's files
or read other people's. (Root's `elixir` and `iex` run inside Lepton, to
administer it.)

Think of accounts as protection against mistakes and a clear line
between your files and the system, not yet as a wall between untrusted
users: a flaw in one of Lepton's commands, or in a service that talks
to the network, runs as root. Running each login in a VM of its own, as
its user, is planned. Don't share a Lepton machine with people you
don't trust, or let them log in through `ssh`: see
[Limitations](limitations.html).

The files your commands create are yours, even though Lepton writes them
as root. That covers redirects (`>`, `>>`), `touch`, `mkdir`, `cp`,
`tee`, `ln -s`, files saved in `le`, downloads, git repositories (and the
folders `git clone` makes on the way), rsync, ssh keys and the hosts ssh
remembers (`~/.ssh`), so programs that run as you, such as Firefox,
`mix` and `ssh`, can change them. Writing to a file that already exists
keeps its owner, and so do files made with `sudo`.

Older releases left some of what they wrote in your home directory
root's (`~/.ssh`, a folder made by `git clone`), so that a program
running as you couldn't write there: `mix phx.new` said "permission
denied", say. Lepton gives such files back once, at the first boot of
1.25.2 or later. `sudo chown -R $USER:$USER ~` does the same by hand.

`su [-] [USER]` switches to another user in a new shell. Root may become
anyone; anyone else must type that user's password. Root has no password,
so become root with `sudo su -`.

`who` lists who is logged in, at the consoles and over [SSH](ssh.html):
each login's account, terminal, time and, over SSH, address. `who am i`
shows your own.

<!-- commands: sudo su passwd useradd userdel home whoami who id chown -->
