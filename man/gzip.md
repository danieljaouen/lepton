## DESCRIPTION

Compress each FILE into FILE.gz, as GNU gzip, and remove FILE (`-k`
keeps it). FILE.gz gets FILE's permissions and time, and holds FILE's
name and time (`-n` leaves them out). Without FILE (or with `-`),
compress standard input to standard output. `-d` decompresses, as
gunzip(1).

Files are read and written in pieces, so a file of any size takes little
memory. A FILE.gz that is already there isn't overwritten without `-f`,
and a file already ending in `.gz` is left as it is.

## OPTIONS

- `-c`, `--stdout`: write to standard output, keeping the files.
- `-d`, `--decompress`: decompress (gunzip).
- `-k`, `--keep`: keep the original files.
- `-f`, `--force`: overwrite files that are there.
- `-1` ... `-9`, `--fast`, `--best`: how hard to compress: 1 is fastest,
  9 smallest; 6 by default.
- `-l`, `--list`: list each gzip file's compressed and uncompressed sizes
  and ratio.
- `-t`, `--test`: check each file decompresses whole.
- `-r`, `--recursive`: the files in folders, and below.
- `-v`, `--verbose`: say how much each file shrank.
- `-q`, `--quiet`: leave out warnings.
- `-n`, `--no-name`: don't store the name and time; `-N`, `--name`:
  when decompressing, use the name stored inside.
- `-S SUF`, `--suffix=SUF`: SUF rather than `.gz`.

## EXIT STATUS

0 when all went well, 1 for an error, 2 for a warning (a file skipped).

## EXAMPLES

    gzip access.log
    gzip -k -9 dump.sql
    gzip -c notes.txt > notes.txt.gz
    pg_dump db | gzip > db.sql.gz
    gzip -l *.gz

## SEE ALSO

gunzip(1), zcat(1), zgrep(1), tar(1), https://trylepton.app/docs/archives.html
