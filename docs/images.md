---
title: Editing images
order: 8
section: apps
summary: Crop, resize, rotate and convert images from the command line, with ImageMagick.
---

# Editing images

Lepton edits images with [ImageMagick](https://imagemagick.org), and
offers to install it the first time (about 46 MB). It reads and writes
PNG, JPEG, GIF, WebP, TIFF, PDF and dozens more, and reads SVG and HEIC.
To look at the result, [`open`](opening-files.html) it. To paint, retouch
or work in layers, there's [GIMP](apps.html#gimp).

## Crop

```sh
magick photo.jpg -crop 800x600+100+50 +repage cropped.jpg   # 800x600, from 100 across and 50 down
magick photo.jpg -gravity center -crop 1:1 +repage square.jpg  # the middle square
magick scan.png -trim +repage trimmed.png                    # cut off the plain border
magick photo.jpg -shave 20x20 shaved.jpg                    # 20 pixels off every side
```

## Resize, rotate, flip

```sh
magick photo.jpg -resize 1024x1024 smaller.jpg    # fit within this, keeping its shape
magick photo.jpg -resize 50% half.jpg
magick photo.jpg -thumbnail 200x200^ -gravity center -extent 200x200 thumb.jpg
magick photo.jpg -rotate 90 turned.jpg
magick photo.jpg -auto-orient upright.jpg         # as the camera held it
magick photo.jpg -flop mirrored.jpg               # left to right (-flip: top to bottom)
```

## Convert and adjust

```sh
magick IMG_0042.HEIC photo.jpg                    # iPhone photo to JPEG
magick -density 300 logo.svg -resize 512x512 logo.png
magick -density 150 'paper.pdf[0]' page1.png      # a PDF's first page
magick scan1.jpg scan2.jpg scans.pdf              # images into one PDF
magick photo.jpg -strip clean.jpg                 # without its metadata and location
magick photo.jpg -colorspace Gray grey.jpg
magick photo.jpg -brightness-contrast 10x15 brighter.jpg
magick photo.jpg -fill white -pointsize 36 -gravity south -annotate +0+20 'Lepton' captioned.jpg
```

## Many at once

`mogrify` changes images in place, so keep copies first:

```sh
mogrify -resize 1600x1600 -quality 85 *.jpg
mogrify -format webp *.png                        # photo.webp, beside photo.png
mogrify -path small -thumbnail 300x300 *.jpg      # into the folder small
```

## Look, combine, compare

```sh
identify photo.jpg                                # format, size, colours
montage *.jpg -tile 4x -geometry 200x200+4+4 sheet.jpg   # a contact sheet
composite -gravity southeast logo.png photo.jpg marked.jpg
compare -metric AE a.png b.png diff.png           # the number of pixels that differ
```

<!-- commands: magick convert identify mogrify composite montage compare -->
