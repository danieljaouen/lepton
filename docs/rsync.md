---
title: Syncing files (rsync)
order: 5
section: network
summary: Copy and mirror folders, to drives and between machines, sending only what changed.
---

# Syncing files: rsync

```sh
rsync -av ~/notes/ /media/USB/notes/        # back up to a USB drive
rsync -av --delete src/ backup/             # mirror: also delete what's gone from src
rsync -avn --delete src/ backup/            # dry run: only show what would change
```

Run again, `rsync` sends only what changed. `-a` keeps links, permissions
and times, and `-v` lists what was sent.

Mind the `/` at the end: `rsync -a src/ dst` makes `dst` a copy of `src`,
while `rsync -a src dst` makes `dst/src`.

## Another machine

Write the other end as `[user@]host:path`. It goes over [SSH](ssh.html),
with your keys and `~/.ssh/config`:

```sh
rsync -av ~/app/ me@server:app/              # push
rsync -av me@mac.local:Projects/app/ ~/app/  # pull
rsync -av -e 'ssh -p 2222' ~/app/ me@server:app/
rsync 'neo:~/Downloads/*.HEIC' ~/Pictures/   # quoted: matched on the other machine
```

With Lepton's [SSH server](ssh-server.html) on, your Mac's own `rsync` can
do the same from its side.

## Options

| Option | Meaning |
|---|---|
| `-a` | copy folders with links, permissions and times |
| `-n` | dry run: change nothing |
| `--delete` | delete what isn't in the source |
| `--exclude PATTERN` | leave out matching files (`*.log`, `node_modules/`) |
| `-c` | compare contents, not size and time |
| `--size-only` | compare sizes: for FAT and exFAT drives that send unchanged files again |
| `-u` | skip files that are newer at the destination |
| `-e 'ssh ...'` | options for ssh |

Hard links (`-H`), relative paths (`-R`), owners and groups, and the
daemon (`rsync://`) aren't supported.

<!-- commands: rsync -->
