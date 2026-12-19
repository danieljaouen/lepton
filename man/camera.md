## DESCRIPTION

The camera: photos, and videos with sound. On the desktop, `camera` (or
**Camera** in the classic desktop's Start menu, or its icon) opens a
window showing what the camera sees, mirrored as a mirror would show
you, with **Photo** and **Record** under it. In a terminal, `camera
photo` and `camera record` do the same without a window.

Photos are JPEG, at the camera's full size, in `~/Pictures`; videos are
H.264 with AAC sound, in MP4, in `~/Videos`. Files are named by the
time: `Photo 2026-12-07 07.01.23.jpg`.

The camera is a Mac's (its FaceTime HD camera, with the Asahi kernel) or
a USB webcam. Its biggest picture up to 1920x1080 is used (a Mac's:
1280x720). The sound comes from a microphone plugged in (a USB one, a
webcam's), else a connected Bluetooth headset's or speaker's (telephone
quality), else a Mac's internal microphones, else a headset's on the
headphone jack. Without one, videos have no sound. Firefox uses the same camera and
microphone in calls, and both can hear the microphone at once.

A video's sound is brought to a normal level, however quiet the
microphone; `volume mic` sets how loud the microphone itself hears.

The camera and the microphone are read, and the files written, by
FFmpeg, an app: `sudo app install ffmpeg`.

## COMMANDS

- `camera`, `camera gui`: the Camera window (on the desktop).
- `camera list`: the cameras and the microphone that would be used.
- `camera photo [FILE]`: take a photo (about two seconds: the camera
  sets its exposure and colours first).
- `camera record SECONDS [FILE]`: record a video that long.
- `camera mic [SECONDS]`: record from the microphone (5 seconds unless
  given) into `~/mic-test.wav`, and say how loud it was: a test that
  it hears. (The microphone's first second, its click as it starts, is
  left out.)

## KEYS

In the window:

- Space (or `p`): take a photo. The picture stops for the moment it
  takes, and the window flashes when it's saved.
- `r`: start recording; `r` again stops, and the video is saved.
- `q`, Esc: close (a video being recorded is saved first).

## EXAMPLES

    camera                       # the window, on the desktop
    camera photo                 # ~/Pictures/Photo ....jpg
    camera photo me.jpg
    camera record 10 clip.mp4    # 10 seconds, with sound
    camera mic                   # does the microphone hear?

## FILES

- `~/Pictures`, `~/Videos`: photos and videos.
- `~/.cache/lepton/camera.log`: FFmpeg's messages, when something fails.

## BUGS

A MacBook Pro 13" M1's internal microphones record silence for now.

## SEE ALSO

play(1), volume(1), app(1), firefox(1)
