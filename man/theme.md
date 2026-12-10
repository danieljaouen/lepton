## DESCRIPTION

Say or set the classic desktop's theme: `light`, the greys of Windows 95
(the default), or `dark`, which draws the taskbar, the Start menu, the
tray's menus, the search, the Japanese candidates and the window frames
in dark greys with light text, the title bar of the window in use blue.
Programs keep their own colours.

The theme is the system's, kept across reboots, and a running desktop
changes at once. The desktop's right-click menu (Dark mode) and
Settings set it too.

## OPTIONS

- `theme`: say which it is.
- `theme dark`, `theme light`: use it.

## EXAMPLES

    theme              # light (theme dark or theme light to change it)
    theme dark

## FILES

- `/var/lib/lepton/look` (the state directory): the theme and the
  wallpaper.

## SEE ALSO

wallpaper(1), settings(1), classic(1)
