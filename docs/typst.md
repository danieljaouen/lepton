---
title: Typst documents
order: 8
section: dev
summary: Write papers, letters and slides in Typst and make PDFs of them.
---

# Typst documents

[Typst](https://typst.app) is a typesetting system: you write a document
in its markup, and it makes a PDF. It's an [app](apps.html) of about
18 MB:

```sh
sudo app install typst
```

```sh
le paper.typ                 # write it
typst compile paper.typ      # make paper.pdf
typst watch paper.typ        # again on every save; C-c stops
open paper.pdf               # look at it, in the Reader
```

A first document:

```
#set page(paper: "a4")
#set text(font: "New Computer Modern")

= A Title

Euler's identity: $e^(i pi) + 1 = 0$.

#table(columns: 2, [*OS*], [*Runtime*], [Lepton], [the BEAM])
```

## The Typst Editor

**Typst Editor**, on the classic desktop, opens [`le`](editor.html) on a
new document, `~/Documents/untitled.typ`. Saving makes the PDF beside it,
and `SPC m p` opens it. See
[Typst documents in le](editor-modes.html#typst-documents).

## Fonts and packages

Typst brings Libertinus Serif (its default), New Computer Modern and
DejaVu Sans Mono. It also finds the fonts in `~/.local/share/fonts`, and
[Firefox](firefox.html)'s once that is installed. `typst fonts` lists them
all.

A document that imports a package (`#import "@preview/cetz:0.3.4": canvas`)
downloads it the first time. `typst init @preview/charged-ieee` starts
from a template.

Update Typst with `sudo app update typst`, not with `typst update`.

<!-- commands: typst -->
