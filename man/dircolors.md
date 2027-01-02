## DESCRIPTION

Print the shell commands that set `LS_COLORS`, the colours ls(1) gives
folders, links, executables and file types, from a database: FILE, or
the built-in one. Put it in your shell's start-up file:

    eval "$(dircolors ~/.dircolors)"

The database has a line per type, `DIR 01;34` (`DIR`, `LINK`, `EXEC`,
`FIFO`, `SOCK`, `BLK`, `CHR`, `ORPHAN`, `SETUID`, `STICKY`...), or per
file name ending, `.tar 01;31`, with ANSI colour codes. `TERM` lines
(`TERM xterm*`) make what follows apply only to those terminals.

When `LS_COLORS` is set, ls uses it; otherwise it uses `LSCOLORS`, in
BSD's format.

## OPTIONS

- `-b`, `--sh`, `--bourne-shell`: commands for lsh, sh and zsh (the
  default).
- `-c`, `--csh`, `--c-shell`: for csh.
- `-p`, `--print-database`: print the built-in database, to start one of
  your own from.
- `--print-ls-colors`: each setting in its own colour.

## EXIT STATUS

0 on success, 1 if FILE could not be read.

## EXAMPLES

    dircolors -p > ~/.dircolors
    eval "$(dircolors ~/.dircolors)"
    dircolors --print-ls-colors | less -R

## SEE ALSO

ls(1)
