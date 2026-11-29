## DESCRIPTION

Chat on IRC, laid out as irssi is: a window per channel and per private
conversation, numbered (window 1 is the status window, where the
servers' messages go), the topic on top, a status bar with the time,
your nick, the window and `Act:` (the windows with something new: grey
for joins and the like, white for messages, pink when someone says your
nick or one of your highlight words, and for private messages). On a
wide terminal a window list runs down the left. It's the desktop's IRC
(on the Start menu). Lepton's own, written in Elixir: nothing to install.

Connections use TLS (port 6697) and check the server's certificate, as
Firefox and git do; `plain` (or `--plain`) connects without encryption.
With a `sasl` line in the settings you log in to your account with SASL
PLAIN while connecting; with a `cert` line (`irc cert`), with a key
instead: a client certificate and SASL EXTERNAL. A nick that's taken gets a `_` (then two, then
a number). Connections go through Lepton's proxy when one is set
(`proxy set`, `all_proxy`: Tor's SOCKS port, say). Messages that mention you, private messages and invitations also show
as notices on the desktop, except for the window you're looking at while
the IRC window has the keyboard; clicking one brings the IRC window
forward on that channel. On the desktop the window's title says where you
are (`IRC: #lepton`), and goes back to what it was when irc quits. CTCP VERSION, PING and TIME are answered.

A connection that drops (or goes quiet: a PING after a minute of
silence, and no answer within another) is tried again by itself, after
5 s, 10 s, 30 s, 1 min, 2 min, then every 5 min, until it's back; the
status bar counts down, and the channels you were in are joined again
without taking you from the window you're reading. `/disconnect` stops
the trying.

Lines you type go to the window's channel or person; a line starting
with `/` is a command (`//` sends one that starts with `/`). Text pasted
in several lines is sent a line at a time.

## OPTIONS

- `NETWORK`: connect to a network from the settings (`libera`, `oftc`,
  or one of yours), or `HOST[:PORT]`. Several connect to each. Without
  any, the settings' `autoconnect` networks.
- `-n NICK`: the nick to use (else the settings' `nick`, else your user
  name).
- `--plain`: no TLS, for a `HOST[:PORT]` (port 6667).
- `irc cert NETWORK [--new]`: make a key and certificate to log in to
  NETWORK with (CertFP, SASL EXTERNAL), in
  `~/.config/lepton/irc-certs/NETWORK.pem`, add its `cert` line to the
  settings, and show its fingerprints; again, show them (`--new`: make
  a new one). Then, connected and logged in with your password, `/msg
  NickServ CERT ADD` adds it to your account; a password isn't needed
  after that.

## COMMANDS

- `/connect NETWORK | HOST[:PORT] [-plain]` (`/server`), `/disconnect
  [NETWORK] [MESSAGE]` (while it's waiting to reconnect: stop trying),
  `/reconnect [NETWORK]`.
- `/join CHANNEL [KEY]` (`/j`; the `#` may be left out), `/part
  [CHANNEL] [MESSAGE]`.
- `/msg NICK|CHANNEL TEXT`, `/query NICK [TEXT]` (a window for talking
  with NICK), `/me TEXT`, `/notice NICK|CHANNEL TEXT`.
- `/nick NEW`, `/away [MESSAGE]` (without one: back), `/whois NICK`.
- `/topic [TEXT]`, `/names`, `/mode [TARGET] MODES`, `/op`, `/deop`,
  `/voice NICK...`, `/kick NICK [REASON]`, `/invite NICK [CHANNEL]`.
- `/list [-min N] [PATTERN...]`: the server's channels, busiest first,
  with their topics, in fzf: type parts of a name or topic, Enter joins
  one. `-min N`: channels with more than N people; PATTERN: names
  matching it (`#elixir*`). A big network has thousands (Libera.Chat
  about 6,500, a quarter of a minute): the status bar counts them in.
- `/log`: where this window's log is; `/log off`, `/log on`: stop or
  start logging it (while irc runs); `/log search WORDS`: every log's
  lines in fzf, newest first (Enter goes to that window).
- `/ctcp NICK COMMAND`, `/quote LINE` (sent to the server as it is).
- `/window N | next | prev | close | list`, `/go NAME`, `/close`
  (`/wc`; leaves the channel), `/clear`.
- `/network [list | add NAME HOST [PORT] [plain] | remove NAME]`,
  `/channel [list | add CHANNEL NETWORK | remove CHANNEL NETWORK]`
  (channels joined on connecting): these change the settings file.
- `/help [COMMAND]`, `/quit [MESSAGE]`.

## KEYS

The input line edits with the shell's keys:

- `C-a`/`C-e` (Home/End), `C-b`/`C-f` (the arrows), `M-b`/`M-f`: move.
- `DEL`, `C-d`, `C-w` (`M-DEL`), `M-d`, `C-k`, `C-u`: delete; `C-y`
  puts back what was deleted last. `C-t`, `M-t`: transpose characters,
  words.
- `C-p`/`C-n` (Up/Down): what you typed before; `C-r` picks from it
  with fzf.
- `TAB`: complete a nick (at the start of the line, with `: `), a
  command after `/`, a channel; again for the next match.
- `RET`: send. `C-c`, `C-g`: empty the input line.

Windows, as irssi's, and Emacs's `C-x`:

- `M-1`..`M-9`, `M-0`: windows 1-10; `M-q`..`M-p`: windows 11-20.
- `M-a`: the next window with something new (mentions first).
- `M-n`/`M-p`, `M-<right>`/`M-<left>`: the next, previous window.
- `C-x b`: pick a window by typing part of its name (fzf); `C-x o`:
  back to the last window; `C-x k`: close the window; `C-x w`: show or
  hide the window list; `C-x C-c`: quit.
- `PgUp`/`PgDn`, `M-v`/`C-v`: scroll back and forward; `M-<`/`M->`:
  the oldest line, the newest; `C-l`: the newest. `C-s`: find a line of
  the window (fzf) and scroll to it.

The mouse: the wheel scrolls, a click in the window list goes to that
window.

When you come back to a window, a line (the trackbar) marks where you
were when you left it.

## EXAMPLES

```
irc libera
irc -n dan irc.oftc.net
irc --plain 192.168.1.5:6667
```

In `irc`: `/list -min 100` to find a channel, or `/join #lepton`, then type; `M-2` goes to it, `M-1` back to
the status window; `/query friend` talks to just one person.

## FILES

`~/irclogs/NETWORK/NAME.log`: the logs, a file per channel and per
conversation (as irssi's autolog keeps them): each line with its date
and time, in plain text; `--- Log opened`, `--- Day changed` and `---
Log closed` lines between. Readable only by you. When a channel's or
person's window opens, its last 100 lines show first, dimmed.

`~/.config/lepton/irc`: the settings, a line each (`#` comments):

```
nick dan
realname Dan
network libera irc.libera.chat 6697
network home 192.168.1.5 6667 plain
autoconnect libera
autojoin libera #elixir #lepton
sasl libera dan PASSWORD
cert oftc ~/.config/lepton/irc-certs/oftc.pem
password home SERVERPASSWORD
highlight lepton elixir
log on
logdir ~/irclogs
```

`network NAME HOST [PORT] [tls | plain | insecure] [tor]` (TLS unless
`plain`; `insecure`: TLS without checking the certificate; `tor`: always
through Tor's SOCKS port, as for Libera.Chat's onion service:
`network libera-tor palladium.libera.chat 6697 tor`, with a `cert` line); without any
`network` line, `libera` (irc.libera.chat) and `oftc` (irc.oftc.net) are
there. `cert NETWORK FILE`: a PEM file with a client certificate and
its unencrypted key, shown in the TLS connection and used to log in
(SASL EXTERNAL) when there's no `sasl` line. `log off` keeps no logs; `logdir` puts them elsewhere. The file
is readable only by you (it may hold passwords).

## SEE ALSO

ssh(1), fzf(1), notify-send(1), proxy(1), tor(1)
