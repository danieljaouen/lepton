---
title: Sound
order: 15
section: desktop
summary: Sound cards, the volume (volume, the volume keys, the classic desktop's speaker), the microphone's level, and playing sounds.
---

# Sound

Lepton plays sound through the VM's sound device, a USB headset,
speaker or dock, [Bluetooth headphones](bluetooth.html), and a Mac's
own speakers ([Macs with Apple silicon](apple-silicon.html)). There is one volume for everything: Lepton's own sounds
and [Firefox](apps.html) alike.

```sh
volume              # Volume: 50% on HDA Intel
volume 75           # set it (0 to 100)
volume +10          # louder (volume up / volume down: 5 at a time)
volume mute         # mute (unmute, toggle)
sound test          # three notes, to check you can hear it
play song.wav       # play a WAV file (C-c stops it)
beep 440 500        # a 440 Hz tone for half a second
```

MP3, FLAC, Ogg and the rest, videos and internet radio: see
[Videos, music and radio](media.html) (`play` and `radio`, with FFmpeg).

The volume and mute are remembered, on an installed system across
restarts too.

## The microphone

```sh
volume mic          # Microphone: 74% on AK5370
volume mic 90       # it hears louder (0 to 100, +N, -N, up, down)
```

This is the level of the microphone the [Camera](camera.html),
[dictation](speech.html) and Firefox's calls use, for all of them at once;
Lepton remembers it for each microphone. `camera mic` records five
seconds and says how loud they were: a peak ("at most") of -20 to -6 dB
while you speak is good, and at 0 dB the sound is distorted. A Mac's
internal microphones and Bluetooth ones have no level of their own.

## On the desktop

The volume keys on a keyboard (mute, volume down, volume up) work on the
desktop, in [Photon](desktop.html) and the classic desktop.

On the **classic desktop** a speaker sits next to the clock. Click it for
the volume control: click the slider to set the volume, and tick **Mute**
to silence everything. The speaker shows a red cross while sound is
muted. Click anywhere else to close the control.

## Sound cards

```text
$ sound
  0  HDA Intel                    volume: Lepton Playback Volume
* 1  USB Headset                  volume: Lepton Playback Volume
(* plays sound: the card added last)
```

Sound plays on the card added last, so a USB headset takes over when you
plug it in and hands back when you unplug it, and so do
[Bluetooth headphones](bluetooth.html) when they connect (listed as
`bt`). `sound use 0` keeps sound on card 0 instead, `sound use bluetooth`
on the headphones; `sound use auto` goes back to the one added last.
Sound that is playing (the Radio, the Media Player) moves along when
this changes.

Everything plays at once, mixed: the Radio, the Media Player, `play`,
`beep`, games and Firefox's tabs (through its
[PulseAudio](apps.html#whats-different-from-firefox-elsewhere)) all go
through ALSA's mixer (dmix) on
the card that plays. While it is in use, Lepton keeps the card open, and
for three seconds after the last sound: the mixer closes the card when
its last program leaves, and Firefox leaves as soon as it has handed
over its last sound, so the end of a word (a dictionary's pronunciation)
was cut off before.

The volume works in software: each card gets a volume control of
Lepton's (`Lepton Playback Volume`), and Lepton's sounds and Firefox's
are made quieter, or silent when muted, before they reach the card. The
card's own volume and mute are kept at full and on, because a virtual
machine's sound card may not apply them: UTM's passes them on to UTM,
which doesn't use them.

**Drivers**: Intel HD Audio (UTM's and QEMU's usual sound device),
virtio-sound, and USB audio (headsets, speakers, sound cards, docks).
They load when the device appears. Bluetooth headphones and speakers
play through bluez-alsa; see [Bluetooth](bluetooth.html).

On a **Mac with Apple silicon**, its sound card (`MacBook Pro J293`, say)
plays on the built-in speakers once Asahi's speaker safety daemon,
`speakersafetyd`, has unlocked them ([Macs with Apple
silicon](apple-silicon.html)). Lepton runs it, and `sound` adds a line
saying whether the speakers are on:

```text
$ sound
* 0  MacBook Pro J293             volume: Lepton Playback Volume
(* plays sound: the card added last)
The Mac's speakers are on (speakersafetyd keeps them from overheating).
```

If the kernel locks them again (it does when speakersafetyd stops
answering), that line says they're off and why; Lepton starts
speakersafetyd again if it stops.

## In UTM

Give the VM a sound device in its settings (**Sound**: Intel HD Audio, or
VirtIO). Its sound comes out of your Mac. `mix lepton.qemu` gives its VM
Intel HD Audio, played on the Mac's speakers too.

## What it doesn't do yet

- Recording, but for the Camera's videos, `camera mic` (see
  [Camera and microphone](camera.html)) and calls in Firefox (see
  [Video calls](apps.html#video-calls-zoom-meet-teams)); no line-in.
- Files other than WAV for `play` (Firefox plays the web's formats).

<!-- commands: volume sound play beep -->
