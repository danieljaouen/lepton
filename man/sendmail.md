## DESCRIPTION

Send a message, read from standard input, through your mail provider's
server (SMTP), as msmtp does: the server delivers it on. The message is
headers (`To:`, `Subject:` and the rest), an empty line, then the text;
programs that send mail (cron jobs, scripts, git's `send-email`) call
`sendmail` with one, as on any Unix system.

Missing headers are added: `From` (your address, with your name),
`Date` and `Message-ID`. `Bcc` is taken out (its addresses still get the
message). Lines end in CRLF and leading dots are doubled, as SMTP needs.

The connection uses TLS, from the start (port 465) or with STARTTLS
(port 587); the server's certificate is checked, and a server that
doesn't offer STARTTLS isn't sent your password unencrypted. You log in
with AUTH PLAIN or LOGIN. Connections go through Lepton's proxy when one
is set (`proxy set`, or `all_proxy`: Tor, say).

There's no queue: a message that can't be sent now is reported, and
`sendmail` exits 75, for the caller to try again.

## OPTIONS

- `RECIPIENT...`: the addresses to send it to.
- `-t`: also send it to the addresses in its `To`, `Cc` and `Bcc`
  headers.
- `-i`, `-oi`: a line with a single dot doesn't end the message (without
  them it does, as sendmail's always has); the input's end does.
- `-f FROM`, `-r FROM`: the sender's address (the envelope's, where
  bounces go), instead of the settings' `from`.
- `-F NAME`: the name in the `From` header made when there's none.
- `-v`: show the conversation with the server (passwords left out).
- Other `-o` options are accepted and ignored, as most sendmails do;
  `-bp`, `-bs`, `-q` and the like (a queue, a daemon) aren't supported.

## FILES

`~/.config/lepton/mail`, else `/etc/lepton/mail` (for the whole system:
cron jobs, root), a line each:

```
host smtp.fastmail.com
port 465
tls on
user me@example.com
password an-app-password
from me@example.com
name Me Myself
```

- `host`: your provider's SMTP server; `port`: its port.
- `tls`: `on` (TLS from the start, port 465), `starttls` (port 587, the
  default) or `off` (port 25, nothing encrypted: a server on your own
  network). Without `port`, the one for `tls`; without `tls`, `on` for
  465, else `starttls`.
- `user`, `password`: your login. Many providers (Gmail, Fastmail,
  iCloud) want an app password here, made in their settings, rather
  than your own.
- `from`: your address; without it, `USER@HOSTNAME`. `name`: your name.

Keep the file readable only by you: `chmod 600 ~/.config/lepton/mail`
(`sendmail` warns when others can read one with a password).

## EXIT STATUS

0 sent (to the recipients the server took: one it refused is reported);
64 a usage problem (no recipients); 69 refused for good (a 5xx reply,
bad password, no STARTTLS); 75 not sent this time (no connection, a 4xx
reply): try again; 78 no settings.

## EXAMPLES

```
printf 'Subject: Hello\n\nIt works.\n' | sendmail you@example.com
sendmail -t < message.txt
sendmail -v -f me@example.com you@example.com < note.txt
all_proxy=socks5h://127.0.0.1:9050 sendmail -t < message.txt
```

## SEE ALSO

mail(1), proxy(1), tor(1), crontab(1), https://trylepton.app/docs/mail.html
