## DESCRIPTION

Start the classic desktop: Photon with a window manager styled after
Windows 95. It has grey window frames with minimize, maximize and close
buttons; desktop icons for Firefox, the Terminal, the Text Editor, the
System Monitor and each mounted USB drive or SD card; a taskbar with a
button for each window, the keyboard, the Wi-Fi signal, Bluetooth, the volume, an
emoji picker and a clock; and the Start menu (click Start or press
Ctrl+Esc).

Ctrl+Alt+Space opens the search: type part of an app's or a window's
name (its letters in order are enough), choose with Up and Down (or
Ctrl+P and Ctrl+N), and press Return (or click) to open it; Esc closes
it. An app that is already open is listed as its window (marked
*open*): choosing it brings that window forward rather than opening
another. In a virtual machine on a Mac, macOS takes Ctrl+Option+Space
("Select next source in Input menu") unless you turn that shortcut off
in System Settings → Keyboard → Keyboard Shortcuts → Input Sources.

A window that goes fullscreen (a video in Firefox) fills its display
with no frame, over the taskbar while it has the focus.

The emoji picker (the yellow smiley beside the clock) types the emoji
you click into the focused window: a text field in Firefox or a
terminal window. A window that can't take it gets it on the clipboard
instead, to paste.

The keyboard beside them shows the input source in use (EN, あ, 한,
HE, ...); click it for the menu of input sources, each named in its own
language (English, 日本語, עברית, 한국어, ...), and pick one to type with
it (see keyboard(1)).

Right-click the desktop for its menu: the wallpapers (colours,
gradients and the newest pictures in `~/Pictures`), Dark mode and
Settings (see wallpaper(1), theme(1)). Right-click a drive's icon for
Open and Eject: Eject unmounts it, as eject(1) does, and a notification
says when it is safe to unplug.

The keys of `photon` work here too. Exit Desktop in the Start menu, or
Ctrl+Alt+Backspace, returns to the console.

After a restart (`reboot`, `poweroff`) with the desktop running,
`classic` opens the apps whose windows were open, each window on the
display it was on (else the primary), where it was, at its size, and
maximized, tiled, fullscreen or minimized as it was, stacked as they
were (the same window on top on each display), the focus where it was.
Firefox starts once and brings back its own windows. Leaving the
desktop yourself keeps nothing.

## FILES

- `~/.config/lepton/desktop-windows.json`: the app windows open at the
  last power-off, used once at the next start.

## SEE ALSO

photon(1), theme(1), wallpaper(1), settings(1), eject(1), keyboard(1), firefox(1), top(1), https://trylepton.app/docs/desktop.html#the-classic-desktop
