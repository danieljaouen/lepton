## DESCRIPTION

Record a terminal session in FILE (`typescript` if none is named), as
util-linux's `script` does. It starts a shell, or runs COMMAND with
`-c`, on a terminal of its own, and everything the session shows is
written both on your screen and to the file as it comes, colours and
escape sequences included. End the session with `exit` or Ctrl-D.

Inside it, everything works as it does outside: Ctrl-C and Ctrl-Z,
full-screen programs (`le`, `top`, `less`), and resizing the window.
`tty` names the session's terminal, `/dev/pts/N`. Programs it leaves
running in the background end with it, as they do when a terminal
window closes.

The file starts with a line `Script started on DATE [TERM="..."
TTY="..." COLUMNS="..." LINES="..."]` (and `COMMAND="..."` with `-c`),
and ends with `Script done on DATE [COMMAND_EXIT_CODE="N"]`. Lines end
with a carriage return and a newline, as a terminal receives them: `cat`
the file on a terminal to see the session again.

When standard input isn't a terminal (a pipe, a file), it is typed into
the session, and a Ctrl-D at its end.

## OPTIONS

- `-c COMMAND`, `--command=COMMAND`: run COMMAND (a shell command line)
  rather than an interactive shell.
- `-a`, `--append`: add to the files rather than replace them.
- `-q`, `--quiet`: don't say when the session starts and ends.
- `-e`, `--return`: exit with the session's exit status.
- `-f`, `--flush`: accepted: the file is always written as output
  comes.
- `-O FILE`, `--log-out=FILE`: log the output to FILE (the same as
  naming FILE).
- `-I FILE`, `--log-in=FILE`: log what is typed to FILE, too.
- `-B FILE`, `--log-io=FILE`: log both to FILE.
- `-T FILE`, `--log-timing=FILE`: write timing to FILE, for
  `scriptreplay` to play the session back: a line `SECONDS BYTES` for
  each piece of output, how long after the one before it came and how
  long it is. `-t` (or `-tFILE`, `--timing[=FILE]`) writes it to
  standard error, or FILE.
- `-m FORMAT`, `--logging-format=FORMAT`: the timing's format: `classic`
  (the lines above) or `advanced`, whose lines start with `O` for output
  or `I` for input. It is `advanced` when input is logged too (`-I`,
  `-B`), so that the timing says which is which; `classic` otherwise.

## EXIT STATUS

0, or with `-e` the session's status (COMMAND's, or what the shell
exited with). 1 if a file couldn't be written, or for a mistake in the
command.

## EXAMPLES

    script                              # record until exit, in ./typescript
    script -a ~/notes/session.log
    script -q -c 'mix test' test-run.log
    script -e -c './deploy.sh' deploy.log || echo failed
    script -T timing.log session.log
    scriptreplay timing.log session.log

## SEE ALSO

scriptreplay(1), tmux(1), tee(1), less(1)
