## DESCRIPTION

Print the lines of each FILE side by side: the first line of every
FILE, separated by tabs, then the second lines, and so on. A file that
runs out gives empty fields. With `-s`, each FILE's lines are joined on
one line instead. `-` is standard input; named more than once, it gives
its lines to each `-` in turn.

## OPTIONS

- `-d LIST`, `--delimiters=LIST`: separate the fields with the
  characters of LIST instead of tabs, one after another and round again
  (`\n` newline, `\t` tab, `\\` backslash, `\0` nothing).
- `-s`, `--serial`: one FILE at a time, all its lines on one line.
- `-z`, `--zero-terminated`: lines end with NUL, not newline.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    paste names.txt emails.txt
    paste -s -d, list.txt
    ls | paste - - -

## SEE ALSO

join(1), column(1), cut(1)
