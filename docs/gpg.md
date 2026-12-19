---
title: Encryption and signatures (gpg)
order: 11
section: system
summary: Encrypt, decrypt, sign and verify files with OpenPGP keys, and check checksums.
---

# Encryption and signatures (gpg)

`gpg` encrypts and signs with OpenPGP. It is Lepton's own, but takes
GnuPG's commands and options, and the two read each other's keys and
messages.

## Your key

```
gpg --quick-gen-key "Ada Lovelace <ada@example.com>"
gpg -k                              # your keys, and others'
gpg -a --export ada@example.com     # your public key, to give out
```

It asks for a passphrase to protect the key. The key expires in three
years, unless you end the line with `default default never`.

To bring a key over from a Mac, run
`gpg -a --export-secret-keys you@example.com > key.asc` there, and
`gpg --import key.asc` here. Keys are kept in `~/.gnupg`.

## Others' keys

```
gpg --import friend.asc
gpg --recv-keys 8C4B3AC2817BB4459DD0852AFF1DE4EF4EE9B36A   # keys.openpgp.org
gpg --locate-keys friend@example.com
```

Check a key's fingerprint (`gpg -k NAME`) with its owner before you rely
on it.

## Encrypting and decrypting

```
gpg -e -r friend@example.com report.pdf     # report.pdf.gpg
gpg -a -e -r friend@example.com notes.txt   # notes.txt.asc, text to paste
gpg -c secrets.txt                          # a passphrase instead of a key
gpg -d report.pdf.gpg > report.pdf
```

Repeat `-r` for more people. Add yourself to be able to read it later.

## Signing and verifying

```
gpg --clearsign notes.txt                  # notes.txt.asc: readable, signed
gpg -b release.tar.gz                      # release.tar.gz.sig, beside the file
gpg -s -e -r friend@example.com note.txt   # signed and encrypted
gpg --verify release.tar.gz.sig            # checks release.tar.gz
```

## Checksums

```
shasum -a 256 lepton.iso
shasum -a 256 -c SHA256SUMS
```

`sha256sum`, `sha512sum`, `sha1sum` and `md5sum` work too.

<!-- commands: gpg shasum -->
