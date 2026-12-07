## DESCRIPTION

`lsh` is Lepton's shell: the command language you type at every prompt
and write scripts in. It also answers to `sh`, `zsh` and `bash`.

- With no arguments on a terminal, start an interactive shell.
- With `-c COMMANDS`, run COMMANDS (the remaining ARGs become `$0`,
  `$1`, ...).
- With SCRIPT, run the commands in that file with ARGs as `$1`, `$2`,
  ...
- With no arguments and no terminal, run the commands read from
  standard input.

## OPTIONS

`set`'s options, before `-c` or SCRIPT (see builtins(1)):

- `-e`: stop at the first command that fails (outside conditions and
  `&&`/`||` lists).
- `-x`: print each command, expanded, before running it.
- `-u`: an unset variable is an error.
- `-o pipefail`: a pipeline fails when any of its commands does.
- `-f`, `-C`, `-v`, `-n`: no globbing; `>` won't overwrite a file;
  print commands as they're read; read without running (check a
  script's syntax).

They combine (`lsh -euo pipefail script.sh`), and `+` turns one off.

## LINE EDITING

Emacs-style keys, as in oh-my-zsh: `C-a`/`C-e` start and end of line,
`C-b`/`C-f` and `M-b`/`M-f` move, `M-t` swaps the words around the cursor, `C-k` and `C-u` kill, `C-w` kills a
word, `C-y` yanks, `Tab` completes commands and paths (with nothing
starting with the word, names containing it, in any case: `lib/web`, Tab,
is `lib/word_quiz_web/`; and puts in the
names a pattern matches: `rm *.txt`, Tab), `C-x C-e` edits
the line in `$EDITOR`, `C-l` clears the screen (keeping the whole
prompt and the line typed so far). Esc, then a key, is that
key with Alt (`M-`), as in zsh.

fzf's key bindings (fzf(1)): `C-r` chooses a command from history (what
is typed starts the search; the command chosen replaces the line, to run
with Return), `C-t` puts in files and folders from under the current
folder (Tab marks several), `M-c` goes to a folder under it.
`$FZF_CTRL_T_COMMAND` and `$FZF_ALT_C_COMMAND` list them instead, if set.
A dim suggestion from history is accepted with Right, `C-f` or `C-e`.
Each command name (the first, and each after `|`, `&&`, `||` or `;`)
turns green when it exists and red when it does not.
`bindkey` lists every binding.

## SYNTAX

- Pipelines and lists: `a | b`, `a && b`, `a || b`, `a; b`, `a &` (in
  the background), `{ a; b; }` and `( a; b )`.
- Redirection: `>`, `>>`, `<`, `2>`, `2>&1`, `&>`, `&>>`.
- Quoting: `'single'` (literal), `"double"` (with `$` expansion), `\`.
- Expansion: `$VAR`, `${VAR}`, `$?`, `$$`, `$!`, `$#`, `$@`, `$1`...,
  `~`, `$(command)`, backquotes, `$((arithmetic))`.
- Globs: `*`, `?`, `[abc]`, `[a-z]`, `[!a]` (or `[^a]`), `[[:alpha:]]`
  and the other POSIX classes, `**/` (any folders below). Dot files only
  for a pattern starting with a dot; the paths keep the way they were
  written; quoted characters are literal; a pattern that matches nothing
  stays as it is; a variable's value isn't globbed.
- History expansion: `!!`, `!N`, `!-N`, `!STR`, `!?STR?`, `!#`; words
  `:0`, `:N`, `^`, `$`, `*`, `:X-Y`, `%`; modifiers `:h`, `:t`, `:r`, `:e`,
  `:s/OLD/NEW/`, `:gs/OLD/NEW/`, `:&`, `:u`, `:l`, `:q`, `:x`, `:p` (print,
  don't run); `^OLD^NEW^` for `!!:s^OLD^NEW^`. The expanded command is
  shown before it runs. Not in single quotes or after `\`.
- Braces, before globbing: `{a,b}`, `{1..10}`, `{01..10}`, `{a..e}`,
  `{10..0..2}`, nested and side by side. `{}`, `{x}` and quoted braces
  stay.
- Functions: `NAME() { ...; }` or `function NAME { ...; }`, with their
  own `$1`..., `$@` and `$#`, `return [N]` and `local` variables; they
  come before commands of the same name, and `~/.zshrc`'s are defined
  too. `trap` runs commands on `EXIT`, `ERR`, `INT`, `TERM`, `HUP`.
- Control: `if ...; then ...; elif ...; else ...; fi`, `for X in ...;
  do ...; done`, `while ...; do ...; done`, `until ...`, `break [N]`,
  `continue [N]`.
- Assignment: `NAME=value`, and `NAME=value command` for one command.

## JOB CONTROL

`C-c` interrupts the foreground job and `C-z` suspends it. `jobs`, `fg`,
`bg`, `wait` and `kill` manage jobs. Closing a terminal window ends
its shell and everything started from it.

## STARTUP FILES

- `/etc/lshrc`: system-wide aliases (oh-my-zsh's `git` plugin).
- `~/.zshrc`: imported, not executed: its `alias`, simple `export` and
  `setopt` lines are applied, and macOS-only branches are skipped.
- `~/.lshrc.exs`: Elixir run at startup, for example to register
  commands with `Lepton.Commands.register/2`.
- `~/.config/starship.toml`: the prompt (a starship engine).
- `~/.lsh_history`: the history, appended after every command.

## EXIT STATUS

The status of the last command run.

## EXAMPLES

    lsh -c 'echo $1' x hello
    lsh backup.sh ~/notes
    rm ./._*
    mkdir -p project/{src,test,docs}
    lsh -ex deploy.sh
    sudo !!
    ^draft^final^

## SEE ALSO

builtins(1), test(1), keys(1), fzf(1), mktemp(1), https://trylepton.app/docs/shell.html, https://trylepton.app/docs/scripting.html
