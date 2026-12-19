---
title: Proxies
order: 6
section: network
summary: Reach the internet through a proxy, or a chain of them.
---

# Proxies

Some networks only reach the internet through a **proxy**. If you don't
know whether you need one, you probably don't.

```sh
sudo proxy set http://proxy.example.com:3128
sudo proxy set http://me:secret@proxy:8080                  # with a login
sudo proxy set http://proxy:3128 socks5h://10.0.0.5:1080    # a chain, through both
proxy                                                       # what is set
proxy test                                                  # try it
sudo proxy off
```

| Address | What it is |
|---|---|
| `http://host:port` | an HTTP proxy |
| `socks5://host:port` | SOCKS5; Lepton looks names up |
| `socks5h://host:port` | SOCKS5; the proxy looks names up (needed for [Tor](tor.html)) |
| `socks4://`, `socks4a://` | older SOCKS servers |

## What goes through it

Lepton's downloads, git, packages and apps, [SSH](ssh.html), IRC, mail,
the Radio and [Torrents](torrents.html), and [Firefox](firefox.html) once
you restart it.

Proxies don't carry UDP, so the clock's time servers and some of Torrents'
traffic go directly. To send everything another way, use a
[VPN](vpn.html).

`localhost` and names ending in `.local` are always reached directly.
Change that list with
`sudo proxy no-proxy localhost,127.0.0.1,.corp.example.com`.

## For one command

```sh
https_proxy=http://proxy:3128 curl https://example.com/
all_proxy=socks5h://127.0.0.1:9050 git clone ...
no_proxy=intranet.example.com curl http://intranet.example.com/
```

`http_proxy` and `https_proxy` are for the web, and `all_proxy` for
anything.

HTTPS proxies (TLS to the proxy itself) and PAC files aren't supported.

<!-- commands: proxy -->
