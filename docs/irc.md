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
marks where you were when you left it. Mentions and private messages
also pop up as a [notification](desktop.html) on the desktop.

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
- `/msg nick text`, `/query nick`, `/me waves`
- `/nick newnick`, `/away gone for lunch`, `/away`
- `/topic`, `/names`, `/whois nick`
- `/connect network`, `/disconnect`, `/quit`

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
over [Tor](tor.html): `all_proxy=socks5h://127.0.0.1:9050 irc libera`.

To log in to your account (NickServ) as you connect, give `irc` your
account and password with a `sasl` line (below): it uses SASL PLAIN,
inside the TLS connection.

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
```

- `nick`, `user`, `realname`: who you are (the nick defaults to your
  user name; `irc -n NICK` overrides it).
- `network NAME HOST [PORT] [tls | plain | insecure]`: a network to
  `/connect` to by name. Without any, `libera` and `oftc` are there.
- `autoconnect NAME...`: connected to when `irc` starts without one.
- `autojoin NAME #channel...`: joined on connecting (again after a
  `/reconnect`, with the channels you were in).
- `sasl NAME ACCOUNT PASSWORD`, `password NAME PASSWORD` (a server
  password).
- `highlight WORD...`: words that count as mentions, as your nick does.

`/network add libera2 irc.libera.chat`, `/channel add #elixir libera`
and their `remove`s change the file for you. It's readable only by you,
as it may hold passwords.
