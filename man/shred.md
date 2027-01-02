## DESCRIPTION

Overwrite each FILE with random data, 3 times unless `-n` says, so what
it held is harder to recover, then with zeros with `-z` (to hide the
shredding), and remove it with `-u`.

Shredding helps on a plain disk. It doesn't on a solid-state drive or a
copy-on-write file system, which write elsewhere than where the file
was, nor for copies a backup or an editor kept: there, encrypt the disk
(Lepton's home is encrypted) and delete the file.

## OPTIONS

- `-n N`, `--iterations=N`: overwrite N times.
- `-z`, `--zero`: a last pass of zeros.
- `-u`, `--remove`: remove the file afterwards (renamed to zeros first,
  to hide its name).
- `-v`, `--verbose`: say each pass.
- `-f`, `--force`: make the file writable first if need be.
- `-s SIZE`, `--size=SIZE`: overwrite only SIZE bytes.
- `-x`, `--exact`: don't round the size up to a whole 4 KiB block.

## EXIT STATUS

0 on success, 1 if a FILE could not be overwritten.

## EXAMPLES

    shred -u secret.txt
    shred -v -n 1 -z old-key.pem

## SEE ALSO

rm(1), truncate(1)
