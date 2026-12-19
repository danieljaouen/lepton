---
title: Tor
order: 8
section: network
summary: Run Tor, use Firefox through it, and send Lepton's connections through it.
---

# Tor

Tor hides where you are from the sites you reach, and what you reach from
your network. Lepton runs it as a service that other programs can connect
through. It is **off until you turn it on**.

```sh
sudo tor setup            # install it (about 10 MB)
sudo svc start tor        # on, until the next boot
sudo svc enable tor       # ... and at every boot
tor status                # "bootstrapped 100%" means ready
tor check                 # does traffic come out of Tor?
sudo svc stop tor         # off
```

On the desktop, **Install Tor** does the first step, and becomes **Tor**,
which shows its status.

## Firefox through Tor

**Firefox (Tor)**, in the Start menu, or `firefox --tor`, opens a separate
Firefox that goes only through Tor. It shares nothing with your usual one
and keeps nothing when you close it. `.onion` sites work. If Tor stops,
pages fail to load rather than going around it.

It isn't the Tor Browser, which does more against being recognised. For
anonymity from someone determined, use that.

## Other programs

Nothing else goes through Tor until you say so. For everything:

```sh
sudo proxy set socks5h://127.0.0.1:9050
sudo proxy off            # before you stop Tor
```

For one command:

```sh
all_proxy=socks5h://127.0.0.1:9050 curl https://check.torproject.org/api/ip
```

Use `socks5h`, not `socks5`: Tor then looks the names up too, so your
network's DNS doesn't see them. See [Proxies](proxy.html), and
[IRC over Tor](irc-login.html#over-tor).

Tor's own settings are in `/etc/tor/torrc`. After a change, run
`sudo svc restart tor`.

<!-- commands: tor -->
