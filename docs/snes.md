---
title: SNES games
order: 13
section: apps
summary: Play Super Nintendo games, with the keyboard or game controllers.
---

# SNES games

```sh
snes "Super Game.sfc"
snes                      # choose a game from your files
```

`snes`, or **SNES** on the desktop, plays `.sfc` and `.smc` files. The
first time, it installs the emulator, [bsnes](https://github.com/bsnes-emu/bsnes)
(about 5 MB). Lepton doesn't come with any games.

In the list of files, `/` [finds](fzf.html) a game in every folder below.

## Keys

| SNES | Keyboard |
|---|---|
| D-pad | arrow keys |
| A, B | X, Z |
| X, Y | S, A |
| L, R | Q, W |
| Start | Enter |
| Select | Right Shift, or Backspace |

| Key | What it does |
|---|---|
| P | pause |
| F5, F9 | save the state, load it |
| 1 to 9 | choose the state's slot first |
| F11, double-click | full screen |
| Ctrl+R | reset |
| Esc | leave full screen, or close |

A game's own saves and your states are kept in `~/.local/share/snes`.

## Game controllers

USB and Bluetooth gamepads work, two at once. The first one plugged in is
player 1, with the keyboard. The buttons go by their place, as on a SNES
pad, whatever is printed on them.

Most pads work: PlayStation, Xbox 360 and XInput ones (Logitech F310 and
F710, 8BitDo), and SNES-style ones. Xbox One and Series pads, and
Nintendo's, don't yet.

<!-- commands: snes -->
