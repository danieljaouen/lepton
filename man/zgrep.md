## DESCRIPTION

Search gzip files for lines matching PATTERN, as grep(1) searches plain
ones: each FILE is decompressed as it's read (a file that isn't gzip is
searched as it is), without unpacking it on disk. Without FILE, search
standard input. All of grep's options work, and with several files each
line starts with its file's name.

## OPTIONS

As grep(1): `-i` (ignore case), `-v` (lines that don't match), `-n`
(line numbers), `-c` (count), `-l` (just the names of files that
match), `-o` (just the matches), `-q`, `-E`, `-F`, `-w`, `-H`, `-h`,
`-s`, `-e PATTERN`.

## EXIT STATUS

0 when a line matched, 1 when none did, 2 for an error (a file that
can't be read, or a gzip file that's corrupt or cut short).

## EXAMPLES

    zgrep 404 access.log.gz
    zgrep -c error /var/log/*.gz
    zgrep -i -n 'timeout' app.log app.log.1.gz
    zcat big.gz | head -n 1000 | zgrep pattern

## SEE ALSO

grep(1), zcat(1), zless(1), gzip(1)
