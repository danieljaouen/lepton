## DESCRIPTION

Who a domain name, an IP address (or network) or an AS number belongs
to: its registrar and dates, or the organisation an address block was
given to, as the registries record it.

It asks as the usual whois clients do: IANA (`whois.iana.org`) first,
for the registry that keeps the name or number; then that registry's
server; then, where the registry points on (`.com` and `.net` names to
their registrar's server, one region's addresses to another's), that
one too. Each server's answer is shown in turn, headed `% SERVER:`.

Many domain registries no longer run WHOIS servers (ICANN let them stop
in 2025): `.app`, `.dev` and others publish their records only over
RDAP, WHOIS's successor (JSON over HTTPS). For a domain whose registry
IANA names no WHOIS server for, `whois` asks RDAP instead (through
rdap.org, which passes the question to the registry) and sums its
answer up in the same form: registrar, status, dates, name servers.

Connections go through Lepton's proxy when one is set (`proxy set`, or
`all_proxy`: Tor, say).

## OPTIONS

- `-h SERVER`: ask SERVER, not IANA (and follow from there).
- `-p PORT`: SERVER's port (43).
- `-n`: don't follow: only the first server's answer.
- `-v`: head even a single answer with its server's name.

## EXIT STATUS

0 an answer came (also "no match"); 1 a usage problem, or no server
answered.

## EXAMPLES

```
whois trylepton.app
whois google.com
whois 8.8.8.8
whois AS13335
whois -h whois.ripe.net 193.0.6.139
```

## SEE ALSO

dig(1), nslookup(1), traceroute(1)
