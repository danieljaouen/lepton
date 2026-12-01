## DESCRIPTION

Read each FILE (or standard input), apply the commands in SCRIPT to each
line in turn, and print the result. Commands are separated by `;` or
newlines (a `;` inside an `s` command or a regex is part of it), and
several `-e` scripts are run as one. Each command may be preceded by an
address, and then applies only to the matching lines:

- `N`: line number N.
- `$`: the last line.
- `/REGEX/`: lines matching REGEX (`\cREGEXc`: with another delimiter c).
- `ADDR1,ADDR2`: a range: from a line ADDR1 selects through the next
  line ADDR2 selects, inclusive (`1,6`, `/start/,/end/`, `5,$`).
  ADDR2's regex is looked for from the line after the start; a line
  number at or before the start ends the range there. After a range
  ends, it starts again at the next line ADDR1 selects.
- `ADDR,+N`: a line ADDR selects and the N after it.
- `0,/REGEX/`: from the first line through the first line matching
  REGEX, even if that's line 1.
- `ADDR!`: the lines ADDR doesn't select (`3!d` keeps only line 3).

The commands are:

- `s/REGEX/REPLACEMENT/FLAGS`: replace the first match of REGEX. In
  REPLACEMENT, `&` is the whole match, `\1` ... `\9` are groups, `\n` a
  newline, `\t` a tab, and `\&` and `\\` a `&` and a backslash. Any
  character may stand in for `/` (`s|/usr|/opt|`); `\/` is a `/`.
  FLAGS: `g` replace every match, N (a number) only the Nth, `p` print
  the line if a replacement was made, `I` ignore case.
- `y/ABC/XYZ/`: change each character of ABC to the one at its place in
  XYZ.
- `a TEXT`: print TEXT after the line (even with `-n`). `i TEXT`: print
  it before the line. `c TEXT`: print it instead of the line (over a
  range, once, at its end). TEXT runs to the end of the line, `;` and
  all; a `\` at a line's end continues it on the next, and `a\` with
  TEXT on the next line works too, as in POSIX sed.
- `d`: delete the line (do not print it).
- `p`: print the line (again).
- `q`: print the line and stop.
- `n`: print the line (unless `-n`) and go on with the next one in its
  place; `N`: add the next line to this one, after a newline (`\n` in a
  regex). With no next line, both print the line and stop.
- `=`: print the line's number.
- `r FILE`: print FILE's contents after the line (as `a` does; nothing if
  it can't be read). FILE runs to the end of the line.
- `ADDR{ COMMANDS }`: run COMMANDS (any number, separated by `;` or
  newlines, blocks inside blocks too) only on the lines ADDR selects:
  `/^#/{s/#//;p}`, `2,4!{...}`.

Regular expressions are POSIX basic ones, as GNU sed's are: `\(...\)`,
`\{N,M\}`, `\|`, `\+` and `\?` are the operators, and `(`, `{`, `|`,
`+` and `?` match themselves. With `-E` (or `-r`) they're extended:
`(...)`, `{N,M}`, `|`, `+` and `?` are operators, as in `grep -E`. Either
way `[[:digit:]]`-style classes, `\<` and `\>` (word boundaries), and
`\d`, `\w`, `\s` and `\b` work.

## OPTIONS

- `-n`: print only what `p` and the `p` flag print.
- `-e SCRIPT`: a script (any number of them, run in order); then no
  SCRIPT operand.
- `-f FILE`: a script from FILE.
- `-i`: edit the FILEs in place instead of printing.
- `-E`, `-r`: extended regular expressions.

## EXAMPLES

    sed 's/colour/color/g' essay.txt
    sed -i 's/^#\s*//' config.toml
    sed -n '/error/p' build.log
    sed '1d;$d' table.txt
    sed -n '10,20p' log.txt
    sed '/^BEGIN/,/^END/d' notes.txt
    sed -n '/error/,+3p' build.log
    sed -E 's/([0-9]+)-([0-9]+)/\2-\1/' dates.txt
    sed -e 's/a/b/' -e '/^$/d' list.txt
    sed '$a the last line' notes.txt
    sed '/^server/i # added by setup' config.ini
    sed '/^\[db\]/,/^\[/{s/^port=.*/port=5432/}' config.ini
    sed '$!N;s/\n/ /' pairs.txt
    sed -n '$=' file.txt

## SEE ALSO

grep(1), awk(1), tr(1), le(1)
