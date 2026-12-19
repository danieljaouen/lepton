---
title: Encrypting the disk
order: 4
section: start
summary: Encrypt everything you keep on an installed Lepton, at install time or later, and unlock it over SSH.
---

# Encrypting the disk

With the data partition encrypted, nobody can read your files, accounts,
Wi-Fi passwords, SSH keys or apps from the disk without your password. A
stolen laptop or a copied VM disk shows only noise.

`lepton-install` asks whether to encrypt it (`--encrypt` says yes). At
every start, Lepton then asks for the password before anything else:

```
Lepton OS 1.147.0: the data on this disk is encrypted.
Disk password: ********
```

The disk password is your account's password; `passwd` changes both. The
installer also shows a **recovery key**, once. Write it down and keep it
away from the computer: it opens the disk if you lose the password.
Without either, nobody can read the disk.

## What to know

- Nothing starts before the password is typed: no network, no services,
  and no SSH unless you [turn on unlocking over SSH](#unlocking-over-ssh).
- It protects a disk that is lost or stolen, not one that someone alters
  and gives back: the OS partition isn't encrypted.
- Updates keep the disk encrypted.

```sh
data                        # is it encrypted, and who can open it
sudo data add bob           # let another account's password open it
sudo data remove bob
sudo data recovery          # make a new recovery key
```

## Encrypting an installed Lepton

```sh
sudo data encrypt
sudo reboot
```

It asks for your password and shows the recovery key. The work happens
at the next start, and takes a few minutes for every 10 GB. A power cut
loses nothing: the next start carries on. Back up what you can't lose
first all the same. `sudo data cancel`, before the restart, changes your
mind.

On an SSD, traces of the old, unencrypted data may stay in the drive's
spare blocks for a while. A new install with `--encrypt` never writes
them.

## Unlocking over SSH

For a machine nobody sits at:

```sh
sudo data ssh on            # --port 2200 for another port; off to stop
```

While Lepton waits for the disk password, a small SSH server then listens
on port 2222:

```
$ ssh -p 2222 alice@lepton
Lepton OS 1.147.0 on lepton: the data on its disk is encrypted.
Disk password: ********
Unlocked: Lepton is starting. Log in as usual in a moment (ssh, port 22).
```

Only keys log in: those in `~/.ssh/authorized_keys` of the accounts that
open the disk. It needs a wired network, since the Wi-Fi passwords are on
the encrypted partition. Its host key is a different one from your usual
SSH server's.

## One home at a time

To encrypt one account's files, and keep them locked while you are logged
out, see [Encrypted homes](home-encryption.html). The two work together,
with the same password.

<!-- commands: data -->
