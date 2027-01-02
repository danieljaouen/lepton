## DESCRIPTION

Print a permuted index of each FILE (or standard input): every word of
the text once, with what comes before it on the left and the word and
what follows on the right, sorted by the word. It shows each word in its
context, as the index at the back of a book.

## OPTIONS

- `-f`, `--ignore-case`: sort ignoring case.
- `-A`, `--auto-reference`: begin each line with `FILE:LINE`, where the
  word is.
- `-R`, `--right-side-refs`: put the references at the right.
- `-w WIDTH`, `--width=WIDTH`: the line width (72).
- `-g GAP`, `--gap-size=GAP`: the space between the fields (3).
- `-i FILE`, `--ignore-file=FILE`: leave out the words in FILE.
- `-o FILE`, `--only-file=FILE`: only the words in FILE.
- `-W REGEXP`, `--word-regexp=REGEXP`: what a word is (letters and
  digits).

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    ptx notes.txt | less
    ptx -A -i common-words.txt *.txt

## SEE ALSO

grep(1), sort(1)
