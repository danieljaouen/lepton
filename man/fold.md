## DESCRIPTION

Wrap the lines of each FILE (or standard input) at WIDTH columns, 80
unless `-w` says, by breaking them where they reach it. With `-s` a line
is broken after its last blank that fits, so words stay whole. A tab
counts to the next multiple of 8, a wide character as two columns.

## OPTIONS

- `-w WIDTH`, `--width=WIDTH`, `-WIDTH`: the width in columns.
- `-s`, `--spaces`: break at blanks.
- `-b`, `--bytes`: count bytes, not columns.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    fold -w 40 notes.txt
    fold -s -w 72 letter.txt
    yes abc | head -c 200 | fold -w 20

## SEE ALSO

fmt(1), column(1), cut(1)
