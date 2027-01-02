## DESCRIPTION

Print the SHA-1 digest of each FILE (standard input's with no FILE, or
`-`) in hexadecimal, two spaces, then the name, in GNU coreutils'
format: the output can be compared with published checksums, and read
back with `-c`.

A 160-bit digest. SHA-1 is broken for security too (collisions have been
made): prefer sha256sum.

## OPTIONS

- `-c`, `--check`: read lines such as this command prints (or
  BSD-style `SHA1 (FILE) = DIGEST` lines, as `--tag` prints) from
  each FILE, and check the file each line names: `FILE: OK` or `FILE:
  FAILED`, then a warning counting what failed.
- `--quiet`: with `-c`, print only the failures.
- `--status`: with `-c`, print nothing: the exit status says.
- `--strict`: with `-c`, fail on lines that aren't checksums too.
- `-w`, `--warn`: with `-c`, say which lines aren't checksums.
- `--ignore-missing`: with `-c`, skip files that don't exist.
- `--tag`: print BSD-style lines: `SHA1 (FILE) = DIGEST`.
- `-b`, `--binary`: mark the name with `*` (binary mode); `-t`,
  `--text`: a space (the default). The digest is the same either way.
- `-z`, `--zero`: end each line with a NUL instead of a newline.

## EXIT STATUS

0 on success; 1 if a FILE could not be read, or with `-c` if a
checksum didn't match, a listed file couldn't be read, or no line was
a checksum.

## EXAMPLES

    sha1sum lepton.iso
    sha1sum *.iso > SUMS
    sha1sum -c SUMS
    printf hello | sha1sum

## SEE ALSO

sha256sum(1), md5sum(1), cksum(1)
