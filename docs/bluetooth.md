---
title: Bluetooth
order: 5
section: hardware
summary: Pair and connect keyboards, mice, headphones and speakers, from the shell or the desktop.
---

# Bluetooth

```sh
bluetooth scan                    # devices nearby
sudo bluetooth pair "MX Keys"     # by name or address
bluetooth                         # on or off, and the paired devices
sudo bluetooth connect "MX Keys"
sudo bluetooth disconnect "MX Keys"
sudo bluetooth forget "MX Keys"
sudo bluetooth off                # or: on
```

The first time, this installs Bluetooth support (about 8 MB).

## The adapter

- **In a VM**, you need a USB adapter: the Mac's own belongs to macOS.
  Plug one in and [pass it to the VM](usb.html#in-utm). Most Realtek,
  MediaTek and Broadcom ones work. Intel ones don't.
- **On a Mac itself**, Lepton uses the Mac's own: see
  [What works on a Mac](apple-silicon-hardware.html#wi-fi-and-bluetooth).

## Pairing

Put the device in pairing mode, usually by holding a button until a light
blinks, then pair it. Afterwards it connects by itself when you turn it
on.

- **Keyboards**: type the number Lepton shows on the Bluetooth keyboard,
  and press Enter.
- **Others** usually need nothing. An old one may want a PIN: try 0000.

On the classic desktop, click the Bluetooth sign in the taskbar, then a
device, to pair, connect or disconnect it.

## Headphones and speakers

[Sound](sound.html) moves to headphones when they connect, and back when
they go. The connection stays open while they're connected, which uses
their battery, so turn them off when you're done.

If they connect without sound, Lepton tries again by itself. If that
doesn't help, disconnect and connect them.

## Microphones

A headset's microphone works for the [Camera](camera.html) and
[calls](video-calls.html), in telephone quality. Music pauses meanwhile. A
USB microphone is better, and is used first. With a Mac's own Bluetooth,
headset microphones don't work yet.

Phones, file transfer and network sharing aren't supported.

<!-- commands: bluetooth -->
