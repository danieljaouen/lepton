## DESCRIPTION

Write a random permutation of the input, one item a line, as GNU
coreutils' `shuf` does. The input is FILE's lines (standard input's
without FILE, or with `-`), the ARGs with `-e`, or the numbers from LO to
HI with `-i`.

## OPTIONS

- `-e`, `--echo`: shuffle the ARGs given on the command line.
- `-i LO-HI`, `--input-range=LO-HI`: shuffle the whole numbers LO to HI.
- `-n COUNT`, `--head-count=COUNT`: write at most COUNT items. They are
  chosen without shuffling everything, so `shuf -i 1-1000000000 -n 5` is
  quick.
- `-r`, `--repeat`: pick with replacement, so an item may come more than
  once: COUNT times with `-n`, and forever without it (end it with
  `head`, or Ctrl-C).
- `-o FILE`, `--output=FILE`: write to FILE, which may be the input
  file: it is written once everything is read.
- `-z`, `--zero-terminated`: items end with a NUL byte, not a newline.
- `--random-source=FILE`: take the randomness from FILE's first bytes,
  so the same FILE gives the same order every time.

## EXIT STATUS

0 on success; 1 for an unreadable FILE or a mistake in the command
(`-e` with `-i`, a bad range or count, an extra operand).

## EXAMPLES

    shuf playlist.txt | head -20
    shuf -n 1 quotes.txt
    shuf -e red green blue
    shuf -i 1-6 -n 1                      # roll a die
    shuf -r -n 10 -i 1-6                  # ten rolls
    ls *.jpg | shuf -n 5
    shuf -o words.txt words.txt

## SEE ALSO

sort(1), head(1), seq(1)
