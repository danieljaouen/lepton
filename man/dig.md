## DESCRIPTION

Ask a DNS server about a name and show its whole answer, as BIND's dig
does: the header (status, flags, the query's ID), the question, the
answer, authority and additional sections, and how long it took, from
which server, over UDP or TCP. Without `@SERVER`, the system's server
(`/etc/resolv.conf`) is asked; without a name, `.` for its NS records.

The query is made by Lepton itself: over UDP with EDNS (answers up to
1232 bytes), and again over TCP when the answer comes back cut short
(as dig does), or over TCP from the start with `+tcp`. Records Lepton
doesn't know how to show are written in the generic form, `\# LENGTH
HEX`, as dig writes them.

## OPTIONS

- `@SERVER`: the server to ask (an address or a name).
- `-p PORT`: its port (53).
- `NAME [TYPE] [CLASS]`: what to ask. TYPE is a record type: `A`
  (the default), `AAAA`, `MX`, `NS`, `TXT`, `SOA`, `CNAME`, `PTR`,
  `SRV`, `CAA`, `NAPTR`, `ANY`, or by number (`HTTPS`, `SVCB`, `DS`,
  `DNSKEY`, `TLSA`, `TYPE65`); CLASS `IN` (the default), `CH`, `HS`.
  Several names ask several questions.
- `-t TYPE`, `-c CLASS`: the type and class, before the name.
- `-x ADDRESS`: the reverse lookup: PTR for `4.4.8.8.in-addr.arpa`
  (an IPv6 address: its nibbles under `ip6.arpa`).
- `+short`: the answer's data alone, a line each.
- `+tcp` (`+vc`): ask over TCP.
- `+norecurse`: ask without recursion (the server answers from what it
  holds).
- `+noall`, `+all`; `+[no]answer`, `+[no]authority`, `+[no]additional`,
  `+[no]question`, `+[no]comments`, `+[no]stats`, `+[no]cmd`: the parts
  shown (`+noall +answer`: the answer's records alone).
- `+time=SECONDS`: how long to wait (5).

## EXIT STATUS

0 an answer came (whatever its status: NXDOMAIN too); 1 a usage
problem; 9 no answer from the server; 10 the server's name couldn't be
found.

## EXAMPLES

```
dig trylepton.app
dig github.com MX +short
dig @1.1.1.1 example.com AAAA
dig -x 8.8.8.8 +short
dig example.com +noall +answer
dig cloudflare.com HTTPS +short
```

## SEE ALSO

dns(1), nslookup(1), whois(1), ping(1), ip(1)
