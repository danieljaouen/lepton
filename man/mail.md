## DESCRIPTION

Send a quick message, as mailx's `mail` does. At a terminal, `mail
ADDRESS` asks for the subject, then takes the text you type, up to a
line with a dot alone (or Ctrl-D), and sends it. From a pipe, the text
is what comes in, and the subject is `-s`'s:

```
echo 'The backup finished.' | mail -s 'Backup: ok' me@example.com
```

It goes through your mail provider's server as sendmail(1) sends,
with the same settings (`~/.config/lepton/mail`). This `mail` only
sends: Lepton keeps no mailbox to read.

## OPTIONS

- `ADDRESS...`: who it's to (commas between addresses work too).
- `-s SUBJECT`: the subject (one that isn't ASCII is encoded as mail
  needs).
- `-c ADDRS`, `-b ADDRS`: copies, and blind copies (comma-separated;
  blind copies get the message without the others seeing them).
- `-a FILE`: attach FILE (again for more), with its type from its name
  (`.pdf`, `.png`, ...).
- `-r FROM`: the address it's from, instead of the settings' `from`.
- `-v`: show the conversation with the server.

## EXIT STATUS

As sendmail(1): 0 sent, 64 usage, 66 a file to attach can't be read,
69 refused, 75 not sent this time, 78 no settings.

## EXAMPLES

```
mail friend@example.com
mail -s 'Report' -a report.pdf -c boss@example.com team@example.com < summary.txt
make 2>&1 | mail -s 'Build log' me@example.com
```

## SEE ALSO

sendmail(1), https://trylepton.app/docs/mail.html
