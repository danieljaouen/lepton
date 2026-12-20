---
title: More than one display
order: 2
section: hardware
summary: Give a VM a second display or plug in a USB one, extend or mirror the desktop, and make things bigger or smaller on each.
---

# More than one display

The [desktop](desktop.html) uses every display it finds, also ones you
plug in while it runs:

```sh
photon display           # the displays, and how they're arranged
photon display extend    # one desktop across them, side by side (the default)
photon display mirror    # the same picture on all
photon display scale 75 2    # things on display 2 at 75% of their size
```

Extended, the first display is at the left, with the taskbar. Drag a
window across, or press Alt+Shift+Right to move it to the next one.

The displays can differ in size. Each is used whole, with their tops
aligned.

## Make things bigger or smaller {#scale}

Displays differ in how fine their pixels are, so a window can look much
bigger on one than on the other. Give a display its own scale, from 50%
to 300%, in [Settings](settings.html#displays) (Start menu) or with:

```sh
photon display               # the displays and their numbers
photon display scale 75 2    # smaller things on display 2, and more of them
photon display scale 200 1   # everything twice as big on display 1
photon display scale 100 1   # back to normal
```

With one display, leave its number out: `photon display scale 150`.

100%, 200% and 300% are sharp. Other scales blend neighbouring pixels,
so text looks softer. Lepton remembers each display's scale. Mirrored
displays all use the first one's.

## A second display in UTM

Add a second **Display** in the VM's settings, and set its **Emulated
Display Card** to `virtio-gpu-pci`. UTM then opens a second window.

Only one display can have the default card, `virtio-ramfb`. With two, the
VM doesn't start: *duplicate fw_cfg file name: vgaroms/vgabios-ramfb.bin*.

With QEMU: `mix lepton.qemu --displays 2`.

## USB display adapters

These work: adapters with DisplayLink's USB 2.0 chips (DL-120, DL-160,
DL-165, DL-195), and Generic USB Displays, such as a Raspberry Pi acting
as a monitor.

Newer DisplayLink docks (DL-3000, DL-5000 and DL-6000) need a
closed-source driver that Lepton doesn't have.

## HDMI on a USB-C hub

Most hubs' HDMI ports carry the picture of the Mac's own graphics, so
macOS drives that monitor and a VM can't. Drag UTM's window onto it and
make it full screen instead.

When Lepton runs on the Mac itself, displays through USB-C don't work yet:
see [What works on a Mac](apple-silicon-hardware.html#displays).
