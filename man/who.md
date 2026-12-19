## DESCRIPTION

Show who is logged in: one line per login session, at a console or over
SSH, with the user's name, the terminal (`ttyAMA0` or `tty1` for a
console, `pts/N` for an SSH login), when they logged in, and, for SSH,
the address they came from.

A session is a login shell: it lasts until it exits (`exit`, Ctrl-D) or
its connection closes. Shells inside `tmux` belong to the login that
started them, and aren't listed on their own.

## OPTIONS

- `-H`: print a heading line first.
- `-q`: only the names, on one line, then the count (`# users=2`).
- `-b`: also the time the system booted.
- `-m`, `am i`: only your own session: the one on this terminal, or the
  login a `tmux` pane descends from.

## EXAMPLES

    who
    who -H
    who am i
    who -q

## SEE ALSO

whoami(1), uptime(1), tty(1), sshd(1), https://trylepton.app/docs/ssh-server.html
