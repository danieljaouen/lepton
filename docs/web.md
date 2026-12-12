---
title: Web server and HTTPS (httpd)
order: 9
section: network
summary: Serve files, put HTTPS in front of a Phoenix app (LiveView's WebSockets too), and get its certificates, local or from Let's Encrypt.
---

# Web server and HTTPS

`httpd` is Lepton's web server. It serves a directory of files, or sits
in front of a web app, as nginx does in front of Phoenix: it takes the
browser's HTTPS, with the right certificate for each name, and passes
each request on to the app over plain HTTP, WebSockets included.
`cert` makes and keeps its certificates.

```sh
httpd ~/public                               # files, on http://localhost:8080/
httpd -x http://127.0.0.1:4000               # an app, on http://localhost:8080/
sudo cert local myapp.local                  # a certificate for a development name
sudo httpd -p 80 -s 443 -r -x http://127.0.0.1:4000   # the app on HTTPS
```

## Serving files

`httpd [-p PORT] [DIR]` serves DIR (the current directory) on PORT
(8080). A directory's `index.html` is its page; nothing outside DIR is
served, and a symbolic link that leads out of it is refused. Files are
served with the rights of whoever started `httpd` (never the password
hashes, unless that's root), and ports below 1024 (80 and 443) take
`sudo`, as on other systems. As a [service](services.html#httpd), `sudo svc start httpd`
serves `~/public` (root's) on port 8080.

**Clean addresses.** `/sub/page/` serves `sub/page.html` when there's
no `sub/page/index.html`, and the address stays `/sub/page/`
(`/sub/page` is sent there, so each page has one address;
`/sub/page.html` still works; `//sub/page` is sent to `/sub/page/` too,
never to another site). A link in that page that doesn't start
with `/` is read from `/sub/page/`, as from a folder: `other.html` there
is `/sub/page/other.html`. Write links from the top (`/sub/other/`), or
`../other/`.

**What isn't served:** anything outside DIR (`..`, even written as
`%2e%2e`, is refused, and so is a link out of it); hidden files and
folders, whose names start with a dot (`.git`, `.env`: `404`), but for
`/.well-known/`; and folders' lists of files: a folder without
`index.html` (or a page by its name) is `404`.

## In front of an app

`httpd` runs in Lepton itself, as root, as nginx's main process does
elsewhere; the app behind it is a program of its own, running as whoever
started it. As a [service](services.html#running-as-another-account-user),
give it `User=www-data`: an account with no rights but over the app's
files, as the apps behind nginx have.

With `-x URL` (or `proxy =` in the config file) every request goes to
the app at URL, an `http://` address: usually the app on this machine
(`http://127.0.0.1:4000`), or on another on your network. `httpd` adds
the headers that tell the app what the browser asked for:

| Header | Says |
|--------|------|
| `X-Forwarded-For` | the browser's address (added to a proxy's list, below) |
| `X-Forwarded-Proto` | `https` or `http` |
| `X-Forwarded-Host` | the name asked for (`myapp.example.com`) |
| `X-Forwarded-Port` | the port asked for (443) |

**Behind another proxy** (a Cloudflare Tunnel, whose `cloudflared`
passes requests on to `httpd` over plain HTTP; a router's or another
server's proxy): when the request comes from this machine or a private
network (`127.*`, `10.*`, `172.16-31.*`, `192.168.*`, `::1`, `fc00::/7`;
Docker's `172.17.*`), `httpd` keeps that proxy's `X-Forwarded-Proto`,
`-Host` and `-Port`. So the app hears `https` for what the browser asked
over HTTPS, and Phoenix's `force_ssl` doesn't send it to HTTPS again,
and again ("too many redirects"). `-r` doesn't redirect such requests
either. Such a proxy's `X-Forwarded-For` list, and the headers that name
the browser's address (Cloudflare's `CF-Connecting-IP`, `X-Real-IP`,
`True-Client-IP`, `Forwarded`, ...), are passed on as they came. From
anywhere else they're replaced or dropped, so no one on the internet can
pretend: an app that rate-limits by `CF-Connecting-IP` can believe it,
even when ports 80 and 443 are open as well as the tunnel.

A **WebSocket** (Phoenix's LiveView and channels) needs nothing more:
`httpd` passes the upgrade on, and then the connection both ways until
either side closes it.

## HTTPS

`-s PORT` (`tls_port =`) adds HTTPS on PORT. The certificate is chosen
by the name the browser asks for (SNI), from those `cert` keeps; `-c
CERT -k KEY` give one to use for any name. A browser that asks for no
name (an address, `https://127.0.0.1`) or for one no certificate has
gets the first one kept. With none kept at all, `httpd` makes one from
Lepton's own certificate authority for this machine (`localhost`, its
name, `127.0.0.1`, `::1`) and says so: `curl https://localhost` works
at once, and a browser elsewhere warns until it trusts the CA (below).
`-r` (`redirect_https =
true`) sends plain HTTP to HTTPS. Ports below 1024 (80, 443) need root:
run it with `sudo`, or as a service.

HTTPS speaks TLS 1.3 and 1.2. Over TLS 1.3 the key exchange is
post-quantum, `X25519MLKEM768`, as current browsers offer it; TLS 1.2,
for older clients, has no post-quantum key exchange.

## Certificates

Which certificate depends on who will visit:

| For | Make it with | Trusted by |
|-----|--------------|------------|
| development, on this machine or your network (`myapp.local`, `localhost`, an address) | `sudo cert local NAME...` | Lepton, its Firefox, and any computer you add Lepton's CA to |
| a site on the internet (`myapp.example.com`) | `sudo cert letsencrypt -m EMAIL NAME...` | every browser |
| a quick test | `sudo cert self-signed NAME...` | nobody (the browser warns) |
| one you already have | `sudo cert import NAME CERT KEY` | as it was |

They are kept in `/var/lib/lepton/certs` (`NAME.crt`, `NAME.key`);
`cert list` shows them, with their names and the days left.

### Lepton's local CA

`cert local` signs certificates with Lepton's own certificate authority
(as `mkcert` does), made the first time it's needed. Lepton's tools
(`curl`, `git`, ...) trust it, and so does Lepton's Firefox (by a
policy: restart Firefox after the CA is first made). A browser on
another computer trusts it once you add it there:

```sh
cert ca > lepton-ca.crt        # the CA's certificate, to copy over
```

- **macOS**: open `lepton-ca.crt` in Keychain Access (System keychain),
  then under Trust choose *Always Trust*.
- **Windows**: open it, *Install Certificate*, *Trusted Root
  Certification Authorities*.
- **Linux**: copy it to `/usr/local/share/ca-certificates/` and run
  `sudo update-ca-certificates`.
- **Firefox** (anywhere): Settings, Privacy & Security, Certificates,
  View Certificates, Authorities, Import.

Keep the CA to yourself: whoever has its key (in
`/var/lib/lepton/certs/ca/`, root only) can make certificates that
those computers trust.

### Let's Encrypt

`cert letsencrypt` gets a certificate from Let's Encrypt, which every
browser trusts. Let's Encrypt checks that the name is yours by fetching
a file from `http://NAME/.well-known/acme-challenge/`, which `httpd`
answers, so:

1. the name's DNS record (A or AAAA) points at this machine's public
   address;
2. port 80 reaches this machine (on a home network, forward ports 80 and
   443 to Lepton in your router);
3. `httpd` is running on port 80 (`-p 80`).

```sh
sudo cert letsencrypt --staging -m you@example.com myapp.example.com   # a trial run first
sudo cert letsencrypt -m you@example.com myapp.example.com www.myapp.example.com
```

`--staging` uses Let's Encrypt's test service (its certificates aren't
trusted, but its limits are generous): use it until everything works.

#### Behind NAT, a tunnel, or for a wildcard: the DNS check

When nothing from the internet reaches this machine on port 80 (a home
network without port forwarding, a Cloudflare Tunnel), or for a
wildcard certificate (`*.example.com`), Let's Encrypt can check a DNS
record instead (its DNS-01 challenge). If the domain's DNS is at
Cloudflare, `cert` adds the record through Cloudflare's API and removes
it after:

1. In Cloudflare, My Profile, API Tokens, Create Token: the **Edit zone
   DNS** template, for your zone.
2. Give it to Lepton (it asks for it, hidden, checks it with Cloudflare,
   and keeps it for root alone):

```sh
sudo cert cloudflare
sudo cert letsencrypt --dns cloudflare -m you@example.com example.com '*.example.com'
```

Neither `httpd` on port 80 nor an A record is needed. Renewals use the
DNS check too, by themselves. `sudo cert cloudflare --remove` forgets
the token; `CLOUDFLARE_API_TOKEN` in the environment is used instead
of the kept one when set. (Behind a Cloudflare Tunnel, Cloudflare
already serves HTTPS to visitors: a certificate here is for the tunnel's
own connection to this machine, or for other names.)

### Renewal

Let's Encrypt's certificates last 90 days. A running `httpd` renews
them by itself: twice a day it renews each one with less than 30 days
left, and uses the new one at once, with no restart. `svc logs httpd`
says what was renewed. `sudo cert renew` does the same by hand. Local
and self-signed certificates last 397 days; `cert list` shows the days
left, and making one again with the same name replaces it.

## A new Phoenix app, step by step

This puts a new Phoenix app, `myapp`, behind `httpd` with HTTPS: first
for development, as `https://myapp.local`, then on the internet, as
`https://myapp.example.com`.

It starts from an app that runs: [Hosting a Phoenix
application](phoenix.html) sets up PostgreSQL, Mix and the generator,
creates the app, and runs it as a service.

### 1. The app listens on this machine only

In `config/dev.exs` (and `config/runtime.exs` for production), the
endpoint listens on `127.0.0.1:4000`, where only `httpd` reaches it:

```elixir
config :myapp, MyappWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4000]
```

### 2. The app knows its public address

Phoenix builds links, redirects and LiveView's socket address from
`url`, and LiveView accepts a WebSocket only from the origins in
`check_origin`:

```elixir
config :myapp, MyappWeb.Endpoint,
  url: [host: "myapp.local", scheme: "https", port: 443],
  check_origin: ["https://myapp.local"]
```

### 3. The app believes httpd's headers

In `lib/myapp_web/endpoint.ex`, before `plug MyappWeb.Router` (and before
`Plug.Session`), so that `conn.scheme`, `conn.host`, `conn.port` and
`conn.remote_ip` are the browser's (Plug 1.14 or later):

```elixir
plug Plug.RewriteOn, [:x_forwarded_for, :x_forwarded_host, :x_forwarded_port, :x_forwarded_proto]
```

Only `httpd` can reach the app (step 1), so these headers can be
trusted. To send plain HTTP to HTTPS from the app as well (and set
HSTS), add `force_ssl` to the endpoint's configuration, reading the same
header:

```elixir
config :myapp, MyappWeb.Endpoint,
  force_ssl: [rewrite_on: [:x_forwarded_proto], hsts: true]
```

(or let `httpd -r` do the redirect, and leave `force_ssl` out).

### 4. The name and its certificate (development)

```sh
echo '127.0.0.1 myapp.local' | sudo tee -a /etc/hosts
sudo cert local myapp.local localhost 127.0.0.1
```

On another computer on your network, add `ADDRESS myapp.local` (Lepton's
address: `ip addr`) to its hosts file, and add Lepton's CA to it (above).

### 5. Run them

```sh
mix phx.server &                                   # the app, on 127.0.0.1:4000
sudo httpd -p 80 -s 443 -r -x http://127.0.0.1:4000
```

Visit <https://myapp.local/>: the padlock shows Lepton's local CA, and
LiveView connects (its WebSocket goes through `httpd`). If LiveView
keeps reloading, `check_origin` doesn't match the address in the browser.

### 6. Keep them running

As [services](services.html), so they start at boot:

```sh
sudo svc new myapp 'cd /root/myapp && MIX_ENV=prod mix phx.server'
sudo svc edit httpd     # ExecStart=httpd -f /etc/lepton/httpd.toml
sudo svc enable --now myapp httpd
```

with the sites in `/etc/lepton/httpd.toml` (below).

### 7. On the internet

With a domain, `myapp.example.com`, whose DNS points at this machine,
and ports 80 and 443 reaching it:

1. In `config/runtime.exs`: `url: [host: "myapp.example.com", scheme:
   "https", port: 443]` and `check_origin: ["https://myapp.example.com"]`.
2. With `httpd` running on port 80:
   `sudo cert letsencrypt -m you@example.com myapp.example.com`.
3. Restart the app: `sudo svc restart myapp`. `httpd` picks the new
   certificate by its name, and renews it from then on.

## The config file

Several sites, by name, are set in a TOML file (`httpd -f FILE`). Each
`[site.NAME]` has a `host` (`*` for any name; `*.example.com` for its
subdomains) and either `root` (files), `proxy` (an app) or `redirect`
(another address, below); `cert` and `key` give its certificate instead
of the one kept for its name.

```toml
port = 80
tls_port = 443
redirect_https = true
max_body = "100M"       # the largest request body for an app (-b; default: no limit)
max_connections = 1024   # open at once (the default)
rate_limit = "600/m"     # requests per address (-l; default: none; see Rate limits)
rate_limit_max = 100_000 # the most addresses counted, for rate limits and bans (the default: about 15 MiB)
ban_after = 30           # failed requests in a row before a ban (0: never; see Bans)
ban_for = "1h"           # how long a ban lasts

[site.myapp]
host = "myapp.example.com"
proxy = "http://127.0.0.1:4000"

[site.myapp-www]
host = "www.myapp.example.com"
redirect = "https://myapp.example.com"

[site.blog]
host = "blog.example.com"
root = "/srv/blog"

[site.default]
host = "*"
root = "/srv/www"
```

Numbers may be written with `_` between digits, as TOML allows
(`1_000_000`). A value `httpd` can't read (`rate_limit_max = "10k"`,
`max_body = "lots"`) stops it with a message naming the key, rather
than being guessed at.

Options on the command line add a site for any name, after these.

### Redirecting a name (www)

A site with `redirect` sends every request on to another address,
keeping its path and query: with `redirect = "https://myapp.example.com"`,
`http://www.myapp.example.com/about?x=1` goes to
`https://myapp.example.com/about?x=1`, with a `301` (moved for good, so
browsers and search engines remember the one address). A plain HTTP
request goes there in one step, even with `redirect_https`. The address
may have a path (`https://example.com/blog`: put before the request's),
but no query or `#fragment`; a site has `redirect`, `root` or `proxy`,
not two of them.

The www name still answers Let's Encrypt (`sudo cert letsencrypt ...
www.myapp.example.com`), and visitors sent on aren't counted as failed
requests (see [Bans](#bans)). Behind a tunnel, as Cloudflare's, route the
www name to `httpd` like the other.

## Limits

Request sizes: the URL (its path and query) and each header line up to
64 KiB, and 256 KiB of headers in all; beyond, `httpd` answers `414 URI
Too Long` or `431 Request Header Fields Too Large` (and `400 Bad
Request` to what isn't HTTP), and says so in its log. Nothing is cut
short. A request's body (an upload) is passed on to the app as it comes,
never kept by `httpd`; `-b 100M` (`max_body =`) sets the largest it
passes on (beyond: `413 Content Too Large`), and the app may have its
own limit (Phoenix's `Plug.Parsers` takes 8 MB unless its `:length`
says otherwise). File sites take no uploads (`405`).

Against abuse: a body that two servers could read two ways (both
`Content-Length` and chunked, two lengths, an unknown
`Transfer-Encoding`: how requests are smuggled past a proxy) is refused
(`400`), or, with chunks, passed on without its `Content-Length`. Chunks
are read as RFC 9112 writes them and nothing looser (a size of up to 16
hex digits, lines ending in CR LF, trailer fields within the limits on
headers and the 30 seconds), and passed on rewritten the same way, so
the app reads them as `httpd` does; anything else is `400`. A request
names a path (or a full URL, whose path is taken: the `Host` header
picks the site), else `400`. A
client has 20 seconds for a request's headers (beyond: `408`) and 30
for each piece of its body, and at most `max_connections` (1024) are
open at once (beyond: `503`).

### Rate limits

`-l 120/m` (`rate_limit = "120/m"`) lets each client address make at
most 120 requests a minute (also `/s` and `/h`; a number alone is a
minute's); beyond, `429 Too Many Requests`, with `Retry-After` saying
how many seconds to wait, and the app never sees the request. Off by
default. The window slides (the minute before counts for as much of it
as is still within the last 60 seconds), so a client can't send 120 at
the end of one minute and 120 more at the start of the next. Counts are
kept in memory (an ETS table) and start again when `httpd` does; an
address no longer sending requests is dropped within two windows and a
minute (about three minutes, for `/m`).

The table holds at most `rate_limit_max` counts (100,000 by default,
about 15 MiB; an address has one or two). When it's full the old ones
are swept at once; if it's still full (a flood from that many addresses
within a few minutes), addresses with no count yet aren't counted until
there's room: let through rather than refused, so the flood neither
grows the table nor locks out everyone else. `httpd`'s log says so,
once a minute.

The address is the one the request came from, or, when it came from a
proxy on this machine or a private network (see [Behind another
proxy](#in-front-of-an-app)), the one that proxy names:
`CF-Connecting-IP` (a Cloudflare Tunnel's), else the last public address
in `X-Forwarded-For`. So behind `cloudflared` each visitor has their
own count, rather than all sharing `cloudflared`'s, and from anywhere
else no one can claim another address. An IPv6 address counts by its
`/64`, which one home or one server has to itself. The log shows the
same address.

A page brings its CSS, scripts and images with it, each a request:
leave room for them (or limit the app alone). In the config file a
site's own `rate_limit` is counted on its own, and `"off"` exempts it:

```toml
rate_limit = "600/m"      # every site, per address

[site.myapp]
host = "myapp.example.com"
proxy = "http://127.0.0.1:4000"
rate_limit = "120/m"      # this one counted on its own

[site.static]
host = "static.example.com"
root = "/srv/static"
rate_limit = "off"
```

Let's Encrypt's challenges are never counted.

### Bans

A scanner looking for weak spots (`/.env`, `/wp-login.php`,
`/phpmyadmin`, ...) gets one `404` after another. So `httpd` bans an
address after **30 failed requests in a row** (redirects, `301`, and
client errors, `4xx`, but for the rate limit's `429`) for **an hour**:
its requests get `403 Forbidden`, with `Retry-After`, and never reach
your files or app. Anything that works (`2xx`, `304`) wipes the count
out, and a person's pages bring their CSS, scripts and pictures with
them, which work, so visitors aren't caught. The log says who was
banned:

```
httpd: banned 203.0.113.7 for 1h after 30 failed requests in a row (404 last)
```

The address is the same one the rate limit counts (behind `cloudflared`,
the visitor's), an IPv6 one by its `/64`. Addresses on this machine and
private networks are never banned: one of them is the proxy every
visitor comes through. Bans are kept in memory (at most
`rate_limit_max` addresses), so restarting `httpd` (`sudo svc restart
httpd`) lifts them all.

```toml
ban_after = 30    # failed requests in a row (0: never ban)
ban_for = "1h"    # how long ("30m", "2h", "1d")
```

## The log

`svc logs httpd` shows a line for each request: the client's address
(behind `cloudflared`, the visitor's), the method and target, the
status and the site's name:

```
httpd: 203.0.113.7 "GET /live/longpoll?_csrf_token=REDACTED&vsn=2.0.0&token=REDACTED" 200 example.com
```

Query parameters that carry secrets are logged as `REDACTED`, so the
log doesn't keep what would let someone take over a session: any whose
name ends in `token`, `secret`, `password`, `signature`, `api_key`,
`access_key` or `session_id` (Phoenix's `token` and `_csrf_token`,
OAuth's `access_token`, S3's `X-Amz-Signature`...), and `code`, `sig`,
`auth`, `key`, `pwd`, `passwd` and `X-Amz-Credential`. The rest of the
target is logged as it came.

## What it doesn't do

HTTP/1.1 only (no HTTP/2 or 3), one request per connection to the app,
no compression, caching or access control; Let's Encrypt's
DNS check only for domains whose DNS is at Cloudflare (otherwise, the
HTTP check, which needs port 80).

<!-- commands: httpd cert -->
