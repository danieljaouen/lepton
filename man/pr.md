## DESCRIPTION

Paginate each FILE (or standard input) for printing: pages of 66 lines,
each with a header (the date, the file's name and the page number)
between blank lines, and blank lines at the bottom. Text can be laid out
in columns, numbered, double-spaced, or several files printed side by
side.

## OPTIONS

- `-COLUMNS`, `--columns=COLUMNS`: this many columns, filled down each
  one in turn.
- `-a`, `--across`: fill the columns across, a row at a time.
- `-m`, `--merge`: each FILE in a column of its own.
- `-d`, `--double-space`: a blank line after each line.
- `-n[SEP[DIGITS]]`, `--number-lines`: number the lines (5 digits, then
  a tab, unless SEP and DIGITS say).
- `-h HEADER`, `--header=HEADER`: this in the header instead of the
  file's name.
- `-l LINES`, `--length=LINES`: the page length (10 or fewer: no header
  nor trailer).
- `-w WIDTH`, `--width=WIDTH`: the page width for columns (72).
- `-o INDENT`, `--indent=INDENT`: indent each line.
- `-s[SEP]`, `--separator`: separate columns with SEP (a tab), not
  padding.
- `-t`, `--omit-header`, `-T`: no header, trailer nor page breaks.
- `-F`, `-f`, `--form-feed`: end pages with a form feed.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    pr notes.txt | lp
    pr -3 -t -w 80 words.txt
    pr -m -t left.txt right.txt
    pr -n -h "Chapter 1" ch1.txt

## SEE ALSO

lp(1), column(1), fmt(1)
