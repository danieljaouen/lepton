## DESCRIPTION

Convert each NUMBER (or the numbers of standard input, a line at a
time) to or from units people read: `1500` to `1.5K`, `1.5Mi` to
`1572864`. The first field of each line is converted, unless `--field`
says; the rest of the line is left as it is.

## OPTIONS

- `--from=UNIT`: read numbers with suffixes: `si` (K is 1000), `iec`
  (K is 1024), `iec-i` (Ki is 1024), `auto` (K is 1000, Ki 1024), or
  `none` (the default).
- `--to=UNIT`: print them so: `si`, `iec`, `iec-i` or `none`. Numbers
  under 10 keep one decimal (`1.5K`), as GNU's.
- `--round=METHOD`: `from-zero` (the default), `towards-zero`, `up`,
  `down` or `nearest`.
- `--format=FORMAT`: a printf-style `%f`, with a width, `-` (left),
  `0` (zeros), `'` (thousands separators) and `.PRECISION`.
- `--grouping`: thousands separators.
- `--padding=N`: pad to N columns (to the left when N is negative).
- `--suffix=SUFFIX`: add SUFFIX (and accept it on input).
- `--from-unit=N`, `--to-unit=N`: the size of the input's, the
  output's, unit (`--from-unit=512` for blocks).
- `--field=FIELDS`: which fields to convert: `2`, `1,3`, `2-4`, `-`
  for all.
- `-d X`, `--delimiter=X`: fields are separated by X, not blanks.
- `--header[=N]`: print the first N lines (1) as they are.
- `--invalid=MODE`: for what isn't a number: `abort` (the default),
  `fail` (go on, then fail), `warn` or `ignore`.
- `-z`, `--zero-terminated`: lines end with NUL, not newline.

## EXIT STATUS

0 on success; 2 if a number could not be converted (with `abort` or
`fail`); 1 for a mistake in the command.

## EXAMPLES

    numfmt --to=iec 1048576
    numfmt --from=iec 1.5G
    du -b * | numfmt --to=iec
    df | numfmt --header --field=2-4 --from-unit=1024 --to=si

## SEE ALSO

du(1), df(1), printf(1)
