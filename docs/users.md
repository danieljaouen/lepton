---
title: Users and sudo
order: 4
section: system
summary: Your account, logging in, sudo for administration, and managing accounts.
---

# Users and sudo

An installed Lepton has an account of your own, made by `lepton-install`.
You log in to your home, `/home/NAME`. Your files are yours to change, and
so are folders you own elsewhere (made yours with `sudo chown`); the rest
of the system needs root. The live ISO has no accounts, and logs in
`root` by itself.

## sudo

Commands that change the system run as root through `sudo`, which asks for
**your** password and remembers it for 5 minutes on that terminal:

```sh
sudo poweroff
sudo svc start httpd
sudo le /etc/hosts
```

With a [security key](security-keys.html) such as a YubiKey, a touch does
instead of the password, here and at the login prompt.

| Command | What it does |
|---|---|
| `sudo COMMAND…` | run one command as root |
| `sudo -i`, `sudo su -` | a root login shell; `exit` leaves it |
| `sudo -s` | a root shell, staying where you are |
| `sudo -u USER COMMAND…` | run it as another account, such as `www-data` |
| `sudo -k` | forget the password now |
| `sudo -l` | may you use sudo? |
| `sudo -n …`, `sudo -S …` | for scripts: never ask; read the password from input |

Members of the `sudo` group may use it. The installer puts your account
there.

## What needs root

- Changing the system: `poweroff`, `mount`, `useradd`, `hostname NAME`
  and the like.
- Changing services, packages, apps and Wi-Fi. Looking at them doesn't.
- Writing outside your home, `/tmp`, `/var/tmp` and the files and folders
  that are yours (`sudo chown -R www-data /srv/site` lets
  `sudo -u www-data mkdir -p /srv/site/test` work).

What you write goes where links lead: a link in your home to `/etc`
doesn't let you write in `/etc`. A link itself is yours to remove or
replace.

## Managing accounts

```sh
passwd                      # change your password
sudo useradd --sudo bob     # add an account; --sudo lets it use sudo
sudo passwd bob             # set someone's password
sudo userdel -r bob         # delete an account (-r: and its home)
id                          # who you are, and your groups
who                         # who is logged in
su - bob                    # become another user, with their password
```

Root has no password, so become root with `sudo su -`. Services run as
system accounts such as `www-data`, which nobody can log in to.

To encrypt an account's files, see
[Encrypted homes](home-encryption.html). {#encrypted-homes}

## How far this goes

Accounts and `sudo` are enforced by Lepton's own commands, not by the
kernel: Lepton's userland is one Erlang VM running as root. Programs that
aren't Lepton's (Firefox, apps, `mix`, the Elixir you run) do run as you,
with the kernel's checks.

Think of accounts as protection against mistakes, not as a wall between
people. Don't share a Lepton machine with anyone you don't trust, or let
them log in over SSH.

<!-- commands: sudo su passwd useradd userdel whoami who id chown -->
