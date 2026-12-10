## DESCRIPTION

Tor, the anonymity network: its client, as a SOCKS proxy on this machine
(`127.0.0.1:9050`). Tor is Alpine's, installed as an app; it runs as the
`tor` service, under its own `tor` account (not root).

**It's off until you turn it on.** Installing it doesn't start it, and
it doesn't start at boot until you `svc enable` it. Running, it still
changes nothing on its own: Lepton's connections go through it only
after `proxy set socks5h://127.0.0.1:9050` (or, for one command,
`all_proxy=socks5h://127.0.0.1:9050`).

Tor hides where your connections come from from the sites you reach,
and what you reach from your network. It doesn't make Firefox the Tor
Browser: a browser has many other ways of being recognised.

## COMMANDS

- `tor`, `tor status`: installed or not, on or off, at boot or not, how
  far it got connecting to the network, and whether Lepton's connections
  go through it.
- `tor setup`: install Tor (root; it asks nothing else, and leaves it
  off), and write `/etc/tor/torrc` if there isn't one.
- `tor check`: ask check.torproject.org, through Tor (twice if the first
  connection fails, as one can just after Tor starts), whether the
  connection came out of Tor, and as which address.
- `tor server`: run tor in the foreground, as the `tor` account (what
  the service runs; root). A tor still exiting (just stopped, as by
  `svc restart tor`) is waited for first, up to 10 seconds.

## EXAMPLES

```
sudo tor setup
sudo svc start tor
tor status
tor check
sudo proxy set socks5h://127.0.0.1:9050
all_proxy=socks5h://127.0.0.1:9050 curl https://check.torproject.org/api/ip
sudo svc enable tor
sudo proxy off; sudo svc stop tor
```

Firefox through Tor: `firefox --tor` (**Firefox (Tor)** on the desktop's
Start menu and icons), a Firefox of its own whose profile only ever goes through Tor;
see firefox(1).

## FILES

- `/etc/tor/torrc`: Tor's settings (`man tor` is Tor's own manual,
  online at torproject.org). Lepton's: SOCKS on 127.0.0.1:9050, the log
  to the service's, and `MapAddress palladium.libera.chat ...onion`
  (Libera.Chat's onion service, for irc). `sudo svc restart tor` after a change.
- `/var/lib/lepton/tor`: its state (keys, the network's directory).
- `svc logs tor`: its log.

## SEE ALSO

proxy(1), svc(1), app(1), firefox(1), irc(1)
