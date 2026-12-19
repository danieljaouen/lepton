---
title: IRC
order: 9
section: network
summary: Chat on IRC with irc, laid out like irssi, with the shell's keys.
---

# IRC

```
irc libera
```

connects to Libera.Chat. `oftc` is known too, and any server works:
`irc irc.example.net`. Then:

```
/join #lepton
hello, everyone
```

It's also **IRC** in the desktop's Start menu.

To log in to an account, with a password or a key, or to connect through
Tor, see [IRC accounts and Tor](irc-login.html).
{#logging-in-with-a-key}{#over-tor}

## The screen

At the top is the channel's topic, then the conversation, the status bar,
and the line you type in. Window 1 is for the servers' messages. Each
channel and each private conversation gets the next number.

In the status bar, `Act:` lists the windows where something happened: grey
for joins and the like, white for messages, pink for a mention of you. On
the desktop, mentions and private messages also pop up as a notification;
click it to go there.

## Keys

The line you type in works like [the shell's](shell.html). Tab completes
nicks, commands and channels.

| Key | What it does |
|---|---|
| `M-1` … `M-9`, `M-0` | windows 1 to 10 |
| `M-a` | the next window with something new |
| `M-n`, `M-p` | the next, the previous window |
| `C-x b` | pick a window by name |
| `C-x k` | close the window, leaving its channel |
| `C-x w` | show or hide the window list |
| PgUp, PgDn | scroll |
| `C-s` | find a line in the window |
| `C-r` | find something you typed before |
| `C-x C-c` | quit |

## Commands

`/help` lists them, `/help join` explains one, and `man irc` has them all.

| Command | What it does |
|---|---|
| `/join #channel`, `/part` | enter, leave a channel |
| `/list` | the server's channels; type parts of a name, Enter joins |
| `/msg nick text`, `/query nick` | a private message, a private conversation |
| `/me waves` | an action |
| `/nick newnick`, `/away gone for lunch` | your name, your status |
| `/topic`, `/names`, `/whois nick` | about the channel, or a person |
| `/connect network`, `/disconnect`, `/quit` | connections |

When a connection drops, `irc` connects again by itself and rejoins your
channels. `/reconnect NETWORK` tries at once, and `/disconnect NETWORK`
stops it.

## Logs

Every conversation is logged in `~/irclogs/NETWORK/NAME.log`, as plain text
that only you can read. When you come back to a channel, you see its last
100 lines.

`/log search WORDS` searches all the logs. `/log off` stops logging a
window, until `irc` quits.

## Settings

`~/.config/lepton/irc` has a setting on each line:

```
nick dan
realname Dan
network libera irc.libera.chat 6697
network home 192.168.1.5 6667 plain
autoconnect libera
autojoin libera #elixir #lepton
highlight lepton elixir
```

| Setting | What it does |
|---|---|
| `nick`, `user`, `realname` | who you are |
| `network NAME HOST [PORT] [tls\|plain\|insecure] [tor]` | a network to connect to by name |
| `autoconnect NAME...` | connect when `irc` starts |
| `autojoin NAME #channel...` | join these on connecting |
| `highlight WORD...` | words that count as mentions |
| `sasl`, `cert`, `password` | [log in](irc-login.html) |
| `log off`, `logdir DIR` | keep no logs, or keep them elsewhere |

Connections use TLS and check the server's certificate. `plain` turns
encryption off, and `insecure` skips the check.

<!-- commands: irc -->
