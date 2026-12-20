---
title: Limitations
order: 6
section: start
summary: What Lepton doesn't do yet.
---

# Limitations

Something doesn't work as these pages describe? Check that you're on the
latest release first: see
[Something doesn't work? Update first](updating.html#something-doesnt-work-update-first).

> **Don't use Lepton where several people share one machine, or where
> anyone you don't trust can log in.** Accounts and `sudo` are enforced by
> Lepton's commands, not by the kernel. A flaw in one of Lepton's
> commands, or in a service that talks to the network, runs as root. See
> [Users and sudo](users.html#how-far-this-goes).

## Programs

- **git**: `git merge` and `git pull` only fast-forward, and `git rebase`
  has no conflict resolution. There is no `cherry-pick` or `revert`. See
  [git](git.html#when-the-remote-is-ahead-of-you).
- **SSH**: keys only, without a passphrase. No `ssh-agent` or port
  forwarding from Lepton. See [SSH](ssh.html#not-supported).
- **rsync**: no hard links, owners and groups, or daemon mode.
- **The editor** is a Spacemacs work-alike. It doesn't run Emacs Lisp, so
  layers and packages aren't loaded.
- **Elixir packages** that compile C code (such as `bcrypt_elixir`) can't
  be built by `mix`. Use pure-Elixir ones, such as `pbkdf2_elixir`.
- **Services** have no timers, socket activation or resource limits. See
  [Services](services.html#limits).
- **Alpine's graphical apps** often don't run; command-line ones mostly
  do. See [Apps](apps.html).

## Desktop

- No HiDPI scaling or touch; Photon draws the windows with the CPU. See
  [How the desktop works](photon.html#what-it-doesnt-do-yet).
- No Chinese input.
- Printing is to network printers that take PDF or JPEG.
- A microphone works for the Camera, dictation and calls in Firefox only.

## Hardware

- **Wi-Fi** in a VM needs a USB adapter. WPA3-only, enterprise (802.1X)
  and hidden networks don't work.
- **Bluetooth** in a VM needs a USB adapter. There is no file transfer.
- **Displays**: newer DisplayLink docks need a driver Lepton doesn't
  have. Text on a display scaled to anything but 100%, 200% or 300% is a
  little soft. See [Displays](displays.html).
- **Macs with Apple silicon**: new and tried on few Macs. No external
  displays through USB-C yet. See
  [What works on a Mac](apple-silicon-hardware.html).
- **Virtual machines** inside Lepton are arm64 only, without a display,
  and need an M3 or later Mac for full speed.
