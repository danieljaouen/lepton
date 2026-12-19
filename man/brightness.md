## DESCRIPTION

Show or change the screen's brightness: its backlight, as a percentage.
A Mac's built-in display and a laptop's screen have one; a virtual
machine's display has none, and `brightness` says so. On a MacBook Pro
with a Touch Bar, the strip's own light isn't the screen's: the Touch
Bar has brightness and volume controls of its own (see the guide below).

## OPTIONS

- (none): print the brightness and the backlight's name.
- `N`: set the brightness to N percent (0 to 100; 0 turns the backlight
  off).
- `+N`, `-N`: make it N brighter or dimmer. Dimming stops at 1%, so the
  screen never goes dark this way.
- `up`, `down`: 5 brighter or dimmer.

## EXAMPLES

    brightness
    brightness 60
    brightness -10

## SEE ALSO

volume(1), power(1), https://trylepton.app/docs/apple-silicon-hardware.html
