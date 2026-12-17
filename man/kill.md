## DESCRIPTION

Send a signal to each process PID, as shown by `ps`. The default
signal, TERM, ends the process. To act on a job of this shell, use
`fg`, `bg` or `jobs` and `ps` to find its PID.

You may signal your own Lepton processes, and those on your own
terminal (a `sudo` command of yours); root may signal any.

A Linux process (a program such as Firefox, a daemon) is `kPID`, as
`ps -e` lists it. You may signal your own; root may signal any, except
Lepton itself (its virtual machine and helpers) and kernel threads.

## OPTIONS

- `-TERM`, `-15`: end the process (the default). Any signal not listed
  here is treated as TERM, so `-HUP` and `-INT` also end it.
- `-KILL`, `-9`: end the process immediately.
- `-STOP`, `-TSTP`: pause the process.
- `-CONT`: resume a paused process.
- `-l`: list the signal names.

PID 1 (init) cannot be signalled, nor can k1.

## EXIT STATUS

0 if every signal was sent, 1 otherwise.

## EXAMPLES

    kill 142
    kill -STOP 142; kill -CONT 142
    kill -9 142
    sudo kill k289              # a daemon, as ps -e lists it

## SEE ALSO

ps(1), pkill(1), pgrep(1), lsof(1), jobs(1), fg(1)
