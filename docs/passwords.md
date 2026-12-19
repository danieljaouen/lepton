---
title: Passwords
order: 10
section: apps
summary: A password manager for logins, notes, cards and one-time codes, on the desktop and in the shell.
---

# Passwords

Lepton keeps your logins, secure notes, cards and
[passkeys](passkeys.html) {#passkeys} in a **vault**, encrypted with a
master password. Use it from **Passwords** on the desktop, or with `vault`
in the shell. Unlocking it in one unlocks it in the other.

## Make your vault

Open **Passwords**, or run `vault init`, and choose a master password.
Nothing can recover it if you forget it. A few unrelated words make a
strong one that you can remember.

## The Passwords window

Type to search, and choose an item with Up and Down.

| Key or button | What it does |
|---|---|
| **New** (Ctrl+N), **Edit** (Ctrl+E) | add an item, change it; Ctrl+S saves |
| **Copy**, or Return | copy the password |
| **Show** | show it |
| **Generator** | make a password |
| **Lock** (Ctrl+L) | lock the vault |

New logins get a generated password. The line under a password shows its
strength.

A password you copy leaves the [clipboard](clipboard.html) after 45
seconds.

## In the shell

```sh
vault add GitHub username=dan url=https://github.com   # with a generated password
vault add -p Bank username=me                           # type the password instead
vault add -k note "Alarm code" notes="1234, then ring twice"
vault list                      # vault list git: those that match
vault show github               # -r: with its secrets
vault copy github               # the password, to the clipboard
vault get github                # print it, for scripts
vault edit github tags=work,code
vault edit -g github            # a new generated password
vault rm github
vault generate -n 32            # a password, not saved anywhere
```

Name an item by its title, or any part of it that matches only that item.
What you type after `=` stays in your shell's history, so use `-p` for
passwords.

## Locking

The vault locks after 10 minutes without use, and when Lepton restarts.
`vault unlock -t 60` waits an hour, `-t 0` never locks it, and
`vault lock` locks it now.

A YubiKey can unlock it with a touch: see
[Security keys](security-keys.html#unlocking-your-passwords).

## One-time codes

To keep a site's two-factor codes here, give the text shown under its QR
code:

```sh
vault edit github otp=JBSWY3DPEHPK3PXP
vault otp github                # the current code
```

## Weak passwords

`vault audit` lists weak passwords, and those used more than once.

## Moving in and out

Export a CSV file from 1Password, Bitwarden, Chrome, Firefox, Safari or
LastPass, then:

```sh
vault import passwords.csv
rm passwords.csv          # it isn't encrypted
```

`vault export` writes everything out as JSON (`--csv`: as CSV), without
encryption.

## The vault file

The vault is `~/.vault/vault`, and the version before the last change is
`~/.vault/vault.old`. To back it up, copy it anywhere: a copy is as safe
as your master password. `vault passwd` changes the master password.

The items are encrypted with AES-256-GCM. Argon2id turns your master
password into the key, which makes guessing it slow and expensive.

<!-- commands: vault -->
