---
title: Backups and rollback
order: 10
section: system
summary: Back up Lepton to a drive, encrypted, and bring back a file, a day, or an earlier release.
---

# Backups and rollback

`backup` keeps encrypted copies of an installed Lepton on a drive: your
files and settings, and Lepton itself. It is off until you set it up.

## Set it up

Plug in a [drive](storage.html), then:

```sh
sudo backup init /media/BACKUP
sudo backup on              # a backup every day the drive is plugged in
```

You choose a password, and `backup init` shows a **recovery key**. Write
it down and keep it apart from the drive: either one opens the backups on
another machine. On this one, you're never asked.

Any drive will do, exFAT included. The backups are in a folder,
`lepton-backups`, and leave the rest of the drive alone.

## Back up

```sh
sudo backup                 # now
sudo backup list
sudo backup status          # on or off, and when the last one was made
sudo backup off             # no more daily ones; those made are kept
```

```text
Backups in /media/BACKUP/lepton-backups:
   1  2026-12-14 03:47  data  412093 files and folders, 18.9 GiB (18.1 GiB new)
   2  2026-12-14 03:47  OS    Lepton 1.133.1 (build 0f9e8d7c6b5a)
   3  2026-12-15 03:47  data  412377 files and folders, 18.9 GiB (212 MiB new)
```

The first backup copies everything, and later ones only what changed.
Lepton keeps all of the last 24 hours', then one a day for 7 days, one a
week for 5 weeks, and one a month for 12 months.

An [encrypted home](home-encryption.html) is backed up only while it is
unlocked.

## Get a file back

```sh
sudo backup restore 2026-12-14 ~/notes/plan.md     # into ./restored
sudo backup restore 3 ~/notes -t /tmp/old          # a folder, into /tmp/old
```

Name a backup by its number, its date, or `latest`. Nothing of yours is
overwritten.

## Roll back your files

This puts everything you keep back to how it was on a day. What changed
since is gone from your files, so be sure:

```sh
sudo backup restore 2026-12-14
sudo reboot
```

Before restarting, `sudo backup cancel` changes your mind. After,
`sudo backup undo` and another restart bring back what was replaced.

It needs room on the disk for that day's files. An encrypted home must be
unlocked when you run it, and is rolled back when it is next unlocked.

## Roll back Lepton

With backups on, an update keeps the release it replaces:

```sh
sudo backup os                 # the releases kept
sudo backup os 1.133.1         # put that one back
sudo reboot
```

Your files are untouched, and you can go forward again the same way.

## On another machine

Install Lepton on the new disk, plug the drive in, and run
`sudo backup restore latest`. It asks for the backups' password or
recovery key. Then restart.

<!-- commands: backup -->
