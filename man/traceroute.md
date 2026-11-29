## DESCRIPTION

Show the routers on the way to HOST, and how long each takes to answer.
Each hop's line has the router's name (its reverse DNS record) and
address, then the round-trip time of each probe, or `*` for one with no
answer:

```
traceroute to 8.8.8.8 (8.8.8.8), 30 hops max, 60 byte packets
 1  192.168.64.1 (192.168.64.1)  1.407 ms  1.406 ms  1.405 ms
 2  router.lan (192.168.12.1)  11.790 ms  *  11.778 ms
 ...
18  dns.google (8.8.8.8)  47.797 ms  45.521 ms  58.071 ms
```

It sends ICMP echo requests (as `traceroute -I` does) with a time to
live of 1, 2, 3...: the router where one runs out answers "time
exceeded", and HOST itself answers the echo. It stops at HOST, or after
MAX hops. No root is needed: the probes go through an unprivileged ICMP
socket, and the routers' answers come back on its error queue.

Stars are normal: many routers answer only so many probes a second, or
none at all (an ISP's IPv6 core behind an IPv4 translator, say, shows a
run of `* * *` hops before the host answers). A mark after a time says
why a host is unreachable: `!N` network, `!H` host, `!P` protocol, `!X`
forbidden by an administrator.

## OPTIONS

- `-n`: addresses only (no reverse DNS lookups).
- `-m MAX`: at most MAX hops (30).
- `-f FIRST`: start at hop FIRST (1).
- `-q QUERIES`: probes per hop (3).
- `-w SECONDS`: how long to wait for each hop's answers (3).
- `-I`: accepted (ICMP probes are what it sends anyway).

## EXIT STATUS

0 HOST answered; 1 it didn't, within MAX hops; 2 a usage problem, a
name not found, or no ICMP socket.

## EXAMPLES

```
traceroute trylepton.app
traceroute -n 8.8.8.8
traceroute -m 10 -q 1 github.com
```

## SEE ALSO

ping(1), dig(1), whois(1), ip(1)
