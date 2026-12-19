---
title: Installing on a Mac
order: 6
section: hardware
summary: Run Lepton on an M1 or M2 Mac itself, beside macOS, instead of in a VM.
---

# Installing on a Mac with Apple silicon

Lepton can run on an M1 or M2 Mac itself, with the kernel of the
[Asahi Linux](https://asahilinux.org) project. macOS stays as it is, and
you choose between them at startup.

This is new, and hasn't been tried on many Macs. Back up your data first.
[What works on a Mac](apple-silicon-hardware.html) lists what to
expect. {#what-works-and-what-doesnt-yet}

## 1. Prepare the Mac

Asahi's installer adds a small system that can start Lepton. In macOS's
Terminal:

```sh
curl https://alx.sh | sh
```

1. Choose **UEFI environment only (m1n1 + U-Boot + ESP)**.
2. To install Lepton on the Mac's SSD later, leave 10 GB or more of free
   space. To run it from USB drives only, a few hundred megabytes is
   enough.
3. Follow its steps to the end. They include holding the power button as
   the Mac starts.

## 2. Start Lepton from a USB drive

1. [Write the ISO to a USB drive](burn.html), or use balenaEtcher on the
   Mac.
2. Plug it in, start the Mac holding the power button, and choose the new
   system.

Lepton now runs from memory, as the live system does in a VM.

## 3. Install Lepton

Run `lepton-install`. It offers two kinds of place:

- **the Mac's SSD**, in the free space you left;
- **an external drive**, which then starts on a Mac and in a VM alike.

It leaves macOS and every other partition as they are, and refuses to
erase the SSD.
{#install-lepton}

## Updating

Run `sudo lepton-install --iso lepton.iso` with the new ISO, as on
[any other machine](updating.html#update-from-inside-lepton). Or start
from a USB drive with the new release.

## If it stops while starting

Start the **verbose boot** entry for Macs in GRUB's menu. It names each
driver before loading it, so the last name on the screen is the one that
stopped it. To start without that driver:

1. In GRUB's menu, select the Mac's entry and press `e`.
2. On the line that starts with `linux /boot/asahi`, add
   `module_blacklist=NAME` before the `--`.
3. Press Ctrl+X.

This lasts for one start. Please report the name, so that Lepton can
leave the driver alone for everyone.
