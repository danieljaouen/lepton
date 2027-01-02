## DESCRIPTION

Run COMMAND at a lower priority, so that it takes the processors only
when nothing else wants them: good for a long build or a backup. N (10
unless `-n` says) is added to the current niceness, from -20 to 19; with
no COMMAND, nice prints the niceness it runs at.

Lepton runs a command with a positive niceness behind all the others.
Below zero (root only) it runs at the normal priority: no command may
run ahead of the system itself. Native programs (Firefox, Claude Code)
keep their own priority.

## OPTIONS

- `-n N`, `--adjustment=N`, `-N`: add N (negative: root only; for
  anyone else, nice says it can't and runs COMMAND at the current
  niceness).

## EXIT STATUS

COMMAND's status; 125 if nice itself failed, 127 if COMMAND wasn't found.

## EXAMPLES

    nice make
    nice -n 19 tar czf backup.tgz ~/Documents
    nice

## SEE ALSO

nohup(1), time(1), top(1)
