---
title: Sound
order: 9
section: desktop
summary: Set the volume and the microphone's level, and choose where sound plays.
---

# Sound

One volume controls everything: Lepton's sounds, the Media Player, games
and Firefox.

```sh
volume              # Volume: 50% on HDA Intel
volume 75           # set it (volume +10, volume down)
volume mute         # or: unmute
sound test          # three notes, to check that you hear it
beep 440 500        # a tone, for half a second
```

On the desktop, the keyboard's volume keys work, and the taskbar's speaker
opens a volume control.

To play music and videos, see [Videos and music](media.html).

## Where sound plays

```text
$ sound
  0  HDA Intel                    volume: Lepton Playback Volume
* 1  USB Headset                  volume: Lepton Playback Volume
(* plays sound: the card added last)
```

Sound plays on the device added last, so a USB headset or
[Bluetooth headphones](bluetooth.html) take over when they connect, and
hand back when they go. To choose yourself:

```sh
sound use 0           # card 0
sound use bluetooth   # the headphones
sound use auto        # the one added last, again
```

## The microphone

```sh
volume mic          # Microphone: 74% on AK5370
volume mic 90       # louder
camera mic          # record five seconds, and say how loud they were
```

A peak of -20 to -6 dB while you speak is good. The level is for the
[Camera](camera.html), [dictation](speech.html) and
[calls in Firefox](video-calls.html) alike. Bluetooth microphones and a
Mac's own have none.

## In a virtual machine

In UTM, give the VM a sound device in its settings (**Sound**: Intel HD
Audio, or VirtIO). Its sound comes out of your Mac.

On a Mac itself, see
[What works on a Mac](apple-silicon-hardware.html#speakers).

<!-- commands: volume sound beep -->
