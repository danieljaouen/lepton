---
title: Books and PDFs (the Reader)
order: 16
section: desktop
summary: The Reader: your EPUB books and PDFs in a window on the desktop, with their covers, contents, search, text size, dark pages and where you left off.
---

# Books and PDFs (the Reader)

The Reader shows your books (EPUB) and PDFs in a window on the desktop.
Open it from the Start menu or the **Reader** icon on the
[classic desktop](desktop.html#the-classic-desktop), or from a terminal
window on the desktop:

```sh
reader                    # your library
reader novel.epub         # a book
open paper.pdf            # open sends books and PDFs here too
```

MuPDF lays the pages out and draws them. It's an app, installed the
first time (`sudo app install mupdf`, about 11 MB to download, 25 MB
installed): from the Start menu or the icon, a terminal window does it
and opens the Reader; `reader` and `open` ask first. Comic books (CBZ),
FictionBook (FB2) and XPS documents open too.

## The library

The library is every book and PDF in your home: in `~/books`, `~/Books`,
`~/Documents`, `~/Downloads` and `~/Desktop` (and the folders in them),
and in your home itself. Each shows its cover, title and author, which
the Reader reads from the book the first time it sees it. A few hundred
books take a few seconds, and are kept, so they show at once after
that.

The books you read most recently come first, with a bar under the cover
showing how far you are; the others follow by title.

| Key | What it does |
|---|---|
| typing | narrows the library to the books whose title, author or file name has the words |
| Backspace, Esc | take back a letter; clear what you typed |
| arrows, Page Up, Page Down, Home, End | choose a book |
| Return, or a click | open it |
| Tab | back to the book you had open |

## Reading

A book (EPUB) is laid out for the window, a page at a time, in lines no
longer than is comfortable to read; bigger text (**A+**, or `+`) or a
bigger window gives it more pages. A PDF's pages are shown as big as
the window holds; zoom in (**+**) and the page scrolls, or **Fit
width** fills the window's width. Each book opens where you left it,
with the text size or zoom you chose.

| Key | What it does |
|---|---|
| Right, Left | the next page, the previous one |
| Space, Page Down; Backspace, Page Up | a screen on, or back: down a zoomed PDF page, then the next page |
| Down, Up, the mouse wheel | scroll a zoomed PDF page; otherwise, turn the page |
| a click on the right or left of the page | the next page, the previous one |
| a click on a link | goes there (a web address opens in [Firefox](apps.html)) |
| Home, End | the first page, the last |
| `t`, Tab | the contents: Up and Down choose, Return goes there |
| `/` (or `f`, Ctrl+F) | find: type words, Return for the next page that has them, Up for the previous; they are marked in yellow |
| `n`, `N` | find the next, or previous, again |
| `g` | go to a page: type its number, Return |
| `+`, `-`, `0` | bigger text (or zoom), smaller, the usual size |
| `w` | (PDF) as wide as the window |
| `d` | dark pages, for reading at night (again: light) |
| Esc, `q` | the library |
| Ctrl+W | close the window |

The toolbar has the same as buttons: **Library**, **Contents**,
**Find**, **Go to**, the text size or zoom, and **Dark**; at the right,
the page and how far through the book you are.

## What it keeps

- Where you are in each book, the text size and dark pages:
  `~/.config/lepton/reader.json`.
- The books' titles, authors and covers: `~/.cache/lepton/reader` (delete
  it to have them read again).

MuPDF runs as you, so the Reader opens only the books you can read.

<!-- commands: reader -->
