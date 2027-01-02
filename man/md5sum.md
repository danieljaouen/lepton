## DESCRIPTION

Print the MD5 digest of each FILE (standard input's with no FILE, or
`-`) in hexadecimal, two spaces, then the name, in GNU coreutils'
format: the output can be compared with published checksums, and read
back with `-c`.

A 128-bit digest. MD5 is broken for security (anyone can make two files
with the same digest): use it only to check for accidental damage, or to
compare with an MD5 someone published.

## OPTIONS

- `-c`, `--check`: read lines such as this command prints (or
  BSD-style `MD5 (FILE) = DIGEST` lines, as `--tag` prints) from
  each FILE, and check the file each line names: `FILE: OK` or `FILE:
  FAILED`, then a warning counting what failed.
- `--quiet`: with `-c`, print only the failures.
- `--status`: with `-c`, print nothing: the exit status says.
- `--strict`: with `-c`, fail on lines that aren't checksums too.
- `-w`, `--warn`: with `-c`, say which lines aren't checksums.
- `--ignore-missing`: with `-c`, skip files that don't exist.
- `--tag`: print BSD-style lines: `MD5 (FILE) = DIGEST`.
- `-b`, `--binary`: mark the name with `*` (binary mode); `-t`,
  `--text`: a space (the default). The digest is the same either way.
- `-z`, `--zero`: end each line with a NUL instead of a newline.

## EXIT STATUS

0 on success; 1 if a FILE could not be read, or with `-c` if a
checksum didn't match, a listed file couldn't be read, or no line was
a checksum.

## EXAMPLES

    md5sum lepton.iso
    md5sum *.iso > SUMS
    md5sum -c SUMS
    printf hello | md5sum

## SEE ALSO

sha256sum(1), b2sum(1), cksum(1)
