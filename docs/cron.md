---
title: Scheduled jobs (cron)
order: 9
section: system
summary: Run commands at set times with crontab and the cron service.
---

# Scheduled jobs: cron

The `cron` service runs commands at set times: backups at night, a
report every hour, something at every boot. Each user has a **crontab**,
a table of times and commands, and the jobs in it run as that user, in
their home directory.

```sh
crontab -e        # edit yours (in le); it's checked when you save
crontab -l        # show it
crontab -r        # remove it
crontab -t        # number your jobs; crontab -t 2 runs the second now
svc logs cron     # what ran, and what the jobs printed
```

## The format

```
# m   h   dom mon dow   command
*/5   *   *   *   *     date >> ~/heartbeat.log
0     3   *   *   1-5   rsync -a ~/notes/ /media/BACKUP/notes/
30    8   1   *   *     echo "first of the month" >> ~/reminders.txt
@reboot                 date >> ~/boots.log
```

The five fields are minute, hour, day of the month, month and day of the
week:

| Field | Values |
|---|---|
| minute | 0-59 |
| hour | 0-23 |
| day of month | 1-31 |
| month | 1-12, or `jan`-`dec` |
| day of week | 0-7 (0 and 7 are Sunday), or `sun`-`sat` |

Each field is `*` (any), a number, a list (`1,15`), a range (`1-5`) or a
step (`*/10`, `0-30/10`). When both day fields are restricted, a day
matching either runs the job. `@hourly`, `@daily`, `@weekly`,
`@monthly`, `@yearly` and `@reboot` (when Lepton starts) can stand in
for the five fields.

Times are **local**, in the time zone `date` shows (see [time](time.html)): a job at
`0 9 * * *` runs at 9 in the morning where you are.

- `NAME=value` lines set environment variables for the jobs after them.
- In a command, `%` starts its standard input (write `\%` for a percent
  sign, as in `date +\%F`).
- Jobs run without your `~/.zshrc`, so use commands, not aliases.

## The log

What a job prints goes to the cron log, not to a terminal (and by
mail too, with `MAILTO`: below):

```sh
svc logs cron       # recent lines
svc logs cron -f    # follow it
```

```text
Nov 20 03:00:00 cron[105]: (alice) CMD (rsync -a ~/notes/ /media/BACKUP/notes/)
Nov 20 03:00:01 cron[105]: (alice) exited with status 23: rsync -a ~/notes/ /media/BACKUP/notes/
```

## Testing a job

To see a job work without waiting for its time, number your jobs with
`crontab -t` and run one with `crontab -t N`:

```text
$ crontab -t
1  0 3 * * 1-5 rsync -a ~/notes/ /media/BACKUP/notes/
2  @reboot date >> ~/boots.log
$ crontab -t 1
running: rsync -a ~/notes/ /media/BACKUP/notes/
```

It runs the way cron would: as you, in your home directory, with cron's
environment and not your `~/.zshrc`, so a job that works here works on
schedule. What it prints is shown on the terminal, followed by its exit
status if it failed, and with `MAILTO` set it's mailed too. The lines
of `/etc/crontab` that run as you are listed after your own (root sees
logrotate there); root tests another user's jobs with `crontab -u USER
-t N`.

## Mail: MAILTO

With a `MAILTO` line, a job that prints anything mails it to you, as
cron always has: set up [sending mail](mail.html) once, then

```text
MAILTO=me@example.com
0 3 * * * rsync -a ~/notes/ /media/BACKUP/notes/
```

The message's subject is `Cron <alice@lepton> rsync -a ...`, its text
what the job printed (and its exit status, when that isn't 0). A job
that prints nothing sends nothing, so a quiet backup stays quiet until
something goes wrong. Several addresses go with commas; `MAILTO=` (empty)
turns it off for the lines after it; `MAILFROM=` sets the sender. It
goes through your own mail settings (`~/.config/lepton/mail`, else the
system's); a mail that can't be sent is noted in the cron log.

## The service

`cron` is on by default: it starts at boot and reads every crontab each
minute, so a change takes effect at the next minute. To turn it off:

```sh
sudo svc disable --now cron
```

Crontabs are kept in `/var/lib/lepton/cron`, so on an installed system
they survive restarts. Root manages anyone's with `crontab -u USER`.

## The system's jobs

`/etc/crontab` holds the system's own jobs, and its lines name the user
each runs as, after the schedule:

```text
17 * * * * root logrotate /etc/logrotate.conf
@reboot root logrotate /etc/logrotate.conf
```

Lepton's runs [logrotate](system.html#logs) hourly and at boot, and
`backup --scheduled` hourly, which makes a [backup](backups.html) when
backups are on and one is due (and does nothing otherwise). Add your
own lines there (`sudo le /etc/crontab`; on an installed system your
changes to `/etc` are kept), or use your crontab.

To keep a job from running twice at once (one that may take longer than
its interval), run it under `flock`:

```text
*/5 * * * * flock -n /tmp/sync.lock rsync -a ~/notes/ backup:/notes/
```

<!-- commands: crontab crond -->
