---
title: Backups and rollback
order: 13
section: system
summary: Back up an installed Lepton to a drive, encrypted, and roll your files back to an earlier day or Lepton back to an earlier release.
---

# Backups and rollback

`backup` keeps copies of an installed Lepton on a drive (a USB drive or
SSD), so that you can go back:

- **your files and settings**, everything on the data partition (homes,
  accounts, apps, Wi-Fi networks, services), to how they were on an
  earlier day, all of them or just a file;
- **Lepton itself**, the OS partition, to an earlier release, after an
  upgrade you'd rather not have had.

Backups are **off by default**: nothing is copied anywhere until you
ask. Run `backup` whenever you like, or turn them on to have one made
every day.

## Set up a backup drive

Plug in a drive (it's mounted on `/media`: see
[USB drives](storage.html)), then make it a backup drive:

```sh
sudo backup init /media/BACKUP
```

You choose a password for the backups, and `backup init` shows a
**recovery key**: write it down and keep it apart from the drive. The
password, or the recovery key, opens the backups on any machine: after
the Mac's SSD fails, say. On this machine you're never asked: the key is
kept on the data partition (encrypted with it, when it is).

Any drive will do, as it comes: exFAT, FAT, ext4. Backups live in a
folder, `lepton-backups`, at its top, and leave the rest of the drive
alone. Owners, modes and links are kept in the backups themselves, so
an exFAT drive loses none of them.

Everything in that folder is **encrypted** (AES-256-GCM), the names of
your files too: a drive that's lost or stolen gives nothing away.

## Back up

```sh
sudo backup                 # now: your files, and the release installed
sudo backup on              # one every day from now on
sudo backup status          # on or off, and when the last one was made
sudo backup off             # none on their own any more (they're kept)
```

On, a backup is made each day while the drive is plugged in (the system
[crontab](cron.html#the-systems-jobs) checks every hour, so a laptop
that's off at night still gets one), and an upgrade keeps the release
it replaces first.

The first backup copies everything; after that only what changed is
stored: files are kept in pieces, each piece once, and a file whose
size and time haven't changed isn't even read. Each backup is whole all
the same. Old ones are forgotten as it goes: all of the last 24 hours
are kept, then one for each of the last 7 days, 5 weeks and 12 months.

```sh
sudo backup list
```

```text
Backups in /media/BACKUP/lepton-backups:
   1  2026-12-14 03:47  data  412093 files and folders, 18.9 GiB (18.1 GiB new)
   2  2026-12-14 03:47  OS    Lepton 1.133.1 (build 0f9e8d7c6b5a)
   3  2026-12-15 03:47  data  412377 files and folders, 18.9 GiB (212 MiB new)
   4  2026-12-16 03:47  data  412405 files and folders, 19.0 GiB (95 MiB new)
   5  2026-12-16 03:47  OS    Lepton 1.134.0 (build 5d1e0a9b77c2), running now
```

An [encrypted home](users.html#encrypted-homes) is backed up as its files while it is
unlocked (you're logged in): its backup is as encrypted as everything
else. A locked one is left out, and `backup` says so.

## Get a file back

```sh
sudo backup restore 2026-12-14 ~/notes/plan.md     # into ./restored
sudo backup restore 3 ~/notes -t /tmp/old          # a folder, into /tmp/old
```

A backup is named by its number in `backup list`, a date (that day's
last), `latest`, or the start of its name. Files come back as they
were, owners and times included, under their paths in the backup
(`restored/home/alice/notes/plan.md`); nothing of yours is overwritten.

## Roll back your files

To put the whole data partition back to a day:

```sh
sudo backup restore 2026-12-14
sudo reboot
```

`backup restore` writes that day's files to the data partition now,
beside yours (so it needs room for them), and changes nothing in use.
At the next start, before anything uses the partition, they're swapped
in: every file is as it was that day, and what changed since is gone,
except for:

- **encrypted homes' images and keys**, and the backups' own settings,
  which stay as they are. An encrypted home's files are rolled back when
  it is next unlocked, so it must be unlocked when you run `backup
  restore` (you're logged in, or `sudo home unlock NAME`).

Changed your mind? Before restarting, `sudo backup cancel`. After,
`sudo backup undo` and a restart swap back what the rollback replaced:
it is kept until the next rollback.

## Roll back Lepton

Each release is kept once: `backup` keeps the one installed, and when
backups are on, an upgrade (`lepton-install`) keeps the one it replaces,
on the backup drive, or on the data partition when none is plugged in
(the last three there).

```sh
sudo backup os                 # the releases kept
sudo backup os 1.133.1         # put that one back on the OS partition
sudo reboot
```

`sudo backup restore 1.133.1` does the same: `backup restore` takes a
date for your files, and a release for Lepton.

This rewrites the OS partition only, as an upgrade does: your files are
untouched, and the release there now is kept first, so you can go
forward again the same way (or by upgrading). On a Mac's SSD its boot
loader is put back too.

## On another machine

A backup drive opens anywhere Lepton is installed: plug it in, and
`sudo backup list` asks for its password (or recovery key) the first
time. Install Lepton on the new disk, then `sudo backup restore latest`
and restart.

<!-- commands: backup -->
