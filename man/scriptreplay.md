## DESCRIPTION

Play back a session that `script` recorded, at the speed it happened,
as util-linux's `scriptreplay` does. It reads TIMING, the timing file
`script -T` wrote, and TYPESCRIPT, the session's log (`typescript` by
default). For each line of TIMING it waits as long as the session did,
then writes the next piece of the log. What you see is what the session
showed: colours, full-screen programs and all. The log's `Script started`
line isn't shown.

Both of util-linux's timing formats are read: classic, `SECONDS BYTES` a
line (the output's), and advanced, whose lines start with `O` for output
and `I` for input (and `H` and `S` for information and signals, which
are skipped). `script` writes advanced timing when it logs input too.

On a terminal, keys steer the playback:

- Space: pause, and play on.
- →: while paused, show the next step.
- ↑ and ↓: twice as fast, twice as slow.
- `q` or Ctrl-C: stop.

## OPTIONS

- `-t FILE`, `--timing=FILE`, `-T FILE`, `--log-timing=FILE`: the
  timing file (or give it first, without an option).
- `-s FILE`, `--typescript=FILE`, `-O FILE`, `--log-out=FILE`: the
  session's output log (or give it after TIMING).
- `-I FILE`, `--log-in=FILE`: the input log, as `script -I` wrote it.
- `-B FILE`, `--log-io=FILE`: a log of both, as `script -B` wrote it.
- `-d DIVISOR`, `--divisor=DIVISOR`: play DIVISOR times faster (`2`,
  `10`, `0.5` for half speed), or give it after TYPESCRIPT.
- `-m SECONDS`, `--maxdelay=SECONDS`: wait at most SECONDS between two
  steps, however long the session paused.
- `-x STREAM`, `--stream=STREAM`: `out` (the default) plays the output;
  `in` plays what was typed, from the input log.

## EXIT STATUS

0 when the playback ends (or is stopped); 1 if a file couldn't be read,
or for a mistake in the command.

## EXAMPLES

    script -T timing.log session.log
    scriptreplay timing.log session.log
    scriptreplay timing.log session.log 2          # twice as fast
    scriptreplay -m 1 -t timing.log -s session.log # no long pauses
    script -B io.log -T timing.log
    scriptreplay -T timing.log -B io.log -x in     # what was typed

## SEE ALSO

script(1)
