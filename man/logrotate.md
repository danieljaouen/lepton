## DESCRIPTION

Rotate logs as their configuration says, as Linux's logrotate: move
each log that's due aside (`app.log.1`, or `app.log-20261129` with
`dateext`), start a new one, compress the old ones and remove those past
the number kept. CONFIG is `/etc/logrotate.conf` by default, which
includes `/etc/logrotate.d/`. Lepton runs it hourly and at boot
(`/etc/crontab`); it decides what's due from when each log was last
rotated (the state file, `/var/lib/lepton/logrotate.status`). A log seen
for the first time is noted, not rotated.

## OPTIONS

- `-d`, `--debug`: say what would be done, and change nothing.
- `-f`, `--force`: rotate every log now, due or not.
- `-v`, `--verbose`: say what's done.
- `-s FILE`, `--state FILE`: the state file.

## CONFIGURATION

Global directives, then blocks of them for logs (`PATH... { ... }`,
globs too); a block starts from the global directives before it.

- `hourly`, `daily`, `weekly`, `monthly`, `yearly`: rotate when the
  hour, day, ISO week, month or year has changed since the last time.
- `size N`: whenever the log is N big (`100k`, `10M`, `1G`), whatever
  the time; `minsize N`: with the interval, only if that big; `maxsize
  N`: sooner, if bigger.
- `rotate N`: how many old logs to keep (0: none); `maxage DAYS`.
- `compress` (gzip), `delaycompress` (the newest old one left plain).
- `dateext`, `dateformat FORMAT` (`%Y %m %d %H %M %S %s`), `extension EXT`,
  `olddir DIR`, `start N`.
- `create [MODE [OWNER [GROUP]]]`, `nocreate`: make a new empty log;
  `copytruncate`: copy the log, then empty it (for programs that keep it
  open); `copy`: just copy it.
- `missingok`, `notifempty`, `ifempty`.
- `prerotate`, `postrotate`, `firstaction`, `lastaction` ... `endscript`:
  commands (lsh), with the log's path as `$1`; `sharedscripts`: once for
  the block, with every log rotated.
- `include FILE|DIR`.

`su`, `mail`, `shred`, `compresscmd` and similar directives are accepted
and ignored.

## EXAMPLES

    sudo logrotate -d /etc/logrotate.conf
    sudo logrotate -f /etc/logrotate.conf
    logrotate -s ~/.logrotate.state ~/logrotate.conf

## SEE ALSO

crond(1), crontab(1), gzip(1), https://trylepton.app/docs/system.html#logs
