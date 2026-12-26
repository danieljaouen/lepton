## DESCRIPTION

Lepton's firewall: while it is on, other machines can connect only to
the ports you allow, `22/tcp` (SSH) at first. Everything else they send
is dropped, unanswered, as if nothing were there. It is **off** until
you turn it on, as the `firewall` service:

    sudo svc enable --now firewall    # on now and at every boot
    sudo svc disable --now firewall   # off, and kept off

What always comes in, firewall on or not:

- answers to this machine's own connections (the web, DNS, NTP,
  `ssh`, a VPN);
- this machine's connections to itself (loopback: `localhost`,
  `127.0.0.1`, `::1`);
- ICMP and ICMPv6 (ping, and the messages IPv6 needs to find its
  router and neighbours);
- DHCP's answers, which give this machine its address;
- mDNS answers from this network, with which `print` finds printers
  (only those with an IP TTL of 255, which no router passes on).

Programs that listen only on loopback (PostgreSQL, CUPS, Tor, a Phoenix
app in development) can't be reached from other machines anyway. The
firewall is for those that listen on every address (`0.0.0.0`, `::`):
only the ones you allow can be reached.

It filters what comes in to this machine only: what goes out is never
stopped, and what passes through (Docker's containers, so ports that
`docker run -p` publishes) isn't filtered.

## COMMANDS

- `firewall`, `firewall status`: whether it is on, the ports allowed,
  and the ports programs listen on for other machines, with whether
  they are let in. Exits 3 when it is off.
- `allow PORT...`: allow these ports too, at once if it is on. A PORT is
  a number (`80`, TCP), a range (`6881-6889`), and `/udp` for UDP
  (`51413/udp`; `/tcp` may be written too). Root only.
- `deny PORT...`: stop allowing them. Connections already open stay
  open; new ones are turned away. Root only.
- `watch`: show what the firewall turns away as it comes, a line a
  packet (at most 20 a second), until Ctrl-C: the protocol, where it
  came from (address and port), the port it was for, and the interface.
  While it runs, the firewall logs those packets to the kernel's log
  (`dmesg`, prefixed `lepton-firewall:`); it stops when no one watches.
  Root only.
- `rules`: the rules, as `nft list ruleset` would show them.
- `server`: turn it on and keep it on until stopped: what the
  `firewall` service runs. Root only.

## FILES

- `/var/lib/lepton/firewall/allowed`: the ports allowed, one per line
  (`22/tcp`, `6881-6889/udp`); `#` starts a comment. Without it, 22/tcp.
- `/etc/lepton/services/firewall.service`: the service.

## NOTES

The rules are one nftables table, `inet lepton` (IPv4 and IPv6), whose
`input` chain drops what no rule accepts. Lepton writes it to the
kernel over netlink, as `nft` does, in one transaction: a change of
ports never leaves the firewall half made. The table belongs to the
`firewall server` process: when the service stops, however it stops,
the kernel removes it, and the firewall is off. Connections are
tracked from boot (a table of their own, `inet lepton-track`, that
decides nothing), so the firewall, once on, knows those already open.

A port that a program listens on is not opened by itself: allow it
(`sudo firewall allow 80 443` for a web server on the usual ports).

## EXAMPLES

    firewall
    sudo svc enable --now firewall
    sudo firewall allow 80 443
    sudo firewall allow 6881-6889 51820/udp
    sudo firewall deny 80
    sudo firewall watch
    firewall rules

## SEE ALSO

svc(1), ss(1), sshd(1), httpd(1), https://trylepton.app/docs/firewall.html
