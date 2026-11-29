---
title: Tor
order: 16
section: network
summary: Tor as a service (off until you start it), and sending Lepton's connections through it.
---

# Tor

Tor hides where your connections come from from the sites you reach,
and what you reach from your network, by relaying them through three
volunteers' machines. Lepton runs Tor's client as a service: a SOCKS
proxy on `127.0.0.1:9050` that Lepton's connections (web, git, SSH,
[IRC](irc.html)) can go through.

**Tor is off until you turn it on.** Installing it doesn't start it,
nor at boot; running, it changes nothing until you send connections to
it.

## Installing

```
sudo tor setup
```

installs Alpine's Tor as an app (about 10 MB), or click **Install Tor**
on the [desktop](desktop.html); the icon then becomes **Tor**, which
shows its status. Tor runs under its own `tor` account, not as root.

<!-- commands: tor -->

## Turning it on and off

```
sudo svc start tor        # on (until the next boot)
sudo svc enable tor       # ... and at every boot
tor status                # on? connected to the network yet?
tor check                 # does traffic come out of Tor?
sudo svc stop tor         # off
sudo svc disable tor      # not at boot
```

Connecting to the network takes a few seconds to a minute the first
time; `tor status` shows how far it got (`bootstrapped 100%`: ready).

## Sending connections through it

Nothing goes through Tor until you say so. For everything Lepton
connects to ([proxy](proxy.html)):

```
sudo proxy set socks5h://127.0.0.1:9050
sudo proxy off            # back to direct connections
```

For one command:

```
all_proxy=socks5h://127.0.0.1:9050 curl https://check.torproject.org/api/ip
all_proxy=socks5h://127.0.0.1:9050 irc oftc
```

`socks5h` (not `socks5`) lets Tor look names up, so the names you
reach don't leak through your network's DNS, and `.onion` addresses
work. Turn the proxy off before stopping Tor, or connections will fail.

Some networks refuse Tor's exits or ask more of them: Libera.Chat, for
example, takes Tor connections only on its onion service, with a key
(see [IRC over Tor](irc.html#over-tor)).

## What it doesn't do

Firefox through the proxy isn't the Tor Browser: a browser can be
recognised by much more than its address (its fonts, its window size,
what's logged in). For anonymity on the web, the Tor Browser is the tool.

## Settings

`/etc/tor/torrc` holds Tor's settings (SOCKS on 127.0.0.1:9050, the
log to `svc logs tor`, and the name Libera.Chat's onion service goes by
for [IRC](irc.html#over-tor)); after a change, `sudo svc restart tor`. On an
installed system it persists like the rest of [/etc](system.html).
