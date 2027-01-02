## DESCRIPTION

Print the BLAKE2b digest of each FILE (standard input's with no FILE,
or `-`) in hexadecimal, two spaces, then the name, as GNU coreutils'
b2sum: 512 bits unless `-l` asks for fewer. BLAKE2b is as strong as
SHA-3 and faster than SHA-256 in software.

## OPTIONS

- `-l BITS`, `--length=BITS`: a digest of BITS bits, a multiple of 8
  up to 512. A shorter BLAKE2b is a different hash, not the long one
  cut short (`--tag` names it: `BLAKE2b-256`).
- `-c`, `--check`: read lines such as this command prints (or
  BSD-style `BLAKE2b (FILE) = DIGEST` lines, as `--tag` prints) from
  each FILE, and check the file each line names: `FILE: OK` or `FILE:
  FAILED`, then a warning counting what failed.
- `--quiet`: with `-c`, print only the failures.
- `--status`: with `-c`, print nothing: the exit status says.
- `--strict`: with `-c`, fail on lines that aren't checksums too.
- `-w`, `--warn`: with `-c`, say which lines aren't checksums.
- `--ignore-missing`: with `-c`, skip files that don't exist.
- `--tag`: print BSD-style lines: `BLAKE2b (FILE) = DIGEST`.
- `-b`, `--binary`: mark the name with `*` (binary mode); `-t`,
  `--text`: a space (the default). The digest is the same either way.
- `-z`, `--zero`: end each line with a NUL instead of a newline.

## EXIT STATUS

0 on success; 1 if a FILE could not be read, or with `-c` if a
checksum didn't match, a listed file couldn't be read, or no line was
a checksum.

## EXAMPLES

    b2sum lepton.iso
    b2sum -l 256 notes.txt
    b2sum *.iso > B2SUMS; b2sum -c B2SUMS

## SEE ALSO

sha256sum(1), cksum(1)
