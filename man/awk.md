## DESCRIPTION

The awk language: PROGRAM is run on each line ("record") of each FILE,
or of standard input. A program is a list of rules,

    PATTERN { ACTION }

where a rule's ACTION runs for each record its PATTERN matches. With no
PATTERN it runs for every record; with no ACTION the record is printed.
`BEGIN { ... }` runs before the input is read, `END { ... }` after it.
This is POSIX awk, with a few gawk extras.

Each record is split into fields, `$1`, `$2`, ... (`$0` is the whole
record, `NF` the number of fields, so `$NF` is the last), on runs of
blanks or on FS (`-F`). Assigning to a field (or to NF) rebuilds `$0`,
joined with OFS.

## PATTERNS

- `EXPR`: true when not 0 or "": `$2 > 28`, `NR % 2`, `!seen[$0]++`.
- `/REGEX/`: the record matches the extended regular expression;
  `EXPR ~ /REGEX/` (or `!~`) tests any value: `$1 ~ /^b/`.
- Comparisons `== != < <= > >=`: as numbers when both sides are numbers
  (input that looks like one counts), else as strings.
- `&&`, `||`, `!` and parentheses combine them: `$3 == "nyc" && $2 > 28`.
- `PAT1, PAT2`: a range, from a record matching PAT1 to one matching PAT2.

## ACTIONS

Statements are separated by newlines or `;`:

- `print [EXPR, ...]`: the values separated by OFS, then ORS;
  `printf FORMAT, EXPR, ...` formats as C does (`%d %i %o %x %X %u %c
  %s %e %f %g %%`, with flags, width and precision; `*` takes them from
  the arguments). Both can write `> FILE`, `>> FILE` or `| COMMAND`
  (`"/dev/stderr"` is standard error).
- `if (C) S [else S]`, `while (C) S`, `do S while (C)`, `for (I; C; N)
  S`, `for (KEY in ARRAY) S`, `break`, `continue`, `{ ... }`.
- `next` (on to the next record), `nextfile`, `exit [STATUS]` (END still
  runs), `delete ARRAY[KEY]` or `delete ARRAY`.
- `function NAME(PARAMS) { ... return EXPR }`: arrays are passed by
  reference, other values by value; extra parameters are local variables.

## EXPRESSIONS

Numbers, "strings" (with `\n`, `\t`, `\"`, `\\` ...), variables
(uninitialized ones are 0 and ""), `ARRAY[KEY]` (associative;
`ARRAY[I, J]` joins with SUBSEP; `(KEY in ARRAY)` tests without making
one), concatenation by juxtaposition (`$1 "-" $2`), `+ - * / % ^`, `++`
and `--`, `= += -= *= /= %= ^=`, `C ? A : B`, and `$EXPR`.

## FUNCTIONS

`length([S])` (or of an array), `substr(S, M [, N])`, `index(S, T)`,
`split(S, ARRAY [, SEP])`, `sub(RE, REPL [, TARGET])` and `gsub(...)`
(`&` in REPL is the match), `match(S, RE)` (sets RSTART and RLENGTH),
`sprintf(FORMAT, ...)`, `tolower(S)`, `toupper(S)`, `int`, `sqrt`, `exp`,
`log`, `sin`, `cos`, `atan2`, `rand()`, `srand([SEED])`,
`system(COMMAND)`, `close(FILE_OR_COMMAND)`, `fflush()`.

`getline` reads the next record (`getline VAR` into VAR); `getline <
FILE` reads from a file, `COMMAND | getline` from a command's output.
Each returns 1, 0 at the end, or -1 for a file that can't be read.

## VARIABLES

`NR` (records so far), `FNR` (in this file), `NF`, `FILENAME`, `FS`
(input field separator: `" "` is runs of blanks, one other character is
itself, longer is a regex), `OFS` and `ORS` (output field and record
separators), `RS` (record separator: newline; `""` is paragraphs
separated by blank lines; one character; longer is a regex), `SUBSEP`,
`RSTART`, `RLENGTH`, `CONVFMT` and `OFMT` (`%.6g`), `ENVIRON`, `ARGC`
and `ARGV`.

## OPTIONS

- `-F SEP`: the field separator (FS); `\t` is a tab.
- `-v VAR=VALUE`: set VAR before BEGIN runs (repeatable).
- `-f FILE`: read the program from FILE (repeatable) instead of the
  first operand.

An operand `VAR=VALUE` among the FILEs sets VAR when awk gets to it.

## EXIT STATUS

0, or the STATUS given to `exit`; 2 for a syntax error, an error while
running, or a FILE that can't be read.

## EXAMPLES

    ps | awk '{ print $1, $NF }'
    awk -F : '$3 >= 1000 && $7 ~ /sh$/ { print $1 }' /etc/passwd
    awk '$2 > 28 || $3 == "nyc"' people.txt
    awk '{ total += $2 } END { printf "%d items, %.2f average\n", NR, total / NR }' sizes.txt
    awk '{ count[$1]++ } END { for (w in count) print count[w], w }' words.txt | sort -rn
    awk '!seen[$0]++' list.txt
    awk -v OFS=, '{ $1 = $1; print }' table.txt
    du -s * | awk '$1 > 1000 { print $2 }'

## SEE ALSO

cut(1), sed(1), grep(1), sort(1)
