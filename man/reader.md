## DESCRIPTION

Open the Reader, a window on the desktop for books (EPUB) and PDFs, and
comic books (CBZ), FictionBook (FB2) and XPS documents. Without FILE it
shows your library: the books and PDFs in `~/books`, `~/Books`,
`~/Documents`, `~/Downloads` and `~/Desktop` (and their folders) and in
your home, with their covers, titles and authors, the ones you read most
recently first. Type to narrow it; Return or a click opens a book.

Each FILE opens in a window of its own. A book is laid out for the
window, a page at a time; a PDF's pages are shown as big as fit. Each
opens where you left it.

In a book: Right and Left (or a click on the right or left of the page)
turn the page; Space and Backspace go a screen on or back; Home and End
go to the first and last page; `t` or Tab shows the contents; `/` finds
words (Return: the next page with them, Up: the previous; `n` and `N`
again); `g` goes to a page; `+` and `-` change the text size (a PDF's
zoom; `w` fits its width); `d` turns dark pages on and off; Esc goes back
to the library; Ctrl+W closes the window. A click on a link follows it
(a web address opens in Firefox).

MuPDF lays out and draws the pages. It is the `mupdf` app: `reader`
offers to install it the first time (`sudo app install mupdf`). It runs
as you, so only books you can read open. The Reader needs the desktop
(`photon` or `classic`); the classic desktop's Start menu and its
**Reader** icon open it too, and so does `open` for books and PDFs.

Books protected with Readium LCP (DRM) don't open: only reading apps
that EDRLab certifies can decrypt them. For an LCP book (an EPUB, or a
`.lcpdf` PDF, with `META-INF/license.lcpl` or `license.lcpl` inside) or
a license alone (`.lcpl`), `reader` says so, with who issued it and, for
a license, where the book downloads from. In the library such a book
says so when opened. Read them in Thorium Reader or the shop's or
library's app.

## EXAMPLES

    reader
    reader ~/books/novel.epub
    reader paper.pdf slides.pdf

## FILES

- `~/.config/lepton/reader.json`: where you are in each book, the text
  size and dark pages.
- `~/.cache/lepton/reader`: the books' titles, authors and covers.

## EXIT STATUS

0 if the windows opened. 1 if a FILE doesn't exist or is protected
with Readium LCP, the desktop isn't running, or MuPDF isn't installed. 2 for an option it doesn't know.

## SEE ALSO

open(1), app(1), firefox(1), https://trylepton.app/docs/reader.html
