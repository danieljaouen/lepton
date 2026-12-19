---
title: USB devices
order: 1
section: hardware
summary: Plug in keyboards, mice, hubs and adapters, see what is connected, and pass devices to a VM.
---

# USB devices

Plug things in, directly or through a hub, and Lepton loads their driver
within a second:

| Device | What you get |
|---|---|
| keyboards, mice, touchpads, tablets | they work at once |
| drives, sticks, card readers | mounted under `/media`: see [Drives](storage.html) |
| Wi-Fi adapters | [Wi-Fi](wifi.html#adapters) |
| Ethernet adapters and docks | a network, set up by itself |
| USB display adapters | another [display](displays.html) |
| headsets, microphones, webcams | [sound](sound.html), the [Camera](camera.html) |

```sh
usb          # the devices, as a tree of hubs and ports
input        # the keyboards, mice and tablets
```

```text
$ usb
usb1  xHCI Host Controller (root hub, 4 ports) [480 Mbit/s]
  1-1 0409:55aa  QEMU USB Hub (hub, 8 ports) [12 Mbit/s]
    1-1.1 0627:0001  QEMU USB Keyboard (HID) [12 Mbit/s; usbhid] -> event2
    1-1.3 46f4:0001  QEMU USB HARDDRIVE (storage) [12 Mbit/s; usb-storage] -> sda
```

## In UTM

USB devices reach the VM one at a time:

1. Turn on **Input → USB Sharing** in the VM's settings.
2. While it runs, click the **USB** icon in the toolbar and choose the
   device.

A device you pass belongs to the VM until you take it back. Your Mac's own
keyboard and pointer work without this.

## Touchpads

Touchpads work as on a Mac:

| Gesture | What it does |
|---|---|
| tap, or press | click |
| tap or press with two fingers | right-click |
| tap with three fingers | middle-click |
| two fingers | scroll |
| press with one finger, move another | drag |

Taps are ignored while you type. There is no tap-and-drag, pinch or swipe.
For the speed and the scrolling direction, see [Settings](settings.html).

On the text console, outside the desktop, a mouse does nothing.

<!-- commands: usb input -->

## See also

- [More than one display](displays.html) {#displays}
