---
title: Books and PDFs (Reader)
order: 6
section: apps
summary: Read EPUB books and PDFs, with a library, search, and your place kept in each.
---

# Books and PDFs: the Reader

Open **Reader** on the desktop, or from a terminal window:

```sh
reader                    # your library
reader novel.epub
open paper.pdf            # open sends books and PDFs here too
```

It shows EPUB, PDF, CBZ, FB2 and XPS files. The first time, it installs
MuPDF (about 11 MB).

## The library

The library shows the books and PDFs in your home, `~/books`,
`~/Documents`, `~/Downloads` and `~/Desktop`, the ones you read last
first. Type to narrow it by title, author or file name. Enter or a click
opens a book, and Tab goes back to the one you had open.

## Reading

Each book opens where you left it.

| Key | What it does |
|---|---|
| Right, Left, or a click at the side | the next page, the previous one |
| Space, Backspace | a screen on, or back |
| `t`, Tab | the contents |
| `/` | find; `n` and `N` go to the next and previous |
| `g` | go to a page |
| `+`, `-`, `0` | bigger text (or zoom), smaller, the usual size |
| `w` | a PDF as wide as the window |
| `d` | dark pages |
| Home, End | the first page, the last |
| Esc, `q` | the library |
| Ctrl+W | close the window |

The toolbar has the same as buttons. A click on a link goes there; web
addresses open in [Firefox](firefox.html).

Your places are kept in `~/.config/lepton/reader.json`.

<!-- commands: reader -->
