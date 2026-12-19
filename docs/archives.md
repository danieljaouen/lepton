---
title: Archives and big files
order: 6
section: shell
summary: tar, gzip and unzip for archives of every common kind, and copying big files.
---

# Archives and big files

## tar

`tar` makes, lists and unpacks archives, plain or compressed with gzip,
bzip2, xz or zstd:

```sh
tar czf notes.tgz notes/          # make notes.tgz from a folder
tar caf backup.tar.xz ~/Documents # -a: compressed as the name says
tar tvf notes.tgz                 # list it
tar xf notes.tgz                  # unpack it; any compression is recognised
tar xf release.tar.gz -C ~/src    # into another folder
tar xf release.tar.gz --strip-components=1   # without the top folder
tar xOf notes.tgz notes/todo.txt  # one file, to the screen
```

Name files after the archive to unpack only those. `--exclude=PATTERN`
leaves files out, and `-k` keeps files that are already there. Paths that
would lead outside the folder are made safe or skipped.

To make xz and zstd archives, `tar` offers to install a small app the
first time (`compressors`, about 2 MB).

## gzip

`gzip` compresses single files: `FILE` becomes `FILE.gz`.

```sh
gzip access.log                 # access.log -> access.log.gz
gzip -k -9 dump.sql             # keep dump.sql; -9: smallest
gunzip access.log.gz            # back to access.log
zcat access.log.gz | grep 404   # read it without unpacking it
zgrep -n 404 access.log*.gz     # grep in gzip files, and plain ones
zless access.log.gz             # page through it
pg_dump db | gzip > db.sql.gz   # from a pipe
gzip -t backup.gz               # check it
```

An existing file isn't overwritten without `-f`.

## unzip

```sh
unzip photos.zip                  # unpack here
unzip photos.zip -d ~/Pictures    # into a folder
unzip -l photos.zip               # list it (-t: check it)
unzip -p notes.zip todo.txt       # one file, to the screen
unzip photos.zip '*.jpg' -x 'thumbs/*'
```

When a file is already there, `unzip` asks; `-o` replaces without asking,
and `-n` never replaces. Encrypted archives aren't supported.

## Copying big files

`cp` and `mv` keep the system responsive with files of many gigabytes, and
Ctrl+C stops them part way.

Keep big files in your home folder, which is on the disk. `/tmp` is in
memory: a copy that would leave too little of it is refused with "No space
left on device".

<!-- commands: tar gzip gunzip zcat zgrep zless unzip cp mv -->
