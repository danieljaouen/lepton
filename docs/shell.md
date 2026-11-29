---
title: The shell (lsh)
order: 2
section: shell
summary: Line editing, your zsh aliases, the starship prompt, jobs and scripting.
---

# The shell: lsh

`lsh` is Lepton's shell. It also answers to `sh`, `zsh` and `bash`, and it
is what logs you in on every console.

## Line editing

The line editor follows oh-my-zsh's emacs bindings (`bindkey -e`):

- zsh-autosuggestions: a dim suggestion from history, accepted with `→`,
  `C-f` or `C-e`;
- zsh-syntax-highlighting: each command (the first, and each after `|`,
  `&&`, `||` or `;`) turns green when it exists and red when it doesn't;
- fzf's keys ([Fuzzy finding](fzf.html)): `C-r` chooses a command from
  history, `C-t` puts in files and folders, `M-c` (Esc, then `c`) goes
  to a folder;
- `M-t` swaps the words before and after the cursor, as in Emacs;
- `Tab` completes commands and paths, and
  `C-x C-e` edits the line in `$EDITOR`; names with spaces or quotes
  complete as the shell reads them: `cat My\ Do`, Tab, gives
  `cat My\ Documents/`, and inside quotes (`cat "My Do`) they stay
  quoted and the quote is closed after a file; so do names with `*`,
  `?`, `[ ]`, `{ }` or a leading `~` in them (`what\?.md`), so they're
  read as names and not patterns. Tab on a pattern (`rm *.txt`, Tab)
  puts the names it matches in its place;
- Alt types accents: Alt+e then `e` is é, Alt+u then `u` is ü (see
  [Typing accents](accents.html)); for the Alt keys of the line editor
  (`M-b`, `M-f`, `M-.`, `M-c` ...) press Esc, then the key, as in zsh;
- pasting (bracketed paste, as zsh does it): pasted lines go into the
  command line, newlines and all, and nothing runs until you press
  Return, which runs them together. This works in Lepton's terminal
  windows, in `tmux`, and over SSH from terminals that support it (macOS's
  Terminal and iTerm2 do);
- **Shift+Enter** (or Alt+Enter) starts a new line in the command
  instead of running it, as in zsh; Return runs it all. Over SSH from a
  Mac, use Option+Enter with "Use Option as Meta key" on, since macOS's
  Terminal sends Shift+Enter as a plain Return.

`bindkey` lists every binding; the [key bindings page](keybindings.html)
shows them too. History is appended after every command
(`inc_append_history`) to `~/.lsh_history`.

## Your ~/.zshrc

`~/.zshrc` is *imported*, not executed:

- `alias` lines (`l`, `gc`, `m`, `mc`, …) are applied;
- simple `export`s, including a BSD `LSCOLORS` that `ls` honours;
- `setopt` options;
- macOS-only `if` branches are skipped and the Linux branch is used;
- `EDITOR=vim` makes `vim` an alias of `le`.

The oh-my-zsh `git` plugin's aliases come from `/etc/lshrc`, and yours
override them. `alias` lists everything that was loaded.

## The prompt

A starship engine reads `~/.config/starship.toml`: the format language,
styles, `username show_always`, `hostname ssh_only = false`,
`directory truncation_length = 1`, and your `git_branch` / `git_status`
formats. If your character symbols are empty strings (stripped Nerd Font
glyphs), starship's `❯` is used, or `>` on the Linux console.

## Globbing and braces

Unquoted `*`, `?` and `[...]` in a word match file names, and the word
becomes the names it matches, sorted:

```sh
ls *.jpg             # every .jpg here
rm ./._*             # the ._ files a Mac leaves (dot files need the dot)
cat notes-?.txt      # notes-1.txt, notes-a.txt, ...
ls [a-c]*            # names starting with a, b or c; [!a-c]* (or [^a-c]*): not
ls [[:upper:]]*      # POSIX classes: [:alpha:], [:digit:], [:space:], ...
ls **/*.ex           # in this folder and every one below (zsh's **)
ls */                # just the folders
```

- `*` and `?` don't match a name's leading dot: `.*` matches dot files,
  `*` doesn't; `.` and `..` are never matched.
- The paths keep the way you wrote them: `../photos/*.jpg` gives
  `../photos/a.jpg ...`.
- Quoted, the characters are themselves: `"*".txt`, `'[x]'.txt` and
  `\*.txt` all mean the file `*.txt`.
- A pattern that matches nothing is left as it is (as in sh and bash), so
  `ls *.none` says `ls: cannot access '*.none'`.
- A variable's value isn't a pattern: with `p='*.md'`, `echo $p` prints
  `*.md` (zsh's way).

Braces make several words from one, before globbing: `{a,b,c}`, sequences
`{1..10}`, `{01..10}` (zero-padded), `{a..z}`, `{10..0..2}` (a step), nested
`{a,b{1,2}}` and side by side `{a,b}{1,2}`:

```sh
mkdir -p project/{src,test,docs}
cp report.txt{,.bak}     # cp report.txt report.txt.bak
echo photo-{1..3}.jpg    # photo-1.jpg photo-2.jpg photo-3.jpg
```

`{}` and `{x}` (no comma or `..`) and quoted braces stay as they are.

## Pipelines, redirection and jobs

Programs are BEAM processes connected by pipes with back-pressure;
writing to a closed pipe ends the writer, like SIGPIPE.

- `|`, `>`, `>>`, `<`, `2>&1`, `2>/dev/null`; `&&`, `||` and `;`
- `{ …; }` groups and `( … )` subshells
- `&` runs a job in the background; `C-c` interrupts the foreground job
  and `C-z` suspends it; `jobs`, `fg`, `bg` and `wait` manage them
- `ps`, `kill`, `pgrep`, `pkill` and `top` work on the process table;
  see [System](system.html#processes-and-jobs)

## Scripting

- `if`/`elif`/`else`, `for … in`, `while`, `until`, and
  `break [N]` / `continue [N]` (also out of nested loops)
- `$VAR`, `${VAR}`, `$?`, `$$`, `$!`, `$#`, `$@`, `$1`… and `~`
- `$(command)` and backquotes
- `$((expression))`: integer arithmetic with C precedence, including
  comparisons, `&&`, `||` and `!`; names inside are variables
- `test` / `[ … ]` for files, strings and numbers
- scripts: `lsh script.sh ARGS`, or an executable file starting with a
  `#!` line naming a shell; executable `*.exs` files run as Elixir

```sh
i=0
while true; do
  i=$((i + 1))
  [ $i -gt 3 ] && break
  echo "round $i"
done
```

## Builtins

These run inside the shell itself: `cd pwd export unset alias unalias
history exit logout source . jobs fg bg wait type which read eval shift
set setopt unsetopt bindkey hash rehash umask local dirs pushd popd exec
builtin command return break continue`.

`builtin NAME` runs the command shipped with Lepton even when an
[official update](packages.html#official-updates-for-built-in-apps)
stands in for it.

<!-- commands: lsh test env time watch -->
