---
title: Post-quantum encryption
order: 14
section: network
summary: Which of Lepton's connections are safe from a future quantum computer.
---

# Post-quantum encryption

Someone could record your traffic today and decrypt it with a quantum
computer years from now. To prevent that, Lepton's encrypted connections
use a key exchange that combines ML-KEM-768 with X25519, whenever the other
side supports it:

| Connection | Key exchange |
|---|---|
| HTTPS and other TLS 1.3: `curl`, git, mail, IRC, downloads, [httpd](certificates.html) | `X25519MLKEM768` |
| [SSH](ssh.html): `ssh`, `scp`, `rsync`, `sshd` | `mlkem768x25519-sha256` |
| [Firefox](firefox.html) | `X25519MLKEM768` |

A server without it gets the usual X25519. `ssh -v` names the exchange a
connection used.

Files encrypted with a password (the [vault](passwords.html), the
[disk](disk-encryption.html), [homes](home-encryption.html) and
[backups](backups.html)) use AES-256, which quantum computers don't break.

Wi-Fi's WPA2 has no such mode. A long passphrase protects it, and TLS and
SSH protect what goes over it.
