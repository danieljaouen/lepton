## DESCRIPTION

List Lepton's processes: every program and shell running in Lepton,
with its process ID (PID), parent's PID (PPID), controlling terminal
(TTY), state (STAT: `S` running or sleeping, `T` stopped), the time
since it started, and its command line.

Lepton's processes are Erlang processes inside one virtual machine, so
they are not the Linux kernel's processes. Those, such as Firefox,
daemons and kernel threads, are listed too with `-e`, with their PIDs
(and parents') prefixed by `k`, their state (`S` sleeping, `R`
running, `T` stopped, `Z` exited) and their command line (a kernel
thread's name in brackets). `kill kPID` signals them.

A service shows as two processes: `svc NAME`, the service itself (which
`svc` watches and restarts), and its command running under it, such as
`svc cron` and `crond`.

## OPTIONS

- `-e`, `-A`, or BSD style with `x` (`aux`, `auxw`, `ax`): also list
  the Linux processes.
- `-f`: accepted for compatibility.

## EXAMPLES

    ps
    ps aux | grep firefox       # k1058   k1 ?  S  - /.../firefox

## SEE ALSO

top(1), kill(1), pgrep(1), lsof(1), jobs(1)
