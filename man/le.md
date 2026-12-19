## DESCRIPTION

`le` is Lepton's text editor, a work-alike of Spacemacs: evil (vi)
editing with the `SPC` leader key. It opens each FILE in a buffer (a
new file is created when you save). It also answers to `vi`, `vim`,
`nvim`, `emacs`, `emacsclient`, `spacemacs` and `edit`, so `$EDITOR` and
git's commit messages open it.

`le` reads your configuration rather than running it: `~/.spacemacs`
and `~/.spacemacs.d/` are parsed for key bindings (`define-key`,
`evil-define-key`, `global-set-key`), variables (`setq`), aliases and
some functions. `keys editor` lists what was loaded and marks bindings
it does not support.

## KEYS

The vi keys work as in Vim: motions, operators and text objects with
counts, `.`, visual modes (`v`, `V` and `C-v`, visual block), marks (`ma`
sets mark a, `'a` goes to its line and `` `a `` to the very place; `A`-`Z`
work across files, `''` goes back, `:marks` lists them), registers (`"ayy` yanks into register a and `"ap`
pastes it; `"A` appends, `"_` discards, `"0` is the last yank, `"+` the
clipboard, `:reg` lists them), `u` and `C-r`, registers, splits, and
keyboard macros (`qq` ... `q` records into register q, `@q` plays it,
`@@` again, `5@q` five times, `qQ` appends; as in Vim, a motion that
can't move, such as `j` on the last line, stops the macro, so `100@q`
ends at the end of the file; macros are saved, so later sessions have
them too). Ex commands
include `:w`, `:q`, `:wq`, `:e FILE`, `:sp`, `:vsp`, `:s/A/B/g`,
`:sort`, `:!CMD` and `:r !CMD`. In insert state, `C-a`, `C-e` and `C-k`
work as in Emacs, and `M-t` swaps the words before and after the cursor.

Vim's `g` commands work too: `g~`, `gu` and `gU` change case, `g?` is
ROT13 (`g?w`, `g??` the line, `g?` on a selection), `gq` and `gw` fill
lines to `fill-column`, and `gj` `gk` `gm` `gM` `go` `gI` `gp` `gP` `gn`
`gN` (`cgn`, then `.`) `g*` `g#` `g;` `g,` `g&` `gf` `gF` `gx` `ga` `g8`
`g C-g` `g<` `g-` `g+` `gr` `gR` do what they do in Vim. In visual
modes, `o` or `C-o` goes to the selection's other end.

Some Spacemacs leader keys:

- `SPC f f` open a file, `SPC f s` save, `SPC f S` (or `C-x s`, `:wa`)
  save every changed file.
- `SPC b b` switch buffer, `SPC b d` close buffer.
- `SPC w /` and `SPC w -` split, `SPC w d` close window, `SPC w m`
  maximise.
- `SPC p f` find a file in the project, `SPC s s` search the buffer,
  `SPC s p` or `SPC /` search the project (`RET` on a result opens it).
- In a candidate list (helm: `SPC f f`, `SPC p f`, `SPC b b`, `SPC SPC`),
  `C-j` or `C-n` moves down, `C-k` or `C-p` up, `RET` chooses, `C-u`
  clears what you typed.
- `SPC p R` replace in the whole project (`SPC p %`: a regexp): each
  match asks `y` (replace), `n` (skip), `!` (all the rest), `.` (this one
  and stop) or `q`; the files changed are saved with `:wa` (`SPC f S`).
  In a git repository, what `.gitignore` leaves out is left alone.
  `SPC s R` (`SPC s %`) does the same in a directory you name, every file
  under it, ignored ones too (never `.git`).
- `SPC g s` git status (magit-style: `s` stage, `u` unstage, `c c`
  commit, `P p` push, `F p` pull). In the commit message, `, c` or
  `C-c C-c` (or `:wq`) commits and `, k` or `C-c C-k` cancels; both
  return to the status.
- `SPC SPC` run a command by name (M-x), `SPC ?` list bindings.
- `SPC q q` quit.

In Org files (`.org`), `TAB` on a heading cycles it (folded, children,
subtree) and `S-TAB` cycles the whole buffer; `zm` folds every heading,
`zr` reveals everything, and `za`, `zc` and `zo` toggle, fold and open
the heading under the cursor.

The mouse: a click puts the cursor where you click (and selects that
window; a click on a mode line just selects the window), dragging
selects text as `v` does, and the wheel scrolls the window under the
pointer three lines. It works in Lepton's terminal windows, in `tmux`
with `mouse on`, and over SSH from a terminal that reports the mouse
(most do).

With the Spacemacs tmux layer, `C-h`, `C-j`, `C-k` and `C-l` move
between windows and on into neighbouring tmux panes.

A paste from the terminal (bracketed paste) goes in exactly as copied,
without auto-indent, in any mode.

Commands go by the key, whatever the keyboard layout types there (see
`keyboard`): with Hebrew, the `i` key types ן, and in normal, visual and
visual block mode, after `SPC`, and in dired and magit, ן is `i`. The
same holds for every layout, and for Korean and Japanese, which compose
only where `le` takes text. Insert mode, searches, the character after
`f`, `t` and `r`, and an ex command's argument are text, as typed.

Hebrew and Arabic run right to left in terminal windows. In prose (text,
Markdown, Org, Typst, commit messages) a line that begins with a Hebrew
or Arabic letter starts at the right edge, and there `h`, `l`, ← and →
go the way they point; `w`, `0` and `$` follow the text. Code always
starts at the left.

Folders open in dired (`le FOLDER`, `:e FOLDER`, `SPC f j`): `RET` (or a
double click) opens, `-` goes up, `d` flags for deletion and `x` deletes
the flagged, `m`/`u`/`U` mark and unmark, `% m`/`% d` mark or flag by
regular expression, `R` moves or renames, `C` copies, `D` deletes now,
`+` makes a folder, `i` edits names in place (`C-c C-c` renames, `C-c
C-k` cancels), `s` sorts by name, size or date, `?` lists dired's keys.

Options (`-...`) and `+LINE` arguments are accepted and ignored.

## OPTIONS

- `--typst`: Typst mode for the files given, and with none, a new
  `~/Documents/untitled.typ` begun with a few lines to start from (the
  desktop's Typst Editor). Any `.typ` file is in Typst mode anyway.

## TYPST

In `.typ` files, Typst's markup is highlighted, and with the `typst` app
installed (`sudo app install typst`):

- saving compiles the file into a PDF beside it (`SPC m w` turns that
  off and on);
- `SPC m c` compiles; on an error, the cursor goes to it, the echo area
  says what it is, and typst's whole report is in the `*typst*` buffer;
- `SPC m p` compiles and opens the PDF (in Firefox, on the desktop).

## SYSTEMD

Unit files (`.service`, `.timer`, `.socket`, `.target` and the other
systemd unit types; `svc edit NAME` opens one) are in systemd mode:

- sections, comments, `%` specifiers and `$VARIABLES` are highlighted,
  and the directives Lepton reads apart from systemd's others, which it
  ignores;
- completion offers the directives of the current section at a line's
  start, the sections after `[`, `Restart=`'s values, and the names of
  services after `After=`, `Requires=` and `Wants=`;
- `SPC m h o` says what the directive under the cursor does, and
  `SPC m h d` lists the directives Lepton reads;
- saving checks the file as svc(1) reads it: the echo area says `OK`,
  or which line is wrong, and which lines Lepton ignores.

## FILES

- `~/.spacemacs`, `~/.spacemacs.d/*.el`: configuration.
- `~/.emacs.d/snippets`: yasnippet snippets.
- `~/.local/state/le/macros` (`$XDG_STATE_HOME/le/macros`): keyboard
  macros, saved when recorded and loaded at start; one a line, a register
  and its keys (`a ["I", "-", " ", "ESC", "j"]`; a newline in a key is written `\n`,
  so each macro stays on its line). Edit it to change or
  remove one.
- `~/.local/state/le/undo/` (`$XDG_STATE_HOME/le/undo/`): each saved
  file's undo history (200 steps), so `u` works after the file was
  closed and opened again, while the file is unchanged since; private
  to you (mode 600). `(setq undo-tree-auto-save-history nil)` keeps
  none.

## SEE ALSO

keys(1), git(1), tmux(1), https://trylepton.app/docs/editor.html
