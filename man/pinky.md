## DESCRIPTION

A lightweight finger: who is logged in, a line each, with their full
name, their terminal, when they logged in, and where from (an SSH
address); USERs only, if named. With `-l`, each USER's details instead:
full name, home, shell, and their `~/.project` and `~/.plan` files.

## OPTIONS

- `-f`: no heading line.
- `-w`: no full names; `-i`: no full names nor where from; `-q`: no
  full names, idle time nor where from.
- `-s`: the short format (the default).
- `-l`: the long format, for the USERs named.
- `-b`: with `-l`, no home folder and shell; `-h`: no project file;
  `-p`: no plan file.

## EXAMPLES

    pinky
    pinky -l alice

## SEE ALSO

who(1), users(1), id(1)
