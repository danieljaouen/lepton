---
title: The desktop
order: 1
section: desktop
summary: Start the classic desktop, use its taskbar, Start menu and search, and the keys for windows.
---

# The desktop

From the computer's own screen (not over SSH):

```sh
classic
```

This starts Lepton's desktop, with icons, a taskbar and a Start menu.
`photon` starts the same desktop without them: just windows. Lepton never
starts a desktop by itself at boot.

**Exit Desktop** in the Start menu, or Ctrl+Alt+Backspace, goes back to
the console.

## The classic desktop

- **Icons** open the apps, and the [drives](storage.html) you plug in.
  Right-click a drive for **Open** and **Eject**.
- **The taskbar** has a button for each window. Beside the clock are the
  [Wi-Fi](wifi.html#on-the-classic-desktop) signal (with your
  [VPNs](vpn.html)), [Bluetooth](bluetooth.html), the
  [volume](sound.html), [emoji](#emoji), the [keyboard](keyboard.html)
  and the microphone for [dictation](speech.html).
- **The Start menu** (Ctrl+Esc) has all the apps,
  [Settings](settings.html), and [Printers](printing.html).
- **Search** (Ctrl+Alt+Space) finds an app or an open window as you type
  part of its name.

Double-click a title bar to maximize a window, or to put it back.

## Keys

| Key or action | What it does |
|---|---|
| Alt+Return | open a [terminal window](terminal-windows.html) |
| Alt+Tab | the next window |
| Alt+F4 | close the window |
| Ctrl+Alt+F | maximize it (again: put it back) |
| Ctrl+Alt+H, J, K, L | fill the left, bottom, top or right half |
| Alt+drag, Alt+right-drag | move, resize a window from anywhere in it |
| Alt+Shift+Right, Left | move it to the next, previous [display](displays.html) |
| Super+Space | the next [input source](keyboard.html) |
| Super+H | [dictation](speech.html) on or off |
| Print, Super+Shift+3 | a [screenshot](screenshots.html) |
| Ctrl+Alt+Backspace | leave the desktop |

Super (the Windows or Command key) works in place of Alt too.

In a VM on a Mac, macOS keeps the keys it uses itself. If Ctrl+Alt+Space
does nothing, turn off "Select next source in Input menu" in macOS's
System Settings → Keyboard → Keyboard Shortcuts → Input Sources.

## Wallpaper and dark mode

Right-click the desktop to choose a wallpaper or turn on dark mode. Or:

```sh
theme dark                        # or: theme light
wallpaper ocean                   # wallpaper list: the built-in ones
wallpaper ~/Pictures/beach.jpg    # needs the ffmpeg app
```

## Emoji

Click the yellow smiley beside the clock, then an emoji, to type it into
the window you were using. If the window can't take it, it goes to the
[clipboard](clipboard.html) instead.

## After a restart

If you restart or switch off with the desktop running, the next `classic`
opens the same apps again, with their windows where they were. Leaving
the desktop yourself doesn't keep them.

<!-- commands: classic photon theme wallpaper brightness -->

## See also

- [Opening files](opening-files.html) {#opening-files}
- [Screenshots and notifications](screenshots.html) {#screenshots}{#notifications}
- [How the desktop works](photon.html) {#how-the-screen-is-drawn}
- [The clipboard](clipboard.html) {#the-clipboard}
