## DESCRIPTION

Make and keep TLS certificates for `httpd`, in `/var/lib/lepton/certs`
(`NAME.crt`, `NAME.key`). `httpd` picks each by the names in it. Making,
renewing and removing them needs root.

## COMMANDS

- `list` (or nothing): the certificates, their days left, names and issuer.
- `local HOST...`: a certificate for HOSTs (names or addresses) from
  Lepton's local CA, made the first time. Lepton and its Firefox trust
  it; add `cert ca` to other computers for theirs to.
- `self-signed HOST...`: a certificate nobody trusts, for a quick test.
- `letsencrypt [-m EMAIL] [--staging] [--dns cloudflare] DOMAIN...`: a
  certificate from Let's Encrypt. Each DOMAIN must point at this machine,
  with `httpd` answering on port 80 (it answers the HTTP-01 challenge).
  `--dns cloudflare` checks a DNS record instead (DNS-01), added and
  removed through Cloudflare's API: nothing need reach this machine
  (behind NAT, a Cloudflare Tunnel), and DOMAIN may be a wildcard
  (`'*.example.com'`). `--staging` uses Let's Encrypt's test service.
- `cloudflare [--remove]`: ask for a Cloudflare API token ("Edit zone
  DNS"), check it with Cloudflare and keep it, for `--dns cloudflare`
  and its renewals; `--remove` forgets it.
- `renew`: renew Let's Encrypt certificates with less than 30 days left
  (a running `httpd` does this by itself, twice a day).
- `import NAME CERT KEY`: keep a certificate (and chain) and key made
  elsewhere, as NAME.
- `rm NAME`: remove one.
- `ca`: print the local CA's certificate (PEM), to add to other computers.
- `trust`: trust the local CA in Lepton's Firefox again (after
  installing Firefox, say).

## EXAMPLES

    sudo cert local myapp.local localhost 127.0.0.1
    sudo cert letsencrypt -m you@example.com myapp.example.com
    sudo cert cloudflare
    sudo cert letsencrypt --dns cloudflare example.com '*.example.com'
    cert ca > lepton-ca.crt

## FILES

- `/var/lib/lepton/certs/`: the certificates and keys.
- `/var/lib/lepton/certs/ca/`: the local CA (keep its key private).
- `/var/lib/lepton/certs/acme/cloudflare.token`: the Cloudflare API
  token (root only).

## ENVIRONMENT

`CLOUDFLARE_API_TOKEN`: used instead of the kept token when set.

## SEE ALSO

httpd(1), https://trylepton.app/docs/certificates.html
