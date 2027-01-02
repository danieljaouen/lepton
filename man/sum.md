## DESCRIPTION

Print a 16-bit checksum of each FILE (standard input's with no FILE)
and its size in blocks: the old BSD algorithm with 1024-byte blocks (the
default, `-r`), or System V's with 512-byte blocks (`-s`). Names are
printed with System V's, and with BSD's when there are several files.
These checksums are weak; they exist to compare with old systems: use
sha256sum(1) otherwise.

## OPTIONS

- `-r`: the BSD algorithm (the default).
- `-s`, `--sysv`: the System V algorithm.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    sum notes.txt
    sum -s *.txt

## SEE ALSO

cksum(1), sha256sum(1)
