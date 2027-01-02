---
title: The shell (lsh)
order: 1
section: shell
summary: Line editing, completion, your zsh aliases, the prompt, pipelines and jobs.
---

# The shell: lsh

`lsh` is Lepton's shell. It works like zsh and bash, also answers to
`sh`, `zsh` and `bash`, and logs you in on every console.

## Line editing

The keys are oh-my-zsh's emacs bindings. The ones you'll use most:

| Key | What it does |
|---|---|
| Tab | complete a command or path |
| `→`, `C-f`, `C-e` | accept the dim suggestion from your history |
| `C-r` | choose a command from history ([fzf](fzf.html)) |
| `C-t`, `M-c` | put in files; go to a folder (fzf) |
| `C-x C-e` | edit the line in `$EDITOR` |
| `M-t` | swap the words around the cursor |
| Shift+Enter, Alt+Enter | a new line in the command, without running it |

`bindkey` lists them all, and so does the
[key bindings page](keybindings.html).

- **Colours**: a command turns green when it exists and red when it
  doesn't.
- **Tab** also finds names that only contain what you typed: in a Phoenix
  project, `l lib/web`, Tab, gives `l lib/word_quiz_web/`. Names with
  spaces are quoted for you. On a pattern (`rm *.txt`), Tab puts in the
  names it matches.
- **Alt** types [accents](accents.html), so for `M-c`, `M-b` and the like,
  press Esc, then the key.
- **Pasted lines** wait in the command line until you press Return.
- Over SSH from a Mac's Terminal, use Option+Enter in place of
  Shift+Enter, with "Use Option as Meta key" on.

History is kept in `~/.lsh_history`.

## Your ~/.zshrc

`~/.zshrc` is read, not run. Lepton takes its `alias` lines, simple
`export`s, `setopt` options and functions it can read, and follows the
Linux branch of `if` tests. oh-my-zsh's `git` aliases come from
`/etc/lshrc`, and yours override them. `alias` lists what was loaded.

## The prompt

The prompt is starship's, set by `~/.config/starship.toml`: its format
language and styles, and the user name, host, directory and git modules.

## Pipelines, redirection and jobs

- `|`, `>`, `>>`, `<`, `2>&1`, `2>/dev/null`, `&&`, `||` and `;`
- `{ …; }` groups and `( … )` subshells
- `&` runs a job in the background; `C-c` interrupts and `C-z` suspends
  the one in front; `jobs`, `fg`, `bg` and `wait` manage them

For what runs on the machine, see [Processes](system.html#processes).

## Builtins

These run inside the shell itself: `cd pwd export unset alias unalias
history exit logout source . jobs fg bg wait type which read eval shift
set setopt unsetopt bindkey hash rehash umask local dirs pushd popd exec
builtin command return break continue trap`. `man builtins` describes
them.

`watch` runs a command again and again, full screen; `watch -d` shows
what changed since the last run in reverse video:

```sh
watch -d -n 1 'cat /proc/loadavg'
```

<!-- commands: lsh test env time watch -->

## See also

- [History expansion and patterns](expansion.html): `!!`, `*.jpg`, `{a,b}`
- [Shell scripting](scripting.html)
- [Tables, random picks and time limits](command-line-tools.html): `column`,
  `shuf`, `timeout`, `namei`, `script` and `scriptreplay`
- [Text, checksums and files](coreutils.html): `paste`, `join`, `split`,
  `sha256sum -c`, `install`, `nohup` and the rest of GNU coreutils
