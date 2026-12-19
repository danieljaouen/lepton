## DESCRIPTION

Open Photo, a window on the desktop that shows pictures and reads the QR
codes in them. Without FILE it shows your `~/Pictures` folder; with DIR,
that folder. With one FILE it shows that picture, and the others of its
folder are the next and previous ones; with several, those are.

It shows PNG, JPEG, GIF (moving ones too), WebP, HEIC, AVIF, TIFF, BMP,
ICO, SVG, JPEG XL, JPEG 2000, QOI and PPM.

A QR code in a picture is found by itself: a green frame goes around it,
and what it says is written under the picture. If it's a web address
(`http:` or `https:`), a click on it, on **Open in Firefox** or on the
code, or Return, opens it in Firefox; nothing opens by itself. A Wi-Fi
network's password, and any other text, can be copied. Tab goes to the
next code.

Right and Left (or Space and Backspace) go to the next and previous
picture, Home and End to the first and last. `+`, `-` and the mouse wheel
zoom; `0` fits the picture to the window, `1` shows it pixel for pixel; a
drag or the arrows move one bigger than the window. `r` and `R` turn it
(the file stays as it is). `c` copies what the QR code says. Esc shows the
folder: arrows and Return, or a click, open a picture or a folder,
Backspace goes to the folder above. Ctrl+W closes the window.

ImageMagick decodes the pictures. It is the `imagemagick` app: `photo`
offers to install it the first time (`sudo app install imagemagick`). It
runs as you. Photo needs the desktop (`photon` or `classic`); the classic
desktop's Start menu and its **Photo** icon open it too, and so does `open`
for pictures.

## EXAMPLES

    photo
    photo IMG_0042.HEIC
    photo ~/Downloads
    photo before.png after.png

## EXIT STATUS

0 if the window opened. 1 if a FILE doesn't exist, the desktop isn't
running, or ImageMagick isn't installed. 2 for an option it doesn't know,
or a folder among several files.

## SEE ALSO

open(1), magick(1), camera(1), firefox(1), https://trylepton.app/docs/photo.html
