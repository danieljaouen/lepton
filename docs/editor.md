---
title: The editor (le)
order: 1
section: dev
summary: A Spacemacs-style editor configured from your ~/.spacemacs, with its leader keys, files, windows, mouse and pasting.
---

# The editor: le

`le` is a work-alike of Spacemacs: vi editing with the `SPC` leader key.
`vi`, `vim`, `nvim`, `emacs`, `emacsclient`, `spacemacs` and `edit` start
it too.

```sh
le notes.txt
```

You start in normal mode. Press `i` to type text, **Esc** (or `jk`) to go
back, and `:wq` to save and quit.

This page covers the basics. There is more in:

- [Editing in le](editing.html): macros, blocks, registers, marks, undo,
  replacing across a project {#a-tour-beyond-the-basics}
- [Folders, git, Org and other files](editor-modes.html): dired, magit,
  Org, Typst, systemd {#folders-dired}{#git-from-the-editor}

## The leader key

Press `SPC` and wait: a popup shows what comes next.

| Keys | What they do |
|---|---|
| `SPC f f`, `SPC f s`, `SPC f S` | open a file, save it, save every changed one |
| `SPC b b`, `SPC b d` | switch buffer, close it |
| `SPC w /`, `SPC w -` | split the window side by side, or top and bottom |
| `SPC w d`, `SPC w m` | close the window, maximize it |
| `SPC p f` | find a file in the project |
| `SPC s s` | search the buffer |
| `SPC /`, `SPC s p` | search the project; Return on a result opens it |
| `SPC g s` | [git](editor-modes.html#git) |
| `SPC t n`, `SPC t r` | line numbers, relative ones |
| `SPC SPC` | run a command by name (M-x) |
| `SPC ?` | list the key bindings |
| `SPC q q` | quit |

In a list of candidates, `C-j` and `C-k` move, Return chooses, `C-u`
clears what you typed, and Esc gives up.

The usual ex commands work: `:w`, `:q`, `:wq`, `:e FILE`, `:sp`, `:vsp`,
`:s/a/b/`, `:sort`, `:!CMD` and `:r !CMD`.

## The mouse, and pasting

A click puts the cursor there, a drag selects, and the wheel scrolls. This
works in Lepton's terminal windows, in `tmux` with `mouse on`, and over
SSH.

Pasting from the terminal (Ctrl+Shift+V, or Cmd-V over SSH) puts the text
in exactly as it is, without auto-indent. One `u` takes it back.

## Your configuration

`le` reads `~/.spacemacs` and `~/.spacemacs.d/`: key bindings, settings,
aliases and simple functions. It doesn't run Emacs Lisp. `keys editor`
lists what was loaded, and marks the bindings it doesn't support. With the
[dotfiles](dotfiles.html) Lepton comes with, you get:

| Setting | Effect |
|---|---|
| `;` | opens the ex prompt |
| `C-h` `C-j` `C-k` `C-l` | move between windows, and on into tmux panes |
| `,w` | delete trailing spaces (also done on save) |
| `,q`, `,ah` (on a selection) | sort the lines, align them |
| insert mode: `C-h`, `C-w`, `C-n`, `C-p` | backspace, delete a word, line down, line up |
| insert mode: `C-y ,` | indent, or expand a snippet from `~/.emacs.d/snippets` |
| line numbers | relative, with a mark at column 101 |
| search | case-sensitive |
| theme | Monokai |

The [key bindings page](keybindings.html) has the whole list.

## Other keyboard layouts

Commands go by the key, not by what it types. With a Hebrew, Russian,
Thai or any other [input source](keyboard.html), normal and visual mode,
`SPC`, dired and magit take the keys where they are on a US keyboard: with
Hebrew, the `i` key types ן, and ן inserts. {#other-keyboards}

Text stays as you type it: in insert mode, in a search, after `f`, `t` and
`r`, and after an ex command's name. `jk` leaves insert mode only as the
letters `jk`; Esc always does.

A key that is a layout's accent, such as Greek's tonos key, is the US key
in normal and visual mode: `;` and, with Shift, `:` for the command line.
In insert mode it puts the accent on the next letter (ά).

## Hebrew and Arabic

Hebrew and Arabic run [right to left](keyboard.html#right-to-left). In
prose (text, Markdown, Org, Typst and commit messages), a line that begins
with a Hebrew or Arabic letter starts at the right edge. Code always
starts at the left.

On a right-to-left line, `h`, `l` and the arrow keys go the way they
point. `w`, `0` and `$` follow the text.

<!-- commands: le -->
