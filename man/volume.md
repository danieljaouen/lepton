## DESCRIPTION

Show or change the sound volume: one volume for everything, Lepton's
own sounds and Firefox's alike. The volume and mute are remembered
across restarts on an installed system. The volume keys of a keyboard
work on the desktop too.

`volume mic` is the microphone's own level: how loud it hears. It is for
the microphone the Camera, dictation and Firefox use (`camera list`
names it), and is remembered for that microphone. A Mac's internal
microphones and Bluetooth ones have none.

## OPTIONS

- (none): print the volume, whether it is muted, and the sound card.
- `N`: set the volume to N percent (0 to 100).
- `+N`, `-N`: make it N louder or quieter.
- `up`, `down`: 5 louder or quieter.
- `mute`, `unmute`, `toggle`: mute, unmute, or switch between them.
- `mic`: print the microphone's level.
- `mic N`, `mic +N`, `mic -N`, `mic up`, `mic down`: set or change it.

## EXAMPLES

    volume 75
    volume +10
    volume mute
    volume mic 90

## SEE ALSO

sound(1), play(1), beep(1), camera(1), dictate(1), https://trylepton.app/docs/sound.html
