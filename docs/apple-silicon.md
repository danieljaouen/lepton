---
title: Macs with Apple silicon
order: 14
section: hardware
summary: Run Lepton on a Mac with Apple silicon itself, not in a VM, with the Asahi kernel. Set the Mac up with Asahi's installer, then boot the ISO from a USB drive.
---

# Macs with Apple silicon

Lepton can run on a Mac with Apple silicon itself (M1, M2 and their Pro,
Max and Ultra versions), not only in UTM. The ISO carries two Linux
kernels:

- **Alpine's `linux-lts`**, for virtual machines (UTM, QEMU) and PCs.
- **The Asahi kernel**, for Apple silicon Macs: the [Asahi
  Linux](https://asahilinux.org) project's drivers for the Mac's disk,
  keyboard and trackpad, display, USB-C ports, Wi-Fi, Bluetooth and sound,
  as [postmarketOS](https://postmarketos.org) builds it for the Alpine
  release Lepton uses.

GRUB chooses for you. On a Mac set up as below, the entries "on a Mac
with Apple silicon" come first, and anywhere else `linux-lts` does. You
can also pick either one from the menu.

This is new and hasn't been tried on many Macs yet. Keep a USB drive with
the ISO at hand, and your Mac's data backed up, as you would before
trying any other system on it.

## Set up the Mac

A Mac only starts systems its own firmware knows. Asahi's installer, run
from macOS, adds one: a small boot partition with m1n1 and U-Boot, which
start other systems the way a PC's firmware does (UEFI). macOS stays as
it is.

1. In macOS, open Terminal and run Asahi's installer:

   ```sh
   curl https://alx.sh | sh
   ```

2. When it asks what to install, choose **UEFI environment only (m1n1 +
   U-Boot + ESP)**. It makes room next to macOS, and copies the Mac's own
   firmware for Wi-Fi and Bluetooth to the new EFI partition
   (`vendorfw/firmware.cpio`), which Lepton reads at boot. To install
   Lepton on the Mac's SSD later, give it room for that too: 10 GB or
   more (it leaves what it doesn't use as free space). To run Lepton from
   USB drives only, a few hundred megabytes is enough.
3. Follow its steps to the end. They include shutting down, starting
   again while holding the power button, and confirming the new system
   in the startup options. This is Apple's way of letting another system
   start, and it's needed only once.

## Boot Lepton from a USB drive

1. Write the ISO to a USB drive or SSD: with `burn` in Lepton (in UTM,
   with the drive passed to the VM; see [Writing an ISO to a USB
   drive](storage.html#writing-an-iso-to-a-usb-drive)), or with
   balenaEtcher or `dd` on the Mac.
2. Plug it into the Mac, start the Mac holding the power button, and
   choose the new system's icon. U-Boot finds nothing to start on its own
   partition and starts the USB drive instead.
3. GRUB starts Lepton with the Asahi kernel. The live system runs in RAM,
   as it does in UTM.

## Install Lepton

To keep your files, start Lepton from the USB drive and run
`lepton-install`. It offers two kinds of place:

- **The Mac's SSD**, in the free space Asahi's installer left next to
  macOS (1 GiB or more). Lepton makes its two partitions there and puts
  its boot loader in the EFI partition Asahi's installer made, so from
  then on the Mac starts Lepton when you choose that system at startup.
  macOS and every other partition stay as they are, and Lepton never
  offers to erase the SSD.
- **An external drive** (a USB drive or SSD, the one you booted from or
  another one), started from as above.

(The Asahi kernel can't mount the ISO's filesystem, ISO 9660, so on a
Mac `lepton-install` reads the files it needs from the USB drive itself
and copies them to memory first; that takes a moment longer.) An
installed Lepton carries both kernels, so an external drive starts on a
Mac and in a VM alike, and upgrades (`lepton-install --upgrade`) replace
both. Other partitions, macOS's included, are left as they are.

To upgrade Lepton on the SSD, start the new release's USB drive: with it
plugged in, a short menu at startup offers "Lepton from the USB drive".
Or run `lepton-install --iso lepton.iso` with the downloaded ISO from
the installed system.

A drive Lepton was installed on before mid-November 2026 has a smaller
OS partition (200 MiB, named "EFI System" rather than `LEPTON-OS`) with
no room for the Asahi kernel. Upgrades there
leave it out and say so, so that drive starts in a VM but not on a Mac.
To start one on a Mac, install it afresh.

On a Mac, `lepton-install` never erases the SSD, and refuses `--erase`
there. macOS lives on it, and a Mac whose SSD was erased starts nothing
until it is restored from another Mac. Its partitions (iBoot's, macOS's,
recovery's and Asahi's) are never offered either. If another system's
boot loader is already in Asahi's EFI partition (Asahi Linux, say),
Lepton leaves it there and says so.

## What works, and what doesn't yet

What the Asahi kernel drives, Lepton uses: the internal display (through
KMS), the keyboard and trackpad, USB, Wi-Fi and Bluetooth (with the
Mac's firmware). A few things are different:

- **The battery and the lid.** The kernel saves power by itself: the
  CPU slows down when there's little to do, idle cores sleep, and parts
  of the chip nothing uses are switched off. `battery` shows the charge
  and the time left (the classic desktop's taskbar does too), and Lepton
  warns at 10% and 5%. The power key powers off cleanly. Closing the lid
  puts the Mac to sleep (suspend-to-idle, the kind Apple silicon has);
  opening it, or pressing a key, wakes it, the desktop drawn again and
  Wi-Fi reconnected. If it wakes with the lid still closed (plugging the
  charger in, say), it goes back to sleep. `sudo power suspend` sleeps
  now; `sudo power lid display-off` (or `poweroff`, `nothing`) changes
  what the lid does.

- **16 KB memory pages.** The Asahi kernel uses 16 KB pages where
  `linux-lts` uses 4 KB. Lepton itself doesn't mind. A few native
  programs that assume 4 KB pages can crash. Firefox is fine, but some
  [apps](apps.html) may not be. Those need fixes from their makers, not
  a reinstall.
- **The speakers play, kept safe by `speakersafetyd`.** A MacBook's
  speakers can be driven hot enough to break, so the kernel keeps their
  volume locked down until Asahi's speaker safety daemon runs: it
  watches what each speaker draws (the amplifiers' sense data) and turns
  them down before they overheat. Lepton runs it (and starts it again if
  it stops) on the Macs Asahi turns it on for: the MacBook Airs and
  Pros, the Mac minis and the Mac Studios with M1 and M2 chips. Like
  Asahi, Lepton plays on the speakers through the sound card's second
  device, in stereo across all of them (left on the left ones, right on
  the right). `sound` says whether they're on. They sound plainer than
  in macOS (or Asahi Linux, which adds Apple-tuned equalization with
  PipeWire), and the headphone jack isn't switched on yet: use Bluetooth
  or USB headphones. Tried on a 13-inch MacBook Pro (M1); tell us how
  other Macs sound.
- **External displays: not yet.** The M1 and M2 MacBooks have no HDMI
  port, and the Asahi kernel Lepton uses doesn't drive displays through
  the USB-C ports (DisplayPort Alternate Mode, so USB-C to HDMI
  adapters and docks too): that's still experimental in Asahi Linux's own
  kernel, which Lepton doesn't carry. Macs with an HDMI port (the
  14-inch and 16-inch MacBook Pros, the Mac mini, the Mac Studio) are
  untried. The kernel has the driver for DisplayLink's USB 2.0 display
  adapters ([USB, hubs and displays](usb.html)), untried on a Mac.
- **The GPU, with the `mesa` app.** The Asahi kernel's GPU driver
  loads at boot. Programs draw with it once Mesa is installed: `sudo app
  install mesa` (Alpine's Mesa, with Asahi's driver: OpenGL, OpenGL ES
  and Vulkan, about 300 MB with LLVM). Firefox then renders pages with
  the GPU, and `eglinfo`, `vulkaninfo` and `vkcube` show it working.
  Photon itself still puts the windows on the screen with the CPU,
  copying each frame a program drew; without the `mesa` app (and in a
  VM) programs draw with the CPU, as before.
- **The Touch Bar: brightness, volume and the function keys** (MacBook
  Pros that have one). Lepton draws the screen's brightness on the left
  of the strip and the volume on the right: tap the small or the large
  sun for dimmer or brighter, the speakers for quieter or louder (hold
  to keep going), the crossed-out speaker to mute (it turns red), or
  touch a slider to set the level where your finger is. The strip dims
  after a minute untouched and goes dark after five (it's an OLED
  panel); a touch lights it again. The same levels are the `brightness`
  and `volume` commands. Its touchscreen needs the Mac's firmware, as
  the Wi-Fi does (below).

  **fn**, in the middle of the strip, opens the function keys: **esc**
  and **F1** to **F12**, which stay until you tap **×** (on the left)
  to close them and get the brightness and volume back. They type like
  a keyboard's keys, in Photon's windows, Firefox and the text console
  alike (Lepton makes a keyboard for them, "Lepton Touch Bar keys",
  with the kernel's `uinput`): a key is pressed while your finger is on
  it, so holding one repeats. Ctrl+[ is still Esc in terminal windows,
  the shell and `le`, without opening them.
- **The keyboard:** Cmd is Super. To use it as Alt, run `keyboard
  swap-alt on` ([Languages and keyboards](keyboard.html#alt-and-super-cmd-swapped)).
- **Wi-Fi: use the Mac's own.** Its firmware is on the SSD, where
  Asahi's installer copied it; Lepton looks for it for up to 45 seconds
  after starting (the SSD comes up a little after the rest) and then
  starts the Wi-Fi and Bluetooth chips with it. Without it they don't
  work. **USB Wi-Fi adapters mostly don't work on a Mac yet**: the Asahi
  kernel Lepton uses leaves out their drivers (Realtek, MediaTek,
  Ralink, Atheros), though the same adapter works in UTM. When there's
  no Wi-Fi, `wifi` says why: whether the Mac's firmware was found, any
  USB device without a driver (its ID), and what the kernel said.

To see what the kernel found, start the "verbose boot" entry for Macs,
and look at `dmesg` and `lsmod` once Lepton runs.

## If it stops while starting

Until the Mac's display driver (`appledrm`) runs, the screen shows only
the kernel's early messages. Lepton writes its own there too, as lines
starting with `lepton:`. It loads the display driver first, so the
screen is normally in its hands within a few seconds.

If the Mac stops with nothing more to show, start the **"on a Mac with
Apple silicon (verbose boot)"** entry. It shows each driver's name
(`lepton: loading NAME`) just before loading it, so when the Mac stops,
the last name on the screen is the driver that stopped it. To start
without that driver:

1. In GRUB's menu, select the Mac entry you use and press `e`.
2. On the line starting with `linux /boot/asahi`, add
   `module_blacklist=NAME` before the `--` (several names separated by
   commas: `module_blacklist=sep,aop`).
3. Press Ctrl+X (or F10) to start.

That lasts for this start only. Please report the name too, so Lepton
can leave that driver alone for everyone.

On a Mac, Lepton doesn't load the drivers for the camera (`apple_isp`),
the Secure Enclave (`sep`) and the always-on processor (`aop`) with the
rest: they are the riskiest to start blindly. The always-on processor
(which runs the internal microphones), the microphones and the camera
start on their own, once the Mac's firmware is in place, and the
**Camera** uses them (see [Camera and microphone](camera.html)).
`module_blacklist=apple_isp` (or `aop`) leaves them off. The Secure
Enclave stays off.

## Testing it without a Mac

`mix lepton.qemu --kernel asahi --test` boots the ISO's Asahi kernel in
QEMU (an emulated CPU with 16 KB pages) and runs the self-tests, which
checks Lepton itself on that kernel. A handful of tests can't pass
there: the kernel has no driver for QEMU's display or sound card, nor
the simulated Wi-Fi radios and Bluetooth adapter the self-tests use, and
some drivers that are modules in `linux-lts` are built in.
