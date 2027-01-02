## DESCRIPTION

Change the group of each FILE to GROUP (a name or a number). root may
give any file any group; anyone else only their own files, and only to
a group they are in (`groups` lists them). A symbolic link's target is
changed, not the link, unless `-h` (or `-R`, which changes the links
themselves and doesn't follow them).

## OPTIONS

- `-R`, `--recursive`: folders and everything in them.
- `-h`, `--no-dereference`: change symbolic links themselves.
- `-v`, `--verbose`: say what is done to each FILE; `-c`, `--changes`:
  only when it changes.
- `-f`, `--silent`, `--quiet`: don't say what couldn't be changed.
- `--reference=RFILE`: RFILE's group.

## EXIT STATUS

0 on success, 1 if a FILE could not be changed.

## EXAMPLES

    chgrp staff notes.txt
    sudo chgrp -R www-data /srv/site

## SEE ALSO

chown(1), chmod(1), groups(1), id(1)
