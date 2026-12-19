---
title: VPN
order: 7
section: network
summary: Send every connection through a WireGuard VPN, from the shell or the Wi-Fi list.
---

# VPN

A VPN sends everything your machine does on the network through an
encrypted tunnel to the VPN's server. Websites and your network's owner
then see that server, not you. Lepton uses **WireGuard**, which most VPN
providers offer.

```sh
sudo vpn add ~/Downloads/se-sto.conf   # save your provider's file, as "se-sto"
sudo vpn up se-sto                     # connect
vpn                                    # the server, its last answer, the traffic
sudo vpn down                          # disconnect
```

## Getting the file

In your provider's account pages, look for **WireGuard configuration**
(sometimes under "Manual setup", "Linux" or "Router"), pick a server, and
download the `.conf` file. Save as many as you like and switch between
them. Lepton runs no commands from the file (`PostUp` and the like), and
says which lines it doesn't use.

## While connected

- **Everything** goes through the VPN, if the file's `AllowedIPs` is
  `0.0.0.0/0`, as providers have it. With narrower ones, only those
  networks do.
- If the file carries only IPv4, IPv6 connections fail rather than going
  around the VPN.
- Your **local network** stays reachable, and **DNS** goes to the VPN's
  servers.
- Lepton connects the VPN again after a restart, until `sudo vpn down`.
  In the first seconds after boot, connections go directly.

If it gets no answer, check that the file is still valid in your account,
and that the network is up.

## On the classic desktop

Click the Wi-Fi signal in the taskbar. The **VPN** list is below the
networks: click one to connect or disconnect it, or **Add VPN...** to save
a file. A padlock on the signal means a VPN is connected. Without Wi-Fi
hardware, the icon appears once a VPN is saved.

A [proxy](proxy.html) and [Tor](tor.html) work over a VPN too.

<!-- commands: vpn -->
