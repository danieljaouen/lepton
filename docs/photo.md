---
title: Pictures and QR codes (Photo)
order: 7
section: apps
summary: Look at your pictures, and open the links in their QR codes.
---

# Pictures and QR codes: Photo

Open **Photo** on the desktop, or from a terminal window:

```sh
photo                     # your Pictures folder
photo IMG_0042.HEIC       # a picture, and the others of its folder
photo ~/Downloads
open photo.jpg            # open sends pictures here too
```

It shows PNG, JPEG, GIF, WebP, HEIC (iPhone photos), AVIF, TIFF, BMP, SVG
and more. The first time, it installs ImageMagick (about 46 MB).

## QR codes

Open a picture with a QR code in it, and Photo finds it by itself. A green
frame goes around the code, and what it says is under the picture:

- **A link** is shown in full, with the site it goes to. Click it, or
  press Return, to open it in [Firefox](firefox.html). Nothing opens by
  itself: anyone can print a QR code, so look at where it goes first.
- **A Wi-Fi network** shows its name and password, with **Copy the
  password**.
- **Other text** has **Copy**.

With several codes, Tab goes from one to the next. A blurred or very small
code may not be found; a closer picture helps. The codes are read on your
machine. Other bar codes aren't read.

## Keys

| Key | What it does |
|---|---|
| Right, Space; Left, Backspace | the next picture, the previous one |
| `+`, `-`, the mouse wheel | bigger, smaller |
| `0`, `1` | fit the window, actual size |
| drag, or the arrows | move a picture bigger than the window |
| `r`, `R` | turn it right, left (the file stays as it is) |
| Return, `c` | open the QR code's link, copy what it says |
| Esc, `q` | the folder |
| Ctrl+W | close the window |

The toolbar has the same as buttons. In a folder, choose with the arrows,
open with Return, and go up with Backspace.

To crop, resize or convert a picture, see [Editing images](images.html).

<!-- commands: photo -->
