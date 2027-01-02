## DESCRIPTION

Split FILE (or standard input) into pieces named PREFIX (`x`) followed
by `aa`, `ab`, ... : 1000 lines each, unless an option says otherwise.
`cat x*` puts them back together.

## OPTIONS

- `-l LINES`, `--lines=LINES`, `-LINES`: LINES lines a piece.
- `-b SIZE`, `--bytes=SIZE`: SIZE bytes a piece (`10K`, `5M`: 1024s;
  `KB`, `MB`: 1000s).
- `-C SIZE`, `--line-bytes=SIZE`: as many whole lines as fit in SIZE
  bytes.
- `-n CHUNKS`, `--number=CHUNKS`: CHUNKS pieces of the same size;
  `l/N` with lines kept whole; `r/N` lines dealt round in turn; `K/N`
  (or `l/K/N`, `r/K/N`) only the Kth piece, to standard output.
- `-a LEN`, `--suffix-length=LEN`: suffixes of LEN letters (2).
- `-d`, `--numeric-suffixes[=FROM]`: suffixes `00`, `01`, ...
- `-x`, `--hex-suffixes[=FROM]`: hexadecimal suffixes.
- `--additional-suffix=SUFFIX`: add SUFFIX to each name (`.txt`).
- `-e`, `--elide-empty-files`: make no empty pieces.
- `-t SEP`, `--separator=SEP`: lines end with SEP (`\0`: NUL).
- `--verbose`: say each file made.

## EXIT STATUS

0 on success, 1 if FILE could not be read or a piece not written.

## EXAMPLES

    split -b 100M backup.tar backup.tar.
    split -l 500 -d --additional-suffix=.csv data.csv part-
    split -n l/4 log.txt
    cat backup.tar.* > backup.tar

## SEE ALSO

csplit(1), cat(1), head(1)
