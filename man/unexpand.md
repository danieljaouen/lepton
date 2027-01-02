## DESCRIPTION

Convert the spaces at the start of each line of FILE (or standard
input) to tabs, where they reach a tab stop: every 8 columns, unless
`-t` says. With `-a`, runs of two or more spaces anywhere are converted.
A single space is left alone.

## OPTIONS

- `-a`, `--all`: convert blanks all along the line.
- `--first-only`: only the leading ones (the default; overrides `-t`'s
  `-a`).
- `-t N`, `--tabs=N`, `-t LIST`: tab stops, as expand(1); `-t` also
  means `-a`.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    unexpand table.txt > table-tabs.txt
    unexpand -a -t 4 notes.txt

## SEE ALSO

expand(1)
