## DESCRIPTION

Say or set the classic desktop's wallpaper: one of the built-in ones,
plain colours (`teal`, the default, `navy`, `slate`, `black`, `forest`,
`plum`) and gradients (`dusk`, `ocean`, `sunrise`, `night`), or a
picture file (JPEG, PNG, WebP, BMP, GIF), scaled to cover the screen
and cropped. Pictures are shown with ffmpeg, an app installed on demand
(`app install ffmpeg`).

The wallpaper is the system's, kept across reboots, and a running
desktop changes at once. Right-click the desktop to choose one (the
built-in ones and the newest pictures in `~/Pictures`); Settings goes
through the built-in ones.

## OPTIONS

- `wallpaper`: say which it is.
- `wallpaper list`: the built-in ones (the one in use marked `*`).
- `wallpaper NAME`: use a built-in one.
- `wallpaper FILE`: use a picture.

## EXAMPLES

    wallpaper list
    wallpaper dusk
    wallpaper ~/Pictures/beach.jpg

## FILES

- `/var/lib/lepton/look` (the state directory): the theme and the
  wallpaper.

## SEE ALSO

theme(1), settings(1), classic(1)
