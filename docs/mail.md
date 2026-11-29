---
title: Sending mail
order: 17
section: network
summary: mail for quick messages and sendmail for programs, through your mail provider's server (TLS, a login).
---

# Sending mail

`mail` sends a quick message; `sendmail` sends a whole one, and is what
programs that send mail call (scripts, cron jobs, git's `send-email`),
as on any Unix system. Both go through your mail provider's server, as
msmtp does: Lepton hands the message over (SMTP, encrypted, with your
login), and the provider delivers it.

```
mail friend@example.com
echo 'The backup finished.' | mail -s 'Backup: ok' me@example.com
printf 'Subject: Hello\n\nIt works.\n' | sendmail you@example.com
```

<!-- commands: mail sendmail -->

## Setting it up

Put your provider's server and your login in `~/.config/lepton/mail`:

```
host smtp.fastmail.com
port 465
tls on
user me@example.com
password an-app-password
from me@example.com
name Me Myself
```

and keep it to yourself, as it holds the password:

```
chmod 600 ~/.config/lepton/mail
```

Most providers want an **app password** here (made in their account
settings), not the one you log in with. Their servers, for instance:

| Provider | host | port, tls |
|---|---|---|
| Gmail | `smtp.gmail.com` | 465, `on` (app password: Google account, Security) |
| Fastmail | `smtp.fastmail.com` | 465, `on` |
| iCloud | `smtp.mail.me.com` | 587, `starttls` |
| Outlook.com | `smtp-mail.outlook.com` | 587, `starttls` |

`tls on` is TLS from the start (port 465); `starttls` (port 587, the
default) starts plain and switches to TLS, and `sendmail` won't send
your password if the server doesn't offer the switch. The server's
certificate is checked, as for the web. `/etc/lepton/mail`, in the same
form, is the system's: for root and cron jobs, and anyone without their
own.

## Quick messages: mail

At a terminal, `mail ADDRESS` asks for a subject, then takes what you
type, up to a line with a dot alone (or Ctrl-D), and sends it:

```
$ mail friend@example.com
Subject: Lunch?
(the message: end it with a line holding a dot, or Ctrl-D)
Noon at the usual place?
.
Sent to friend@example.com.
```

From a pipe, the text is what comes in: handy at the end of a long
job. `-s` gives the subject, `-c` and `-b` copies and blind copies, and
`-a FILE` attaches a file (again for more):

```
make 2>&1 | mail -s 'Build log' me@example.com
mail -s 'Report' -a report.pdf -c boss@example.com team@example.com < summary.txt
```

## Whole messages: sendmail

A message is its headers, an empty line, and its text:

```
To: you@example.com
Cc: them@example.com
Subject: The report

It's attached in spirit.
```

```
sendmail -t < message.txt
```

`-t` sends it to the addresses in `To`, `Cc` and `Bcc`; or name them on
the command line. `From`, `Date` and `Message-ID` are added when the
message has none, and `Bcc` is taken out before it goes. A line with a
single dot ends the message, as in every sendmail; `-i` turns that off.
`-v` shows the conversation with the server.

When it can't be sent now (no network, the server busy), `sendmail`
says so and exits with 75: there's no queue to try again later, so the
program that called it should.

## From cron jobs

A `MAILTO=me@example.com` line in your crontab mails you what each job
prints, through these settings: see [cron](cron.html#mail-mailto).

## Through Tor

`sendmail` goes through Lepton's [proxy](proxy.html) when one is set,
so `all_proxy=socks5h://127.0.0.1:9050 sendmail ...` sends through
[Tor](tor.html). Your provider still knows it's you (you log in), but
not where you are. Some providers refuse logins from Tor's exits.
