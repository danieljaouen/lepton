---
title: Folders, git, Org and other files
order: 3
section: dev
summary: What le does with folders (dired), git (magit), Org files, Typst documents and systemd unit files.
---

# Folders, git, Org and other files

[The editor](editor.html) has a mode for each of these, after Spacemacs'.

## Folders: dired

`le FOLDER` (or `:e FOLDER`, or `SPC f j` for the current file's folder)
lists a folder, with a line for each file:

```text
  /home/you/photos: (sorted by name)
                          ../
       - 2026-11-20 09:12 trip/
*   2.1M 2026-11-27 18:40 IMG_0001.jpg
D    14K 2026-11-02 08:05 draft.tmp
```

| Keys | What they do |
|---|---|
| Return, `-` | open, go up a folder |
| `m`, `u`, `U` | mark (`*`), unmark, unmark all |
| `d`, `x` | flag for deletion (`D`), delete the flagged |
| `% m`, `% d` | mark, or flag, names that match a regular expression |
| `R`, `C`, `D` | move or rename, copy, delete the marked files, or this one |
| `+` | make a folder |
| `i` | edit the names in place; `C-c C-c` renames, `C-c C-k` cancels |
| `s` | sort by name, size or date, in turn |
| `g r`, `q`, `?` | read the folder again, close it, list these keys |

`R` and `C` ask where to: a name, or a folder. Deleting asks first, and
deletes folders with everything in them.

## Git

`SPC g s` opens a status buffer like magit's. It saves your changed files
in the repository first.

| Keys | What they do |
|---|---|
| `s`, `u` | stage, unstage the file, or the section whose heading you are on |
| `c c`, `c a` | commit, amend the last commit |
| `P p`, `F p` | push, pull |
| `Z` | stash |

A commit opens a buffer for the message. `, c` or `C-c C-c` (or `:wq`)
commits, and `, k` or `C-c C-k` cancels. See [git](git.html).

## Org files: folding

| Keys | What they do |
|---|---|
| `TAB` on a heading | cycle it: folded, its headings, all of it |
| `S-TAB` | cycle the whole file |
| `zm`, `zr` | fold every heading, show everything |
| `za`, `zc`, `zo` | toggle, fold, open the heading you are under |

A folded heading ends in `...`, and counts as one line: `dd` on it deletes
everything folded under it. A search that lands in a fold opens it.

## Typst documents

`.typ` files are coloured, and with [Typst](typst.html) installed, saving
one makes a PDF beside it.

| Keys | What they do |
|---|---|
| `SPC m c` | compile; on an error, go to it |
| `SPC m p` | compile and open the PDF |
| `SPC m w` | compile on save, or not |

## Unit files: systemd mode

`svc edit NAME` opens a [service](services.html)'s unit file. The keys
Lepton reads are coloured apart from those it ignores.

- **Completion** offers the keys of the section you are in, sections after
  `[`, and the names of services after `After=` and the like.
- **Help**: `SPC m h o` says what the key under the cursor does, and
  `SPC m h d` lists them all.
- **Saving** checks the file: the echo area says `OK`, or which line is
  wrong.
