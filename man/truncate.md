## DESCRIPTION

Set the size of each FILE, made if it doesn't exist: cut off what is
past the size, or extend it with zeros (which take no disk space until
written: a sparse file).

SIZE is a number of bytes (`10K`, `5M`, `1G`: 1024s; `KB`, `MB`:
1000s), after which may come a change from the current size: `+` adds,
`-` takes away, `<` at most, `>` at least, `/` rounded down to a
multiple, `%` rounded up to one.

## OPTIONS

- `-s SIZE`, `--size=SIZE`: the size, as above.
- `-r RFILE`, `--reference=RFILE`: RFILE's size (a `-s` change is from
  it).
- `-c`, `--no-create`: don't make files that don't exist.
- `-o`, `--io-blocks`: accepted.

## EXIT STATUS

0 on success, 1 if a FILE could not be changed.

## EXAMPLES

    truncate -s 0 app.log
    truncate -s 1G disk.img
    truncate -s +100M disk.img
    truncate -r original.bin copy.bin

## SEE ALSO

dd(1), stat(1)
