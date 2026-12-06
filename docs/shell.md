---
title: The shell (lsh)
order: 2
section: shell
summary: Line editing, history expansion, globbing, your zsh aliases, the starship prompt and jobs.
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
  `C-x C-e` edits the line in `$EDITOR`. When no name starts with what
  you typed, Tab takes the names that contain it, in any case, as zsh
  can be set to: in a Phoenix project, `l lib/web`, Tab, gives
  `l lib/word_quiz_web/` (several share what they have in common, and a
  second Tab lists them). Names with spaces or quotes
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

## History expansion

`!` brings back an earlier command, or words from it, as in bash and zsh.
The command, expanded, is shown before it runs.

```sh
sudo !!                  # the last command again, with sudo
vi !$                    # the last command's last word
cd !$:h                  # its folder (after vi ~/notes/todo.txt: cd ~/notes)
^notes^todo^             # the last command with "notes" replaced by "todo"
!!:gs/old/new/           # ... every "old" replaced
!!:gs/old/new/:p         # show that, without running it (it's in the history)
!git                     # the last command starting with git
!?main.ex?               # the last command containing main.ex
!42                      # command 42 (as history numbers them); !-2: the one before last
```

**Events**: `!!` the last command, `!N` command N, `!-N` the Nth before
this one, `!STR` the last starting with STR, `!?STR?` the last
containing STR, `!#` this line so far.

**Words**, after the event and `:` (the `:` can go before `^ $ * %`):
`0` the command, `N` the Nth argument, `^` the first, `$` the last, `*`
all of them, `X-Y` a range, `X*` from X on, `%` the word `!?STR?` found.
Quoted strings count as one word.

**Modifiers**, each after a `:`: `h` the folder part, `t` the file name,
`r` without the extension, `e` just the extension, `s/OLD/NEW/` replace
the first OLD (any character can stand for `/`; `&` in NEW is OLD;
`s//NEW/` reuses the last OLD), `gs/OLD/NEW/` replace them all, `&` and
`g&` the last replacement again, `u` and `l` upper and lower case, `q`
quote, `x` quote each word, `p` print instead of running.

`^OLD^NEW^` at the start of a line is `!!:s^OLD^NEW^`; what follows
the last `^` is added (`^a^b^ -v`), or taken as modifiers (`^a^b^:p`).
Nothing is expanded inside single quotes, after a backslash (`\!`), or
where `!` is followed by a space, `=` or `(` (so `[ ! -e x ]` and
`a!=b` are left alone). A command that can't be found (`!nosuch`) is
an error, and nothing runs.

## Globbing and braces

A `~` at the start of a word is your home folder (`~/notes`), as it is
after the `=` of an assignment and after a `:` in its value
(`PATH=$PATH:~/bin`), as in bash; anywhere else it's just a `~`, so
`git reset HEAD~1` means what it says, and in `rsync host:~/file .` the
`~` is the other machine's home.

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

`lsh` runs `sh` and `bash` scripts: `if`, `for`, `while`, variables,
`$(...)`, `$((...))`, `test`, and also `set -euo pipefail`, functions
(with `local` and `return`) and `trap`. See
[Shell scripting](scripting.html).

```sh
set -euo pipefail                       # stop at the first failure
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT # cleaned up however it ends
greet() { local who=${1:-world}; echo "hello, $who"; }
greet Lepton
```

## Builtins

These run inside the shell itself: `cd pwd export unset alias unalias
history exit logout source . jobs fg bg wait type which read eval shift
set setopt unsetopt bindkey hash rehash umask local dirs pushd popd exec
builtin command return break continue trap`.

`builtin NAME` runs the command shipped with Lepton even when an
[official update](packages.html#official-updates-for-built-in-apps)
stands in for it.

<!-- commands: lsh test env time watch -->
