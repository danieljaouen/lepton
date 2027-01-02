## DESCRIPTION

Lay text out in columns, as util-linux's `column` does. The input is
each FILE in turn, or standard input.

Without `-t`, each line is one entry (empty lines are skipped), and the
entries fill as many columns as fit in the width, down each column
first, aligned with tabs. This is how `ls` lays out names.

With `-t` (table mode), each line is a row and is split into cells at
whitespace (spaces and tabs; several count as one), or at any of the
characters `-s` gives (each one a boundary, so `a,,b` is three cells, the
middle one empty). Each column is as wide as its widest cell, and
columns are joined with two spaces. Wide characters count as two.

## OPTIONS

- `-t`, `--table`: make a table.
- `-s SEP`, `--separator=SEP`: split cells at any of SEP's characters
  (`\t` is a tab).
- `-o STR`, `--output-separator=STR`: join columns with STR (two spaces
  by default).
- `-N NAMES`, `--table-columns=NAMES`: name the columns (comma
  separated). The names make a header line, and let the options below
  name a column as well as number it (from 1).
- `-d`, `--table-noheadings`: leave the header line out.
- `-R COLS`, `--table-right=COLS`: align these columns to the right.
- `-H COLS`, `--table-hide=COLS`: leave these columns out.
- `-O COLS`, `--table-order=COLS`: put these columns first, in this
  order.
- `-l N`, `--table-columns-limit=N`: split into N columns at most. The
  last one takes the rest of the line, as it was.
- `-L`, `--keep-empty-lines`: keep empty lines (as empty rows) in a
  table.
- `-J`, `--json`: write the table as JSON, one object for each row with
  the column names (lowercase) as keys and `null` for empty cells.
  Needs `-N`. `-n NAME` (`--table-name`) names the list (`table` by
  default).
- `-x`, `--fillrows`: without `-t`, fill across each row first.
- `-c WIDTH`, `--output-width=WIDTH`: the width to fill, without `-t`.
  By default `$COLUMNS`, the terminal's width, or 80.

## EXIT STATUS

0 on success; 1 for an unreadable FILE or a mistake in the command.

## EXAMPLES

    ls /bin | column -c 100
    mount | column -t
    column -t -s : /etc/passwd
    column -t -s : -N user,pw,uid,gid,name,home,shell -H pw,gid /etc/passwd
    df -h | column -t -R 2,3,4,5
    printf 'a 1\nb 2\n' | column -J -N name,count

## SEE ALSO

awk(1), cut(1), sort(1)
