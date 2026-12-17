---
title: Passwords
order: 18
section: desktop
summary: A password manager like 1Password, on the desktop and in the shell. It keeps logins, secure notes, cards and passkeys in an encrypted vault, and has one-time codes, a password generator and an audit.
---

# Passwords

Lepton has a password manager. It keeps your logins, secure notes,
cards and [passkeys](#passkeys) in a vault: a file encrypted with a master password that only you
know. Use it from the classic desktop's **Passwords** window or from the
shell with `vault`. Both work on the same vault, and unlocking it in one
unlocks it in the other.

## Make your vault

On the [classic desktop](desktop.html#the-classic-desktop), double-click
the **Passwords** icon (the padlock), or choose **Start → Passwords**.
The first time, it asks for a master password, twice. In the shell:

```sh
vault init
```

The master password must be at least 8 characters, and nothing can
recover it: if you forget it, the vault can't be opened. A few unrelated
words make a strong password that you can remember.

## The Passwords window

- On the left are your items, favourites first, with a search field
  above them. Type to search titles, user names, websites, tags and
  notes, and press Escape to clear the search. Up and Down choose an
  item.
- On the right is the item you chose. Passwords and card codes show as
  stars until you click **Show**. **Copy** puts a field on the
  clipboard, and Return copies the password. If a login has one-time
  passwords, you see the current code and the seconds it has left. A
  coloured line under the password shows its strength: red is weak,
  yellow is fair and green is good.
- **New** (Ctrl+N) adds a login, a secure note or a card. A new login
  comes with a generated password, and the **New** button next to the
  password field makes another one. **Edit** (Ctrl+E) changes the item,
  and keeps the old password in its history. Tab moves between fields,
  and Return or Ctrl+S saves. In the notes field, Return starts a new
  line.
- **Delete** removes the item after you confirm.
- **Generator** makes a password for you to copy. You choose its length
  and whether it has symbols.
- **Lock** (Ctrl+L) locks the vault.

Ctrl+F goes to the search field, Ctrl+C copies the password, and Ctrl+V
pastes into a field.

## In the shell

```sh
vault add GitHub username=dan url=https://github.com   # with a generated password
vault add -p Bank username=me                           # type the password instead
vault add -k note "Alarm code" notes="1234, then ring twice"
vault add -k card Visa cardholder="Dan" number=4111111111111111 expiry=12/29 code=123
vault list                      # or: vault list git, vault list -t work
vault show github               # secrets hidden; -r shows them
vault copy github               # the password, to the clipboard
vault copy github username
vault get github                # print it, for scripts: $(vault get github)
vault otp github                # the current one-time code
vault edit github url=https://github.com/login tags=work,code
vault edit -g github            # a new generated password
vault rm github
vault generate -n 32            # a password, not saved anywhere
```

To name an item, give its title, the start of its ID (from `vault
list`), or any part of its title that matches only that item.

Set fields with `FIELD=VALUE`. `FIELD=` removes a field. Any name that
isn't one of the kind's own fields makes a new field, such as
`pin=1234`. `tags=` takes a list separated by commas, and
`favorite=true` puts an item at the top of the list.

Everything you type after `=` stays in your shell's history. To type a
password, use `-p` instead of `password=`.

## Locking

The vault locks itself 10 minutes after you last used it. Restarting
Lepton also locks it.

- `vault unlock -t 60` waits for an hour without use before it locks.
- `vault unlock -t 0` keeps it unlocked until you lock it yourself.
- `vault lock`, or **Lock** in the window, locks it at once.

When the vault is locked, `vault` asks for the master password first,
or for a touch of your [security key](#security-keys).

The vault's key is kept only in memory, and only while the vault is
unlocked. Each user has their own vault, and unlocking yours doesn't
unlock anyone else's.

## Security keys

A YubiKey or another FIDO2 security key can unlock the vault with a
touch, in place of the master password. Plug it in and add it:

```sh
vault key add             # unlocks the vault, then asks for two touches
vault key                 # the keys that unlock it
vault key rm "Yubico YubiKey"
```

Then, while the key is plugged in, `vault` asks for `Master password (or
touch your security key):`, and the **Passwords** window says "Or touch
your security key." when it is locked, or when it opens for a passkey.
The key blinks; touch it and the vault unlocks.

The key opens the vault in the same way the master password does: the
vault's key is wrapped with a secret that only that key can make. The
master password still works, so keep it. See [Security
keys](security-keys.html) for more, and for logging in and `sudo` with
the same key.

## The clipboard

When you copy a password, card code or one-time code, Lepton takes it off
the clipboard after 45 seconds, unless you have copied something else
since. In UTM the clipboard is shared with your Mac, so you can copy a
password in Lepton and paste it on the Mac (see [Sharing it with your
Mac](system.html#sharing-it-with-your-mac-utm)).

## One-time passwords

To add a site's two-factor codes to a login, give its setup key as
`otp`. The setup key is the text shown under the QR code; an
`otpauth://` link works too:

```sh
vault edit github otp=JBSWY3DPEHPK3PXP
vault otp github
```

These are TOTP codes (RFC 6238), the same codes that authenticator apps
show.

## Passkeys

A passkey signs you in to a website without a password: the site keeps
a public key, and your vault keeps the private key that proves it's you.
Lepton keeps passkeys in your vault, encrypted with everything else, and
[Firefox](apps.html) uses them.

To make one, choose to add a passkey (or a "security key") in a site's
account settings. To use one, choose to sign in with a passkey. Either
way, the **Passwords** window opens and asks first:

- the site, and the account (with several passkeys for a site, choose
  one with the arrow keys);
- the master password, if the vault is locked;
- **Return** allows it, **Escape** or closing the window doesn't.

Firefox sees Lepton as a security key: a virtual USB key that Lepton
makes for you when Firefox starts. Firefox may say "security key" or
"USB" where other systems say "passkey"; it's the same thing. When a
real security key (a YubiKey) is plugged in too, Firefox asks you to
choose between them first: the window asks whether to use Passwords
(Return), or you touch the YubiKey (see [Websites in
Firefox](security-keys.html#websites-in-firefox)). Because
the window asks every time, and the vault needs its master password,
sites that ask for "user verification" accept it.

Passkeys show in the vault as items of the kind `passkey`, with the site
and the account; their private keys are never shown. Delete an item to
delete its passkey (then remove it from the site's settings too). A new
passkey for the same site and account replaces the old one.

When none of your passkeys is for the site (for example, a site asks
for a passkey you made on your phone), Firefox says so. There is no
prompt, and the site may say only that it failed. Signing in another
way, such as an authenticator app, gets you past that.

Some sites, such as Google, decide by the browser that it can't use
passkeys. Firefox on Linux has no passkey store of its own, so they
don't offer one. Most of these sites let you add a "security key" for
two-step verification instead, and that works.

Some limits:

- Firefox only (Lepton's other programs don't sign in to websites).
- Passkeys stay on this machine: they aren't synced to a phone or
  another computer. `vault export` includes them, so a backup keeps
  them.
- Passkeys made on a phone, or in another password manager, can't be
  brought in: sites let you add a second passkey instead.

## Checking your passwords

`vault audit` lists weak passwords, and passwords used by more than one
item, like 1Password's Watchtower. To give an item a strong new
password, run `vault edit -g ITEM`, then change the password on the
website too.

## Moving from another password manager

Export your passwords as CSV from 1Password, Bitwarden, Chrome, Firefox,
Safari or LastPass, then import them and delete the export:

```sh
vault import passwords.csv
rm passwords.csv          # it isn't encrypted
```

`vault import` finds the columns by their names: title or name, url,
username, password, otp or totp, notes, and tags.

To export, `vault export` writes your items as JSON and `vault export
--csv` writes them as CSV. Use this for a backup or to move to another
password manager. Exports aren't encrypted, so keep them safe.

## The vault file

The vault is `~/.vault/vault`, or whatever file `$VAULT_FILE` names.
Only you can read it. Before each change, Lepton keeps the previous
version as `~/.vault/vault.old`. The security keys that unlock it are in
`~/.vault/vault.keys`.

To back up the vault, copy the file anywhere: a copy is as safe as your
master password. On an installed Lepton, it is kept with your home
directory.

How it is encrypted:

- A random 256-bit key encrypts your items with AES-256-GCM.
- That key is itself encrypted with a key made from your master
  password by **Argon2id** (64 MiB of memory, 3 passes, a random salt),
  the memory-hard password hash of RFC 9106. Each guess at your master
  password costs an attacker 64 MiB as well as time, which makes
  guessing on graphics cards and custom chips slow and expensive. It
  takes a few seconds when you unlock (longer where UTM emulates the CPU,
  as on an iPad); the vault stays unlocked until it locks again.

Vaults made before Lepton 1.25 use PBKDF2-HMAC-SHA256 (600,000
iterations). They still open; `vault status` says which a vault uses,
and `vault upgrade` (or changing the master password with `vault
passwd`) moves it to Argon2id, keeping your items as they are.

Only symmetric cryptography is involved (AES-256, SHA-256, BLAKE2b),
which quantum computers don't break: the best known quantum attack only
halves a key's strength, leaving AES-256 with 128 bits. Your master
password matters more: make it a long passphrase.

With a wrong password, or if the file has been changed in any way, the
vault doesn't decrypt. `vault passwd` changes the master password.

<!-- commands: vault -->
