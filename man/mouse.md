## DESCRIPTION

Set how the mouse and touchpad behave on the desktop (Photon): how fast
the pointer moves, and which way the wheel (or a two-finger swipe on a
trackpad) scrolls, in Firefox, terminal windows and `le`.

The pointer's **speed** goes from 1 (slowest) to 10 (fastest); 5 is the
default. On a display wider than 1280 pixels (a MacBook's 2560, a 4K
monitor) the pointer moves as much faster, so a movement crosses as much
of the screen as on a smaller one; the speed comes on top of that.

Scrolling:

- `natural` (the default): the content follows your fingers, as on a Mac
  or an iPad. Swiping up (or turning the wheel down) moves the page up,
  showing what is below.
- `traditional`: the wheel moves the view, as on Linux and Windows:
  turning it down shows what is below.

UTM passes the wheel on to Lepton as it turns, so natural scrolling here
matches the Mac's. The settings are the system's, kept across reboots,
and take effect at once. The Start menu's Settings (`settings`) sets
them too.

## OPTIONS

- `mouse`: say how both are set.
- `mouse speed`: say the pointer's speed.
- `mouse speed N` (1 to 10), `mouse speed +N`, `mouse speed -N`: set it,
  or make it N steps faster or slower.
- `mouse scroll`: say how scrolling is set.
- `mouse scroll natural`, `mouse scroll traditional`: set it.

## EXAMPLES

    mouse speed 7               # faster than the default (5)
    mouse speed +1              # a step faster
    mouse scroll traditional    # wheel down shows what is below
    mouse scroll natural        # back to the Mac's way

## SEE ALSO

settings(1), keyboard(1), photon(1), classic(1)
