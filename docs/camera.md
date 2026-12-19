---
title: Camera and microphone
order: 9
section: apps
summary: Take photos and videos with a Mac's camera or a USB webcam, and test your microphone.
---

# Camera and microphone

**Camera**, on the desktop, shows what the camera sees. **Photo** (or
Space) takes a photo, and **Record** (or `r`) records a video with sound
until **Stop**. Photos go to `~/Pictures`, and videos to `~/Videos`.

It needs FFmpeg: `sudo app install ffmpeg`.

```sh
camera list                  # the cameras, and the microphone
camera photo
camera record 10 clip.mp4    # ten seconds
camera mic                   # record five seconds: how loud is it?
```

## Which camera

- **A USB webcam**, as soon as you plug it in. In UTM,
  [pass it to the VM](usb.html#in-utm).
- **A Mac's own camera**, when Lepton runs on
  [the Mac itself](apple-silicon.html).

The first camera found is used.

## Which microphone

The first of these:

1. one plugged in: a USB microphone, or the webcam's;
2. a Bluetooth headset's, in telephone quality (not with a Mac's own
   Bluetooth);
3. a Mac's internal microphones (silent on the MacBook Pro 13" M1 for
   now);
4. a headset's, on the headphone jack.

Firefox's [calls](video-calls.html) and [dictation](speech.html) use the
same one, and can share it with the Camera.

If a video is too quiet, come closer, or raise the
[microphone's level](sound.html#the-microphone).

## When something goes wrong

- **"no camera"**: unplug the webcam and plug it in again. On a Mac,
  `dmesg | grep isp` shows what the driver said.
- **"That's silence"** from `camera mic`: the microphone gives nothing.
  Try another one. On a Mac, restart it: the internal microphones start
  only once.
- **A photo or video "didn't work"**: see `~/.cache/lepton/camera.log`.

<!-- commands: camera -->
