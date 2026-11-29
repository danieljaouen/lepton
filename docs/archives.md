---
title: Archives and big files
order: 9
section: shell
summary: tar, gzip and unzip for .tar (gzip, bzip2, xz, zstd), .gz and .zip files, and copying big files with cp and mv.
---

# Archives and big files

## tar

`tar` makes, lists and unpacks tar archives, plain (`.tar`) or
compressed with gzip (`.tar.gz`, `.tgz`), bzip2 (`.tar.bz2`), xz
(`.tar.xz`) or zstd (`.tar.zst`), as GNU tar does. The first argument
may leave out its dash, as in `tar xzf`:

```sh
tar czf notes.tgz notes/          # make notes.tgz from the folder notes
tar tvf notes.tgz                 # list it, with sizes and dates
tar xf notes.tgz                  # unpack it here (gzip is recognised: -z is optional)
tar xf release.tar.gz -C ~/src    # unpack into ~/src
tar xf release.tar.gz --strip-components=1   # without the top folder
tar caf backup.tar.gz ~/Documents # -a: compressed or not by the name
tar xf linux-6.18.tar.xz          # any compression is recognised when reading
tar cJf photos.tar.xz Pictures/   # -j bzip2, -J xz, --zstd zstd
tar xOf notes.tgz notes/todo.txt  # a member to the screen (-O)
```

Name members after the archive to unpack just those (a folder brings
everything in it; `*` and `?` work too). `--exclude=PATTERN` leaves
files out when making one, `-k` keeps files that are already there.

Archives from elsewhere unpack safely: a leading `/` is taken off the
names, and a member whose name climbs out with `..` is skipped. Long
names, symbolic links and permissions are kept both ways; the files
you unpack are yours.

gzip is built into Lepton and bzip2 comes with it (busybox's). xz and
zstd are the `compressors` app (about 2 MB), which `tar` offers to
install the first time it needs them; reading a `.tar.xz` works even
without it.

## gzip, gunzip, zcat and zgrep

`gzip` compresses single files, as GNU gzip: `FILE` becomes `FILE.gz`
(the original goes; `-k` keeps it), with the same permissions and time,
and the file's name and time inside. `gunzip` (or `gzip -d`) does the
opposite, and `zcat` decompresses to the screen:

```sh
gzip access.log                 # access.log -> access.log.gz
gzip -k -9 dump.sql             # keep dump.sql; -9 smallest, -1 fastest (6 by default)
gunzip access.log.gz            # back to access.log (.tgz becomes .tar)
zcat access.log.gz | grep 404   # read it without unpacking it
zgrep -n 404 access.log*.gz     # grep in gzip files (plain ones too)
zless access.log.gz             # page through it
gzip -c notes.txt > notes.txt.gz   # -c: to standard output, the file kept
pg_dump db | gzip > db.sql.gz   # from standard input
gzip -l *.gz                    # sizes and ratios
gzip -t backup.gz               # check it's whole
gzip -r logs/                   # every file in a folder, and below
```

Files are read and written in pieces, so a file of any size takes little
memory. An existing file isn't overwritten without `-f`; a file already
ending in `.gz` is left alone. `gunzip` reads files made of several
gzip pieces one after another (`cat a.gz b.gz > c.gz`), and says so when
a file isn't gzip, or was cut short. `-v` says how much each file
shrank, `-N` restores the name stored inside. `zgrep` takes all of
`grep`'s options, and `zcat -f` and `zgrep` pass files that aren't gzip
through as they are.

## unzip

`unzip` lists, tests and unpacks `.zip` files, as Info-ZIP's `unzip`:

```sh
unzip photos.zip                  # unpack here
unzip photos.zip -d ~/Pictures    # unpack into a folder
unzip -l photos.zip               # list
unzip -t photos.zip               # check every file's CRC
unzip -p notes.zip todo.txt       # a file to the screen
unzip photos.zip '*.jpg' -x 'thumbs/*'
```

When a file is already there, `unzip` asks (`[y]es, [n]o, [A]ll,
[N]one`); `-o` replaces without asking and `-n` never replaces. `-j`
leaves out the folders, `-q` the messages. Files are read from the
archive as they're unpacked, so a big zip doesn't need to fit in memory.
Stored and deflated files are supported (what nearly every zip holds),
zip64 archives too; encrypted ones aren't.

## Copying big files

`cp` and `mv` (between file systems) copy in 8 MiB pieces, writing each
64 MiB to the disk as they go, so copying files of many gigabytes keeps
the system responsive, and Ctrl+C stops a copy part way.

They check for space first. `/` (and so `/tmp`) is in memory on
Lepton: a copy there that would leave the machine less than 512 MiB of
memory is refused with "No space left on device" rather than filling
memory. Big files belong in your home folder, which is on the disk.

<!-- commands: tar gzip gunzip zcat zgrep zless unzip cp mv -->
