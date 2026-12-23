## DESCRIPTION

A web server: it serves the files in DIR (the current directory by
default), or, with `-x`, passes every request on to the web app at
APP_URL (a Phoenix app, say), adding `X-Forwarded-For`, `-Proto`,
`-Host` and `-Port` (keeping a proxy's own `-Proto`, `-Host` and
`-Port` when it connects from this machine or a private network: a
Cloudflare Tunnel's), and passing WebSockets through. Headers naming
the browser's address (`CF-Connecting-IP`, `X-Real-IP`, a list in
`X-Forwarded-For`) are passed on from such a proxy only. With `-s` it
serves HTTPS too, choosing the certificate by the name asked for, from
those `cert` keeps. It answers Let's Encrypt's challenges, and renews
Let's Encrypt certificates within 30 days of expiry, twice a day.

It runs until interrupted (Ctrl-C), or as a service: `sudo svc start
httpd` serves `~/public` (root's) on port 8080.

Files are served with the rights of the account that started it (the
password hashes never, but to root), and only from inside DIR: a
symbolic link leading out of it is refused (403). `/sub/page/` serves
`sub/page.html` when there's no `sub/page/index.html` (the address
stays). Hidden files (`.git`, `.env`) aren't served, but for
`/.well-known/`, and folders aren't listed. An escaped slash in the
path (`%2F`, `%2f`) is a slash, for files, for the app behind `-x` and in
the log; the query is kept as it came. Ports below 1024 (80,
443) need root: `sudo httpd -p 80`. The app behind `-x` runs as itself;
as a service it can run as the `www-data` account (`User=www-data`, see
svc(1)).

The URL and each header line may be up to 64 KiB, and the headers
256 KiB in all (beyond: `414` or `431`), sent within 20 seconds (`408`);
the body is passed on as it comes (up to `-b`; `413`), and one two
servers could read two ways is refused (`400`), as are chunks or trailers
looser than RFC 9112 and request targets that aren't a path or URL. At
most 1024 connections are open at once (`503`).

An address that gets 30 failed requests in a row (`301`s and `4xx`, not
`429`) is banned for an hour (`403`, with `Retry-After`; `ban_after`,
`ban_for` in CONFIG); one that works wipes the count out. Addresses on
this machine and private networks (a proxy in front) are never banned;
restarting `httpd` lifts every ban.

Each request is logged (`svc logs httpd`) with the client's address,
the method and target, the status and the host. Query parameters that
carry secrets (names ending in `token`, `secret`, `password`,
`signature`, `api_key`, `access_key`, `session_id`, and `code`, `sig`,
`auth`, `key`, `pwd`, `passwd`, `X-Amz-Credential`) are logged as
`REDACTED`.

## OPTIONS

- `-p PORT`: HTTP on PORT (8080).
- `-s PORT`: HTTPS on PORT too.
- `-x APP_URL`: pass requests to the app at APP_URL (`http://HOST:PORT`).
- `-b MAX_BODY`: the largest request body passed on to the app, as
  `100M` (bytes, or K, M, G); larger ones get `413`. No limit by default.
- `-l RATE`: at most RATE requests per client address, as `120/m` (or
  `/s`, `/h`; a number alone is per minute); beyond, `429` with
  `Retry-After`. Behind a proxy on this machine or a private network
  (cloudflared) the address is its `CF-Connecting-IP`, else the last
  public one in `X-Forwarded-For`. No limit by default. At most
  `rate_limit_max` (100,000) counts are kept; when full, new addresses
  are let through uncounted until old counts are swept.
- `-c CERT -k KEY`: the certificate for names `cert` has none for.
- `-r`: send plain HTTP to HTTPS (except Let's Encrypt's challenges).
- `-f CONFIG`: sites from CONFIG (TOML: `port`, `tls_port`,
  `redirect_https`, `max_body`, `max_connections`, `rate_limit`,
  `rate_limit_max`, `ban_after`, `ban_for`, and
  `[site.NAME]` tables with `host` and `root`, `proxy` or `redirect`
  (an address every request is sent on to, with a 301, keeping its
  path and query: `www.` to the name without it), optionally
  `cert`, `key` and `rate_limit`: a site's own is counted on its own,
  and `"off"` exempts it).

Ports below 1024 need root.

## EXAMPLES

    httpd ~/public
    httpd -x http://127.0.0.1:4000
    sudo httpd -p 80 -s 443 -r -x http://127.0.0.1:4000
    httpd -l 120/m -x http://127.0.0.1:4000
    sudo httpd -f /etc/lepton/httpd.toml

## SEE ALSO

cert(1), svc(1), curl(1), https://trylepton.app/docs/web.html
