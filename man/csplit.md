## DESCRIPTION

Split FILE (`-` for standard input) into pieces at the lines PATTERNs
name, into files `xx00`, `xx01`, ... , printing each piece's size in
bytes. The last piece runs from the last split to the end.

PATTERNs:

- `N`: split before line N.
- `/REGEXP/[OFFSET]`: split before the next line matching REGEXP (OFFSET
  lines later with `+N`, earlier with `-N`).
- `%REGEXP%[OFFSET]`: skip to that line: what comes before is not kept.
- `{N}`: the pattern before, N more times; `{*}`: as many times as it
  matches.

When a pattern matches nothing, csplit fails and removes the pieces it
made (unless `-k`).

## OPTIONS

- `-f PREFIX`, `--prefix=PREFIX`: name the pieces PREFIX00... (`xx`).
- `-b FORMAT`, `--suffix-format=FORMAT`: suffixes by a printf format
  (`%02d`, `%03x.txt`).
- `-n DIGITS`, `--digits=DIGITS`: suffixes of DIGITS digits (2).
- `-k`, `--keep-files`: keep the pieces when something fails.
- `-s`, `-q`, `--quiet`, `--silent`: don't print the sizes.
- `-z`, `--elide-empty-files`: make no empty pieces.
- `--suppress-matched`: leave out the lines that matched.

## EXIT STATUS

0 on success, 1 if a pattern matched nothing or FILE could not be read.

## EXAMPLES

    csplit book.txt '/^Chapter/' '{*}'
    csplit -f part- -n 3 log.txt 1000 2000
    csplit -s mail.mbox '/^From /' '{*}'

## SEE ALSO

split(1), grep(1)
