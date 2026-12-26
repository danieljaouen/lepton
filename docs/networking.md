---
title: Networking
order: 1
section: network
summary: Addresses, DNS, downloads, a text browser, and seeing what is connected.
---

# Networking

The network comes up by itself: at boot, Lepton asks for an address (DHCP)
on each Ethernet port, and on ones you plug in later. For wireless, see
[Wi-Fi](wifi.html). {#wi-fi}

## Looking around

```sh
ip addr               # your addresses (also: ip link, ip route)
ping -c 3 github.com
traceroute github.com # the routers on the way
nslookup github.com   # a name's addresses
dig github.com MX     # DNS in full: dig @1.1.1.1 NAME TYPE
whois github.com      # who a name, address or AS number belongs to
nc -z host 22         # is a port open?
sudo dhclient eth0    # ask for an address again
```

To scan a network or look at its packets, see
[nmap and Wireshark](nmap.html).

## Downloading and browsing

```sh
curl -sI https://trylepton.app/
curl -LO https://example.com/file.iso   # save it under its own name
wget -c https://example.com/file.iso    # ... and go on with one that was cut off
www https://trylepton.app/              # a text-mode web browser
```

On the desktop, use [Firefox](firefox.html).

## What is connected: ss

```sh
sudo ss -tulnp           # what listens on TCP and UDP ports, and which process
ss -tnp                  # connected TCP sockets
ss -tln sport = :22      # by port (dport: the remote end)
ss -ta state established # by state
ss -x                    # Unix sockets
```

`netstat` is the same command. Without `sudo`, you see only your own
processes.

## DNS servers

Lepton uses the DNS servers your network gives it, or ones you choose:

```sh
dns                            # the servers in use
sudo dns set 1.1.1.1 1.0.0.1   # yours, for everything, until you change it
sudo dns dhcp                  # back to the network's
```

To give a name an address of your own, add it to `/etc/hosts`. Don't edit
`/etc/resolv.conf`: Lepton writes it again whenever a network comes up.

## See also

- [Proxies](proxy.html) and [VPN](vpn.html)
- [SSH](ssh.html), to log in to other machines
- [The firewall](firewall.html), to choose which ports other machines can reach
- [The web server](web.html)
- [Post-quantum encryption](post-quantum.html) {#post-quantum-encryption}

<!-- commands: ip ss dhclient dns ping traceroute nslookup dig whois curl wget www nc ifconfig -->
