## DESCRIPTION

Check that each NAME is a valid file name: no component longer than 255
bytes, the whole shorter than 4096, and every folder on the way that
exists can be searched. With `-p`, check that it is portable to every
POSIX system instead: components of 14 bytes at most, 256 in all, and
only the letters, digits, `.`, `_` and `-`. The files needn't exist.

## OPTIONS

- `-p`: the POSIX limits and characters.
- `-P`: also no empty name and no component starting with `-`.
- `--portability`: both.

## EXIT STATUS

0 if every NAME passed, 1 otherwise.

## EXAMPLES

    pathchk -p "My Report.txt"
    pathchk --portability release/v1.0/notes.txt

## SEE ALSO

basename(1), realpath(1)
