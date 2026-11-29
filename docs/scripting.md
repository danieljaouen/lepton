---
title: Shell scripting
order: 2
section: shell
summary: Scripts in lsh: set -euo pipefail, functions with local variables and return, and trap for cleaning up.
---

# Shell scripting

`lsh` runs scripts written for `sh` and `bash`: control flow, variables,
command substitution and arithmetic, `set` options, functions and
`trap`. Run one with `lsh script.sh ARGS`, or make it executable with a
`#!` line naming a shell (`#!/bin/sh`, `#!/bin/bash`, `#!/usr/bin/env
zsh`: all are `lsh`).

```sh
#!/bin/sh
set -euo pipefail

backup() {
  local src=$1 dest=$2
  [ -d "$src" ] || { echo "no such folder: $src" >&2; return 1; }
  cp -r "$src" "$dest/$(basename "$src")-$(date +%F)"
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for dir in "$@"; do
  backup "$dir" /media/BACKUP
done
notify-send "Backup done" "$# folders"
```

## The language

- `if`/`elif`/`else`, `for … in`, `while`, `until`, and
  `break [N]` / `continue [N]` (also out of nested loops)
- `$VAR`, `${VAR}`, `${VAR:-default}`, `${VAR:=default}`, `${#VAR}`,
  `$?`, `$$`, `$!`, `$#`, `$@`, `$1`…, `$-` and `~`
- `$(command)` and backquotes
- `$((expression))`: integer arithmetic with C precedence, including
  comparisons, `&&`, `||` and `!`; names inside are variables
- `test` / `[ … ]` for files, strings and numbers
- globbing and braces (`*.txt`, `file{1..3}`): see
  [The shell](shell.html#globbing-and-braces)

## set: options

`set -e` and the rest work as in `sh` and `bash`. `+` turns one off,
letters combine, and `lsh` takes them too (`lsh -ex script.sh`).

| Option | What it does |
|---|---|
| `-e` (errexit) | a command that fails ends the script, except in a condition (`if`, `while`, `until`), before the last command of a `&&`/`\|\|` list, or after `!` |
| `-x` (xtrace) | print each command, expanded, before it runs, after `$PS4` (`+ `), on standard error |
| `-u` (nounset) | using a variable that isn't set is an error (`${X:-default}` is still fine) |
| `-o pipefail` | a pipeline's status is its last failing command's (0 if none failed) |
| `-f` (noglob) | `*`, `?` and `[...]` aren't patterns |
| `-C` (noclobber) | `>` won't overwrite a file that's there; `>\|` will |
| `-v` (verbose) | print commands as they're read |
| `-n` (noexec) | read the commands without running them: check a script's syntax |

```sh
set -euo pipefail     # the usual start of a careful script
set -x                # trace from here on...
set +x                # ...and stop
set -o                # every option, on or off
echo $-               # the letters of those that are on
set -- a b c          # $1, $2, $3 become a, b, c
```

zsh's names work with `setopt` too: `setopt ERR_EXIT`, `XTRACE`,
`NO_UNSET`, `PIPE_FAIL`.

## Functions

```sh
greet() {
  echo "hello, $1"
}

function count_files {          # bash and zsh's way of writing it
  local dir=${1:-.}             # local: back to its old value after
  ls "$dir" | wc -l
}

is_big() { [ "$(stat -c %s "$1")" -gt 1000000 ]; }

greet world
count_files ~/Pictures
if is_big film.mp4; then echo big; fi
```

- A function has its own arguments: `$1`, `$2`, ..., `$@`, `$#` (and
  the caller's come back after it).
- `return N` ends it with status N; without `return`, its status is
  its last command's. `return` also ends a file run with `source` or
  `.`.
- `local NAME[=VALUE]` makes a variable the function's own: it has its
  old value (or none) again when the function returns. Other variables
  the function sets stay set.
- A function runs in the shell itself, so it can `cd` and set variables
  for the rest of the script; in a pipeline (`echo hi | upper`) it
  reads and writes like any command, with redirections too.
- Functions come before commands of the same name, and can call
  themselves. `type NAME` says whether a name is a function; `unset -f
  NAME` removes one.
- Functions in your `~/.zshrc` are defined at every prompt (those `lsh`
  can read: zsh-only syntax inside one, and it's skipped).

## trap: cleaning up, catching signals

`trap 'COMMANDS' SIGNAL...` runs COMMANDS when something happens:

| Signal | When |
|---|---|
| `EXIT` | the script or shell ends: at its end, on `exit`, when `set -e` stops it, when a subshell ends |
| `ERR` | a command fails, where `set -e` would stop (not in conditions, before `&&`/`\|\|`, after `!`) |
| `INT` | C-c interrupts the command the shell is waiting for |
| `TERM`, `HUP` | `kill PID`, or the terminal closing: with a trap, the shell carries on, and the trap runs after the command it was running |
| `QUIT` | Ctrl-\\ |

```sh
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT                 # removed however the script ends
trap 'echo "a command failed ($?)" >&2' ERR
trap 'echo interrupted; exit 130' INT
trap '' INT                              # ignore C-c: the command carries on
trap - INT                               # back as it was
trap -p                                  # the traps, as commands
trap -l                                  # the signals
```

The script's exit status stays what it was unless the EXIT trap calls
`exit` itself. Subshells (`( ... )`, `$( ... )`) start without the
traps of the shell that started them, except signals it ignores.

## Debugging a script

```sh
lsh -n script.sh        # check its syntax, without running it
lsh -x script.sh        # run it, printing each command first
```

`mktemp` makes the scratch files and folders a script cleans up with
`trap`.

<!-- commands: lsh mktemp -->
