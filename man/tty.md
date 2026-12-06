## DESCRIPTION

Print the name of the terminal connected to standard input, such as
`/dev/tty1` (an SSH login's: `/dev/pts/0`).

## EXIT STATUS

0 on a terminal, 1 (after printing `not a tty`) otherwise.

## SEE ALSO

stty(1), ps(1), who(1)
