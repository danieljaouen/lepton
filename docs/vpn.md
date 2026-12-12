---
title: VPN
order: 10
section: network
summary: Send every connection, UDP included, through a VPN (WireGuard), from your VPN provider's file; on and off from the Wi-Fi list.
---

# VPN

A **VPN** carries every connection your machine makes through an
encrypted tunnel to the VPN's server, which sends them on from its own
address. Websites, torrent peers and your network's owner then see the
VPN's server, not you. Unlike a [proxy](proxy.html), which carries only
TCP connections from the programs that use it, a VPN works below every
program, so UDP goes through it too (DNS, torrents' UDP trackers and
DHT, video calls, games).

Lepton's VPN is **WireGuard**, which most VPN providers offer (Mullvad,
Proton VPN, IVPN, AirVPN, and many more), and which also works for a
WireGuard server of your own.

```sh
sudo vpn add ~/Downloads/se-sto.conf   # save your provider's file (as "se-sto")
sudo vpn up se-sto                     # connect: everything goes through it
vpn                                    # status: the server, last handshake, traffic
sudo vpn down                          # disconnect: connections go directly again
```

## Getting a WireGuard file

Your VPN provider makes one for you: in its account pages, look for
**WireGuard configuration** (sometimes under "Manual setup", "Linux" or
"Router"), pick a server, and download the `.conf` file. It looks like
this:

```ini
[Interface]
PrivateKey = <your key, 44 characters>
Address = 10.64.1.2/32, fc00:bbbb::2/128
DNS = 10.64.0.1

[Peer]
PublicKey = <the server's key>
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = se-sto.example.net:51820
```

`sudo vpn add FILE` saves it under its file name (`sudo vpn add work
FILE` names it yourself; `sudo vpn add work -` reads it from standard
input). Saved VPNs are kept in `/var/lib/lepton/vpn`, readable only by
root, since the file holds your private key. Save as many as you like
(one per server or country) and switch between them with `vpn up`.

Lepton reads the keys, addresses, `DNS`, `MTU`, `ListenPort` and the
peers' `PublicKey`, `PresharedKey`, `AllowedIPs`, `Endpoint` and
`PersistentKeepalive`. It runs no commands from the file (`PostUp`,
`PreDown` and the like): `vpn add` says which lines it doesn't use.

## Connecting

`sudo vpn up NAME` connects, waits for the server's first answer, and
says so. If no answer comes, check that the file is the provider's
current one (a key revoked in your account no longer works) and that
the network is up. While connected:

- **Every connection goes through the VPN** when its `AllowedIPs` is
  `0.0.0.0/0` (and `::/0`), as providers' files have it. An address
  family the VPN doesn't carry is turned away rather than going around
  it: with a file that has only `0.0.0.0/0`, IPv6 connections fail
  instead of leaving outside the tunnel.
- With narrower `AllowedIPs` (a company's or a home network, as
  `10.0.0.0/8`), only those networks go through it, and everything else
  goes directly.
- Your **local network** stays reachable (printers, the router, other
  machines at home).
- **DNS** goes to the VPN's servers (its `DNS` line), through the
  tunnel; `dns` shows them. After `vpn down`, DHCP's servers (or
  [your own](networking.html#dns-servers)) are back.
- Moving between networks (another Wi-Fi network, Ethernet) keeps the
  VPN up: WireGuard follows on its own.

The VPN you connect stays chosen: Lepton connects it again after a
restart, once the network is up, until `sudo vpn down`. During the first
seconds after boot, before it's up, connections go directly.

`vpn` shows the connection: the server, when it last answered
(WireGuard renews its keys every two minutes), and what went through.

## On the classic desktop

On the [classic desktop](desktop.html#the-classic-desktop), click the
Wi-Fi signal in the taskbar: below the networks is a **VPN** list with
your saved VPNs. Click one to connect it, and the connected one
(highlighted, with a padlock) to disconnect. **Add VPN...** asks for your
provider's file, saves it and connects. Each opens a small terminal
window that runs `vpn` for you and asks for your password (VPNs are
system settings), and closes itself once it's done. While a VPN is
connected, the Wi-Fi signal has a padlock too.

On a machine without Wi-Fi hardware, the icon appears once a VPN is
saved, for its list.

## With a proxy, or Tor

A VPN and a [proxy](proxy.html) work together: connections that use the
proxy go to it through the VPN. [Tor](tor.html) works over a VPN too.

## Commands

<!-- commands: vpn -->
