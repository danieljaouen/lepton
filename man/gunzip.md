## DESCRIPTION

Decompress each FILE.gz into FILE, as GNU gunzip, and remove FILE.gz
(`-k` keeps it). FILE gets FILE.gz's permissions and time. Names ending
in `.gz`, `-gz`, `.z`, `-z` or `_z` lose it, and `.tgz` becomes `.tar`.
Without FILE (or with `-`), decompress standard input to standard
output.

A file made of several gzip pieces one after another (`cat a.gz b.gz >
c.gz`) decompresses to all of them. A file that isn't gzip, or was cut
short, is an error, and nothing is left half-written.

## OPTIONS

- `-c`, `--stdout`: write to standard output, keeping the files (zcat(1)).
- `-k`, `--keep`: keep the compressed files.
- `-f`, `--force`: overwrite files that are there.
- `-t`, `--test`: check each file decompresses whole.
- `-l`, `--list`: list sizes and ratios, as `gzip -l`.
- `-N`, `--name`: name the file as stored inside.
- `-r`, `--recursive`: the files in folders, and below.
- `-v`, `-q`: more, or fewer, messages.
- `-S SUF`, `--suffix=SUF`: SUF rather than `.gz`.

## EXAMPLES

    gunzip access.log.gz
    gunzip -k backup.tgz
    curl -s https://example.com/data.gz | gunzip > data

## SEE ALSO

gzip(1), zcat(1), tar(1)
