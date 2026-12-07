---
title: Bluetooth
order: 16
section: hardware
summary: Bluetooth keyboards, mice and headphones: pair and connect them from the command line or the classic desktop.
---

# Bluetooth

Lepton pairs and connects Bluetooth keyboards, mice and trackpads,
headphones, headsets and speakers. A paired keyboard or mouse works like a
USB one, at the console and on the desktop. Headphones become where
[sound](sound.html) plays.

```sh
bluetooth                         # on or off, and the paired devices
bluetooth scan                    # devices nearby (put yours in pairing mode first)
sudo bluetooth pair "MX Keys"     # pair, trust and connect (by name or address)
sudo bluetooth connect "MX Keys"
sudo bluetooth disconnect AA:BB:CC:DD:EE:FF
sudo bluetooth forget "MX Keys"   # unpair
sudo bluetooth off                # turn the radio off (and on)
bluetooth devices                 # every device Lepton knows of
```

Pairing, connecting and turning Bluetooth on or off change the system, so
they take [sudo](users.html). Scanning and looking don't.

## Pairing

Put the device in pairing mode (usually by holding its Bluetooth or
connect button until a light blinks), then pair it. A device you paired
reconnects by itself when you turn it on, after restarts too on an
installed system.

- **Keyboards** prove who they are by typing a number. Lepton shows it
  ("On MX Keys, type 482019 and press Enter"): type it on the Bluetooth
  keyboard itself and press Enter.
- **Mice and headphones** usually pair without a question. Older ones
  that want a PIN are asked for it; 0000 is the usual one.
- Some devices show a number and ask you to confirm it matches.

C-c stops pairing.

## On the classic desktop

With a Bluetooth adapter, the [classic desktop](desktop.html#the-classic-desktop)'s
taskbar shows the Bluetooth rune next to the volume: blue when Bluetooth
is on, grey when it's off. Click it for the devices: the connected ones
(highlighted), the paired ones, and new ones nearby. Lepton looks for
devices while the list is open.

Click a device to pair with it (a new one), connect it (a paired one) or
disconnect it (a connected one). A small terminal window does it with
the `bluetooth` command, which asks for your password if you aren't
root, and for the keyboard's number while pairing. The button below the
list turns Bluetooth off or on, or installs it the first time.

## Headphones and speakers

Connected headphones become where sound plays: Lepton's own sounds,
`play`, `beep`, and Firefox. The `volume` command, the volume keys and
the classic desktop's speaker set their volume. `sound` lists them;
`sound use 0` sends sound back to the sound card while they stay
connected, and `sound use bluetooth` brings it back to them. What is
playing moves with it, at that output's volume: the Radio, the Media
Player or a game moves to headphones that connect, and back to the
speakers when they go. Firefox follows along without restarting: its
next sound goes where sound plays now. Everything plays to them at once,
mixed, as on a sound card: a video in Firefox and the Radio together
(they go through a mixer in front of the headphones, on ALSA's loopback
card). That mixer keeps the headphones' audio link open while they're
connected, even when nothing plays, which uses their battery: disconnect
them when you're done (`sudo bluetooth disconnect DEVICE`, or turn them off). They play in A2DP quality, at the rate they chose when they
connected (other rates are converted).

## Microphones

A headset's microphone, or a speaker's (one made for calls), is used by
the [Camera](camera.html): its videos get their sound from it, and
`camera mic` tests it. Lepton is their audio gateway, as a phone or a
computer is (HFP, and the older HSP): `bluetooth status` says
"microphone" after a device that has one. While it records, the
device is in its call mode: its sound, both ways, is telephone quality
(16 kHz, or 8 kHz for older ones), and most pause their music until the
recording ends. A microphone plugged in (USB) is used first.

Not on a Mac's own Bluetooth (with the Asahi kernel), for now: its call
audio arrives as silence (CVSD) or hardly at all (mSBC), so Lepton
leaves the headset profiles off there, and headphones and speakers just
play. A USB microphone works.

Headphones sometimes connect without their audio: only their buttons
(or their call channel) are connected, so `sound` doesn't list them.
Lepton notices after a few seconds and connects their audio again,
without disturbing the rest; if that doesn't bring it, it disconnects
and connects them once more (you may hear them chime). If they still have no audio, Lepton leaves them alone
for ten minutes: they may be busy with a phone. `sudo bluetooth
disconnect` and `connect` do it by hand.

## What you need

- **A USB Bluetooth adapter.** A Mac's built-in Bluetooth belongs to
  macOS: in UTM, plug in a USB Bluetooth adapter, turn on **Input → USB
  Sharing** in the VM's settings, and pick the adapter from the **USB**
  icon in the toolbar. Most USB adapters work: Realtek and MediaTek ones
  (their firmware is included) and Broadcom ones. Intel adapters need
  firmware Lepton doesn't include.

  On a Mac with Apple silicon running Lepton itself (the Asahi kernel,
  [Macs with Apple silicon](apple-silicon.html)), its built-in Bluetooth
  is Lepton's, with the Mac's own firmware.
- **Bluetooth support** comes as an app: BlueZ (`bluetoothd`) with D-Bus,
  and bluez-alsa for headphones, from Alpine's packages (about 8 MB to
  download). The first `sudo bluetooth on` or `pair` installs it, as does
  the classic desktop's Install button or `sudo app install bluetooth`.
  It updates like [Firefox](apps.html#updates): Lepton checks every ten
  days and applies an update the next time Bluetooth starts.

## What it doesn't do yet

- Calls (answering a phone through a headset), file transfer (OBEX), phones and
  network sharing.
- Bluetooth MIDI and game controllers' extra features.

<!-- commands: bluetooth -->
