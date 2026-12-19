---
title: Encrypted homes
order: 5
section: system
summary: Keep one account's files encrypted, locked until that account logs in.
---

# Encrypted homes

An encrypted home can't be read from the disk without its account's
password, not even by root.

```sh
home encrypt                # encrypt your home; shows a recovery key
home                        # encrypted? unlocked? how big?
home lock                   # lock it now (cd / first)
home unlock                 # unlock it, with the password or the recovery key
home recovery               # make a new recovery key
home decrypt                # back to a plain folder
sudo useradd --encrypt bob  # a new account with an encrypted home
```

Write down the **recovery key** and keep it away from the computer.
Without it or the password, nobody can open the home.

Logging in with your password unlocks the home. It stays unlocked until
`home lock`, or until the machine stops. Locked, it is an empty folder.

- `passwd` changes the home's password too. If root sets your password
  while the home is locked, it still opens with the old one.
- [SSH](ssh-server.html) logs in with keys, which can't open a home. With
  a terminal, it asks for your password; a single command or a file copy is
  refused until the home is unlocked.
- A [security key](security-keys.html#encrypted-homes) can open it with a
  touch.

## Size

The home is a disk image. It takes room on the disk only as you fill it,
up to a fixed size: by default, what your home holds and half the free
space. `home encrypt --size 20G` chooses one. To change it later, decrypt
and encrypt again.

That room isn't reserved. If the disk fills up, writing in your home
fails with I/O errors and the file is lost. `home` shows how much is free,
and Lepton shows a notice when it is getting low:

```
alice: encrypted, unlocked (80.0 GiB image, 12.4 GiB used)
  on the disk: 13.1 GiB of 80.0 GiB; 76.2 GiB free outside it
```

## With an encrypted disk

The [whole disk](disk-encryption.html) can be encrypted as well, with the
same password. That protects the accounts, Wi-Fi passwords and apps too.
An encrypted home adds that your files stay locked while the machine runs
and you are logged out.

<!-- commands: home -->
