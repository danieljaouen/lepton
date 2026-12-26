## DESCRIPTION

Run a Lepton command line. At Lepton's prompt it simply runs it; its use
is from native programs. Lepton's own commands (`svc`, `app`, `vm`,
Lepton's `git`, ...) are functions in Lepton's Erlang VM, not files, so a
native program, such as Claude Code's bash, can't run them as it runs a
program. There, `lepton` is `/usr/bin/lepton`, which sends the command
line to Lepton over a socket only you can open
(`/run/lepton/bridge/UID/socket`); Lepton runs it in `lsh` as you, and
`lepton` prints its output and exits with its status.

The command gets no terminal, so programs that need one (`le`,
`vm console`) don't work this way, except with `-t`: run from a
program on one of Lepton's terminals (Claude Code, for one), the
command runs on that Lepton terminal itself, borrowed until it ends.
That is how Claude Code's `$EDITOR`, `le`, opens Lepton's editor
(Ctrl-G in its prompt): Claude Code has a `le` script on its path that
runs `lepton -t le FILE`.

The command reads `lepton`'s standard input, so `lepton` works in a
pipeline (`git log | lepton grep fix`), unless that input is a terminal:
then it gets none, so `lepton` doesn't take your typing (`-i` sends it
anyway). It gets `lepton`'s environment variables too (`GH_TOKEN=...
lepton git push`), except those that describe the native side: `PATH`,
`HOME`, `USER`, `LOGNAME`, `SHELL`, `PWD`, `TERM` and the like stay
Lepton's own.

If whatever reads `lepton`'s output stops early (`lepton git log | head`),
`lepton` stops quietly, with status 141 as for SIGPIPE, and the command
with it. When `lepton` itself is stopped (Ctrl-C, killed), the command is
hung up as a closed terminal's are, and so is everything it started: a
server run with `lepton httpd` stops too.

## OPTIONS

- `-c LINE`: run LINE as a command line (pipes, `;`, `&&`).
- `-i`: send standard input even when it's a terminal.
- `-n`: don't send standard input (the command reads none).
- `-t`: run the command on the Lepton terminal the program runs on
  (keys, screen and size are that terminal's), for programs that need
  one, such as `le`. Only from a program started on one of Lepton's
  terminals, as you; elsewhere it says so and exits with status 1.

## EXAMPLES

    lepton svc status
    lepton vm start test
    lepton -c 'vm log test | tail -5'
    echo hello | lepton tr a-z A-Z
    git log --oneline | lepton grep -i fix
    GH_TOKEN=$(cat ~/token) lepton git push
    lepton -t le notes.org

## FILES

- `/usr/bin/lepton`: the client, an escript.
- `/run/lepton/bridge/UID/socket`: each user's socket.

## SEE ALSO

claude(1), lsh(1), https://trylepton.app/docs/claude-code.html
