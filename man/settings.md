## DESCRIPTION

The mouse's, keyboard's and displays' settings on one screen: the
desktop's Start menu opens it as **Settings**. It shows:

- **Mouse speed**: how fast the pointer moves, 1 to 10 (5 the default),
  for the mouse and the touchpad; on a display wider than 1280 pixels
  it also moves as much faster (`mouse speed`).
- **Scrolling**: natural, as on a Mac, or traditional (`mouse scroll`).
- **Caps Lock**: Caps Lock, or another Ctrl (`keyboard caps`).
- **Swap Alt and Cmd**: Super (a Mac's Cmd) as Alt, and Alt as Super
  (`keyboard swap-alt`).
- **Dark mode**: the classic desktop's taskbar, menus and window frames
  dark (`theme`).
- **Wallpaper**: the classic desktop's background, one of the built-in
  colours and gradients (`wallpaper`; a picture: `wallpaper FILE`, or
  right-click the desktop).
- **Display scale**: how big things are on the display, from 50% to 300%
  in steps of 25% (`photon display scale`), with the display's name and
  size. With more than one display there is a line for each (**Display 1
  scale**, **Display 2 scale**). A monitor's line comes when it is
  plugged in and goes when it is unplugged. Mirrored displays have one
  line, the first display's, and without a running desktop there is
  none.

Each change takes effect at once, on the desktop (and, for Caps Lock and
the Alt keys, the text console), and is kept across reboots.

## KEYS

- Up and Down (or `j` and `k`, Ctrl+N and Ctrl+P): choose a setting.
- Left and Right (or `h` and `l`, `-` and `+`): the speed a step slower
  or faster; the wallpaper the one before or after; a display's scale a
  step down or up; the others switch.
- Enter or Space: the speed a step faster; a scale a step up; the others
  switch.
- A click: on a setting switches it; on the speed bar, sets the speed
  there; on a scale's ◀ or ▶, a step down or up.
- `q` or Esc: done.

## EXAMPLES

    settings                    # the settings screen

## SEE ALSO

mouse(1), keyboard(1), theme(1), wallpaper(1), classic(1), photon(1)
