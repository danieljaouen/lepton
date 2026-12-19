---
title: Updating Lepton
order: 3
section: start
summary: Update an installed Lepton to the latest release, keeping your files, apps, accounts and settings.
---

# Updating Lepton

An update replaces Lepton itself and keeps everything you made: files,
apps, accounts, packages, services, networks and settings. The live ISO
keeps nothing, so there you just start the new ISO.

## Something doesn't work? Update first

These pages describe the latest release. If something doesn't work, or
works differently from what they say, your Lepton may be older:

```sh
uname -a      # ... Lepton 1.147.0 (Elixir ..., OTP ...) aarch64 Lepton
```

Compare it with the
[latest release](https://github.com/danieljaouen/lepton.iso/releases/latest).
If it still doesn't work there, that's a bug worth reporting.

## Update from inside Lepton

This is the quickest way, on any machine:

```sh
curl -LO https://github.com/danieljaouen/lepton.iso/releases/latest/download/lepton.iso
sha256sum lepton.iso                  # the same as the SHA-256 on trylepton.app
sudo lepton-install --iso lepton.iso
sudo reboot
rm lepton.iso                         # after the restart
```

Give the VM 2 GB of memory or more.

## Update from the ISO, in UTM

1. Download the new ISO on your Mac, from the [home page](../#download).
2. With the VM stopped, click **Edit**. Under **Drives**, select the
   CD/DVD drive, click **Browse…**, choose the new `lepton.iso` and click
   **Save**.
3. Start the VM, log in with your own account, and run:

   ```sh
   sudo lepton-install
   ```

   It finds your installed Lepton and upgrades it.
4. `sudo poweroff`, click **Clear** on the CD/DVD drive, and start the VM.

In QEMU, from the source tree, `mix lepton.qemu --disk disk.qcow2` starts
the ISO with your disk attached; run `sudo lepton-install` there.

## Going back

In UTM, you can **Clone** the VM before updating. On any machine, with
[backups](backups.html) on, an update keeps the release it replaces:

```sh
sudo backup os                # the releases kept
sudo backup os 1.146.0        # put one back, then restart
```

## If something goes wrong

- **"Lepton isn't installed on /dev/vda"**: you have been running the
  live ISO. [Install it](getting-started.html#install-to-a-disk) instead.
- **"this release (…) doesn't fit in /dev/vda's OS partition"**: the disk
  was installed long ago, with a smaller partition. Nothing was changed.
  Copy your files off, then install afresh.
- **The VM still starts the old release**: an old ISO may still be
  attached. Attach the new one and run `sudo lepton-install` again.

<!-- commands: lepton-install -->
