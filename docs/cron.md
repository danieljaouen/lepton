---
title: Scheduled jobs (cron)
order: 8
section: system
summary: Run commands at set times with crontab.
---

# Scheduled jobs: cron

Each user has a **crontab**, a table of times and commands. The jobs run
as that user, in their home directory.

```sh
crontab -e        # edit yours; it's checked when you save
crontab -l        # show it
crontab -t        # number your jobs; crontab -t 2 runs the second now
crontab -r        # remove it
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

| Field | Values |
|---|---|
| minute | 0-59 |
| hour | 0-23, in your [time zone](time.html) |
| day of month | 1-31 |
| month | 1-12, or `jan`-`dec` |
| day of week | 0-7 (0 and 7 are Sunday), or `sun`-`sat` |

Each field is `*` (any), a number, a list (`1,15`), a range (`1-5`) or a
step (`*/10`). When both day fields are set, a day matching either runs
the job. `@hourly`, `@daily`, `@weekly`, `@monthly`, `@yearly` and
`@reboot` can stand in for all five.

- `NAME=value` lines set variables for the jobs after them.
- In a command, write `\%` for a percent sign (`date +\%F`).
- Jobs run without your `~/.zshrc`, so use commands, not aliases.

## Testing a job

`crontab -t N` runs a job the way cron would, with cron's environment, and
shows what it prints. A job that works there works on schedule.

## Mail: MAILTO

Set up [sending mail](mail.html) once, and a `MAILTO` line has cron mail
you what each job prints:

```text
MAILTO=me@example.com
0 3 * * * rsync -a ~/notes/ /media/BACKUP/notes/
```

A job that prints nothing sends nothing. Several addresses go with commas,
and `MAILFROM=` sets the sender.

## One at a time

To keep a slow job from running twice at once, use `flock`:

```text
*/5 * * * * flock -n /tmp/sync.lock rsync -a ~/notes/ backup:/notes/
```

## The system's jobs

`/etc/crontab` holds the system's jobs. Its lines name an account after
the schedule:

```text
17 * * * * root logrotate /etc/logrotate.conf
```

Root manages anyone's crontab with `crontab -u USER`. To turn cron off:
`sudo svc disable --now cron`.

<!-- commands: crontab crond -->
