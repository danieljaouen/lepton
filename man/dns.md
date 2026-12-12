## DESCRIPTION

Show or choose the DNS servers the system asks. By default they are the
ones DHCP gives when a network comes up (Ethernet or Wi-Fi): usually
your router. `dns set` puts servers of your own in their place, for
every program: Lepton's own commands (`curl`, `ssh`, `git`, `ping`...)
through Erlang's resolver, and native programs (Firefox, nmap...),
`dig` and `nslookup` through `/etc/resolv.conf`. They are kept (in
`/var/lib/lepton/dns`) across reboots and reconnects, until `dns dhcp`
goes back to DHCP's. The search domain DHCP gives is kept either way.

While a VPN that names DNS servers is connected (vpn(1)), its servers
are used instead, through the tunnel; `vpn down` brings back these.

Names in `/etc/hosts` are looked up first, before any server.

Showing is for everyone; changing takes `sudo`.

## COMMANDS

- `dns`, `dns show`: the servers in use, and whether they are yours or
  DHCP's; the search domain.
- `set SERVER...`: use these servers (IPv4 or IPv6 addresses), in this
  order.
- `dhcp`: go back to the servers DHCP gives (`auto` and `reset` are the
  same).

## EXAMPLES

    dns
    sudo dns set 1.1.1.1 1.0.0.1
    sudo dns set 9.9.9.9 2620:fe::fe
    sudo dns dhcp

## SEE ALSO

dig(1), nslookup(1), dhclient(1), wifi(1), vpn(1)
