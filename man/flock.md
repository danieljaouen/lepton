## DESCRIPTION

Run COMMAND holding a lock on FILE (or a folder), as util-linux's flock:
while it runs, another `flock` on the same FILE waits (or, with `-n`,
gives up). Use it to keep a job from running twice at once: a cron job
that may outlast its interval, a backup, a deployment. FILE is made if
there's none.

The lock is the kernel's (flock(2)), so it's shared with native
programs that use flock too, and lasts until COMMAND ends. The exit
status is COMMAND's, or 1 (`-E`) when the lock couldn't be had.

## OPTIONS

- `-x`, `--exclusive`: an exclusive lock (the default).
- `-s`, `--shared`: a shared lock: other shared ones may be held at the
  same time, an exclusive one waits for them.
- `-n`, `--nonblock`: give up at once if the lock is held.
- `-w SECONDS`, `--timeout SECONDS`: give up after that long.
- `-E CODE`, `--conflict-exit-code CODE`: the status when giving up (1).
- `-c COMMANDS`, `--command COMMANDS`: run COMMANDS with the shell.

The form that takes a file descriptor (`flock 9`, after `exec
9>FILE`) isn't supported.

## EXAMPLES

    flock /tmp/backup.lock rsync -a ~/notes/ backup:/notes/
    flock -n /tmp/job.lock -c 'make && make deploy' || echo "already running"
    flock -w 10 /var/lock/db.lock pg_dump mydb

## SEE ALSO

crontab(1), crond(1)
