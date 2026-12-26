---
title: The web server (httpd)
order: 1
section: servers
summary: Serve files or several sites with httpd, with clean addresses, redirects, HTTPS and a log.
---

# The web server: httpd

`httpd` serves a folder of files, or stands in front of a web app and takes
care of HTTPS for it.

```sh
httpd ~/public                                        # files, on http://localhost:8080/
sudo httpd -p 80 -s 443 -r ~/public                   # on the usual ports, with HTTPS
sudo httpd -p 80 -s 443 -r -x http://127.0.0.1:4000   # in front of an app
```

| Option | Config key | What it does |
|---|---|---|
| `-p PORT` | `port` | the HTTP port (8080); below 1024 needs `sudo` |
| `-s PORT` | `tls_port` | the HTTPS port |
| `-r` | `redirect_https` | send HTTP to HTTPS |
| `-x URL` | `proxy` | [pass requests to an app](web-apps.html) |
| `-f FILE` | | read a [config file](#the-config-file) |

More:

- [HTTPS certificates](certificates.html) {#certificates}{#https}
- [A web app behind httpd](web-apps.html) {#in-front-of-an-app}
- [Limits, rate limits and bans](web-limits.html) {#rate-limits}{#bans}

## Serving files

A folder's `index.html` is its page. `/sub/page/` also finds
`sub/page.html`, so addresses don't need `.html`.

These are never served: anything outside the folder, hidden files (`.git`,
`.env`), except `/.well-known/`, and lists of a folder's files.

An escaped slash, `%2F`, in an address is a slash: `/docs%2Fpage/` is
`/docs/page/`, for files and for an app behind httpd (the query is passed
on as it came).

## Keeping it running

As a [service](services.html), `httpd` starts at boot. The one that comes
with Lepton serves `/root/public` on port 8080. {#httpd} To serve your own sites,
edit its command to use a config file:

```sh
sudo svc edit httpd            # ExecStart=httpd -f /etc/lepton/httpd.toml
sudo svc enable --now httpd
```

If the [firewall](firewall.html) is on, let other machines reach it:
`sudo firewall allow 80 443` (or the ports you chose).

## The config file

Each `[site.NAME]` has a `host` and one of `root` (files), `proxy` (an
app) or `redirect` (another address):

```toml
port = 80
tls_port = 443
redirect_https = true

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

`host` can be `*`, for any name, or `*.example.com`. `cert` and `key` name
a certificate for a site, in place of the one kept for its name. A value
that `httpd` can't read stops it, with a message that names the key.

A redirect keeps the path and query, and is permanent (`301`).

## The log

`svc logs httpd` has a line for each request:

```
httpd: 203.0.113.7 "GET /live/longpoll?token=REDACTED&vsn=2.0.0" 200 example.com
```

Passwords, tokens and other secrets in addresses are written as
`REDACTED`.

## What it doesn't do

HTTP/2 and HTTP/3, compression, caching, and logins.

<!-- commands: httpd -->
