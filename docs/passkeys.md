---
title: Passkeys
order: 11
section: apps
summary: Sign in to websites in Firefox without a password, with passkeys kept in your vault.
---

# Passkeys

A passkey signs you in to a website without a password. Lepton keeps yours
in your [vault](passwords.html), and [Firefox](firefox.html) uses them.

To make one, choose to add a passkey, or a "security key", in the site's
account settings. To use it, choose to sign in with a passkey. Either way,
the **Passwords** window opens and shows the site and the account:

- **Return** allows it. If the vault is locked, it asks for the master
  password first.
- **Escape** refuses.

Firefox may speak of a "security key" or "USB": it sees Lepton as one. If
you also have a YubiKey plugged in, see
[Websites in Firefox](security-keys.html#websites-in-firefox).

To delete a passkey, delete its item in the vault, and remove it from the
site's settings.

## When it doesn't work

- **The site finds no passkey**: the one you have for it may be on your
  phone. Sign in another way and add a second one here.
- **The site offers no passkeys** in Firefox on Linux, as Google does: add
  a "security key" for two-step verification instead.

Passkeys stay on this machine. `vault export` includes them, but they
can't be brought in from a phone or another password manager.
