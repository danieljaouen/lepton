---
title: Fuzzy finding (fzf)
order: 5
section: shell
summary: Choose from any list by typing parts of a name, in the shell, the Media Player, SNES, Torrents and IRC.
---

# Fuzzy finding: fzf

`fzf` chooses a line from a list as you type parts of it. The letters must
come in order but needn't be together: `mdsrc` finds
`music/david/source.mp3`.

```sh
fzf                           # a file under here
vim $(fzf)                    # edit it
git branch | fzf | xargs git switch
ps | fzf -m                   # Tab marks several
ls | fzf -f doc               # no screen: just the matches, best first
```

Up and Down (or the mouse) move, Enter chooses, Esc gives up.

| Type | To match |
|---|---|
| `foo bar` | both words |
| `'word` | exactly this |
| `^word`, `word$` | at the start, at the end |
| `!word` | lines without it |
| `a \| b` | either |

A word with a capital letter matches case. `$FZF_DEFAULT_COMMAND` and
`$FZF_DEFAULT_OPTS` work as in
[the original](https://github.com/junegunn/fzf).

## In the shell

| Key | What it does |
|---|---|
| `C-r` | choose a command from your history |
| `C-t` | put in files and folders; Tab marks several |
| `M-c` (press Esc, then `c`) | choose a folder and go to it |

## In other programs

| Where | Key | What it finds |
|---|---|---|
| [Media Player](media.html), [SNES](snes.html) | `/` | media, or games, in every folder below |
| [Torrents](torrents.html) | `/`, and `C-t` in the `a` prompt | a torrent, a `.torrent` file |
| [IRC](irc.html) | `/list`, `C-x b`, `C-r`, `C-s` | a channel, a window, what you typed, a line |

<!-- commands: fzf -->
