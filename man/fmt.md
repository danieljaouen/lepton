## DESCRIPTION

Refill the paragraphs of each FILE (or standard input): join their
lines and break them again into lines of at most WIDTH columns, 75
unless `-w` says. Paragraphs are separated by blank lines or by a change
of indentation, which is kept; words stay whole, and a sentence's end
(`.`, `?` or `!` before two spaces or the line's end) is followed by two
spaces, as GNU fmt does.

## OPTIONS

- `-w WIDTH`, `--width=WIDTH`, `-WIDTH`: the longest line.
- `-s`, `--split-only`: split long lines, but don't join short ones.
- `-u`, `--uniform-spacing`: one space between words, two after
  sentences.
- `-c`, `--crown-margin`, `-t`, `--tagged-paragraph`: a paragraph's
  first line may be indented differently; the rest follow the second.
- `-p PREFIX`, `--prefix=PREFIX`: fill only the lines starting with
  PREFIX (`> ` in mail, `# ` in a script), keeping it on each line;
  others are printed as they are.
- `-g GOAL`: accepted, for GNU's goal width.

## EXIT STATUS

0 on success, 1 if a FILE could not be read.

## EXAMPLES

    fmt -w 60 draft.txt
    fmt -p '# ' setup.sh
    fmt -s notes.txt

## SEE ALSO

fold(1), pr(1), column(1)
