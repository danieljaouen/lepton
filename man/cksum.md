## DESCRIPTION

Print the POSIX CRC checksum of each FILE (standard input's with no
FILE), its size in bytes, and its name: the checksum POSIX specifies,
the same on every Unix. With `-a`, print another algorithm's digest
instead, as GNU coreutils' cksum does: it stands for all the `*sum`
commands.

## OPTIONS

- `-a ALGORITHM`, `--algorithm=ALGORITHM`: `crc` (the default),
  `crc32b` (zlib's CRC-32, as gzip and zip use), `sysv` and `bsd` (as
  sum(1)), or a digest: `md5`, `sha1`, `sha224`, `sha256`, `sha384`,
  `sha512`, `blake2b`.
- `-l BITS`, `--length=BITS`: with `-a blake2b`, the digest's length.
- `--untagged`: a digest in `*sum` format (`DIGEST  FILE`), not BSD
  style (`SHA256 (FILE) = DIGEST`, the default with `-a`).
- `--base64`: a digest in base64, not hexadecimal; `--raw`: as bytes.
- `-c`, `--check`: check a list of digests, as sha256sum(1) `-c` does
  (with `--quiet`, `--status`, `--strict`, `-w` and `--ignore-missing`).

## EXIT STATUS

0 on success, 1 if a FILE could not be read or a check failed.

## EXAMPLES

    cksum lepton.iso
    cksum -a sha256 lepton.iso
    cksum -a crc32b notes.txt

## SEE ALSO

sum(1), sha256sum(1), b2sum(1), md5sum(1)
