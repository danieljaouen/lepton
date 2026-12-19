---
title: Security keys
order: 10
section: system
summary: Log in, answer sudo, unlock your passwords and sign in to websites in Firefox with a touch of a YubiKey or another FIDO2 security key.
---

# Security keys

A security key is a small USB device, such as a YubiKey, that proves
it's you when you touch it. Lepton can use one in place of typing a
password:

- to log in at a console, and to answer `sudo` and `su`;
- to unlock your [password vault](passwords.html), in the shell and in
  the **Passwords** window;
- to approve a payment in the [Monero](monero.html#approving-with-a-yubikey)
  window;
- to sign in to [websites in Firefox](#websites-in-firefox), as a
  passkey or for two-step verification.

Your password and your master password still work as before. The key is
another way in, not the only one. Any FIDO2 key that supports the
hmac-secret extension works, which includes every YubiKey 5 and most
recent keys. `security-key info` says what a key can do. Older keys
that speak only U2F (FIDO 1) can't be used.

## Logging in with a key

Plug the key in, then add it to your account:

```sh
security-key add
```

`security-key add` asks for your password, then asks you to touch the
key twice: once to make the key's credential for your account, and once
to check it. If the key has a FIDO2 PIN, Lepton asks for the PIN too,
before the first touch. Give the key a name if you have several, for
example `security-key add Spare`. It's named after the device
otherwise, such as "Yubico YubiKey".

From then on, while the key is plugged in, the password prompts let you
touch it instead:

```
lepton login: alice
Password (or touch your security key): 

$ sudo poweroff
[sudo] password for alice (or touch your security key): 
```

The key blinks while it waits. Touch it, or type your password as
usual. When the key isn't plugged in, or is someone else's, the prompt
is the usual one and asks only for the password. `sudo` still remembers
you for 5 minutes on that terminal, whichever you used.

`su USER` takes a touch of USER's key in the same way. `sudo -S` reads a
password from standard input, so it never waits for a key.

| Command | What it does |
|---|---|
| `security-key` | your keys, and the keys plugged in |
| `security-key add [NAME]` | add the key that is plugged in |
| `security-key remove NAME` | the key no longer logs you in |
| `security-key test` | touch a key to see which of yours it is |
| `security-key info` | what the keys plugged in can do, and whether a PIN is set |

Add a second key as a spare, and keep it somewhere safe. If you lose a
key, remove it with `security-key remove NAME`, and log in with your
password meanwhile. root may list everyone's keys (`sudo security-key`)
and remove a key from any account (`sudo security-key remove -u USER
NAME`).

Anyone who has both your key and your computer can log in as you with a
touch, as anyone who knows your password can. So don't leave the key
plugged in, or with the computer, when you're away from it.

### Encrypted homes

If your home is [encrypted](users.html#encrypted-homes), a key you add
opens it as well, as your password does. Lepton wraps the home's key
with a secret that only that key can make. So a touch at the login
prompt logs you in and opens your home, and nobody can open the home
without the key itself.

That's set up when you add the key. If you encrypt your home after
adding a key, the key still logs you in, but your home stays locked
until you type `home unlock` (with your password). To make the key open
the home too, remove the key and add it again. `security-key` says
which of your keys open your encrypted home.

## Unlocking your passwords with a key

The vault has keys of its own, which you add with `vault key add`:

```sh
vault key add             # the key plugged in now unlocks the vault
vault key                 # the keys that unlock it
vault key rm "Yubico YubiKey"
```

`vault key add` unlocks the vault first, then asks for two touches.
Then, while the key is plugged in:

- `vault` asks for `Master password (or touch your security key):`;
- the **Passwords** window says "Or touch your security key." on its
  locked screen, and unlocks when you touch the key. It also does this
  when it opens for a passkey.

The key doesn't simply vouch for you here. The vault's key is wrapped
with a secret that only your key can make (FIDO2's hmac-secret), so the
key opens the vault in the same way the master password does. Neither a
copy of the vault file nor the computer is enough without it. The key
slots are kept next to the vault, in `~/.vault/vault.keys`. Copy that
file along with the vault if you want the key to unlock the copy too.

A key you add for the vault is separate from the one for logging in,
even when it's the same YubiKey, so add it to both if you want both.

## Websites in Firefox

Firefox uses the key for websites too: as a passkey, or as a "security
key" for two-step verification, wherever a site offers one (GitHub,
Google, Microsoft, Cloudflare and many others). You don't need to add the
key to Lepton for this. Add it in the site's account settings, and the
site keeps its own credential on the key.

When Firefox starts, Lepton makes the keys plugged in yours, so that
Firefox, which runs as you, can open them. Keys plugged in later are
made yours as well, so you can plug the key in while Firefox is open.
Lepton has no udev to do this for it, as other Linux systems do.

Firefox also has Lepton's own passkeys, which are kept in your
[vault](passwords.html#passkeys), and it sees them as a second security
key. When both are there, Firefox asks you to choose one before every
request, and the **Passwords** window opens to ask:

- **Return** (or **Use Passwords**) uses a passkey from your vault;
- touching the YubiKey uses the YubiKey, and the window closes;
- **Escape** leaves it to the YubiKey, which keeps blinking until you
  touch it.

The site then asks the key you chose. With the YubiKey, touch it again
when it blinks, and type its PIN if Firefox asks for one (sites that
want "user verification" ask). Without the YubiKey plugged in, Firefox
goes straight to your vault's passkeys, as before.

## How it works

Lepton talks to the key with FIDO2's CTAP2, over USB, as browsers do.

- Each key you add gets a credential that the key itself keeps secret.
  To log you in, Lepton sends a fresh random challenge, and the key signs
  it when you touch it. Lepton checks the signature with the public key
  it kept when you added the key, and checks that the key's signature
  counter went up, which a cloned key's wouldn't.
- The credential's hmac-secret is 32 bytes that only that key can make,
  from a salt Lepton keeps. Lepton uses it to wrap the key of your
  encrypted home and of your vault (AES-256-GCM). The salt and the
  secret travel to and from the key encrypted, under a key the two
  agree on for each use (ECDH, FIDO's PIN/UV protocol 2, or 1 on older
  keys).
- The registrations for logging in are kept in
  `/var/lib/lepton/security-keys`, which only root can read.
- A touch is enough: Lepton doesn't ask for the key's PIN except when
  you add a key that wants it. A key set to always ask for its PIN
  (YubiKey's "always UV") isn't supported.

Some limits:

- The key works at the console's login prompt and in terminals. It
  doesn't replace the disk password asked for at startup when the
  [data partition is encrypted](getting-started.html#encrypting-the-data-partition),
  or the password that SSH sessions ask for to open an encrypted home.
- `sudo` in an SSH session offers the key plugged into the Lepton
  machine, not the one at your end, so type the password there.

<!-- commands: security-key -->
