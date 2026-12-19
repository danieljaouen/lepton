---
title: What works on a Mac
order: 7
section: hardware
summary: The battery, speakers, GPU, Touch Bar, Wi-Fi and displays when Lepton runs on an Apple silicon Mac itself.
---

# What works on a Mac

This is about Lepton [on a Mac itself](apple-silicon.html), not in a VM.

| Part | State |
|---|---|
| display, keyboard, trackpad, USB | work |
| [Wi-Fi and Bluetooth](#wi-fi-and-bluetooth) | work; no headset microphones |
| [speakers](#speakers) | work |
| headphone jack | not yet: use Bluetooth or USB |
| [GPU](#the-gpu) | works, with the `mesa` app |
| [camera](camera.html) | works |
| internal microphones | silent on the MacBook Pro 13" M1 |
| [external displays](#displays) | not through USB-C |
| battery, lid and sleep | [work](#the-battery-and-the-lid) |
| [Touch Bar](#the-touch-bar) | works |
| Touch ID | not yet |

## The battery and the lid

`battery` shows the charge, and Lepton warns at 10% and 5%. Closing the
lid puts the Mac to sleep, and opening it wakes it.

```sh
sudo power suspend            # sleep now
sudo power lid display-off    # what the lid does (or: poweroff, nothing)
```

## Wi-Fi and Bluetooth

Lepton uses the Mac's own, with firmware that Asahi's installer copied to
the SSD. It can take up to 45 seconds after starting. `wifi` says why when
there is none. Most USB Wi-Fi adapters don't work on a Mac yet.

## Speakers

A MacBook's speakers can overheat, so they stay off until Asahi's safety
daemon, `speakersafetyd`, watches them. Lepton runs it on the Macs Asahi
supports. `sound` says whether the speakers are on. They sound plainer
than in macOS.

## The GPU

```sh
sudo app install mesa         # about 300 MB
```

Firefox then draws pages with the GPU. `eglinfo`, `vulkaninfo` and
`vkcube` show it working.

## Displays

The internal display works. Monitors through USB-C don't yet, adapters and
docks included. Macs with an HDMI port haven't been tried.

## The Touch Bar

The strip has the screen's brightness on the left and the volume on the
right: tap the signs, or touch a slider. **fn**, in the middle, opens Esc
and F1 to F12, and **×** closes them. The same levels are the `brightness`
and `volume` commands.

## The keyboard

Cmd is Super. To use it as Alt, see [Settings](settings.html#alt-and-cmd).

## Programs that crash

The Mac's kernel uses 16 KB memory pages, and a few programs made for
4 KB ones crash. Firefox is fine, but some [apps](apps.html) may not be.
Only their makers can fix that.

<!-- commands: battery power brightness -->
