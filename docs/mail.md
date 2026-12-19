---
title: Sending mail
order: 12
section: network
summary: Send messages and files with mail, and let programs and cron jobs send mail, through your provider.
---

# Sending mail

`mail` sends a message through your mail provider. `sendmail` does the same
for programs: scripts, [cron jobs](cron.html#mail-mailto) and git.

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

```
chmod 600 ~/.config/lepton/mail
```

Most providers want an **app password** here, made in their account
settings.

| Provider | host | port | tls |
|---|---|---|---|
| Gmail | `smtp.gmail.com` | 465 | `on` |
| Fastmail | `smtp.fastmail.com` | 465 | `on` |
| iCloud | `smtp.mail.me.com` | 587 | `starttls` |
| Outlook.com | `smtp-mail.outlook.com` | 587 | `starttls` |

`/etc/lepton/mail`, in the same form, is for root and anyone without a
file of their own.

## Quick messages: mail

```
mail friend@example.com                                    # asks for a subject, then the text
echo 'The backup finished.' | mail -s 'Backup: ok' me@example.com
mail -s 'Report' -a report.pdf -c boss@example.com team@example.com < summary.txt
```

At the terminal, end the message with a line holding only a dot. `-c` and
`-b` send copies and blind copies, and `-a` attaches a file.

## Whole messages: sendmail

`sendmail -t` sends a message with its headers, to the addresses in it:

```
To: you@example.com
Subject: The report

It's attached in spirit.
```

```
sendmail -t < message.txt
```

`-v` shows the conversation with the server. There is no queue: when a
message can't be sent now, `sendmail` exits with status 75.

<!-- commands: mail sendmail -->
