## DESCRIPTION

Run COMMAND with its ARGs, and stop it if it is still running after
DURATION, as GNU coreutils' `timeout` does. When the time is up,
COMMAND gets the TERM signal (or the one `-s` names), and so does
everything it started: a pipeline, a script's commands, a native
program. A command that catches TERM (a script's `trap`) may carry on;
`-k` sends KILL a while later, which can't be caught.

DURATION is a number of seconds, with decimals if you like (`0.5`), or
ends in `s`, `m`, `h` or `d` for seconds, minutes, hours or days. `0`
means no limit.

If `timeout` itself is stopped (Ctrl-C, `kill`), COMMAND stops with
it.

## OPTIONS

- `-s SIGNAL`, `--signal=SIGNAL`: the signal to send: `TERM` (the
  default), `HUP`, `INT` or `KILL`, with or without `SIG`, or their
  numbers (15, 1, 2, 9).
- `-k DURATION`, `--kill-after=DURATION`: if COMMAND still runs DURATION
  after the signal, send KILL.
- `--preserve-status`: exit with COMMAND's status even when the time ran
  out (143 for TERM, 137 for KILL) rather than 124.
- `-v`, `--verbose`: say on standard error when a signal is sent.
- `--foreground`: accepted, for scripts written for GNU's timeout.
  COMMAND may always read the terminal here.

Options go before DURATION; what follows it belongs to COMMAND.

## EXIT STATUS

124 if the time ran out (unless `--preserve-status`); 137 if COMMAND
had to be killed with KILL; 125 if `timeout` itself failed (a bad
option, duration or signal); 126 if COMMAND couldn't run, 127 if it
wasn't found. Otherwise COMMAND's own status.

## EXAMPLES

    timeout 10 ping example.com
    timeout 5m mix test || echo "too slow, or failed"
    timeout -k 5 30 ./server.sh
    timeout -s INT 2h rsync -a ~/Photos /media/BACKUP

## SEE ALSO

time(1), watch(1), kill(1), sleep(1)
