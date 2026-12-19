---
title: Limits, rate limits and bans
order: 4
section: servers
summary: How httpd protects a site: request sizes, requests per address, and banning scanners.
---

# Limits, rate limits and bans

[`httpd`](web.html) refuses malformed and oversized requests by itself. In
its config file you can also limit how many requests an address makes, and
change when it bans one:

```toml
max_body = "100M"        # the largest upload passed to an app (default: no limit)
max_connections = 1024   # open at once (the default)
rate_limit = "600/m"     # requests per address (default: none)
ban_after = 30           # failed requests in a row before a ban (the default; 0: never)
ban_for = "1h"           # how long a ban lasts (the default)
```

## Rate limits

`rate_limit = "600/m"` lets each address make 600 requests a minute (`/s`
and `/h` work too; `-l` on the command line). Beyond that, it gets
`429 Too Many Requests`, and the app never sees the request.

A page brings its CSS, scripts and images with it, each a request, so leave
room for them. Or limit one site on its own, and leave another out:

```toml
[site.myapp]
host = "myapp.example.com"
proxy = "http://127.0.0.1:4000"
rate_limit = "120/m"

[site.static]
host = "static.example.com"
root = "/srv/static"
rate_limit = "off"
```

## Bans

Scanners that look for weak spots get one `404` after another. After 30
failed requests in a row, `httpd` bans the address for an hour: it gets
`403 Forbidden`. Any request that works starts the count again, so
visitors aren't caught. The log says who was banned:

```
httpd: banned 203.0.113.7 for 1h after 30 failed requests in a row (404 last)
```

To lift every ban, restart `httpd`.

## Which address counts

The visitor's, also behind a Cloudflare Tunnel or another proxy on your
network. An IPv6 address counts by its `/64`, which is one home or server.
Addresses on this machine and on private networks are never banned.

`rate_limit_max` (100,000 by default, about 15 MiB) is the most addresses
`httpd` keeps count of. In a flood from more than that, new ones are let
through uncounted.

## Sizes and times

| What | Limit | Beyond it |
|---|---|---|
| the address, or one header | 64 KiB | `414`, `431` |
| all headers | 256 KiB | `431` |
| the body | `max_body` | `413` |
| sending the headers | 20 seconds | `408` |
| each piece of the body | 30 seconds | the connection closes |
| connections | `max_connections` | `503` |

The app may have limits of its own: Phoenix takes 8 MB uploads unless told
otherwise.

<!-- commands: httpd -->
