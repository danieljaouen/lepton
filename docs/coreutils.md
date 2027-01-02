---
title: Text, checksums and files (coreutils)
order: 10
section: shell
summary: The GNU coreutils commands scripts expect: paste, join, fmt, split, numfmt and the other text tools; every checksum and encoding; install, truncate, shred and mkfifo; nproc, nice and nohup.
---

# Text, checksums and files (coreutils)

Lepton has the commands of GNU coreutils, with their options and
output, so scripts and instructions written for Linux work as they are.
Each has a manual page (`man paste`); this page says what they are for.

## Text

`paste` puts files side by side, a line of each, separated by tabs;
`paste -s` puts each file on one line:

```sh
paste names.txt emails.txt
seq 5 | paste -s -d,          # 1,2,3,4,5
ls | paste - - -
```

`comm` and `join` compare sorted files. `comm` prints three columns,
what only the first has, what only the second has and what both have,
and `-1`, `-2`, `-3` leave columns out. `join` joins the lines that
share a field, as a database would:

```sh
comm -12 old.txt new.txt
join -t, users.csv orders.csv
```

`fold` breaks long lines at a width and `fmt` refills paragraphs:

```sh
fold -s -w 72 letter.txt
fmt -w 60 -p '# ' script.sh
```

`expand` turns tabs into spaces, `unexpand` spaces into tabs. `pr`
paginates for printing, in columns if you like (`pr -3 words.txt | lp`).
`ptx` makes a permuted index, every word in its context. `tsort` orders
things that depend on each other, from pairs of words.

<!-- commands: paste comm join fold fmt expand unexpand pr ptx tsort -->

## Numbers

`numfmt` converts sizes to and from units people read, and `factor`
prints prime factors:

```sh
numfmt --to=iec 1048576       # 1.0M
du -b * | numfmt --to=iec
numfmt --from=iec 1.5G        # 1610612736
factor 360                    # 360: 2 2 2 3 3 5
```

<!-- commands: numfmt factor -->

## Splitting files

`split` cuts a file into pieces by lines, by size or into a number of
pieces, named `xaa`, `xab`, ... ; `cat` puts them back. `csplit` cuts at
the lines you name, by number or by pattern:

```sh
split -b 100M backup.tar backup.tar.
cat backup.tar.* > backup.tar
csplit book.txt '/^Chapter/' '{*}'
```

<!-- commands: split csplit -->

## Checksums and encodings

`sha256sum` and its kind print a file's digest, and `-c` checks a list
of them, as published next to a download:

```sh
sha256sum lepton.iso > SHA256SUMS
sha256sum -c SHA256SUMS
```

`md5sum`, `sha1sum`, `sha224sum`, `sha384sum`, `sha512sum` and `b2sum`
(BLAKE2b, with `-l` for shorter digests) work the same way. `cksum`
prints POSIX's CRC, or any of these with `-a` (`cksum -a sha256`); `sum`
prints the old 16-bit checksums.

`base64`, `base32` and `basenc` encode binary data as text and back
(`-d`); `basenc` also does base64url, base32hex, hexadecimal, bits and
Z85.

<!-- commands: sha256sum b2sum cksum sum base32 basenc -->

## Files

`install` copies files and sets their mode at once, as build scripts
do; `install -d` makes folders. `truncate` sets a file's size, `shred`
overwrites a file before deleting it (`shred -u`; on an SSD, rely on
Lepton's disk encryption instead), and `mkfifo` makes a named pipe:

```sh
install -D -m 755 tool ~/bin/tool
truncate -s 0 app.log
mkfifo /tmp/pipe
```

`chgrp` changes a file's group and `chmod` its mode (`chmod -R
u+rwX,go-w dir`). `link` and `unlink` make and remove one name, with no
options. `pathchk` checks that names are portable. `dir` and `vdir` are
`ls -C` and `ls -l`, and `dircolors` sets the colours ls uses
(`LS_COLORS`):

```sh
dircolors -p > ~/.dircolors
eval "$(dircolors ~/.dircolors)"
```

<!-- commands: install truncate shred mkfifo mknod chgrp link unlink pathchk dir vdir dircolors -->

## The system and its users

`nproc` says how many processors there are (`make -j$(nproc)`), `arch`
what kind, and `hostid` the machine's number. `groups` lists your
groups, `users` who is logged in, `logname` the name you logged in as
(which `su` and `sudo` don't change), and `pinky` who is logged in, with
their names.

`nice` runs a command behind everything else, so a long job doesn't
slow you down; `nohup` runs one that goes on after you log out, its
output in `nohup.out`:

```sh
nice make -j$(nproc)
nohup ./long-job.sh &
```

<!-- commands: nproc arch hostid groups users logname pinky nice nohup -->

## What's not here

Three coreutils commands have no Lepton version. `chcon` and `runcon`
set SELinux security contexts, and Lepton doesn't use SELinux: its
users and services are kept apart by Lepton itself, and the firewall.
`stdbuf` changes how a native program buffers its output by loading a
library into it, which Lepton's own commands don't need: they write
their output as it comes.

## See also

- [The shell (lsh)](shell.html)
- [Tables, random picks and time limits](command-line-tools.html)
- [Archives and big files](archives.html)
