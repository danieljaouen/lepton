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

(A Firefox already running keeps its way until it's restarted. For
Firefox through Tor without changing anything else, see [Firefox
through Tor](#firefox-through-tor).)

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

## Firefox through Tor

**Firefox (Tor)**, on the Start menu (and, once Tor is installed, an
icon on the desktop), or `firefox --tor`, is a Firefox of its own, beside your usual one, that goes
through Tor without touching Lepton's proxy. Your usual Firefox keeps
connecting directly; this one only ever through Tor:

- its own profile (`~/.mozilla/lepton-tor`), separate from your usual
  one: no bookmarks, logins or cookies shared;
- every connection to Tor's SOCKS port, names looked up by Tor (nothing
  leaks through your network's DNS, and `.onion` sites open), and never
  directly, even if Tor stops: pages just fail to load;
- private browsing: nothing kept when you close it;
- WebRTC off (it could reveal your address), with prefetching,
  speculative connections and geolocation;
- fingerprinting resisted (Firefox's settings from the Tor Browser:
  a common time zone, window size and fonts).

It opens on check.torproject.org, which says whether you're using Tor.
Tor must be installed and running (`sudo svc start tor`); if it isn't, it opens a
window saying so.

## What it doesn't do

Firefox through Tor isn't the Tor Browser: a browser can still be
recognised by more than its address, and the Tor Browser goes further
(its own fonts, letterboxing, a security slider, the same build as
everyone else's). For anonymity on the web against someone determined,
the Tor Browser is the tool.

## Settings

`/etc/tor/torrc` holds Tor's settings (SOCKS on 127.0.0.1:9050, the
log to `svc logs tor`, and the name Libera.Chat's onion service goes by
for [IRC](irc.html#over-tor)); after a change, `sudo svc restart tor`. On an
installed system it persists like the rest of [/etc](system.html).
