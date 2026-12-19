---
title: Camera and microphone
order: 17
section: desktop
summary: Photos and videos with sound (camera, the desktop's Camera), from a Mac's camera and microphones or a USB webcam.
---

# Camera and microphone

The **Camera** (in the classic desktop's Start menu, and an icon on the
desktop) shows what the camera sees, mirrored as a mirror shows you.
**Photo** (or Space) takes a photo; **Record** (or `r`) records a video
with sound until **Stop**. Photos go to `~/Pictures` as JPEG ([Photo](photo.html) shows them), videos to
`~/Videos` as MP4 (H.264 and AAC), named by the time.

It needs FFmpeg, an app: `sudo app install ffmpeg`.

## From a terminal

```
camera list                  # the cameras, and the microphone
camera photo                 # a photo into ~/Pictures
camera record 10 clip.mp4    # ten seconds of video, with sound
camera mic                   # five seconds from the microphone: how loud?
```

`camera mic` is the quick test that a microphone works: it records into
`~/mic-test.wav` and says how loud that was. Make some noise while it
records. "That's silence" means the microphone gave nothing.

## How loud

A video's sound is brought to a normal level by itself: a quiet
microphone's speech is made up to 23 dB louder, pauses much less so. If it's
still too quiet, or noisy, come closer to the microphone, or have it hear
louder: `volume mic 90` (see [Sound](sound.html#the-microphone)).
`camera mic` records the sound as it comes, so it shows what the
microphone itself gives.

## Which camera, which microphone

- **A Mac's camera** (the FaceTime HD camera, with the Asahi kernel):
  Lepton starts it once the Mac's firmware is in place (see
  [Macs with Apple silicon](apple-silicon.html)). It gives 1280x720.
- **A USB webcam**: plugged in, it's ready (`uvcvideo`); its biggest
  picture up to 1920x1080 is used. In a virtual machine, pass the webcam
  through to the VM (in UTM: the USB button in the toolbar).

For the sound, the first of these:

- **A microphone plugged in**: a USB microphone, or a webcam's. It's
  ready as soon as it's plugged in, even with the Camera open: the
  microphone is chosen as each video starts.
- **A Bluetooth headset's or speaker's**, connected (see
  [Bluetooth](bluetooth.html#microphones)): telephone quality; not with
  a Mac's own Bluetooth.
- **A Mac's internal microphones**: their own sound card (three
  microphones). Lepton mixes them into one and makes them louder, as
  Asahi Linux does. (See below: on a MacBook Pro 13" M1 they give only
  silence for now.)
- **A headset's microphone**, on the headphone jack.

Firefox uses the same camera and microphone in calls (Zoom, Meet), and
the Camera can record while a call goes on: both hear the microphone.

Never a Mac's "Speaker Sense", which measures the speakers, not the
room. Without a microphone, videos are recorded without sound, and the
window says so.

<!-- commands: camera -->

## When something goes wrong

- **"no camera"**: on a Mac, the camera's driver starts at boot once the
  firmware is there; `lepton dmesg | grep isp` shows what it said. A USB
  webcam: unplug it and plug it in again.
- **A photo or video "didn't work"**: FFmpeg's own words are in
  `~/.cache/lepton/camera.log`.
- **Silence from a Mac's microphones**: their driver can't be started
  twice, so if it was stopped and started again, restart the Mac. On a
  MacBook Pro 13" M1 they give silence anyway, for now (below): plug in
  a USB microphone, or a headset.

## What it doesn't do yet

- A Mac's internal microphones record silence on the MacBook Pro 13" M1
  Lepton is tested on: they start, click, and go quiet. The camera
  works, and so does a USB microphone (tested with an AKM AK5370) or a
  headset's.
- Beamforming (aiming a Mac's three microphones at you, as macOS does):
  they're mixed evenly, so the room is heard as much as you.
- Using the microphone outside the Camera, `camera mic` and Firefox
  (calls: see [Video calls](apps.html#video-calls-zoom-meet-teams)).
- Choosing a camera or microphone when there are several: the first is
  used.
