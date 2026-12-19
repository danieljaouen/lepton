---
title: Shell scripting
order: 3
section: shell
summary: Scripts in lsh, with set -euo pipefail, functions, trap for cleaning up, and awk.
---

# Shell scripting

`lsh` runs scripts written for `sh` and `bash`. Run one with
`lsh script.sh ARGS`, or make it executable with a `#!` line that names any
shell.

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

- `if`/`elif`/`else`, `for … in`, `while`, `until`, `break [N]` and
  `continue [N]`
- `$VAR`, `${VAR:-default}`, `${VAR:=default}`, `${#VAR}`, `$?`, `$$`,
  `$!`, `$#`, `$@`, `$1`…
- `$(command)` and backquotes
- `$((expression))`: integer arithmetic, with comparisons, `&&`, `||` and
  `!`
- `test` and `[ … ]` for files, strings and numbers
- [patterns and braces](expansion.html#matching-file-names): `*.txt`,
  `file{1..3}`

## Options: set

`set -e` turns an option on, and `set +e` off. `lsh` takes them too
(`lsh -ex script.sh`), and `set -o` lists them.

| Option | What it does |
|---|---|
| `-e` | a command that fails ends the script, except in a condition, before `&&` or `\|\|`, or after `!` |
| `-u` | using a variable that isn't set is an error |
| `-o pipefail` | a pipeline fails when any command in it does |
| `-x` | print each command before it runs |
| `-f` | `*`, `?` and `[...]` aren't patterns |
| `-C` | `>` won't overwrite a file; `>\|` will |
| `-v` | print commands as they're read |
| `-n` | check the syntax without running anything |

`set -- a b c` sets `$1`, `$2` and `$3`.

## Functions

```sh
count_files() {
  local dir=${1:-.}             # local: only in this function
  ls "$dir" | wc -l
}

is_big() { [ "$(stat -c %s "$1")" -gt 1000000 ]; }

count_files ~/Pictures
if is_big film.mp4; then echo big; fi
```

- A function has its own `$1`, `$2`, `$@` and `$#`.
- `return N` ends it with status N. Without it, the status is its last
  command's.
- It runs in the shell itself, so it can `cd` and set variables. In a
  pipeline it reads and writes like any command.
- `type NAME` says whether a name is a function, and `unset -f NAME`
  removes one.

## Cleaning up: trap

`trap 'COMMANDS' SIGNAL...` runs COMMANDS when something happens:

| Signal | When |
|---|---|
| `EXIT` | the script ends, however it ends |
| `ERR` | a command fails, where `set -e` would stop |
| `INT` | C-c |
| `TERM`, `HUP` | `kill PID`, or the terminal closing |
| `QUIT` | Ctrl-\\ |

```sh
trap 'rm -f "$tmp"' EXIT
trap 'echo interrupted; exit 130' INT
trap '' INT                              # ignore C-c
trap - INT                               # back as it was
trap -p                                  # the traps set
```

The script's exit status stays what it was unless the EXIT trap calls
`exit`. Subshells start without the traps.

## Finding mistakes

```sh
lsh -n script.sh        # check its syntax, without running it
lsh -x script.sh        # run it, printing each command first
```

## awk

`awk` runs a small program on each line, split into fields (`$1`, `$2`,
... `$NF`). The whole POSIX language is there; see `man awk`.

```sh
awk -F : '$3 >= 1000 { print $1 }' /etc/passwd             # a field, where another matches
awk '{ s += $2 } END { printf "%.1f average\n", s / NR }' data.txt
awk '{ n[$1]++ } END { for (w in n) print n[w], w }' words | sort -rn
awk -v limit=100 '$2 > limit { print $1 }' sizes.txt
```

<!-- commands: lsh mktemp awk -->
