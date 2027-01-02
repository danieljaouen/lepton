## DESCRIPTION

Run COMMAND every two seconds and show its output full screen, under a
header naming the interval and the command (with the host name and the
time on the right), until you press `q` or Ctrl-C; any other key runs
it again at once. COMMAND is run by the shell, so pipes work (quote
them). Long lines wrap, and what doesn't fit the screen is left out.

With `-d`, the characters that changed since the last run are shown in
reverse video, so a counter ticking or a line appearing stands out;
`-d=permanent` keeps everything that has changed since the first run
highlighted.

## OPTIONS

- `-n SECS`, `--interval=SECS`: run every SECS seconds; decimals are
  allowed (`-n 0.5`), down to a tenth of a second. `WATCH_INTERVAL`
  sets the default.
- `-d`, `--differences[=permanent]`: highlight what changed.
- `-t`, `--no-title`: no header.
- `-g`, `--chgexit`: stop when the output changes.
- `-q CYCLES`, `--equexit=CYCLES`: stop when the output stays the same
  CYCLES runs in a row.
- `-e`, `--errexit`: when COMMAND fails, stop and wait for a key; watch
  then exits with COMMAND's status.
- `-b`, `--beep`: beep when COMMAND fails.
- `-x`, `--exec`: run COMMAND and its arguments as they are, not
  through the shell (no quoting needed).
- `-c`, `--color`: keep COMMAND's colours (they are dropped otherwise,
  and with `-d`).
- `-w`, `--no-wrap`: cut long lines instead of wrapping them.
- `-p`, `--precise`: run every SECS seconds from the start of one run to
  the next, not from the end of one.

## EXIT STATUS

0 when stopped with `q`, or by `-g` or `-q`; with `-e`, COMMAND's
status; 1 for a mistake in the command, or when there is no terminal.

## EXAMPLES

    watch free -h
    watch -d -n 1 'cat /proc/loadavg'
    watch -n 5 'ls -l ~/Downloads | tail'
    watch -g -n 10 'ls ~/Downloads'
    watch -d=permanent -n 0.5 date

## SEE ALSO

top(1), sleep(1), timeout(1)
