## DESCRIPTION

Print details of each FILE: its size, type, number of links,
permissions (octal and symbolic), inode number and modification time.
Symbolic links are described themselves, not their targets.

## OPTIONS

- `-c FORMAT`, `--format=FORMAT`: print FORMAT for each FILE instead,
  with `%s` (its size in bytes), `%n` (its name), `%a` and `%A`
  (permissions, octal and symbolic), `%f` (the raw mode, in
  hexadecimal), `%u` and `%U` (owner, number and name), `%g` and `%G`
  (group), `%F` (type), `%h` (links), `%i` (inode), `%X` (last read) and
  `%Y` (modified), in seconds since 1970, `%y` (modified, as a date) and
  `%%` (a `%`).
- `-L`, `--dereference`: describe what a symbolic link points to.

## EXAMPLES

    stat notes.txt
    stat -c %s lepton.iso
    stat -c "%a %U %n" *

## EXIT STATUS

0 on success, 1 if some FILE could not be found.

## SEE ALSO

ls(1), du(1), chmod(1)
