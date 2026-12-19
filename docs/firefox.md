---
title: Firefox
order: 1
section: apps
summary: Install and update Firefox, where its sound, passkeys and clipboard go, and Netflix and Spotify.
---

# Firefox

Open **Firefox** on the [desktop](desktop.html), or type `firefox` in a
terminal window. The first time, it's installed, with your password (about
277 MB to download). To do that ahead of time:

```sh
sudo app install firefox
```

Give a VM 4 GB of memory for it.

```sh
firefox https://example.com     # opens a new tab, if it's already running
```

It runs as you, and opens the windows and tabs you had last time.

## Updates

Firefox updates itself: every 10 days, starting it also looks for a newer
version and downloads it, and the next start uses it. To update at once,
close Firefox and run:

```sh
sudo app update firefox
```

If Firefox is broken, or won't start, `sudo app reinstall firefox` sets it
up again. Your bookmarks, history and logins stay.

## How it fits in

- **Sound** plays where [Lepton's](sound.html) does, at its volume.
- **The clipboard** is [Lepton's](clipboard.html).
- **Print** lists Lepton's [printers](printing.html).
- **Passkeys** are kept in your [vault](passkeys.html), or on a
  [security key](security-keys.html#websites-in-firefox).
- **The proxy** is [Lepton's](proxy.html); restart Firefox after changing
  it. For Tor, see [Firefox through Tor](tor.html#firefox-through-tor).
- **Magnet links** go to [Torrents](torrents.html).
- **Calls** use your camera and microphone: see
  [Video calls](video-calls.html).

It plays all the common kinds of video. Its fonts cover Latin, Greek,
Cyrillic, Chinese, Japanese, Korean, Arabic, Hebrew, Thai, Devanagari,
Tamil, Bengali, Khmer, Lao, Burmese, Georgian, Armenian and Ethiopic.
Other scripts show as boxes.

## Netflix, Spotify and other protected sites

Netflix, Disney+, Prime Video and Spotify need Widevine, Google's copy
protection. Mozilla has none for ARM64, so Lepton gets it from Google's
Chrome (about 140 MB to download). Google's terms apply.

```sh
sudo widevine install      # then restart Firefox
widevine                   # which version you have
sudo widevine update
```

## What doesn't work

- Pages that read text aloud themselves. Use [`say`](say.html) instead.
- When memory runs short, Firefox unloads tabs, and Lepton may stop the
  largest one: see
  [When memory runs out](system.html#when-memory-runs-out).

Firefox's own messages are in `~/.cache/lepton/firefox.log`.

<!-- commands: firefox widevine -->
