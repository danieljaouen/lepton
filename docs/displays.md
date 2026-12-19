---
title: More than one display
order: 2
section: hardware
summary: Give a VM a second display or plug in a USB one, and extend or mirror the desktop.
---

# More than one display

The [desktop](desktop.html) uses every display it finds, also ones you
plug in while it runs:

```sh
photon display           # the displays, and how they're arranged
photon display extend    # one desktop across them, side by side (the default)
photon display mirror    # the same picture on all
```

Extended, the first display is at the left, with the taskbar. Drag a
window across, or press Alt+Shift+Right to move it to the next one.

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
