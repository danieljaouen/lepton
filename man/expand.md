## DESCRIPTION

Convert the tabs of each FILE (or standard input) to spaces, up to the
next tab stop: every 8 columns, unless `-t` says.

## OPTIONS

- `-t N`, `--tabs=N`: tab stops every N columns.
- `-t LIST`: tab stops at these columns (`4,8,16`); past the last, a tab
  is one space.
- `-i`, `--initial`: only the tabs before a line's first non-blank.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    expand Makefile | less
    expand -t 4 code.c > code-spaces.c
    expand -i -t 2 notes.txt

## SEE ALSO

unexpand(1), column(1), fold(1)
