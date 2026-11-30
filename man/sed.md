## DESCRIPTION

Read each FILE (or standard input), apply the commands in SCRIPT to each
line in turn, and print the result. Commands are separated by `;` or
newlines. Each command may be preceded by an address, and then applies
only to the matching lines:

- `N`: line number N.
- `$`: the last line.
- `/REGEX/`: lines matching REGEX.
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
  REPLACEMENT, `&` is the whole match and `\1` ... `\9` are groups. Any
  character may stand in for `/`. FLAGS: `g` replace every match, `p`
  print the line if a replacement was made, `I` ignore case.
- `d`: delete the line (do not print it).
- `p`: print the line (again).
- `q`: print the line and stop.

Regular expressions use the extended syntax: `(...)`, `|`, `+` and `?`
are operators, and `\d`, `\w`, `\s` and `\b` work.

## OPTIONS

- `-n`: print only what `p` and the `p` flag print.
- `-e SCRIPT`: give the script as an option.
- `-i`: edit the FILEs in place instead of printing.
- `-E`: accepted for compatibility (expressions are always extended).

## EXAMPLES

    sed 's/colour/color/g' essay.txt
    sed -i 's/^#\s*//' config.toml
    sed -n '/error/p' build.log
    sed '1d;$d' table.txt
    sed -n '10,20p' log.txt
    sed '/^BEGIN/,/^END/d' notes.txt
    sed -n '/error/,+3p' build.log

## SEE ALSO

grep(1), awk(1), tr(1), le(1)
