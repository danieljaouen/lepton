## DESCRIPTION

Change the permission bits of each FILE. MODE is either:

- an octal number such as `755` or `0644` (`4755`: setuid, `1777`:
  sticky), or
- symbolic changes, separated by commas (`u+x,go-w`), each
  `[ugoa...][+-=][rwxXst]` or `[ugoa...][+-=][ugo]`: who (`u` owner,
  `g` group, `o` others, `a` all), an operation (`+` add, `-` remove,
  `=` set exactly) and the permissions (`r` read, `w` write, `x`
  execute, `X` execute for folders and files someone may execute
  already, `s` setuid or setgid, `t` sticky), or another class's
  (`g=u`). With no who, as `a`, but not the group's and others' write
  bits (as GNU's, with the usual umask): `chmod -w` takes away only the
  owner's.

To run a script by name it needs the execute bit: `chmod +x script.sh`.

## OPTIONS

- `-R`, `--recursive`: folders and everything in them (symbolic links
  are not followed).
- `-v`, `--verbose`: say what is done to each FILE; `-c`, `--changes`:
  only when it changes.
- `-f`, `--silent`, `--quiet`: don't say what couldn't be changed.
- `--reference=RFILE`: RFILE's mode.

## EXIT STATUS

0 on success, 1 if some FILE could not be changed.

## EXAMPLES

    chmod +x deploy.sh
    chmod 600 ~/.ssh/id_ed25519
    chmod -R go-rwx ~/private
    chmod u+rwX,go=rX -R ~/public_html

## SEE ALSO

chown(1), chgrp(1), ls(1), stat(1)
