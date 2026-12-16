## DESCRIPTION

Back up an installed Lepton to a drive, and roll it back: the data
partition (homes, accounts, apps, settings: everything kept between
starts) to the backup of an earlier date, or the OS partition to an
earlier release of Lepton. Only root may run it: use `sudo`.

Backups are **off by default**: nothing is backed up until you run
`backup`, or turn them on with `backup on` to have one made every day.

A drive becomes a backup drive with `backup init`, which makes a folder,
`lepton-backups`, at its top. Any drive will do, a USB drive's exFAT as
well: owners, modes and symbolic links are kept in the backups, not in
the drive's own files. Everything in that folder is encrypted
(AES-256-GCM), file names included, with a random key wrapped by the
backups' password and by a recovery key `backup init` shows once. The
password, or the recovery key, opens them on any machine; on the one that
made them the key is also kept on the data partition, so `backup` never
asks there.

A backup stores only what changed since the one before: files are kept
in pieces, each once, however many backups hold it, and a file whose
size and time haven't changed isn't read again. Each backup is whole all
the same: any one restores everything as it was then. `backup` forgets
old ones as it goes, keeping all of the last 24 hours, then the last of
each of 7 days, 5 weeks and 12 months, and the last 10 releases.

What a backup of the data partition holds: everything on it, but not
encrypted homes' images. An encrypted home is backed up as its files,
while it is unlocked (its owner logged in, or `home unlock`); a locked
one is left out, and `backup` says so. Files are read while Lepton runs,
each as it is when it is read.

`backup` (or `backup now`)
:   Back up the data partition, and the release installed (once per
    release), to the backup drive plugged in.

`backup init [DIR]`
:   Make DIR (by default the one drive plugged in) a backup drive: you
    choose a password; the recovery key is shown.

`backup on [DIR]`, `backup off`
:   Turn backups on (to the backup drive plugged in, or DIR) or off. On,
    one is made every day while the drive is plugged in (the system
    crontab checks every hour, so a machine that's often off still makes
    one), and before each upgrade `lepton-install` keeps the release it
    replaces. Off, backups are made only when you run `backup`; those
    made are kept.

`backup status`
:   Whether backups are on, when the last one was made, and whether a
    rollback waits for the next start.

`backup list`
:   The backups on the drive, numbered: data partition backups (their
    files and size) and releases.

`backup restore DATE|RELEASE|SNAPSHOT`
:   With a release (`1.133.1`), put that release of Lepton back, as
    `backup os RELEASE` does. Otherwise roll the data partition back to
    that backup (a date, `2026-12-16`, is that day's last). Its files are written to
    the partition now (there must be room for them), beside yours;
    nothing in use changes until the next start, when they are swapped
    in, before anything uses the partition. What it replaced is kept, so
    `backup undo` can swap it back. Encrypted homes' images and keys,
    and the backups' own settings, stay as they are; an encrypted home's
    files are rolled back when it is next unlocked (it must be unlocked
    when you run this). SNAPSHOT is a number from `backup list`, a date
    (`2026-12-16`: that day's last), `latest`, or the start of a
    backup's name.

`backup restore SNAPSHOT PATH... [-t DIR]`
:   Copy files and folders out of a backup, as they were, into DIR
    (default `./restored`), under their paths in the backup
    (`home/alice/notes`). PATH is where they are now (`~/notes`,
    `/etc/hosts`) or as the backup names them.

`backup os [RELEASE]`
:   The releases of Lepton kept: on the backup drive, and on the data
    partition (where an upgrade keeps the one it replaces when no backup
    drive is plugged in). With RELEASE (`1.133.1`, a build, or a number
    from the list), put that release back on the OS partition, as an
    upgrade would; the release there now is kept first. It starts at the
    next start. Your files aren't touched.

`backup undo`
:   Undo the last rollback, at the next start.

`backup cancel`
:   Cancel a rollback waiting for the next start.

`backup prune`
:   Forget old backups, as `backup` does, and free the room they took.

## OPTIONS

- `-r DIR`, `--repo DIR`: the backup drive (its top, or its
  `lepton-backups` folder), instead of the one plugged in.
- `-t DIR`, `--to DIR`: where `backup restore SNAPSHOT PATH...` copies
  to.
- `-y`: roll back without asking.
- `-q`: say nothing unless something goes wrong.
- `--password-stdin`: read the password from standard input (`backup
  init`, or a backup drive this machine has no key for).

## FILES

- `lepton-backups/` on the backup drive: `config` (the key, wrapped),
  `data/` (the encrypted pieces), `snapshots/` (the backups).
- `/var/lib/lepton/backup/`: the backup drives' keys, whether backups
  are on, and the releases kept on the data partition. Never backed up.
- `/persist/.lepton-restore/`: a rollback waiting for the next start;
  `/persist/.lepton-rollback/`: what the last one replaced.

## EXAMPLES

    sudo backup init /media/BACKUP
    sudo backup on
    sudo backup
    sudo backup list
    sudo backup restore 2026-12-14 ~/notes -t /tmp/old
    sudo backup restore 2026-12-14 && sudo reboot
    sudo backup undo && sudo reboot
    sudo backup os 1.133.1 && sudo reboot

## SEE ALSO

lepton-install(1), home(1), rsync(1), crontab(1), https://trylepton.app/docs/backups.html
