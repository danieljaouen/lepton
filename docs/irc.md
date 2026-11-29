---
title: IRC
order: 15
section: network
summary: Chatting on IRC with irc, laid out as irssi is, with the shell's keys, over TLS.
---

# IRC

`irc` is an IRC client laid out as irssi is: a window per channel and
per private conversation, a status bar, a line to type in. It's
Lepton's own, written in Elixir, and it's **IRC** on the desktop's
Start menu.

```
irc libera
```

connects to Libera.Chat (`oftc` is there too, and any server:
`irc irc.example.net`, `irc host:6667`). Then:

```
/join #lepton
hello, everyone
```

<!-- commands: irc -->

## The screen

- On top, the channel's topic.
- The window's text: who said what (each nick in a colour of its own,
  yours in bold, lines that mention you highlighted), joins, parts and
  the rest. Long lines wrap under the text.
- The status bar: the time, your nick, the window (`2:#lepton`, with the
  channel's modes) and `Act:`, the windows where something happened
  since you looked: grey for joins and the like, white for messages,
  pink for a mention of your nick (or a highlight word) and private
  messages.
- The input line, `[#lepton]` before it.
- On a wide terminal (100 columns or more), a window list down the left;
  `C-x w` shows or hides it.

Window 1 is the status window, where servers' messages go; each channel
you join and each person you `/query` (or who writes to you) gets the
next number. When you come back to a window, a line (the trackbar)
marks where you were when you left it.

On the desktop, mentions, private messages and invitations also pop up
as a [notification](desktop.html) (who, where, what they said), except
for the window you're looking at while the IRC window has the keyboard.
Click one and the IRC window comes forward, on that channel or
conversation. The IRC window's title (and its taskbar button) says
where you are: `IRC: #lepton`.

## Keys

The input line edits as the [shell's](shell.html) does: `C-a`, `C-e`,
`C-b`, `C-f`, `M-b`, `M-f`, `C-w`, `M-d`, `C-k`, `C-u`, `C-y`, `C-t`,
`M-t`; `C-p` and `C-n` go through what you typed before, and `C-r` picks
from it with [fzf](fzf.html). Tab completes nicks (at the start of a
line with `: `, ready to address them), commands and channels; Tab again
gives the next match.

| Key | Does |
|---|---|
| `M-1` .. `M-9`, `M-0` | windows 1 to 10 (`M-q` .. `M-p`: 11 to 20) |
| `M-a` | the next window with something new, mentions first |
| `M-n`, `M-p` (`M-→`, `M-←`) | the next, the previous window |
| `C-x b` | pick a window by typing part of its name (or `/go NAME`) |
| `C-x o` | back to the last window |
| `C-x k` | close the window (leaving its channel) |
| `C-x w` | show or hide the window list |
| `PgUp`, `PgDn` (`M-v`, `C-v`) | scroll back, forward |
| `M-<`, `M->` | the oldest line, the newest (`C-l` too) |
| `C-s` | find a line in the window (fzf) and scroll to it |
| `C-c`, `C-g` | empty the input line |
| `C-x C-c` | quit (as `/quit`) |

With the mouse, the wheel scrolls and a click in the window list goes
to that window.

## Commands

`/help` lists them, `/help join` explains one; `man irc` has them all.
The ones you'll use most:

- `/join #channel`, `/part`, `/close` (`/wc`)
- `/list`: every channel on the server, busiest first, in fzf; type
  parts of a name or topic and Enter joins it (`/list -min 100`: only
  those with more than 100 people; `/list #elixir*`: names matching)
- `/msg nick text`, `/query nick`, `/me waves`
- `/nick newnick`, `/away gone for lunch`, `/away`
- `/topic`, `/names`, `/whois nick`
- `/connect network`, `/disconnect`, `/quit`

## When the connection drops

Connections get lost: a server restarts, the network goes away, a Tor
circuit breaks. `irc` notices, even when nothing says so: when a server
has been quiet for a minute it sends a PING, and with no answer a minute
later it takes the connection for dead (a "ping timeout"). Then it
connects again by itself, after 5 seconds, then 10, 30, a minute, 2
minutes and every 5 minutes after that, until it's back. The status bar
counts down to the next try; each channel's window says it was
disconnected and why. Once back, you're in your channels again, and you
stay in the window you were reading.

`/disconnect NETWORK` stops the trying; `/reconnect NETWORK` tries now.

## Logs

Every channel and conversation is logged, as irssi's autolog does: a
file each, `~/irclogs/NETWORK/NAME.log` (`~/irclogs/libera/#elixir.log`,
`~/irclogs/libera/friend.log`), each line with its date and time, in
plain text, so `rg`, `less` and `grep` read them:

```
--- Log opened Sun Nov 29 14:02:00 2026
2026-11-29 14:02 <bob> has anyone tried the new release?
2026-11-29 14:03 * amy waves
--- Day changed Mon Nov 30 2026
2026-11-30 09:15 -!- joe [~joe@host] has joined #elixir
```

They're readable only by you. When you join a channel again (or someone
writes to you again), its window starts with the last 100 lines of its
log, dimmed, so you see where things were.

- `/log`: where this window's log is.
- `/log off`, `/log on`: stop or start logging this window (until `irc`
  quits).
- `/log search WORDS`: every log's lines in [fzf](fzf.html), newest
  first; Enter goes to that window.

`log off` in the settings keeps no logs at all; `logdir ~/chat` keeps
them elsewhere.

## TLS and accounts

Connections use TLS on port 6697 and check the server's certificate
against the same authorities as Firefox and git (and your Lepton's local
one); a certificate for another name, or from an authority Lepton
doesn't know, is refused with a message saying so. `plain` in a
network's line (or `irc --plain host`) connects without encryption, on
port 6667; `insecure` keeps TLS but skips the certificate check (for a
server with a self-signed certificate).

Connections go through Lepton's [proxy](proxy.html) when one is set
(`proxy set`, or `all_proxy` for one command), so `irc` can reach IRC
over [Tor](tor.html): see [Over Tor](#over-tor).

To log in to your account (NickServ) as you connect, give `irc` your
account and password with a `sasl` line (below): it uses SASL PLAIN,
inside the TLS connection. Or log in with a key, and no password at
all: [below](#logging-in-with-a-key).

## Logging in with a key

Instead of a password, `irc` can log you in to your account with a key:
a client certificate it shows in its TLS connection, which the
network's NickServ knows by its fingerprint (CertFP), and SASL
EXTERNAL, which logs you in by it as you connect. There's no password in
your settings, nothing to type, and nothing a server or a phishing page
could take and reuse. Libera.Chat and OFTC support it, as do most
networks running Atheme or Anope services.

You need an account first: register your nick once, with a password
(`/msg NickServ REGISTER PASSWORD EMAIL`, then the e-mail's
instructions). Then:

1. **Make the key** (in a terminal, not inside `irc`):

   ```
   irc cert libera
   ```

   This makes a key and a certificate (P-256, valid ten years) in
   `~/.config/lepton/irc-certs/libera.pem`, readable only by you, adds
   `cert libera ~/.config/lepton/irc-certs/libera.pem` to your settings,
   and shows its fingerprints. Run it again to see them; `irc cert
   libera --new` makes a new one.

2. **Connect and log in once with your password**: `irc libera`, then

   ```
   /msg NickServ IDENTIFY ACCOUNT PASSWORD
   ```

   (or keep the `sasl libera ACCOUNT PASSWORD` line for this one
   connection).

3. **Add the certificate to your account**:

   ```
   /msg NickServ CERT ADD
   ```

   NickServ adds the one you're connected with, and says so. `/whois
   yournick` shows its fingerprint (`has client certificate fingerprint
   ...`), the same SHA-512 one `irc cert` printed.

4. **Take the password out**: delete the `sasl libera ...` line from
   `~/.config/lepton/irc`, if you had one. From now on `irc` logs in with
   the certificate, using SASL EXTERNAL; the status window says `You are
   now logged in as ...` as you connect.

The same steps work on OFTC (`irc cert oftc`, `/msg NickServ CERT
ADD`). Keep `irc-certs` private, as you would an SSH key: anyone with
the file can log in as you. If it's lost or copied, make a new one with
`--new`, add it, and remove the old one (`/msg NickServ CERT DEL
FINGERPRINT`; `/msg NickServ CERT LIST` lists them).

A certificate you already use (from irssi or WeeChat, say, or made with
OpenSSL on another machine) works too: put the certificate and its key,
unencrypted, in one PEM file and name it with a `cert` line
(`cert libera ~/.config/lepton/irc-certs/libera.pem`). With OpenSSL:

```
openssl req -x509 -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
  -nodes -days 3650 -subj /CN=yournick -keyout key.pem -out cert.pem
cat cert.pem key.pem > libera.pem
```

An irssi `.pem` (its `tls_cert`) is usually one already.

If the login fails, the status window says so and why: usually that
the certificate isn't on your account yet (step 3).

## Over Tor

With [Tor](tor.html) running, `irc` can reach networks through it, so
they don't see your address and your network doesn't see where you
chat. A `tor` in a network's line sends it through Tor always;
`all_proxy=socks5h://127.0.0.1:9050 irc NETWORK` does it once.

First, Tor itself (once):

```
sudo tor setup
sudo svc start tor
tor check
```

### Libera.Chat

Libera.Chat takes Tor connections on its onion service only, and only
with a key: an account and [CertFP](#logging-in-with-a-key), not a
password (SASL PLAIN is refused over Tor). The account must have been
made without Tor. So:

1. **Without Tor**, set up logging in with a key, as
   [above](#logging-in-with-a-key): register your nick if you haven't,
   `irc cert libera`, connect, `/msg NickServ CERT ADD`.

2. **Name the onion.** Libera.Chat's guide connects to
   `palladium.libera.chat`, which Tor maps to the onion service. Lepton's
   `/etc/tor/torrc` has that line from 1.53.0 on; with an older one, add
   it and restart Tor:

   ```
   MapAddress palladium.libera.chat libera75jm6of4wxpxt4aynol3xjmbtxgfyjpu34ss4d7r7q2v5zrpyd.onion
   ```

   (`sudo le /etc/tor/torrc`, then `sudo svc restart tor`.)

3. **A network for it**, with the same key, in `~/.config/lepton/irc`:

   ```
   network libera-tor palladium.libera.chat 6697 tor
   cert libera-tor ~/.config/lepton/irc-certs/libera.pem
   ```

   (or `/network add libera-tor palladium.libera.chat 6697 tor`, and the
   `cert` line by hand).

4. **Connect**: `irc libera-tor`. The certificate the server shows is
   checked as usual (it's valid for that name); you're logged in with the
   key as you connect, and your host shows as `gateway/tor-sasl/...`.

Without a key, Libera.Chat says "Public-key (NOT password) SASL
authentication is required" and closes the connection.

### OFTC

OFTC takes Tor connections without an account. The simplest way is its
usual name, through Tor, with its certificate checked as usual:

```
network oftc-tor irc.oftc.net 6697 tor
```

Or its onion service, whose address itself proves which server you
reached; its certificate isn't for that name, so tell `irc` not to check
it:

```
network oftc-onion oftcnet6xg6roj6d7id4y4cu6dchysacqj2ldgea73qzdagufflqxrid.onion 6697 insecure tor
```

OFTC may stop new Tor connections for a while during abuse, and some
channels refuse them; identifying to NickServ and `/msg NickServ set
cloak on` usually gets you in.

## Settings

`~/.config/lepton/irc`, a line per setting:

```
nick dan
realname Dan
network libera irc.libera.chat 6697
network home 192.168.1.5 6667 plain
autoconnect libera
autojoin libera #elixir #lepton
sasl libera dan PASSWORD
highlight lepton elixir
log on
```

- `nick`, `user`, `realname`: who you are (the nick defaults to your
  user name; `irc -n NICK` overrides it).
- `network NAME HOST [PORT] [tls | plain | insecure] [tor]`: a network
  to `/connect` to by name (`tor`: always through [Tor](#over-tor)). Without any, `libera` and `oftc` are there.
- `autoconnect NAME...`: connected to when `irc` starts without one.
- `autojoin NAME #channel...`: joined on connecting (and again on
  reconnecting, with the channels you were in).
- `sasl NAME ACCOUNT PASSWORD`, `password NAME PASSWORD` (a server
  password).
- `cert NAME FILE`: log in with a key instead (see [above](#logging-in-with-a-key)).
- `highlight WORD...`: words that count as mentions, as your nick does.
- `log on|off`, `logdir DIR`: logging (on, in `~/irclogs`, by default).

`/network add libera2 irc.libera.chat`, `/channel add #elixir libera`
and their `remove`s change the file for you. It's readable only by you,
as it may hold passwords.
