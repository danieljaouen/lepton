---
title: Opening files (open)
order: 3
section: desktop
summary: open sends each file, folder or address to the app for it.
---

# Opening files: open

```sh
open notes.txt          # edit it
open photo.jpg          # look at it
open paper.pdf          # read it
open .                  # this folder
open https://trylepton.app
```

| What | Opens in |
|---|---|
| text, code, configuration | [`le`](editor.html), in this terminal |
| books (EPUB), PDFs, comic books (CBZ) | the [Reader](reader.html) |
| images | [Photo](photo.html) |
| videos, music and playlists | the [Media Player](media.html) |
| web addresses and folders | [Firefox](firefox.html) |
| `.torrent` files, `magnet:` links | [Torrents](torrents.html) |
| SNES games | the [SNES emulator](snes.html) |

`open` looks at a file's contents as well as its name. You can give it
several files at once. `xdg-open` is the same command.

All but text need the [desktop](desktop.html). Programs and archives
aren't opened.

<!-- commands: open -->
