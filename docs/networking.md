---
title: Networking
order: 9
section: network
summary: DHCP, interfaces, DNS, HTTP clients, a text browser and a web server.
---

# Networking

The network comes up by itself: at boot, Lepton brings up each ethernet
interface and runs a DHCP client in the background. In UTM and QEMU the
network card is virtio, configured this way automatically.

Everything is done from Elixir: links, addresses and routes are set over
rtnetlink through `:socket`, the DHCP client is written in Elixir, DNS
uses Erlang's resolver (see [DNS servers](#dns-servers)), and TLS uses `:ssl` with the bundled CA
certificates.

## Looking around

```sh
ip addr               # addresses (also: ip link, ip route)
ping -c 3 github.com
traceroute github.com # the routers on the way (-n: addresses only)
nslookup github.com
dig github.com MX     # DNS in full: dig @1.1.1.1 NAME TYPE, +short, -x ADDRESS
whois github.com      # who it's registered to (also addresses, AS numbers)
curl -sI https://trylepton.app/
www https://trylepton.app/    # a text-mode web browser
```

`dig` asks a DNS server (yours, or `@SERVER`) about a name and shows
its whole answer, as BIND's dig does; `nslookup` just gives a name's
addresses. `traceroute` shows the routers on the way to a host and how long
each takes to answer (no root needed). `whois` says who a name, an address or an AS number belongs
to: it asks IANA, the registry, then the registrar, as the usual
clients do, and for registries that have dropped WHOIS (`.app`, `.dev`
and others) asks RDAP, its successor, instead. `dhclient` re-runs DHCP on an interface. `curl` fetches
over HTTP and HTTPS and can save to a file with `-o` (or `-O`, named after
the URL: `curl -LO URL`); `wget` (also `fetch`) saves to a file by default.
Downloads are written as they arrive, saying how far they are when they
take more than a moment, and one that was cut off goes on where it ended
with `wget -c URL` (or `curl -C - -LO URL`). Binary output isn't printed on
a terminal (save it, or pipe it: `curl -sL URL | tar xz`).

`ss` lists the sockets: what's listening, what's connected, and which
process holds each. `netstat` is the same command.

```sh
ss -tulnp                # listening TCP and UDP sockets, numbers, processes
ss -tnp                  # connected TCP sockets (the default: no listening ones)
ss -ta state established # by state (listening, established, time-wait, ...)
ss -tln sport = :22      # by port (dport for the remote end)
ss -x                    # Unix sockets
ss -s                    # a summary: how many of each
```

`-t` TCP, `-u` UDP, `-x` Unix, `-w` raw (none named: TCP, UDP and Unix);
`-l` just listening sockets, `-a` all of them; `-n` ports as numbers
(else names such as `ssh`); `-p` the process (as `ps` shows Lepton's,
by their PIDs; a native program, by the Lepton process that started it);
`-4`/`-6` one family; `-e` the owner's uid and the socket's inode; `-H`
no header. Lepton's own services (sshd, httpd, ...) show as the Lepton
process or service that owns the socket. Run it with `sudo` to see
every process's sockets.

On a network that only reaches the internet through a proxy, set it
with `sudo proxy set http://proxy:3128`: see [proxies](proxy.html). `nc`
connects to any TCP port (`nc -z host 22` checks it's open).

## DNS servers

Names are looked up in `/etc/hosts` first, then by asking DNS servers:
the ones DHCP gives as each network comes up (usually your router), or
servers of your own:

```sh
dns                            # the servers in use, and where they come from
sudo dns set 1.1.1.1 1.0.0.1   # yours, in this order (IPv6 addresses too)
sudo dns dhcp                  # back to DHCP's
```

Servers you set are used by everything: Lepton's own commands through
Erlang's resolver, and native programs (Firefox, nmap), `dig` and
`nslookup` through `/etc/resolv.conf`. They're kept across reboots and
reconnects, until `dns dhcp`; DHCP's search domain is kept with them.
Don't edit `/etc/resolv.conf` itself: Lepton writes it again at every
boot and whenever a network comes up. To give one name an address of
your own, add it to `/etc/hosts` (kept on an installed system). To ask
another server just once: `dig @9.9.9.9 example.com`.

## Remote machines

`ssh` logs in to other machines and runs commands on them, with keys from
`ssh-keygen`; see [SSH](ssh.html).

## Serving

`httpd [-p PORT] [DIR]` serves a directory over HTTP; it also serves
HTTPS in front of a Phoenix app, with certificates from `cert`: see
[the web server](web.html). Run it as a
[service](services.html#httpd) to keep it running in the background.

## Post-quantum encryption

Every encrypted connection Lepton makes or accepts uses post-quantum key
exchange first: ML-KEM-768 (FIPS 203) combined with X25519, so it is as
strong as the stronger of the two. Traffic recorded today stays private
even from a future quantum computer that breaks X25519 ("harvest now,
decrypt later").

- **TLS 1.3**, `X25519MLKEM768` (what Firefox, Chrome and Cloudflare
  use): `curl`, `wget`, git over HTTPS, `gh`, mail, IRC, the radio,
  package and app downloads, and [httpd](web.html#https).
- **SSH**, `mlkem768x25519-sha256` (OpenSSH 10's default): `ssh`, `scp`,
  `sftp`, `rsync`, `sshfs`, git over SSH, [sshd](ssh.html#logging-in-to-lepton)
  and the disk-unlock server. `ssh -v` names the exchange a connection
  used.

A server without it gets the classical exchange it has (X25519), as
before. Firefox (an [app](apps.html)) has its own TLS, with the same
`X25519MLKEM768` on by default.

Wi-Fi itself has no post-quantum mode yet. WPA2, which Lepton joins,
uses no public-key cryptography at all: its key comes from the passphrase
and the network's name, so a long, random passphrase is what protects it.
TLS and SSH, above, protect a connection all the way to the server.

## Wi-Fi

Lepton joins WPA2 and open Wi-Fi networks, with the kernel's 802.11 stack
and `wpa_supplicant`:

```sh
wifi scan                       # networks in range: signal, security, band
sudo wifi connect MyNetwork     # asks for the passphrase, joins, then DHCP
sudo wifi connect Cafe ""       # an open network
sudo wifi connect MyNetwork     # (saved already: switches to it, no passphrase)
wifi                            # status: connected network and address
sudo wifi forget MyNetwork      # (or `sudo wifi forget` for all)
```

Saved networks are kept in `/var/lib/lepton/wpa_supplicant.conf` (in
wpa_supplicant's format) with each passphrase stored only as its WPA PSK.
An installed system keeps them and reconnects at boot. With Wi-Fi hardware
and nothing saved, Lepton asks for a network at startup (`sudo wifi setup`
asks again): it scans and lists the networks around, strongest first,
with their signal and security. Pick one with the arrow keys (or its
number) and Enter, and type its passphrase (none for an open network);
`r` scans again, "Other network" lets you type a name (a hidden
network), Esc skips. When the scan finds nothing, you type the name. Saved networks are system settings: changing them takes
[sudo](users.html).

### On the classic desktop

With Wi-Fi hardware, the [classic desktop](desktop.html#the-classic-desktop)'s
taskbar shows the signal next to the volume: dark bars when connected
(more of them for a stronger signal), grey ones when not. Click it for
the networks in range, with their signal and a padlock on the ones that
need a passphrase. The network you're on is highlighted, and the line
below the list says where you are connected and your address.

Click a network to join it. A small terminal window opens and runs
`wifi connect` for you: it asks for the passphrase (none for an open
network or one you've saved), and for your password if you aren't root,
since joining changes the saved networks. It closes itself once you're
connected. **Refresh** looks for networks again; opening the list does too.

Below the networks, the **VPN** list has your saved [VPNs](vpn.html):
click one to connect it, the connected one to disconnect, or **Add
VPN...** for your provider's WireGuard file (see [VPN on the classic
desktop](vpn.html#on-the-classic-desktop)).

### Hardware

Virtual machines have no Wi-Fi of their own: their network is virtio
ethernet, configured automatically. To use Wi-Fi in UTM, plug a USB Wi-Fi
adapter into the Mac and pass it to the VM. Check that **Input → USB
Sharing** is on in the VM's settings, then click the **USB** icon in the
VM's toolbar while it runs and pick the adapter. Lepton loads the driver
as soon as it appears, with no restart. Drivers are included for common
USB adapters:

- MediaTek (MT7601U, MT7610U, MT7612U, MT7921AU);
- Realtek (`rtl8xxxu`, `rtw88`, `rtw89`: RTL8188/8192, 8811/8812/8814,
  8821/8822, 8851/8852 USB);
- Ralink (RT2800/RT3070/RT5370);
- Atheros (AR9271, AR7010, AR9170);
- Broadcom's `brcmfmac` (Raspberry Pi's built-in Wi-Fi).

Their firmware is included.

USB Ethernet adapters, and the Ethernet ports of USB docks (Realtek
RTL8152/8153, ASIX, and standard CDC adapters), are configured with DHCP
as soon as they're plugged in. See [USB, hubs and displays](usb.html).

`wifi` reports when no adapter is present. Enterprise (802.1X) and
WPA3-only networks aren't supported, and neither are hidden networks.

<!-- commands: ip ifconfig ss dhclient dns ping traceroute nslookup dig whois curl wget www httpd wifi -->
