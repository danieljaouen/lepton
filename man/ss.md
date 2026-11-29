## DESCRIPTION

List the sockets on this machine, as iproute2's ss: TCP, UDP, Unix and
raw ones, what each is bound to and connected to, its state and queues,
and (with `-p`) which process holds it. `netstat` is the same command.

By default, connected sockets are shown (not listening ones), of every
kind: TCP, UDP and Unix. `ss -tulnp` is the usual question, "what is
listening, and who": listening TCP and UDP sockets, ports as numbers,
with their processes.

Processes are the ones `ps` shows, by their Lepton PIDs: Lepton's own
services (sshd, httpd, ...) by the Lepton process or service that owns
the socket, and a native program (Firefox, a daemon) by the Lepton
process that started it, else by its own PID. Only root sees every
process's sockets: run it with `sudo`.

## OPTIONS

- `-t`, `--tcp`; `-u`, `--udp`; `-x`, `--unix`; `-w`, `--raw`: these
  kinds (several may be given).
- `-l`, `--listening`: just listening sockets (and unconnected UDP
  ones); `-a`, `--all`: all of them.
- `-n`, `--numeric`: ports as numbers, not names (`ssh`, `https`).
- `-p`, `--processes`: the process holding each socket.
- `-4`, `-6`: IPv4 or IPv6 only.
- `-e`, `--extended`: the owner's uid and the socket's inode.
- `-s`, `--summary`: how many sockets of each kind and state.
- `-H`, `--no-header`: leave out the header line.

## FILTERS

After the options: `state STATE` (`established`, `listening`,
`time-wait`, `syn-sent`, `close-wait`, `connected`, `all`, ...),
`exclude STATE`, `sport = :PORT` and `dport = :PORT`.

## EXAMPLES

    ss -tulnp
    ss -tnp
    ss -ta state established
    ss -tln sport = :22
    sudo ss -tulnp
    ss -s

## SEE ALSO

ip(1), nc(1), ps(1), https://trylepton.app/docs/networking.html
