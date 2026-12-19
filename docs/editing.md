---
title: Editing in le
order: 2
section: dev
summary: Macros, visual block, registers, marks, undo, finding and replacing across a project, and the g commands.
---

# Editing in le

[The editor](editor.html) does what Vim does, with operators, motions,
text objects, counts and `.`. This page shows the parts worth learning
after the basics. To try them, make a practice file:

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt
```

After each exercise, `u` brings the file back.

## Repeat yourself: macros

`qa` starts recording into register a. Type `I- `, **Esc**, then `j`, and
`q` to stop. `100@a` plays it up to a hundred times, and stops by itself
at the last line:

```
- apple one
- banana two
- cherry three
```

`@@` plays the last macro again, and `qA` adds to macro a. Macros are
saved in `~/.local/state/le/macros`, so they are there the next time you
start `le`.

## Columns: visual block

`gg`, then `C-v` starts a block, and `jj` stretches it over three lines.
Type `I# ` and **Esc**: `# ` goes before all three.

| In a block | What it does |
|---|---|
| `I`, `A` | type before it, after it, on every line |
| `$`, then `A` | type at each line's end |
| `d`, `c`, `y` | delete, change, copy it |
| `p` (in normal mode) | put a copied block beside the lines |
| `r`, `~`, `u`, `U` | replace each character, change the case |
| `o`, `O` | move to another corner |

## Keep several things: registers

`"ayy` copies the line into register a, and `"ap` pastes it, whatever you
copied or deleted in between.

| Register | What it is |
|---|---|
| `"a` to `"z` | yours; `"A` adds to a |
| `"0` | the last thing copied |
| `"_` | nowhere: delete without keeping |
| `"+`, `"*` | the [clipboard](clipboard.html) |

`:reg` lists them. Without a register, every copy and delete also goes to
the clipboard.

## Come back: marks

`ma` marks the place. `'a` comes back to its line, `` `a `` to the very
spot, and `''` to where you jumped from. `d'a` deletes up to the mark.

Lowercase marks belong to their file. Uppercase ones (`mA`) take you back
to their file from anywhere. `:marks` lists them. They last until `le`
quits.

## Undo, even after closing the file

`u` undoes and `C-r` redoes, up to 200 steps. Saving a file keeps its
history, so `u` works the next time you open it too, unless another
program has changed the file since.

The history holds text you deleted. It is in `~/.local/state/le/undo/`,
readable only by you. To keep none, put
`(setq undo-tree-auto-save-history nil)` in your Spacemacs settings.

## Find and replace

| Where | How |
|---|---|
| this file | `:%s/old/new/g` |
| the project | `SPC p R` (`SPC p %`: a regular expression) |
| a folder you name | `SPC s R` (`SPC s %`) |

The last two go to each match in turn and ask: `y` replaces it, `n` skips
it, `!` replaces all the rest, `.` replaces it and stops, `q` stops. The
changed files stay unsaved until you press `SPC f S`.

In a git repository, the project leaves out what `.gitignore` does.
`SPC s R` takes every file, ignored ones too, but never `.git`.

## The g commands

Vim's `g` commands work here. Lines don't wrap in `le`, so `gj`, `gk`,
`g0` and `g$` act on whole lines.

| Keys | What they do |
|---|---|
| `g~` `gu` `gU` + motion | toggle, lower, upper case (`guu`: the line) |
| `gq` `gw` + motion | fill lines to the set width (`gqap`: a paragraph); `gw` keeps the cursor's place |
| `g?` + motion | ROT13 |
| `gg`, `5gg` | the first line, line 5 |
| `ge` `gE` | back to the end of the previous word |
| `gm` `gM` `go` | half the window along, half the line, byte N |
| `gI` `gi` | insert at column 0, where you last inserted |
| `gJ` | join lines without a space |
| `gp` `gP` | paste, with the cursor after the text |
| `gv` | the last selection again |
| `gn` `gN` | select the next, previous match (`cgn`, then `.`: change them one by one) |
| `g*` `g#` | search for the word under the cursor, inside words too |
| `g;` `g,` | go to older, newer changes |
| `g&` | the last `:s` again, on every line |
| `gd` `gD` | the word's first use in the file |
| `gf` `gF` `gx` | open the file under the cursor, at its line, or the web address |
| `ga` `g8` `g C-g` | the character's code, its bytes, where the cursor is |
| `g<` | the last message again |
| `g-` `g+` | undo, redo |
| `gr` `gR` | replace one character, replace state |
| `gt` `gT` | the next, previous buffer |

## Big files

A 50 MB file opens in a quarter of a second, and keys still take a few
milliseconds. Word completion there looks at the two megabytes around the
cursor.
