---
title: Security keys
order: 6
section: system
summary: Log in, answer sudo, unlock your passwords and sign in to websites with a touch of a YubiKey or another FIDO2 key.
---

# Security keys

A security key is a small USB device, such as a YubiKey, that proves it's
you when you touch it. In Lepton, a touch can:

- log you in at a console, and answer `sudo` and `su`;
- unlock your [passwords](passwords.html);
- approve a payment in [Monero](monero.html#approving-with-a-yubikey);
- sign in to [websites in Firefox](#websites-in-firefox).

Your passwords still work as before. Any FIDO2 key with the hmac-secret
extension will do, which includes every YubiKey 5. Older, U2F-only keys
won't; `security-key info` says what yours can do.

## Logging in with a key

Plug the key in and add it. Lepton asks for your password, the key's PIN
if it has one, and two touches:

```sh
security-key add            # or: security-key add Spare, to name it
```

While the key is plugged in, the prompts then take a touch instead:

```
[sudo] password for alice (or touch your security key): 
```

The key blinks while it waits.

| Command | What it does |
|---|---|
| `security-key` | your keys, and the ones plugged in |
| `security-key add [NAME]` | add the key that is plugged in |
| `security-key remove NAME` | stop a key from logging you in |
| `security-key test` | touch a key to see which of yours it is |
| `security-key info` | what the keys plugged in can do |

Add a second key as a spare. If you lose one, log in with your password
and remove it. Don't leave a key with the computer: whoever has both can
log in as you.

### Encrypted homes

The key also opens your [encrypted home](home-encryption.html), if the
home was encrypted when you added the key. If you encrypted it later,
remove the key and add it again.

## Unlocking your passwords

The password vault keeps its own list of keys, so add the key there too:

```sh
vault key add             # the key plugged in now unlocks the vault
vault key                 # the keys that unlock it
vault key rm "Yubico YubiKey"
```

Then touch the key when `vault` or the **Passwords** window asks for the
master password.

The list is in `~/.vault/vault.keys`. Copy it along with the vault if the
key should open the copy too.

## Websites in Firefox

Add the key in a site's account settings, as a passkey or a "security
key". You don't need to add it to Lepton for this, and you can plug it in
while Firefox is open.

Firefox also sees the [passkeys in your vault](passkeys.html), as a second
security key. When both are there, the **Passwords** window opens to ask:

- **Return** uses a passkey from your vault;
- touching the YubiKey uses the YubiKey. Touch it again when it blinks,
  and type its PIN if Firefox asks.

## Limits

- The key doesn't open an [encrypted disk](disk-encryption.html) at
  startup.
- `sudo` in an SSH session waits for the key plugged into the Lepton
  machine, not yours, so type the password there.
- A key set to always ask for its PIN ("always UV") isn't supported.

## How it works

Lepton talks to the key over USB with FIDO2's CTAP2. To log you in, it
sends a fresh challenge, and checks the key's signature against the public
key it kept in `/var/lib/lepton/security-keys`. To open a vault or a home,
the key makes a secret that only it can make (hmac-secret), and that
secret unwraps the encryption key. So a copy of the vault is useless
without the key or the password.

<!-- commands: security-key -->
