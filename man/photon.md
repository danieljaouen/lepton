## DESCRIPTION

Photon is Lepton's graphical desktop: a Wayland compositor that takes
over the display and shows windows you move, resize and type into with
the mouse and keyboard. Its first window is a terminal running your
shell. Run it from the console of a machine with a display; when you
quit, the text console comes back.

For a Windows 95-style desktop with a taskbar and Start menu, run
`classic` instead.

## COMMANDS

- `photon`, `photon start`: start the desktop.
- `term [COMMAND...]`: open a terminal window (running COMMAND instead
  of the shell, if given).
- `info`: the display size, window manager, clients and windows.
- `stats`: the last ten seconds of drawing: frames, the time composing
  and writing them (on average and at most), pixels changed per frame,
  and how each display is driven.
- `display extend`, `display mirror`: with two displays, put them side
  by side or show the same picture on both. `display` alone lists them,
  with their numbers.
- `display scale PERCENT [N]`: how big things are on display N (from 1;
  it can be left out with one display), from 50 to 300 percent. At 50,
  everything is half the size and twice as much fits each way; 100 is
  normal. Kept across restarts. Settings (settings(1)) has it too.
- `screenshot FILE.png`: save the screen as a PNG (`screenshot`(1) does
  more: a window, a region, a delay).
- `stop`: quit the desktop.

## KEYS

- `Alt+Enter`: open a terminal window.
- `Alt+Tab`: focus the next window.
- `Alt+F4`: close the window (or click its close button). Closing a terminal
  window ends its shell and everything running in it.
- `Alt+Shift+Right`, `Alt+Shift+Left`: move the window to the next or
  previous display.
- `Ctrl+Alt+Right`, `Ctrl+Alt+Left`: move the window to the display to
  the right or left of this one (a maximized window fills it).
- `Ctrl+Alt+F`: maximize the window on its display; again: put it back.
- `Ctrl+Alt+H`, `Ctrl+Alt+L`: the window fills the left or right half
  of its display; `Ctrl+Alt+K`, `Ctrl+Alt+J`: the top or bottom half.
  The same key again puts it back where it was; the other keys move it
  straight to their place.
- `Ctrl+Shift+V`: paste in a terminal window (bracketed, for programs
  that ask: the shell keeps pasted lines until Return).
- `Shift+Enter`: in a terminal window, a new line in the command rather
  than running it (sent as Alt+Enter, ESC Return).
- `Ctrl+=` (or `Ctrl++`), `Ctrl+-`, `Ctrl+0`: in a terminal window, a
  bigger or smaller text size (14 to 32 pixels), or the usual 16 again.
  New terminal windows open at the size chosen last.
- `Print` (or `Super+Shift+3`): save a screenshot of the desktop in
  `~/Pictures`; `Alt+Print` (`Super+Shift+5`): the focused window;
  `Shift+Print` (`Super+Shift+4`): a region you drag, or a window you
  click (Esc cancels). A notice says where it went.
- `Ctrl+Alt+Space`: on the classic desktop, search for an app or an open
  window (classic(1)).
- `Ctrl+Alt+Backspace`: quit.
- Drag a title bar (or Alt+drag anywhere) to move a window; drag the
  bottom-right corner (or Alt+right-drag) to resize it.

Super works in place of Alt. With `keyboard swap-alt on` (keyboard(1)) the Alt
and Super keys trade places, so a Mac's Cmd is Alt.

## ENVIRONMENT

Programs in Photon's windows get `WAYLAND_DISPLAY` and
`XDG_RUNTIME_DIR`, so Wayland programs such as Firefox can connect.

`PHOTON_KMS=0`: drive the displays through their framebuffer devices
(`/dev/fbN`) rather than DRM/KMS, as Photon did before 1.69 (for a
display that stays dark).

## EXAMPLES

    photon display
    photon display scale 75 2
    photon display scale 100 2

## FILES

- `/var/lib/lepton/displays`: the displays' scales.

## DISPLAYS

Each display with a DRM driver (virtio-gpu in a VM, USB display
adapters) is driven through KMS: Photon keeps the display's mode,
draws into a buffer the display shows, and tells the kernel which
rectangles of each frame changed, all at once. Other displays get their
rows through `/dev/fbN`. Quitting gives each display back to the text
console.

Displays side by side can have different sizes: each is used whole, tops
aligned, and the pointer stays on what they show. A display whose
monitor is unplugged leaves the desktop within a few seconds, and its
windows move to what is left; plugged in again, it comes back. Scaled, 100, 200 and
300 percent are sharp; other scales blend neighbouring pixels, so text
is softer. Mirrored displays all show the first one's picture, at the
first one's scale.

A MacBook Pro's Touch Bar (a display to the Asahi kernel) isn't
part of the desktop.

## SEE ALSO

classic(1), firefox(1), input(1), screenshot(1), https://trylepton.app/docs/photon.html
