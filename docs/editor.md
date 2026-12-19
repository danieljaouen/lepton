---
title: The editor (le)
order: 3
section: shell
summary: A Spacemacs-style editor configured from your ~/.spacemacs.
---

# The editor: le

`le` is a Spacemacs work-alike. It also answers to `vi`, `vim`, `nvim`,
`emacs`, `emacsclient`, `spacemacs` and `edit`.

## Read from your configuration

`le` reads `~/.spacemacs` and `~/.spacemacs.d/{editing,keybindings}.el`
with an Emacs Lisp reader, extracting `define-key`, `global-set-key`,
`evil-define-key`, `setq(-default)`, `defalias` and `defun` forms,
including inside `with-eval-after-load`.

| From your config | Effect in `le` |
|---|---|
| `;` → `evil-ex` (normal, visual) | `;` opens the ex prompt |
| `C-h/j/k/l` → `evil-window-*` | window navigation; with the **tmux layer**, at an edge it moves to the neighbouring tmux pane |
| `,w` → `delete-trailing-whitespace` | normal state |
| `,q` → `sort-lines`, `,ah` → `align-repeat` | visual state (your `align-repeat` defun is implemented) |
| insert `C-h` backspace, `C-w` delete word, `C-n`/`C-p` lines | insert state (and Emacs's `M-t`: the words around the cursor change places) |
| `C-y` unbound, `C-y ,` → `my-tab-command` | indent + yasnippet expansion (snippets from `~/.emacs.d/snippets`) |
| evilified `/ ? n N`, `Buffer-menu` `k` | magit, dired, help and list buffers |
| company `C-n/C-p/C-w/C-h`, `C-d o`/`C-d t` (EEx tags) | completion popup |
| magit `C-j/C-k`, `/ n N`, `Z` stash, `zt`/`zz` | `SPC g s` status buffer |
| `evil-escape-key-sequence "jk"`, delay 0.4 | `jk` leaves insert state |
| `display-line-numbers-type 'relative` | relative line numbers |
| `display-fill-column-indicator-column 101`, `fill-column 79` | indicator at column 101 |
| `case-fold-search nil` | case-sensitive search |
| `before-save-hook delete-trailing-whitespace` | applied on save |
| `defalias 'sl 'sort-lines` | `:sl` / `M-x sl` |
| `dotspacemacs-themes '(monokai …)` | Monokai palette |

The full list of what was loaded is on the
[key bindings page](keybindings.html), or `keys editor` inside Lepton.

## Spacemacs defaults

- the `SPC` leader with which-key popups: `SPC f f/s` files (`SPC f S` or `C-x s` saves every changed one), `SPC b b/d`
  buffers, `SPC w /,-,d,m` windows, `SPC g s` git, `SPC p f` project files,
  `SPC s s` search the buffer, `SPC s p` / `SPC /` search the project
  (`RET` on a result opens its file at that line; motions such as `w`
  and `b` move in the results), `SPC t n/r` line numbers, `SPC x a r`
  align, `SPC q q` quit, `SPC SPC` M-x, `SPC ?` bindings;
- helm-style candidate lists (`SPC f f`, `SPC p f`, `SPC b b`, `SPC SPC`):
  `C-j` or `C-n` (or Down) the next candidate, `C-k` or `C-p` (or Up) the
  one before, `RET` chooses, `C-u` clears what you typed, `C-g` or `ESC`
  gives up;
- evil operators, motions and text objects with counts and `.`, visual
  modes (`o` or `C-o` goes to the selection's other end), undo/redo, yank and paste, and splits; the case operators
  `g~`, `gu` and `gU`, and `g?`, ROT13 (`g?w` a word, `g??` the line, `g?`
  on a selection; twice gives the text back);
- keyboard macros: `q` and a register (`a`–`z`, `0`–`9`) records what you
  type, `q` stops (the mode line shows `[@q]` meanwhile), `@q` plays it
  back, `@@` plays the last one again, and a count repeats it (`5@q`).
  `qQ` (the capital) adds to macro `q`. As in Vim, a motion that can't
  move (`j` on the last line, `f` without its character) stops the
  macro and its count, so `100@q` with a `j` in it ends at the last
  line. Macros are kept across sessions: each one is saved when you stop
  recording, to `~/.local/state/le/macros` (`$XDG_STATE_HOME/le/macros`
  if set), and `le` loads them when it starts. Recording a register
  again replaces its macro there too; `qQ` adds to the one last saved.
  Other registers are kept, so a macro recorded in
  another `le` meanwhile is found when you play it. The file holds one
  macro a line, its register and its keys (`a ["I", "-", " ", "ESC",
  "j"]`): edit it to change or delete one, or record an empty one
  (`qaq`);
- visual block (`C-v`), as in Vim: a rectangle of text, its columns as
  they show (tabs and wide characters too). `d`/`x` delete it, `y` copies
  it (and `p`/`P` put it back as a block beside the lines below, or as
  lines of their own on an empty line, which stays after them), `c` changes it, `I` inserts
  before it and `A` appends after it on every line (`$` first: at each
  line's end), `r` replaces each character, `~`/`u`/`U` change the case,
  `o`/`O` move to another corner, and `>`, `<` and `:` work on its lines;
- marks, as in Vim: `m` and a letter marks the place, `'` and the letter
  goes back to its line (`` ` `` and the letter: to the very place), and
  both work after an operator (`d'a` deletes down to mark a). Marks move
  with their text as lines are added or removed above them. Lowercase
  marks belong to their file, uppercase ones (`mA`) take you back to their
  file from anywhere; `''` returns to where the last jump left from, `'<`
  and `'>` are the last visual selection, and `:marks` lists them. They
  last until `le` quits;
- registers, as in Vim: `"` and a letter before a yank, delete, change or
  paste uses that register (`"ayy` yanks the line into a, `"ap` pastes
  it, in visual mode too); `"A` (the capital) adds to register a, `"_`
  deletes without keeping the text, `"0` holds the last yank, `"+` and
  `"*` are the clipboard, and `:reg` lists them. Every yank and delete
  still goes to the unnamed register and the clipboard, as before;
- pasting from the terminal (Ctrl+Shift+V in a terminal window, Cmd-V
  over SSH) puts the text in as it is, newlines and indentation included,
  with no auto-indent added: at the cursor in insert mode, before it in
  normal mode, in place of a visual selection, and on one line in a
  prompt. One `u` takes it back;
- replacing across the project, as Spacemacs' projectile: `SPC p R` asks
  for the text and what replaces it (`SPC p %`: a regexp, with `\1` and so
  on in the replacement), then goes to each match in the project's files
  in turn, highlighted, and asks: `y` replaces it, `n` skips it, `!`
  replaces it and all the rest, `.` replaces it and stops, `q` stops. The
  files it changed stay open and unsaved: `:wa` (or `SPC f S`) saves them.
  The project's files are, in a git repository, the ones git sees: what
  `.gitignore` (in any directory), `.git/info/exclude` and your global
  excludes leave out is left alone, and so is `.git`; dotfiles git tracks
  (`.formatter.exs`, `.github/`) are in. `SPC p f` and `SPC /` use the
  same files. For the files git ignores, `SPC s R` (`SPC s %`: a regexp)
  replaces in a directory you name (the file's own, to start with): every
  file under it, ignored and hidden ones included, never `.git`;
- ex commands: `:w :q :wq :e :sp :vsp :s/// :sort :!cmd :r !cmd`;
- the mouse: a click puts the cursor there (and selects that window; on a
  mode line, just the window), a drag selects text as `v` does, and the
  wheel scrolls the window under the pointer three lines. It works in
  Lepton's terminal windows, in `tmux` with `mouse on` (your tmux.conf
  has it), and over SSH from terminals that report the mouse (Terminal
  and iTerm2 on the Mac do).

## A tour: beyond the basics

Try each of these on a practice file. Make it, and open it:

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt
```

After each exercise, `u` (undo, as many times as it takes) brings the file
back for the next one.

### Repeat yourself: macros

`qa` starts recording into register a. Type `I- ` (insert `- ` at the
start of the line), **Esc**, then `j` (down a line), and `q` to stop.
`100@a` plays it a hundred times, but it stops by itself at the last
line, where `j` can't go any further:

```
- apple one
- banana two
- cherry three
```

Macros are saved: quit `le`, start it again, and `@a` is still there.

### Columns: visual block

`gg`, then `C-v` starts a block; `jj` stretches it over three lines.
`I# ` and **Esc** puts `# ` on all three, at the block's column. Undo,
then try `C-v jj $ A;` and **Esc**: `$` reaches each line's end, so `A`
appends `;` to every line. With `w` first, `C-v jj e U` upper-cases the
second word of each line (`ONE`, `TWO`, `THREE`). `d` deletes a block,
`y` copies it and `p` puts it back as a block; on an empty line (after
`o` and **Esc**) a block pastes as lines of its own.

### Keep several things: registers

`"ayy` copies the line into register a; `j"byy` copies the next one into
b. Now `G"ap` and `"bp` paste them at the end, each from its own
register, whatever you copied or deleted in between. `:reg` lists them;
`"A` adds to a, `"_dd` deletes a line without keeping it, and `"+p`
pastes the clipboard.

### Come back: marks

On `banana`, `ma` marks the place. `G` goes to the end; `'a` comes back
to the line (`` `a `` to the very spot), and `''` returns to where you
jumped from. Marks work as motions too: from the last line, `d'a`
deletes up to banana's line. `mA` (a capital) marks a place in this
file that `'A` finds from any other file; `:marks` lists them.

### Undo, even after closing the file

`u` undoes and `C-r` redoes up to 200 steps, and they outlast the
session: saving a file keeps its history in
`~/.local/state/le/undo/` (`$XDG_STATE_HOME/le/undo/`), as Vim's
`undofile` and Spacemacs' undo-tree do, so the next time you open it,
in a new `le` or after a reboot, `u` goes back through what you did
before. That holds only while the file is as `le` last saved it: if
another program (or `git checkout`) changed it since, it opens with
no history, since the old steps no longer fit.

The history holds text you deleted, so its files are readable by you
alone. To keep none, put `(setq undo-tree-auto-save-history nil)` in
your Spacemacs settings (`dotspacemacs/user-config`).

### Find and replace

- In this file: `:%s/a/A/g` replaces every `a`.
- In the whole project: `SPC p R` asks for the text, then its
  replacement, and goes to each match in turn: `y` replaces it, `n`
  skips it, `!` replaces all the rest (in every file), `.` this one and
  stop, `q` stop. `SPC p %` takes a regexp (`\bfoo\b` for the word foo,
  `\1` in the replacement for a group). What `.gitignore` leaves out is
  left alone.
- In a directory, ignored files and all: `SPC s R` (`SPC s %`).
- The files changed stay unsaved: `SPC f S` (or `C-x s`, or `:wa`) saves
  them all.

### Mouse and pasting

In a terminal window (or tmux, or over SSH from your Mac) a click puts
the cursor where you click, a drag selects, and the wheel scrolls.
Ctrl+Shift+V (Cmd-V over SSH) pastes text exactly as you copied it,
indentation and all, and one `u` takes it back.

## Other keyboards

Commands go by the key, not by what it types. With a Hebrew, Arabic,
Thai, Hindi or any other [input source](keyboard.html#input-sources),
normal, visual and visual block mode, the `SPC` leader, dired and magit
take the keys where they are on a US keyboard:

| With Hebrew | is | and does |
|---|---|---|
| ן | `i` | insert |
| ה, Ctrl+V | `v`, `C-v` | visual, visual block |
| גג | `dd` | delete the line |
| ח ל | `j` `k` | down, up |
| `.` (the key with `/`) | `/` | search |
| `:` `'` | `:w` | save |

What you type as text stays as you type it: insert mode, a search, the
character after `f`, `t` and `r`, and what follows a command's name
(`:e` and a file, the words in `:s/אחד/שתיים/`). `jk` leaves insert mode
only as the letters `jk`, since the same keys are letters in other
words; Esc always does.

With Korean and Japanese, the letters compose only where `le` takes text.
In normal mode ㅑ is `i` at once, and after `i` you type Hangul.

Over SSH, the letters come from the other computer, and `le` tells the
layout from them. Characters that are on two keys (Hebrew's `/` is where
`q` is) go by the letters you typed last; so do the letters Arabic and
Pashto share, once you have typed one that only Pashto has.

## Hebrew and Arabic

In a terminal window, and in the Text Editor, Hebrew and Arabic
(Persian, Urdu and Pashto too) run
[right to left](keyboard.html#right-to-left). In prose (text, Markdown,
Org, Typst and commit messages) each line has its own direction, by its
first letter: one that begins in Hebrew starts at the right edge, with
its full stop at the left, and an empty line goes on as the one before.
Code always starts at the left, as in Emacs, with Hebrew turned round
inside it.

On a right-to-left line, `h` and `l` and the arrow keys go the way they
point: `h` and ← go on through the text. The others follow the text: `w`
is the next word, `0` the line's start (at the right) and `$` its end.

## The g commands

Vim's `g` commands work as they do there (lines don't wrap in `le`, so
`gj`, `gk`, `g^` and `g0` act on the whole line):

| Keys | |
|---|---|
| `g~` `gu` `gU` + motion | toggle, lower or upper case (`g~~`, `guu`, `gUU`: the line) |
| `g?` + motion | ROT13 (`g??`, `g?g?`: the line; `g?` on a selection; twice gives it back) |
| `gq` / `gw` + motion | fill the lines to `fill-column` (`gqap` a paragraph, `gqq` a line); `gw` leaves the cursor where it was; comment leaders (`#`, `//`, `;`, `--`, `>`) are kept |
| `gj` `gk` `g0` `g^` `g$` `g_` | down, up (characterwise), line start, first non-blank, end, last non-blank |
| `gm` `gM` `go` | half the window's width along, half the line (`30gM`: 30%), byte N (`120go`) |
| `ge` `gE` | back to the end of the previous word |
| `gg` | the first line (`5gg`: line 5) |
| `gI` | insert at column 0 |
| `gi` | insert where you last left insert state |
| `gJ` | join lines without adding a space |
| `gp` `gP` | paste, the cursor just after what was pasted |
| `gv` | select the last selection again |
| `gn` `gN` | select the next (previous) match of the last search; `cgn` changes it, then `.` changes the next |
| `g*` `g#` | search for the word under the cursor, as part of words too |
| `g;` `g,` | to older (newer) changes |
| `g&` | the last `:s` again, on every line |
| `gd` `gD` | the word's first use in the buffer |
| `gf` `gF` | open the file whose name is under the cursor (`gF`: and go to `FILE:LINE`'s line) |
| `gx` | open the address or file under the cursor, as `open` would |
| `ga` `g8` | the character's code (decimal, hex, octal), its UTF-8 bytes |
| `g C-g` | the cursor's column, line, word and byte, of how many |
| `g<` | the last message again |
| `g-` `g+` | undo, redo |
| `gr` `gR` | replace one character, replace state |
| `gt` `gT` | the next, previous buffer |

## Big files and many buffers

`le` keeps a buffer's lines in chunks: an edit copies the chunk it
changes, not the file, and undo's 200 steps share the rest. A 50 MB
file (660,000 lines) opens in a quarter of a second, and typing, `dd`
and `u` stay at a few milliseconds a key; searching all of it takes
about a third of a second. Hundreds of buffers are fine too: with
1,000 files open, keys still take well under a millisecond, and the
buffer list (`SPC b b`) filters as you type.

Word completion in a big file looks at the two megabytes around the
cursor, nearest first, rather than at the whole file.

## Typst

`.typ` files open in Typst mode: headings, `*strong*`, `_emphasis_`,
`#code`, `$math$` and comments are coloured, and with
[Typst](typst.html) installed, saving compiles the file into a PDF
beside it. `SPC m c` compiles (an error: the cursor goes to it),
`SPC m p` compiles and opens the PDF, `SPC m w` turns compiling on save
off and on. `le --typst` (the desktop's Typst Editor) starts a new
document in `~/Documents`.

## Unit files: systemd mode

Unit files (`.service`, `.timer`, `.socket`, `.target`, ...) open in
systemd mode, after Spacemacs' `systemd` layer. `svc edit NAME` opens
one. In this mode:

- **Highlighting:** `[Section]` headings, comments (`#` and `;`),
  `%` specifiers and `$VARIABLES` are coloured. The directives Lepton
  reads are coloured apart from systemd's others, which Lepton ignores.
- **Completion:** typing at a line's start offers the directives of the
  section the cursor is in, with `=` after them. After `[`, it offers
  the sections. After `Restart=`, it offers its values, and after
  `After=`, `Requires=` and `Wants=`, the names of services.
- **Help:** `SPC m h o` says what the directive under the cursor does;
  `SPC m h d` lists all the directives Lepton reads in a buffer.
- **Checking on save:** each save checks the file as `svc` will read
  it. The echo area says `OK`, or which line is wrong (`Restart=` must
  be `no`, `on-failure` or `always`, say), and which lines Lepton
  ignores.

## Org mode: folding

In `.org` files, headings (`* `, `** `, ...) fold as in Spacemacs:

| Keys | What they do |
|---|---|
| `TAB` on a heading | cycle it: folded, then its child headings, then the whole subtree |
| `S-TAB` | cycle the buffer: top-level headings, then every heading, then everything |
| `zm` (`zM`) | fold every heading: only the top-level ones show |
| `zr` (`zR`) | reveal everything |
| `za`, `zc`, `zo` | toggle, fold or open the heading the cursor is under |

A folded heading ends in `...`. `j` and `k` step over folded text, and a
search (`/`, `n`, `N`) that lands inside a fold opens it. Folds stay put
as you edit above or below them; they last until the file is closed.
`o` on a folded heading opens a line below its subtree; `O` opens one
above, at the end of the entry before it, which stays folded. Lines you
add while something is folded show until you fold again (`zm`, `TAB`).
As in Vim, a folded heading counts as one line to commands that work on
whole lines: `dd`, `Vd`, `yy`, `>>` on it take the heading and
everything folded under it (`u` brings it all back).

Bindings that name commands `le` doesn't implement are listed as "not
supported" by `keys` and `SPC h d b`, never silently dropped.

## Folders: dired

`le FOLDER` (and `:e FOLDER`, or `SPC f j` for the current file's folder)
opens the folder in dired: one line for each file, with its size, date
and name. Enter (or a double click) opens a file or folder, `-` goes up.

```text
  /home/you/photos: (sorted by name)
                          ../
       - 2026-11-20 09:12 trip/
*   2.1M 2026-11-27 18:40 IMG_0001.jpg
D    14K 2026-11-02 08:05 draft.tmp
```

| Keys | |
|---|---|
| `RET`, `-` | open, up a folder |
| `d`, `x` | flag for deletion (`D` at the left), delete the flagged (after a `y`) |
| `m`, `u`, `U` | mark (`*`), unmark, unmark all |
| `% m`, `% d` | mark, or flag, the names a regular expression matches |
| `R` | move or rename the marked files (or the one under the cursor) |
| `C` | copy them: to a new name, or into a folder |
| `D` | delete the marked files (or this one) now, after a `y` |
| `+` | make a folder (`a/b` makes both) |
| `i` (`C-x C-q`) | edit the names in place, then `C-c C-c` (`, c`, `:w`) renames, `C-c C-k` (`, k`) cancels |
| `s` | sort by name, size (biggest first) or date (newest first), in turn |
| `g r`, `q`, `?` | read the folder again, close, list these keys |

`R` and `C` ask where to: a name (for one file) or a folder (ending in
`/`, or one that's there), relative to the folder dired shows; `~/` is
your home. A buffer showing a file you move follows it; one showing a
file you delete closes (unless it has unsaved changes). Folders are
deleted with everything in them, and the question says so.

Editing names in place (`i`) renames several files at once, swaps
included (`a` to `b` and `b` to `a`); change only the names, not the
lines' number.

## Git from the editor

`SPC g s` opens a magit-style status buffer: stage with `s`, unstage with
`u`, commit with `c c`, push with `P p`, pull with `F p`, and stash with
`Z`. `s` and `u` take the file under the cursor, or on a section's
heading (Unstaged changes, Untracked files, Staged changes) every file in
it. As magit does, the status buffer first saves your modified buffers
in the repository, so what you typed is what you stage.

To commit, press `c c` (or `c a` to amend the last commit): a buffer
opens for the message, in insert state. Write it, then finish as in
Spacemacs:

| Keys | |
|---|---|
| `, c`, `, ,` or `C-c C-c` (also `:wq`, `ZZ`) | commit |
| `, k`, `, a` or `C-c C-k` | cancel |

`C-c C-c` and `C-c C-k` work in insert state too. Either way you are back
in the status buffer, with the commit (`[main 1a2b3c4] Subject`) in the
echo area; then `P p` pushes. See [git and GitHub](git.html).

<!-- commands: le -->
