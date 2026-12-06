## DESCRIPTION

Manage your crontab: the table of commands the `cron` service runs at
set times, as you, in your home directory. Each user has their own.

- `crontab -e`: edit your crontab in the editor (`le`). When you save
  and quit, it is checked and installed; if it has mistakes, they are
  shown by line and you can edit it again.
- `crontab -l`: print it.
- `crontab -r`: remove it.
- `crontab -t`: number the jobs that run as you (your crontab's, then
  the lines of `/etc/crontab` that name you). `crontab -t N` runs job N
  now, as cron would (see TESTING A JOB).
- `crontab FILE`: install FILE as your crontab, replacing the old one.
  `crontab -` reads it from standard input.

## FORMAT

Each line is a schedule then a command:

    # m   h   dom mon dow   command
    */5   *   *   *   *     date >> ~/heartbeat.log
    0     3   *   *   1-5   rsync -a ~/notes/ /media/BACKUP/notes/
    @reboot                 svc status

The five fields are the minute (0-59), hour (0-23), day of the month
(1-31), month (1-12 or `jan`-`dec`) and day of the week (0-7, 0 and 7
being Sunday, or `sun`-`sat`). Each may be:

- `*`: any.
- a number, or a list `1,15,30`.
- a range `1-5`.
- a step: `*/10` (every tenth), `0-30/10` (0, 10, 20, 30), `5/15` (5,
  20, 35, 50).

When both the day of the month and the day of the week are restricted, a
day matching either runs the job (`0 9 1 * 1` is the 1st of the month
and every Monday).

Instead of the five fields: `@reboot` (when Lepton starts), `@hourly`,
`@daily` (or `@midnight`), `@weekly`, `@monthly`, `@yearly` (or
`@annually`).

Times are local, in the time zone `date` shows (see `timedatectl`).

Other lines:

- `NAME=value` sets an environment variable for the jobs after it.
  `MAILTO=ADDRESS[,ADDRESS]`: what the jobs after it print is mailed
  there (`MAILTO=` turns it off); `MAILFROM=` sets the sender.
- Blank lines and lines starting with `#` are ignored.

In a command, `%` ends the command: what follows is given to it as
standard input, each further `%` being a new line. Write `\%` for a `%`
(as in `date +\%F`).

## ENVIRONMENT OF JOBS

Jobs run with `HOME`, `USER`, `LOGNAME`, `SHELL`, `PATH` and `LANG`
set, plus your `NAME=value` lines, in your home directory, by the shell
without its startup files (`~/.zshrc` aliases are not loaded). What a
job prints, and a failing job's exit status, go to the cron log: `svc
logs cron`; with `MAILTO` set, a job that printed anything also mails
it there (subject `Cron <USER@HOST> COMMAND`), through your mail
settings (sendmail(1)). A job that prints nothing sends nothing.

## TESTING A JOB

`crontab -t N` runs a job straight away, the way a scheduled run does:
as you, in your home directory, with the environment above and the
job's `%` input, without your `~/.zshrc`. What it prints is shown on the
terminal (not in the cron log), then `exited with status S` if it
failed; crontab exits with the job's status. With `MAILTO` set, the
output is mailed too, so this tests your mail settings as well. A
`@reboot` job can be tested this way without rebooting.

## OPTIONS

- `-t [N]`: list the jobs, numbered; with N, run job N now.
- `-u USER`: manage USER's crontab (root only); with `-t`, list or run
  USER's jobs, as USER.

## FILES

- `/var/lib/lepton/cron/USER`: the crontabs, kept on an installed system.

## EXAMPLES

    crontab -e
    crontab -l
    crontab -t          # number your jobs
    crontab -t 2        # run the second one now
    echo '0 * * * * date >> ~/hourly.log' | crontab -
    svc logs cron -f

## SEE ALSO

crond(1), svc(1), date(1), sendmail(1), https://trylepton.app/docs/cron.html
