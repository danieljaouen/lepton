---
title: Settings: pointer, scrolling, keys and displays
order: 5
section: desktop
summary: Set the pointer's speed, the scrolling direction, Caps Lock as Ctrl, how big things are on each display, and swap Alt and Cmd.
---

# Settings: pointer, scrolling, keys and displays

**Settings**, in the Start menu (or `settings` in a terminal), has these
on one screen. Choose with the arrow keys and change with ← and →. The
commands do the same. Changes take effect at once and are kept.

| Setting | Command |
|---|---|
| pointer speed, 1 to 10 (usually 5) | `mouse speed 7`, `mouse speed +1` |
| scrolling as on a Mac | `mouse scroll natural` (the default) |
| scrolling as on Windows and Linux | `mouse scroll traditional` |
| Caps Lock as Ctrl | `keyboard caps ctrl` (back: `keyboard caps lock`) |
| swap Alt and Super | `keyboard swap-alt on` (or `off`) |
| dark mode | `theme dark` (or `light`) |
| wallpaper | `wallpaper NAME` |
| how big things are on a display | `photon display scale 150 1` |

## Displays {#displays}

**Display scale** sets how big things are, in steps of 25%. With more
than one display there is a line for each, such as **Display 2 scale**,
with the monitor's name and size. A monitor's line is there only while
it's plugged in. See [More than one display](displays.html#scale).

## Caps Lock as Ctrl

This works on the desktop and the text console. In UTM or over SSH, the
keys come from the Mac, so set it there as well.

## Alt and Cmd

On a Mac's keyboard, Cmd is where a PC has Alt, and Lepton gets it as
Super. `keyboard swap-alt on` makes Cmd act as Alt, and Option as Super.

In UTM, macOS keeps Cmd+Tab and Cmd+Space for itself unless UTM has
captured the keyboard.

<!-- commands: settings mouse keyboard -->
