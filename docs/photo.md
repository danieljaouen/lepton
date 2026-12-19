---
title: Pictures and QR codes (Photo)
order: 17
section: desktop
summary: Photo: your pictures in a window on the desktop, with zoom, the next and previous, and the links in their QR codes to click.
---

# Pictures and QR codes (Photo)

Photo shows your pictures in a window on the desktop, and reads the QR
codes in them: a link is there to click. Open it from the Start menu or
the **Photo** icon on the [classic desktop](desktop.html#the-classic-desktop),
or from a terminal window on the desktop:

```sh
photo                     # your Pictures folder
photo IMG_0042.HEIC       # a picture (and the others of its folder)
photo ~/Downloads         # a folder
open photo.jpg            # open sends pictures here too
```

It shows PNG, JPEG, GIF (moving ones too), WebP, HEIC (iPhone photos),
AVIF, TIFF, BMP, ICO, SVG, JPEG XL, JPEG 2000, QOI and PPM, the way up
the camera was held.

[ImageMagick](images.html) decodes them. It's an app, installed the
first time (`sudo app install imagemagick`, about 46 MB to download, 140
MB installed): from the Start menu or the icon, a terminal window does it
and opens Photo; `photo` and `open` ask first. It runs as you, with
limits on the memory and the time it may take.

## QR codes

Open a picture with a QR code in it (a photo of a poster, a screenshot)
and Photo finds it by itself: a green frame goes around the code, and
what it says is written under the picture.

- **A link** (a web address) is shown in full, with the site it goes to.
  Click it, or **Open in Firefox**, or the code itself, or press Return,
  and it opens in [Firefox](apps.html). Nothing opens by itself: look at
  where a link goes first, as anyone can print a QR code.
- **A Wi-Fi network**: its name and password, with **Copy the password**.
- **Anything else** is shown as text, with **Copy**. Copied text goes to
  [the clipboard](desktop.html#the-clipboard).

Several codes in a picture are each told; Tab goes from one to the next.
Codes read turned, tilted, seen from the side, in shadow, light on dark,
on a dark page without a margin, and partly covered. One that's blurred, or very small in its photo, may
not be found: a closer picture helps. The codes are read on your
machine, and nothing is sent anywhere. Other bar codes aren't read, and
Japanese packed as kanji shows as `〓`.

## A picture

| Key | What it does |
|---|---|
| Right, Space, Page Down; Left, Backspace, Page Up | the next picture of the folder, the previous one |
| Home, End | the first, the last |
| `+`, `-`, the mouse wheel | bigger, smaller (the wheel: around the pointer) |
| `0`, `1` | as big as fits; a pixel for a pixel |
| a drag, or the arrows | move a picture bigger than the window |
| `r`, `R` | turn it right, left (the file stays as it is) |
| Return, `o` | open the QR code's link |
| `c` | copy what the QR code says |
| Tab | the next QR code |
| Esc, `q` | the folder |
| Ctrl+W | close the window |

The toolbar has the same as buttons; at the right are the picture's place
in the folder, its size in pixels and how big it's drawn. With several
files (`photo a.png b.png`), next and previous go through those.

Pictures of more than 24 million pixels are made smaller to be shown. To
crop, resize or convert one, see [Editing images](images.html).

## A folder

Photo opens on `~/Pictures` (or your home, without one), where the
[Camera](camera.html) keeps its photos. Folders come first, then the
pictures, by name. The arrows, Page Up, Page Down, Home and End choose
one, Return or a click opens it, Backspace (**Up**) goes to the folder
above, and Esc goes back to the picture you had open.

<!-- commands: photo -->
