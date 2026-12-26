---
title: Firewall
order: 5
section: network
summary: Let other machines connect only to the ports you choose, SSH at first, with Lepton's firewall.
---

# Firewall

While the firewall is on, other machines can connect only to the ports
you allow: port 22, SSH, at first. Anything else they send is dropped
without an answer, as if nothing were there. Your own connections out
(the web, `ssh`, `git`, updates) work as before. The firewall is off
until you turn it on.

```sh
firewall                          # on or off, the ports allowed, what listens
sudo svc enable --now firewall    # turn it on, now and at every boot
sudo firewall allow 80 443        # let other machines reach a web server too
sudo firewall deny 80             # ... and no longer
sudo firewall watch               # what it turns away, as it comes
sudo svc disable --now firewall   # turn it off
```

## Do you need one?

A program can listen on two kinds of address:

- **Loopback** (`127.0.0.1`, `::1`, the name `localhost`): only this
  machine can connect. `[::1]` is IPv6's `127.0.0.1`. PostgreSQL, CUPS,
  Tor and a Phoenix app in development listen there, so other machines
  can't reach them, with or without a firewall.
- **Every address** (`0.0.0.0`, and IPv6's `::`): any machine that can
  reach this one can connect. Lepton's SSH server and `httpd` listen
  this way.

`firewall` lists the programs that listen on every address. The same
list comes from `sudo ss -tulnp`, in its Local Address column.

How exposed those programs are depends on the network:

- **Behind a home router**, other machines on the internet reach only
  the ports you forward on the router. IPv6 has no such translation,
  though: unless the router turns incoming IPv6 away, which most do,
  every port that listens on `::` can be reached.
- **On a server with a public address** (a VPS, a cloud machine), every
  port that listens on every address can be reached from anywhere.
  Lepton's firewall, or your provider's, then lets in only what you
  choose.

The firewall also keeps you safe from a program you start that
listens on every address without you meaning it to.

## Turning it on

```sh
sudo svc enable --now firewall
firewall
```

```
Firewall: on. Other machines can connect only to the ports allowed.
  service:  firewall, active, starts at boot
  allowed:  22/tcp
  always:   answers to this machine's own connections, itself (loopback), ICMP (ping), DHCP, mDNS answers
Listening for other machines:
  22/tcp      sshd        let in
  80/tcp      httpd       turned away (sudo firewall allow 80 lets them in)
```

Before you turn it on, `firewall` shows the same list. It says which
ports would be turned away, so you can allow them first. SSH sessions
that are open stay open when it comes on.

## Allowing ports

A port is a number, which means TCP, or a range. Add `/udp` for UDP:

```sh
sudo firewall allow 80 443                     # a web server (httpd -p 80 -s 443)
sudo firewall allow 2222                       # sshd on another port
sudo firewall allow 6881-6889                  # torrents: other people connecting to you
sudo firewall allow 51820/udp                  # a WireGuard server
sudo firewall deny 22                          # no more SSH from other machines
firewall rules                                 # the rules, as nft shows them
```

A change takes effect at once, with no moment when the firewall is off.
It is kept in `/var/lib/lepton/firewall/allowed`, one port per line, so it
persists after a restart on an installed system. Connections already open
stay open after a `deny`.

## Seeing what is turned away

If something stops working while the firewall is on, watch what it
turns away while you try again:

```sh
sudo firewall watch
```

```
What the firewall turns away, as it comes (at most 20 packets a second); Ctrl-C to stop:
20:41:03  TCP from 203.0.113.9 port 51234 to port 8080 (wlan0)
20:41:05  UDP from 192.168.1.40 port 40000 to port 51413 (wlan0)
```

Each line is a packet: where it came from, the port on this machine it
was for, and the network interface. To let such packets in, allow the
port (`sudo firewall allow 8080`). Other computers' broadcasts to the
whole network show up too, and are harmless to turn away: Dropbox's LAN
Sync on port 17500, for one. On the internet, so do strangers' scans:
they are what a firewall is for. The firewall logs only
while you watch, so the system log doesn't fill up.

## What always comes in

Some traffic is always let in, as every desktop firewall lets it in:

- answers to this machine's own connections: web pages, DNS, NTP, a
  [VPN](vpn.html), `ssh` to other machines;
- this machine's connections to itself (loopback);
- ICMP and ICMPv6 (ping; IPv6 needs ICMPv6 to find its router and
  neighbours);
- the DHCP server's answers, which give this machine its address;
- mDNS answers from your own network, with which
  [printing](printing.html) finds printers. Only answers that no
  router has passed on are let in.

## Docker

The firewall filters what comes to this machine. Docker's containers
sit behind it, and Docker forwards the ports it publishes to them, so
`docker run -p 8080:80` stays open to other machines while the firewall
is on, as with other Linux firewalls. To publish a port to this machine
only, give the loopback address: `docker run -p 127.0.0.1:8080:80
nginx`. See [Docker](docker.html).

## How it works

The rules are an nftables table, `inet lepton`, for IPv4 and IPv6.
Lepton writes it to the kernel itself, as `nft` would, in one
transaction. Its `input` chain drops what no rule accepts. The table
belongs to the `firewall` service: when the service stops, however it
stops, the kernel removes the table, and the firewall is off.

The kernel keeps track of connections from boot, whether the firewall is
on or not, so that a firewall turned on later knows the connections
already open and lets in what comes back on them.

<!-- commands: firewall -->
