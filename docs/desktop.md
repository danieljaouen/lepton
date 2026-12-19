---
title: The desktop (Photon)
order: 12
section: desktop
summary: Photon, Lepton's Wayland compositor, and the classic desktop: windows on the display, with the mouse and keyboard.
---

# The desktop (Photon)

Photon is Lepton's graphical desktop: a Wayland compositor written in
Elixir, like the rest of Lepton. It takes over the VM's display and shows
windows that you move, resize and type into with the mouse and keyboard.
The first window is a terminal running your shell.

```sh
photon
```

Run it from the console in the VM window (UTM's display, or QEMU with a
display). It needs the display's framebuffer, so it doesn't start from
`mix lepton.shell` on a Mac or over a serial console without a display.

When you quit, the text console comes back as you left it.

## Keys and the mouse

| Key or action | What it does |
|---|---|
| Alt+Return | open a terminal window |
| Alt+Tab | focus the next window |
| Alt+F4, or the × button | close the window |
| Alt+Shift+Right / Left | move the window to the next / previous [display](usb.html) |
| Ctrl+Alt+Right / Left | move the window to the display to the right / left of this one |
| Ctrl+Alt+F | maximize the window on its display (again: put it back) |
| Ctrl+Alt+H / L | the window fills the left / right half of its display (again: put it back) |
| Ctrl+Alt+K / J | the window fills the top / bottom half of its display (again: put it back) |
| Super+Space | the next input source: keyboard layout, Korean or Japanese ([Languages and keyboards](keyboard.html)) |
| Super+H, or a keyboard's microphone key | [dictation](speech.html) on or off |
| Ctrl | stop what the desktop is saying aloud ([Dictation and speech](speech.html)) |
| the volume keys | mute, quieter, louder ([Sound](sound.html)) |
| Print, or Super+Shift+3 | [screenshot](#screenshots) of the whole desktop |
| Alt+Print, or Super+Shift+5 | screenshot of the focused window |
| Shift+Print, or Super+Shift+4 | screenshot of a region: drag it, or click a window |
| Ctrl+Alt+Space | on the classic desktop: [search](#the-classic-desktop) for an app or an open window |
| Ctrl+Alt+Backspace | quit Photon |
| click a window | focus it and bring it to the front |
| drag the title bar (or Alt+drag anywhere) | move the window |
| drag the bottom-right corner (or Alt+right-drag) | resize the window |

Super (the Windows/Command key) works in place of Alt where the VM passes
it through.

In a virtual machine on a Mac (UTM), macOS sees the keys first and keeps
any that it uses itself. Ctrl+Option+Space is macOS's "Select next source
in Input menu" by default, so Ctrl+Alt+Space never reaches Lepton: turn it
off in System Settings → Keyboard → Keyboard Shortcuts → Input Sources (or
let UTM capture the keyboard). A Photon key that does nothing in the VM is
usually one that macOS has taken.

## Terminal windows

A terminal window runs `lsh` with your account, as your console does.
Everything that works in a terminal works there, including `le`, `tmux`
and the colours of your prompt. Resizing a window changes its rows and
columns. Typing `exit` closes the window. Closing the window ends its
shell and everything running in it, as closing a terminal does on Unix:
close the System Monitor and its `top` stops too. Apps such as Firefox
keep running. Dragging over text selects it, and letting go copies it
to the clipboard (a double-click copies a word); **Ctrl+Shift+C** copies
the selection again, and **Ctrl+Shift+V** pastes the clipboard. In a
program that takes the mouse (`le`, tmux with `mouse on`), hold Shift
while you drag. In the shell, pasted
lines go into the command line and wait for Return; programs that
don't ask for pastes (bracketed paste) get each newline as Return, as
in other terminals. **Shift+Enter** starts a new line in the command
instead of running it (Return runs them all), as Alt+Enter does; Claude
Code takes it the same way.

Hebrew and Arabic run right to left, in the shell, `le` and every program
(see [Right to left](keyboard.html#right-to-left)).

The text size changes as in Firefox: **Ctrl+=** (or **Ctrl++**) makes
it bigger and **Ctrl+-** smaller, through the sizes of the Terminus font
(14 to 32 pixels high), and **Ctrl+0** goes back to the usual 16. The
window keeps its size and holds fewer (or more) rows and columns, which
programs in it are told, as when you resize it.

Programs that ask for the mouse get it: in `le`, a click moves the
cursor, a drag selects and the wheel scrolls. New terminal windows
open at the size you chose last, until Lepton restarts.

Programs that ask the terminal about itself get answers, as other
terminals give them: what kind of terminal it is (`ESC [ c`, a VT220
with colour; `ESC [ > q`, Lepton), where the cursor is (`ESC [ 6 n`),
and its colours (`ESC ] 11 ; ?`, the background, and 10 and 4): Claude
Code, for one, asks for these to choose its look. `tmux` panes answer
them too.

## Opening files

`open` (also `xdg-open`, as your dotfiles call it on Linux) opens files,
folders and web addresses in the app for them:

| What | Opens in |
|---|---|
| text: notes, code, configuration, any file that is UTF-8 text | `le`, in the terminal you ran `open` in |
| books (EPUB) and PDFs, comic books (CBZ) | the [Reader](reader.html), in a window of its own |
| images (PNG, JPEG, GIF, WebP, HEIC, SVG, ...) | [Photo](photo.html), which also reads QR codes |
| a folder, such as `open .` | [Firefox](apps.html), as a list of its files |
| a web address (`https://...`) | Firefox |
| videos and music (MP4, MKV, MPEG, MP3, FLAC, ...), playlists (`.m3u`, `.m3u8`, `.pls`) | the [Media Player](media.html), in a window of its own |
| `.torrent` files and `magnet:` links | [Torrents](torrents.html) |
| SNES games (`.sfc`, `.smc`) | the [SNES emulator](snes.html), in a window of its own |

```sh
open notes.txt          # edit it in le
open photo.jpg          # in Photo
open paper.pdf          # in the Reader
open .                  # the current folder, in Firefox
xdg-open https://trylepton.app
```

Firefox needs the desktop (`photon` or `classic`). If Firefox is
already open, each page or folder opens in a new tab of it,
`open .` too. Several files can be
given at once: the text files open together in one `le`, the images in
one Photo window, each book or PDF in a Reader window of its own, and
everything else in Firefox.
`open` recognises a file by its contents as well as its name, so an
image without an extension still opens in Photo, and a PDF in the
Reader.
Files of other kinds (programs, archives) aren't opened.

## The clipboard

Photon's windows share Lepton's clipboard, the one `pbcopy` and
`pbpaste`, tmux's copy mode and the editor's yanks use (see
[System](system.html#clipboard)):

- Copy in Firefox (Ctrl+C), then `pbpaste` in a terminal, **Ctrl+Shift+V**
  in a terminal window, `C-t ]` in tmux or `p` in `le`.
- Copy in a terminal (select with the mouse, `echo hello | pbcopy`, a
  tmux or editor copy), then
  Ctrl+V in Firefox.

Only text reaches Lepton's clipboard; anything else a program copies
goes only to programs on the desktop.

## Drag and drop

Programs can drag things within their windows and between them: in
Firefox, drag a tab along the tab bar to move it. No picture of what's
dragged follows the pointer.

From a shell, inside Photon or on the console:

```sh
photon term                 # open another terminal window
photon term le notes.txt    # a window running a command
photon info                 # the display, clients and windows
photon stats                # how fast the screen is being drawn
photon display mirror       # with two displays: mirror them (or extend)
photon stop                 # quit
```

## How the screen is drawn

Photon composes the screen itself, with the CPU, and redraws only what
changed, at most 60 times a second: as soon as something changes, unless
the last frame began less than 16 ms before. Windows are opaque, so
for each part of the screen it takes only the window on top there:
windows hidden under others, or under a video filling the screen, cost
nothing. It hands each display the changed
rectangles of a frame through DRM/KMS (the kernel's display interface)
in one go: a frame never shows half drawn, and in a virtual machine
(UTM, QEMU's virtio-gpu) the host gets exactly what changed rather than
a box around it. A display without a DRM driver behind it (a plain
firmware framebuffer) gets its rows through its framebuffer device
instead; `photon display` says which each one uses.

`photon stats` shows the last ten seconds: how many frames were drawn,
how long composing them and writing them to the displays took, and how
many pixels changed. Drag a window around or play a video, then run it
in a terminal:

```
Photon, the last 10 s: 412 frames (41.2 a second)
  composing:        3.1 ms on average, 7.6 ms at most
  writing:          2.2 ms on average, 6.0 ms at most
  pixels per frame: 310,544 on average, 1,024,000 at most
Displays:
  /dev/fb0  1280x800  virtio_gpu, through KMS
```

When frames are quick here but the picture still stutters, the time goes
after Photon: in a VM, to the host copying and showing them. If a
display stays dark with KMS, start the desktop with `PHOTON_KMS=0`
(`PHOTON_KMS=0 classic`) to use the framebuffer devices as before.

## Screenshots

**Print** saves a screenshot of the whole desktop in `~/Pictures`, named
for the time (`Screenshot-2026-11-23-153005.png`), and a notice at the
top right says where it went. **Alt+Print** takes just the focused
window, with its title bar, and **Shift+Print** lets you pick a region:
drag a rectangle, or click a window to take that window (Esc cancels).
Without a Print key (a Mac's keyboard), **Super+Shift+3**, **4** and
**5** do the same, as on a Mac: whole desktop, region, window. In UTM,
macOS keeps Command+Shift+3 and 4 for itself unless UTM captures the
keyboard; the `screenshot` command works either way.

From a shell, `screenshot` does the same, with a delay and a file name
if you want them:

```sh
screenshot                  # the whole desktop, into ~/Pictures
screenshot -w               # the focused window
screenshot -s shot.png      # pick a region (or click a window), save it as shot.png
screenshot -d 5             # wait five seconds first (to open a menu, say)
screenshot -g 0,0,800x600   # a rectangle: X,Y,WIDTHxHEIGHT
screenshot -D 2             # the second display
```

Screenshots are PNG files, and are yours (not root's), like any file
you make. The pointer and the notifications are left out.

<!-- commands: screenshot -->

## Notifications

Notifications come up at the top right: a title in bold, text under it
(up to three lines), and the app they're from. They stack, newest on
top, five at most, and each goes after a few seconds (longer for more
text). **Click one** to dismiss it. A critical one (a red edge on its
left) stays until clicked.

They come from Lepton (a USB drive mounted, repaired or not mountable, a
screenshot saved, a torrent added), from apps (Firefox's download and
website notifications: Lepton serves the desktop notification service,
`org.freedesktop.Notifications`, on each app's D-Bus session bus), and
from you, with `notify-send`:

```sh
notify-send "Backup done" "3 files copied"     # a title and text
long-job && notify-send "Done" || notify-send -u critical "Failed"
notify-send -t 0 "Stays until clicked"
id=$(notify-send -p "Copying" "10%"); notify-send -r $id "Copying" "90%"   # update it
notifications                                  # the ones shown lately
```

`notifications` lists the last 100, with when they came; `notifications
clear` forgets them.

<!-- commands: notify-send notifications -->

## The classic desktop

For something more familiar, type `classic` instead of `photon`. It's
Photon with a different window manager, styled after Windows 95:

- grey 3D window frames with a navy title bar and **minimize**,
  **maximize** and **close** buttons (double-click a title bar to
  maximize or restore); fullscreen (a video's fullscreen button in
  Firefox, or F11) fills the whole display, over the taskbar, until you
  leave it (Esc)
- a desktop (teal, or the [wallpaper](#wallpaper-and-dark-mode) you choose) with icons for [Firefox](apps.html), the Terminal, the
  Text Editor (`le`), the [Typst Editor](typst.html), the [Reader](reader.html) (books and PDFs), the System Monitor (`top`), the
  [Media Player and Radio](media.html), [Torrents](torrents.html), [IRC](irc.html),
  [SNES](snes.html), [Burn ISO](storage.html#writing-an-iso-to-a-usb-drive), [Passwords](passwords.html), [Monero](monero.html), the [Camera](camera.html), [Photo](photo.html) (pictures and QR codes) and **Install PostgreSQL** (which sets up
  the [database](postgresql.html) and becomes **PostgreSQL**, opening
  `psql`), **Install Tor** (which installs [Tor](tor.html), leaving it
  off, and becomes **Tor**, showing whether it's on, with **Firefox
  (Tor)** beside it: [Firefox through Tor](tor.html#firefox-through-tor)), and one for each
  [USB drive or SD card](storage.html) that is mounted: double-click one
  to open it, or right-click it for **Open** and **Eject** (they fill
  the left of the screen, then a second column)
- a **taskbar** with a button for each window (click to bring it to the
  front, click again to minimize it), the Wi-Fi signal (click it to pick
  a network: [Wi-Fi](networking.html#on-the-classic-desktop), or a
  [VPN](vpn.html#on-the-classic-desktop); a padlock on it while one is
  connected), the
  Bluetooth rune (click it for your devices: [Bluetooth](bluetooth.html)), the
  volume's speaker (click it for the volume control: [Sound](sound.html)),
  the emoji picker (below), the microphone (click it for
  [dictation](speech.html): grey off, red listening) and a clock
- the **Start** menu (click Start, or Ctrl+Esc): [Firefox](apps.html),
  [Firefox (Tor)](tor.html#firefox-through-tor),
  Terminal, Text Editor, [Typst Editor](typst.html), [Reader](reader.html), [Wikipedia](wikipedia.html) (offline, from a drive), System Monitor, [Media Player, Radio](media.html), [Camera](camera.html), [Photo](photo.html),
  [Torrents](torrents.html), [IRC](irc.html), [SNES](snes.html), [Burn ISO](storage.html#writing-an-iso-to-a-usb-drive), [Printers](printing.html) (choose
  your default printer), [Passwords](passwords.html) (the password
  manager), [Monero](monero.html) (a wallet, and mining), [Settings](keyboard.html#settings) (pointer speed, scrolling,
  Caps Lock, Alt and Cmd, dark mode, the wallpaper), Help and Exit Desktop
- **search** (Ctrl+Alt+Space): type part of a name to find an app or an
  open window (letters in order are enough: `sm` finds System Monitor);
  Up and Down (or Ctrl+P and Ctrl+N) choose, Return or a click opens it,
  Esc closes the search. An app that is already open is listed as its
  window, marked *open*: choosing it brings that window to the front
  (restoring it if minimized) instead of opening a second one. In a VM on
  a Mac, macOS may take Ctrl+Alt+Space first: see
  [Keys and the mouse](#keys-and-the-mouse)

### Wallpaper and dark mode

Right-click the desktop (not an icon) for its menu: the **wallpapers**,
the one in use checked (plain colours: Teal, Navy, Slate, Black, Forest,
Plum; gradients: Dusk, Ocean, Sunrise, Night), the newest pictures in
your `~/Pictures` (once [ffmpeg](media.html) is installed: it shows
them, scaled to cover the screen), **Dark mode** and **Settings...**.
Click one to use it. Settings has Dark mode and the wallpaper too
(←/→ go through the built-in ones), and so do two commands:

    theme dark                        # or: theme light
    wallpaper ocean                   # wallpaper list: the built-in ones
    wallpaper ~/Pictures/beach.jpg    # a picture (JPEG, PNG, WebP, ...)

**Dark mode** draws the taskbar, the Start menu, the tray's menus, the
search, the Japanese candidates and the window frames in dark greys with
light text; the title bar of the window in use is blue. Programs keep
their own colours (Firefox follows its own theme; terminal windows are
already dark). Both settings are the system's, kept across reboots, and
take effect at once.

<!-- commands: theme wallpaper -->

### Ejecting a drive

Right-click a USB drive's or SD card's icon and choose **Eject**: it is
written out and unmounted (as `eject` does, see
[Storage](storage.html#eject-before-you-unplug)), and a notification
says when it is safe to unplug, or why it couldn't (a program still
using it: close it first). **Open** opens a terminal there.

### After a restart

When you restart (`reboot`) or power off with the classic desktop
running, it notes its app windows; the next time you start `classic`,
those apps open again instead of a terminal. Each window goes back to
the display it was on (the primary one if that display isn't plugged in
any more), where it was, at its size, and maximized (or tiled to a
half), fullscreen or minimized as it was. They stack as they did, so
each display shows the same window on top, and the window that had the
focus has it again. Firefox opens once and
brings back its own windows and tabs; each of them takes its old
place. Apps open again as from the Start menu: a terminal starts a new
shell (for tmux sessions, which come back too, see
[tmux](tmux.html#sessions-come-back-after-a-reboot)). Leaving the
desktop yourself (Exit Desktop, Ctrl+Alt+Backspace) doesn't keep
anything: the next `classic` starts fresh.

### Emoji

Click the yellow smiley beside the clock for the emoji picker: a tab
for each category (smileys, people, nature, food, activities, travel,
objects, symbols) and a grid of emoji. Point at one to see its code
point; click it to type it into the window you were using, as many as
you like. Clicking the smiley again, or anywhere else, closes it.

Firefox's text fields and Lepton's terminal windows take the emoji as
typed. When a window can't take text from the desktop, the emoji goes
to the clipboard instead (the picker says so), to paste with Ctrl+V.
Firefox draws emoji in colour; terminals in black and white, two cells
wide.

The keys from the table above work here too. Exit Desktop (or
Ctrl+Alt+Backspace) returns you to the console. Lepton never starts a
desktop at boot; you choose `photon` or `classic` when you want one.

## More than one display

With a second display (a second VM display, or a USB display adapter),
the desktop extends across both, side by side, or mirrors the primary
display (`photon display mirror`). Displays can come and go while it
runs. See [USB, hubs and displays](usb.html).

Keyboards and mice plugged in while the desktop runs, directly or
through a hub, work within a second.

## Wayland

Photon speaks the standard Wayland protocol on
`$XDG_RUNTIME_DIR/wayland-0` (`/run/user/UID`). It supports the core
protocol and `xdg-shell`:

| Interface | Version | Notes |
|---|---|---|
| `wl_compositor`, `wl_surface`, `wl_region` | 4 | |
| `wl_shm`, `wl_shm_pool`, `wl_buffer` | 1 | ARGB8888 and XRGB8888, shown opaque |
| `wl_seat`, `wl_pointer`, `wl_keyboard` | 5 | US keymap (XKB), key repeat info |
| `wl_output` | 2 | |
| `xdg_wm_base`, `xdg_surface`, `xdg_toplevel`, `xdg_popup`, `xdg_positioner` | 1 | menus near a screen edge flip or slide back onto it (constraint adjustment) |
| `wl_subcompositor`, `wl_subsurface` | 1 | |
| `wl_data_device_manager`, `wl_data_source`, `wl_data_offer` | 3 | the clipboard (shared with Lepton's), drag and drop |
| `org_kde_kwin_server_decoration_manager` | 1 | Photon draws the title bars |
| `lepton_shm` | 1 | Lepton's own programs: shared memory by path |

Inside Photon, terminals set `WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR`, so
a Wayland program that draws with shared-memory buffers can connect to
it; [Firefox](apps.html) does. Photon draws the title bar and border
itself and tells GTK so (KDE's server-side decoration protocol), so GTK
programs leave theirs out.

## What it doesn't do yet

- GPU-drawn (EGL) programs, transparency, the primary selection (pasting
  what's selected with the middle button), touch, and HiDPI scaling.
- Fonts other than the built-in 8x16 Terminus bitmap font and, for what
  it lacks (Chinese, Japanese, Korean, ...), GNU Unifont's bitmaps.
- Chinese input ([other languages](keyboard.html), Korean and Japanese
  work, in terminal windows too).
- GPU acceleration: Photon and programs draw with the CPU (Mesa, OpenGL
  composition and buffers shared with the GPU, `linux-dmabuf`, would come
  first).
- Arranging displays other than left to right, or changing a display's
  resolution. Wayland programs see one output, the whole desktop.

## Brightness

The screen's brightness (a laptop's, or a Mac's built-in display) is
the `brightness` command: `brightness 60`, `brightness +10`. On a
MacBook Pro with a Touch Bar the strip has brightness and volume
controls, and **fn** opens Esc and F1 to F12 there (× closes them:
[Macs with Apple silicon](apple-silicon.html)).

<!-- commands: photon classic open brightness -->
