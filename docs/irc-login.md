---
title: IRC accounts and Tor
order: 10
section: network
summary: Log in to your IRC account with a password or a key, and reach Libera.Chat and OFTC over Tor.
---

# IRC accounts and Tor

To have an account, register your nick once, inside [`irc`](irc.html), and
follow the e-mail you get:

```
/msg NickServ REGISTER PASSWORD EMAIL
```

## Logging in with a password

Add this line to `~/.config/lepton/irc`. It logs you in as you connect:

```
sasl libera ACCOUNT PASSWORD
```

## Logging in with a key

With a key there is no password in your settings. Libera.Chat, OFTC and
most other networks support it.

1. **Make the key**, in a terminal:

   ```
   irc cert libera
   ```

   It is kept in `~/.config/lepton/irc-certs/libera.pem`, and added to
   your settings.

2. **Connect and log in once with your password**: `irc libera`, then

   ```
   /msg NickServ IDENTIFY ACCOUNT PASSWORD
   ```

3. **Add the key to your account**:

   ```
   /msg NickServ CERT ADD
   ```

4. **Delete the `sasl` line** from your settings, if you had one. From now
   on the key logs you in.

Anyone with the key's file can log in as you. If it's lost, make a new one
with `irc cert libera --new`, add it, and remove the old one
(`/msg NickServ CERT LIST`, then `CERT DEL FINGERPRINT`).

A certificate from irssi or WeeChat works too. Put it and its key,
unencrypted, in one `.pem` file, and name it in your settings:

```
cert libera ~/.config/lepton/irc-certs/libera.pem
```

## Over Tor

First turn [Tor](tor.html) on:

```
sudo tor setup
sudo svc start tor
```

### Libera.Chat

Libera.Chat takes Tor connections only with a key, and only for an account
made without Tor.

1. Without Tor, set up [logging in with a key](#logging-in-with-a-key).
2. Add a network for it to `~/.config/lepton/irc`, with the same key:

   ```
   network libera-tor palladium.libera.chat 6697 tor
   cert libera-tor ~/.config/lepton/irc-certs/libera.pem
   ```

3. Connect with `irc libera-tor`.

That name leads to Libera.Chat's onion service, by a line in Lepton's
`/etc/tor/torrc`. "Public-key (NOT password) SASL authentication is
required" means that the key is missing.

### OFTC

OFTC needs no account. Add this line, and connect with `irc oftc-tor`:

```
network oftc-tor irc.oftc.net 6697 tor
```

Some channels refuse Tor. Logging in, and `/msg NickServ set cloak on`,
usually helps.

### Any other network, once

```
all_proxy=socks5h://127.0.0.1:9050 irc NETWORK
```

<!-- commands: irc tor -->
