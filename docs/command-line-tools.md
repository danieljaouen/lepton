---
title: Tables, random picks and time limits
order: 9
section: shell
summary: column lays text out as a table, shuf picks at random, timeout stops what runs too long, namei follows a path, and script records a session for scriptreplay to play back.
---

# Tables, random picks and time limits

A handful of small tools that work as they do on Linux: util-linux's
`column`, `namei` and `script`, and coreutils' `shuf` and `timeout`.

## Tables: column

`column -t` lines text up in a table. Cells are split at whitespace, or
at the characters `-s` gives, and each column is as wide as its widest
cell:

```sh
mount | column -t
column -t -s : /etc/passwd
column -t -s : -N user,pw,uid,gid,name,home,shell -H pw,gid /etc/passwd
```

`-N` names the columns, which adds a header. `-R` aligns columns to the
right, `-H` hides some, and `-O` changes their order; each takes names
or numbers. `-J` writes the table as JSON instead, for scripts:

```sh
printf 'apples 3\npears 12\n' | column -t -N fruit,count -R count
printf 'apples 3\npears 12\n' | column -J -N fruit,count
```

Without `-t`, `column` fills the width of the terminal with a list, one
entry per line of input, as `ls` does with names: `ls /bin | column`.

## Random order: shuf

`shuf` shuffles lines, the arguments it's given (`-e`), or a range of
numbers (`-i`). `-n` keeps the first few:

```sh
shuf playlist.txt | head -20
shuf -n 1 quotes.txt                # one at random
shuf -e red green blue
shuf -i 1-6 -n 1                    # roll a die
shuf -r -n 10 -i 1-6                # ten rolls: -r may repeat
```

## Time limits: timeout

`timeout DURATION COMMAND` stops COMMAND if it is still running after
DURATION: seconds, or with `m`, `h` or `d` after the number. Its exit
status is 124 when the time ran out, so a script can tell:

```sh
timeout 10 ping example.com
if ! timeout 5m mix test; then echo "failed, or too slow"; fi
timeout -k 5 30 ./server.sh         # TERM after 30 s, KILL 5 s later
```

What COMMAND started stops with it, pipelines and native programs too.

## Following a path: namei

`namei` follows a path one folder at a time, through every symbolic
link, and shows each step. It tells you where a link really leads, and
which part of a path is missing:

```
$ namei ~/current/README.md
f: /root/current/README.md
 d /
 d root
 l current -> projects/lepton
   d projects
   d lepton
 - README.md
```

`namei -l` adds each step's permissions and owner, which shows where
someone is refused access to a file.

## Recording a session: script

`script FILE` starts a shell and records everything it shows in FILE
(`typescript` if you don't name one), until you type `exit` or press
Ctrl-D. `script -c COMMAND FILE` records one command instead:

```sh
script ~/notes/upgrade.log          # ... work, then exit
script -q -c 'mix test' test-run.log
cat test-run.log                    # shows the session again, colours too
```

Inside the session everything works as usual: Ctrl-C, full-screen
programs like `le` and `top`, and resizing the window. `-a` adds to the
file rather than replacing it, and `-I` records what you typed as well.

With `-T`, `script` also writes down when each piece of output came, and
`scriptreplay` plays the session back at that speed, like a video of the
terminal:

```sh
script -T timing.log demo.log       # ... work, then exit
scriptreplay timing.log demo.log
scriptreplay timing.log demo.log 3  # three times as fast
```

While it plays, Space pauses (→ then steps), ↑ and ↓ change the speed,
and `q` stops.

<!-- commands: column shuf timeout namei script scriptreplay -->

## See also

- [Shell scripting](scripting.html)
- [The shell](shell.html)
- [Processes](system.html#processes): `ps`, `kill` and `time`
- [Text, checksums and files](coreutils.html): the rest of GNU coreutils
