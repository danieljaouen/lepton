## DESCRIPTION

Decompress each gzip FILE (or standard input) to standard output, as
`gunzip -c`: read a compressed file without unpacking it. Several files
are written one after another.

## OPTIONS

- `-f`, `--force`: a file that isn't gzip is copied as it is.

## EXAMPLES

    zcat access.log.gz | grep 404
    zcat *.gz | wc -l

## SEE ALSO

gzip(1), gunzip(1), zgrep(1), zless(1)
