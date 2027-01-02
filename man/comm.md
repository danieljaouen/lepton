## DESCRIPTION

Compare two sorted files line by line and print three columns: lines
only in FILE1, lines only in FILE2 (after one tab), and lines in both
(after two). `-1`, `-2` and `-3` leave columns out, so `comm -12 a b`
prints only the lines the two have in common. Either FILE may be `-`.

Both files must be sorted (`sort`); comm says so, and fails, when one
isn't.

## OPTIONS

- `-1`, `-2`, `-3`: leave out column 1, 2 or 3.
- `--output-delimiter=STR`: separate the columns with STR, not a tab.
- `--total`: end with a line counting each column.
- `--check-order`, `--nocheck-order`: fail on unsorted input as soon as
  it is seen, or don't check at all (the default: say so at the end).
- `-z`, `--zero-terminated`: lines end with NUL, not newline.

## EXIT STATUS

0 on success, 1 if a FILE could not be read or was not sorted.

## EXAMPLES

    sort a.txt > a.s; sort b.txt > b.s; comm -12 a.s b.s
    comm -23 old.txt new.txt
    comm --total -3 a b

## SEE ALSO

join(1), diff(1), sort(1), uniq(1)
