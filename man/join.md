## DESCRIPTION

For each pair of lines of FILE1 and FILE2 with the same join field (the
first field, unless `-1`, `-2` or `-j` says otherwise), print the field,
then the other fields of the FILE1 line, then those of the FILE2 line.
Fields are separated by blanks, or by `-t CHAR`. Both files must be
sorted on the join field; either may be `-`.

## OPTIONS

- `-1 FIELD`, `-2 FIELD`: join on this field of FILE1, of FILE2.
- `-j FIELD`: join on this field of both.
- `-t CHAR`: fields are separated by CHAR (and printed with it).
- `-i`, `--ignore-case`: compare the join fields ignoring case.
- `-a 1` or `-a 2`: also print the lines of that file with no partner.
- `-v 1` or `-v 2`: print only the lines of that file with no partner.
- `-e EMPTY`: print EMPTY for missing fields (with `-o`).
- `-o FORMAT`: print these fields: a list of `FILE.FIELD` (`1.2,2.3`),
  `0` for the join field; `-o auto`: as many as each file's first line
  has.
- `--header`: the first lines are headers: joined as they are.
- `--check-order`, `--nocheck-order`: as comm(1).
- `-z`, `--zero-terminated`: lines end with NUL, not newline.

## EXIT STATUS

0 on success, 1 if a FILE could not be read or was not sorted.

## EXAMPLES

    join users.txt ages.txt
    join -t, -1 2 -2 1 orders.csv customers.csv
    join -a1 -e NONE -o 0,1.2,2.2 a b

## SEE ALSO

comm(1), paste(1), sort(1), awk(1)
