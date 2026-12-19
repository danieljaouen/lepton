---
title: HTTPS certificates (cert)
order: 2
section: servers
summary: Certificates for httpd: your own for development, and Let's Encrypt's for the internet, renewed by themselves.
---

# HTTPS certificates: cert

[`httpd`](web.html) picks a certificate by the name the browser asks for,
from those `cert` keeps. Which kind you need depends on who visits:

| For | Make it with | Trusted by |
|---|---|---|
| development | `sudo cert local NAME...` | Lepton, and computers you add its CA to |
| a site on the internet | `sudo cert letsencrypt -m EMAIL NAME...` | every browser |
| a quick test | `sudo cert self-signed NAME...` | nobody: the browser warns |
| one you already have | `sudo cert import NAME CERT KEY` | as it was |

`cert list` shows them and the days they have left.

## For development: Lepton's own CA

`cert local` signs certificates with a certificate authority (CA) of your
Lepton's own. Lepton's programs trust it, and Firefox does after a
restart. For another computer, copy the CA over and add it there:

```sh
cert ca > lepton-ca.crt
```

| System | How to add it |
|---|---|
| macOS | open it in Keychain Access, then choose **Always Trust** under Trust |
| Windows | open it, **Install Certificate**, **Trusted Root Certification Authorities** |
| Linux | copy it to `/usr/local/share/ca-certificates/`, run `sudo update-ca-certificates` |
| Firefox | Settings, Privacy & Security, View Certificates, Authorities, **Import** |

Keep the CA's key (in `/var/lib/lepton/certs/ca/`) to yourself: whoever has
it can make certificates those computers trust.

## For the internet: Let's Encrypt

Let's Encrypt checks that the name is yours by fetching a file from it. So:

1. the name's DNS record points at your public address;
2. ports 80 and 443 reach Lepton (at home, forward them in your router);
3. `httpd` is running on port 80.

```sh
sudo cert letsencrypt --staging -m you@example.com myapp.example.com   # a trial run
sudo cert letsencrypt -m you@example.com myapp.example.com www.myapp.example.com
```

`--staging` certificates aren't trusted, but let you try until it works.

### Without port 80: the DNS check

Behind a router you can't change, behind a Cloudflare Tunnel, or for a
wildcard (`*.example.com`), use the DNS check. The domain's DNS must be at
Cloudflare.

1. In Cloudflare: My Profile, API Tokens, Create Token, the **Edit zone
   DNS** template, for your zone.
2. Give Lepton the token, and ask for the certificate:

   ```sh
   sudo cert cloudflare
   sudo cert letsencrypt --dns cloudflare -m you@example.com example.com '*.example.com'
   ```

`sudo cert cloudflare --remove` forgets the token.

## Renewal

`httpd` renews Let's Encrypt certificates by itself, a month before they
end, without a restart. `sudo cert renew` does it by hand. Local and
self-signed ones last 397 days; make them again to renew them.

`httpd` speaks TLS 1.3 and 1.2, with [post-quantum](post-quantum.html) key
exchange in 1.3.

<!-- commands: cert -->
