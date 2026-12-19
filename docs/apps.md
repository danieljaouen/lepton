---
title: Firefox and other apps
order: 17
section: desktop
summary: Firefox, installed on demand from Alpine Linux's packages and run on the desktop; and any Alpine package, found with app search.
---

# Firefox and other apps

Lepton's own programs are written in Elixir. For a full web browser it
runs the real thing: **Firefox**, the build Alpine Linux makes for
aarch64, installed the first time you ask for it.

## Starting Firefox

On the [desktop](desktop.html):

- in the **classic desktop**, double-click the **Firefox** icon or choose
  **Firefox** in the Start menu
- in any terminal window, type `firefox` (or `firefox https://example.com`)

The first time, a terminal window shows Firefox being installed, then
Firefox opens. Installing needs root, so as your own user the window asks
for your password (`sudo`). You can also install it ahead of time:

```sh
sudo app install firefox
```

Firefox runs on Photon, Lepton's Wayland compositor, so it needs the
desktop (`photon` or `classic`). It shows Photon's window frame instead of
drawing its own. Its output goes to `~/.cache/lepton/firefox.log`.

Once Firefox is running, `firefox URL`, and [`open`](desktop.html#opening-files)
for a page, image, PDF or folder, opens a new tab in it instead of
starting another Firefox. Firefox passes these on over a D-Bus session
bus, which Lepton starts with Firefox (at `$XDG_RUNTIME_DIR/bus`) and
stops when it closes. A Firefox installed before the bus came with it
gets `dbus` with its next update. If a Firefox started without the bus
is still open, `firefox URL` says so: close it and start it again.

Firefox runs as you: as your account's user ID, with its profile in your
home (`~/.config/mozilla`). You don't need `sudo`, and Firefox refuses to
run as root in your home anyway. `sudo firefox` runs it as root, with
root's own profile in `/root`.

## What gets installed

`app install firefox` reads the package index of
[Alpine Linux](https://alpinelinux.org/) 3.25, follows Firefox's
dependencies (GTK, fonts, FFmpeg's video decoders, PipeWire for sharing
the screen, and so on: about 160 packages), downloads them over HTTPS
(about 277 MB) and unpacks them into
`/var/lib/lepton/apps/firefox` (about 609 MB). Then it does the setup the
packages' install scripts would: GSettings schemas, the MIME database and
image loaders. Nothing outside that directory changes, and
`sudo app remove firefox` removes it all.

On an installed system the app is kept on the data partition. On the live
ISO it is kept in memory and is gone after a reboot; give the VM at least
4 GB of memory to install and run Firefox there.

| Command | What it does |
|---|---|
| `app` | the apps there are, their versions, and when they were last checked for updates |
| `sudo app install NAME` | download and install an app |
| `sudo app update [NAME]` | update an app (or all of them) now |
| `sudo app update-all` | update every installed app, and sum up what changed |
| `sudo app remove NAME` | remove it |
| `firefox [URL...]` | start Firefox (installing it first, as root) |

The other apps are ones Lepton runs in the background rather than
opening in a window: `bluetooth`, [Bluetooth](bluetooth.html)'s programs
(BlueZ, D-Bus and bluez-alsa: 37 packages, about 8 MB to download), and
`postgresql`, the [PostgreSQL](postgresql.html) database server (26
packages, about 18 MB to download, 49 MB installed), which
`sudo postgresql setup` installs and starts; `docker`,
[Docker](docker.html)'s Engine with Compose and Buildx (16 packages,
about 95 MB to download), which starts as the `docker` service once
installed; `tor`, [Tor](tor.html)'s
client, which `sudo tor setup` installs and leaves off until you start
it; and `mix-tools`, the
programs `mix` runs: git, for git dependencies, inotifywait, for
Phoenix's live reload, and tar, xz and zstd, for building Lepton itself
(about 11 MB). They are on the path of `mix`
only; at the prompt, `git` is still Lepton's own. `claude-code` holds
what [Claude Code](claude-code.html) needs (bash, git, ripgrep,
util-linux: about 14 MB), which `sudo claude-code install` installs
along with Claude Code itself; `qemu`, QEMU for
[virtual machines](virtual-machines.html) (about 31 MB); and `ffmpeg`,
FFmpeg, which decodes what the [media player and the radio](media.html)
play, with the DejaVu fonts for videos' subtitles (about 48 MB to
download, 112 MB installed). An ffmpeg app installed before it had them
gets them with its next update, which comes at once (`sudo app update
ffmpeg`); until then, subtitles use another app's fonts (Firefox's).
`mupdf` is MuPDF, which lays out and draws the [Reader](reader.html)'s
books and PDFs (about 11 MB to download, 25 MB installed).
`monero` is the [Monero](monero.html) window's wallet and miner:
Monero, XMRig and qrencode (about 31 MB to download, 78 MB installed).
`kiwix-tools`, one of Alpine's packages, reads
[Wikipedia](wikipedia.html) from a file, offline.
`typst` is [Typst](typst.html), the typesetting system, which you run
with `typst` (about 18 MB). `snes` is the [SNES emulator](snes.html)'s:
bsnes, as a libretro core, and the Tiny C Compiler, which builds the
small program Lepton runs it with (about 5 MB to download, 22 MB
installed). `imagemagick` is [ImageMagick](images.html), for editing
images with `magick`, `convert`, `identify` and `mogrify`, PDF and SVG
too, and for showing them in [Photo](photo.html) (about 46 MB to download, 140 MB installed). `compressors` holds xz
and zstd, which `tar` uses for `.tar.xz` and `.tar.zst` (about 2 MB).
`mesa` is Mesa, with Asahi's driver, for the GPU of a
[Mac with Apple silicon](apple-silicon.html): once it's installed there,
Firefox draws with the GPU, and `eglinfo`, `vulkaninfo` and `vkcube`
come with it (about 300 MB with LLVM). In a VM it changes nothing:
programs there draw with the CPU. `speech` is espeak-ng, the voice of
`say` and of dictation's answers (about 10 MB), and `dictation` is
Whisper (whisper.cpp), which understands what you dictate (about 40 MB,
and a model downloaded apart): `sudo dictate setup` installs both, with
FFmpeg ([Dictation and speech](speech.html)).

## Updates

Firefox keeps itself up to date. Alpine rebuilds it for every Firefox
release, about every four weeks, and sooner for security fixes. Every
10 days, starting Firefox also checks for a newer build. If there is one,
Lepton downloads it in the background, next to the one you're using. The
next time you start Firefox, the new version takes over before the window
opens. If its setup fails, the old version stays.

To update right away, close Firefox and run `sudo app update firefox`.
If Firefox is running, the update waits for its next start. Firefox's own
updater is turned off in Alpine's build, so these are the only updates.

Alpine updates Firefox only in its current release, so when Alpine makes
a new stable release (about twice a year), a new Lepton release moves to
it.

When a Lepton release adds packages to Firefox (as when FFmpeg was added
for H.264 video, or the fonts for Asian languages), or moves to a new
Alpine release (Lepton 1.130 moved from 3.24 to 3.25), Firefox and the
other apps don't wait for the 10 days: the next start
downloads them in the background, and the start after that uses them.
`sudo app update firefox`, with Firefox closed, does it at once.

If Firefox is broken or won't start, `sudo app reinstall firefox`, with
Firefox closed, downloads and sets up all of its packages again. Your
profile (bookmarks, history, logins) is in your home and stays as it
is.

## Any Alpine package

Beside the apps above, any of Alpine's packages (about 28,000, from its
`main` and `community` repositories) installs as an app, and its
commands become Lepton commands:

```sh
app search json processor        # packages whose name or description has the words
app search -n 50 editor          # more results (-a: docs, headers and other subpackages too)
app info htop                    # what it is, its commands, what it needs, its size
sudo app install htop            # it, and what it depends on
htop                             # its commands work at the prompt
echo '{"a": 1}' | jq .a          # in pipes too
sudo app update htop             # newer packages, as for any app
sudo app remove htop
```

`app list` shows the packages installed this way and their commands. A
package installs into its own folder (`/var/lib/lepton/apps/NAME`) with
everything it needs (a terminal for its programs comes with Lepton:
util-linux's `script`), so nothing else changes and `app remove` takes it all
away. Programs run as you, with the package's libraries; on a terminal
they get one of their own (full-screen programs such as `htop`, `vim` or
`mc` work), in a pipe they read and write like other commands.

A command with the name of one of Lepton's own (`ls`, `grep`, `ssh`...)
doesn't replace it: `app run PACKAGE COMMAND` runs the package's.

A package's commands include those of the packages built with it
(`yt-dlp`'s program is in `yt-dlp-core`), and scripts run with the
interpreter that came with them (`#!/usr/bin/python3` is the app's
Python). Programs that go online trust the system's certificate
authorities (`/etc/ssl/certs/ca-certificates.crt`, as `SSL_CERT_FILE`
unless you set your own). A package's manual pages come with it (its
`-doc` package, and mandoc to lay them out): `man yt-dlp` shows the
program's own page, as on any Linux. One installed before they came
along gets them with `sudo app update NAME`; a package without pages
gets a short one, and `COMMAND --help` is the program's own help.

```sh
sudo app install yt-dlp
yt-dlp -x --audio-format mp3 URL   # with the FFmpeg it brings
```

Alpine's programs run as they are, and not all of them work on Lepton:
command-line programs mostly do, graphical (GUI) apps often don't (they
expect an X11 or a full Wayland desktop). `app install` says so. A
graphical package (one built with Qt or GTK) gets fonts (DejaVu) with
it, which Alpine's leave to the system; Qt programs find their plugins
in the app's folder and draw on Photon's desktop with Photon's title
bar.

A package's settings files (its `/etc`, such as `/etc/nginx/nginx.conf`)
are put in `/etc` when it's installed, where its programs look for them,
unless a file is already there; on an installed system your edits to
them are kept (see [Storage and persistence](system.html#storage-and-persistence)).

Its data (its `/usr/share`: `fortune`'s fortunes, a dictionary, a game's
levels) stays in the app's folder, and is linked into `/usr/share`,
where its programs were built to look: `sudo app install fortune`, then
`fortune` (or `fortune | say`) works. What `/usr/share` already has,
Lepton's or another app's, is left as it is.

What doesn't come along is what a package's install scripts would do on
Alpine: users and groups it creates, files they would generate, and its
service (OpenRC). Command-line programs (`htop`, `jq`, `nmap`,
`ripgrep`, `python3`, `nodejs`, `vim`...) mostly just work; a daemon has
to be started by hand, and graphical programs vary (GTK ones are the
likeliest to run on the desktop). The index is downloaded once a day and
kept, so searching is quick and works offline from the last copy.

### Network tools: nmap and Wireshark

Both install as packages, with the parts Alpine splits off that they
need: nmap's scripting engine (`nmap-nselibs` and `nmap-scripts`, for
`-sV`, `-sC` and `-A`) and Wireshark's command-line `tshark`. Scans
that send raw packets and capturing packets need root, so run them with
`sudo`:

```sh
sudo app install nmap
nmap -p 22,80,443 192.168.1.10       # a connect scan works as you
sudo nmap -sS -sV 192.168.1.0/24     # SYN scan, service versions: root
sudo nmap -O 192.168.1.10            # OS detection: root

sudo app install wireshark           # Wireshark, tshark, dumpcap (about 630 MB)
sudo wireshark                       # on the desktop; pick an interface and start
sudo wireshark -i wlan0 -k           # capture on wlan0 at once
sudo tshark -i wlan0 -c 20           # in the terminal
sudo dumpcap -D                      # the interfaces
```

Without `sudo`, Wireshark opens and reads capture files but lists no
interfaces to capture on. (Alpine lets members of a `wireshark` group
capture without root; on Lepton `sudo` is the way.) Run `wireshark &`
to keep the terminal, or start it from a second one.

### Rust and C

Rust installs as a package too. Install `cargo` (Rust's build tool),
which brings Rust itself and the C compiler and C library Rust links
programs with (35 packages, about 212 MB to download, 575 MB
installed):

```sh
sudo app install cargo
cargo new hello && cd hello
cargo run                            # builds and runs it
./target/release/hello               # after cargo build --release
```

Crates come from crates.io as anywhere else, and crates whose build
scripts compile C (the `cc` crate, most `-sys` crates) work: GCC, in the
app's folder, is told where the app's C headers are when it's installed
(Lepton has no `/usr/include` of its own). A crate that needs a C
library's headers (OpenSSL's, say) needs that library's `-dev` package
in the same app, which `app install` doesn't add; Rust crates that don't
need one, such as `rustls` instead of `openssl`, avoid that. The C
compiler is there for C of your own too: `app run cargo cc hello.c -o
hello`. A Rust installed before Lepton 1.94 gets this with `sudo app
reinstall cargo`.

## What's different from Firefox elsewhere

- **Print** lists Lepton's [printers](printing.html), and prints to them.
- It uses Lepton's [proxy](proxy.html), when one is set: Firefox is
  started with `http_proxy` and `https_proxy` pointing at Lepton, which
  takes each connection through the chain (restart Firefox after
  changing it).
- **Passkeys** are kept in your [Passwords](passwords.html#passkeys)
  vault: Firefox sees Lepton as a security key, and the Passwords window
  asks before a site makes or uses one. A YubiKey or another
  [security key](security-keys.html#websites-in-firefox) you plug in
  works for websites too. (A Firefox installed before
  Lepton 1.90.0 picks this up on its own within two starts, or at once
  with `sudo app update firefox`.)

- It draws with the CPU: the VM has no GPU, and the GPU drivers are
  not installed.
- Video plays in every common format: WebM, VP9 and AV1 with Firefox's
  own decoders, and MP4 (H.264 video, AAC sound: TikTok, LinkedIn,
  Instagram and many news sites) through Alpine's FFmpeg, which comes with
  Firefox. The CPU decodes it, so a large video can stutter in a small
  VM. OpenH264, the H.264 plugin Firefox downloads by itself, is turned off:
  Mozilla's build of it needs glibc, so on Lepton it crashed ("gmpopenh264
  crashed") whenever a page used it. Video calls use VP8 or VP9 instead.
- Speech synthesis (pages reading text aloud through the Web Speech
  API) is turned off: Lepton has no speech engine for Firefox to use
  (Speech Dispatcher), so pages that tried it showed "You can't use
  speech synthesis because the Speech Dispatcher library is missing".
- Fonts cover the world's common scripts: DejaVu for Latin, Greek and
  Cyrillic; Noto Sans and Serif CJK for Chinese (Simplified and
  Traditional), Japanese and Korean; Droid's non-Latin fonts for Thai,
  Hindi and other Devanagari languages, Tamil, Arabic (Persian, Urdu and
  Pashto too), Hebrew, Georgian, Armenian and Ethiopic; and Noto for
  Bengali, Khmer, Lao and Myanmar.
  These are most of the download's size (about 105 MB). A page in a script
  none of them has (Sinhala, Telugu or Tibetan, for example) shows boxes
  for its letters.
- Its clipboard is Lepton's: copy in Firefox and `pbpaste` (or
  Ctrl+Shift+V in a terminal window), or `pbcopy` and paste in Firefox.
  See [The desktop](desktop.html#the-clipboard).
- When memory runs short, it unloads tabs you haven't used for a while,
  and if that isn't enough, Lepton stops the largest tab (it shows as
  crashed; reload it). See [When memory runs out](system.html#when-memory-runs-out).
- Drag a tab along the tab bar to move it (drop it onto another tab to
  group them, or at the far left to pin it).
- It keeps your tabs: when it starts, it opens the windows and tabs you
  had open last time, whether you quit it or powered off or rebooted
  with it open. It saves them every 5 seconds, so only a tab opened in
  the last moments before a power-off can be missing. `poweroff` and
  `reboot` (and the power button) stop Firefox before writing
  everything to disk. To start with your home page instead, turn off
  **Open previous windows and tabs** in Firefox's Settings, under
  General.

If Firefox hangs, or its window closes but it doesn't finish quitting,
starting it again stops what was left behind (it would otherwise say
it's already running) and opens a fresh window.

Firefox plays sound on the [sound card](sound.html) Lepton plays on, at
the system volume. Set the volume with `volume`, the volume keys or the
classic desktop's speaker.

Firefox's sound goes through **PulseAudio**, which comes with it: while
Firefox runs, Lepton runs a PulseAudio server of yours beside it (its
socket is `$XDG_RUNTIME_DIR/pulse/native`), and stops it when Firefox
quits. The server plays on ALSA's default device, so through Lepton's
mixer, card and volume like every other program, and records from the
microphone Lepton records from. It closes both a second after the last
sound. It keeps no volumes of its own: the system volume is the only
one. `pactl` (in `/var/lib/lepton/apps/firefox/usr/bin`, with
`PULSE_SERVER=unix:$XDG_RUNTIME_DIR/pulse/native`) shows what it plays.

Without PulseAudio, pages that make their sound with Web Audio (Google
Translate's **Listen**, games, some players) stayed silent: Firefox's
ALSA path told them the output had no channels unless the tab had
already played an ordinary sound. A Firefox installed before 1.117.0
gets PulseAudio with its next update: the first start downloads it, the
next one uses it (`sudo app update firefox`, with Firefox closed, does
both at once). Until then it plays through ALSA as before.

## Video calls: Zoom, Meet, Teams

Calls work in Firefox, with your camera and microphone: Google Meet,
Microsoft Teams, Jitsi and Zoom in the browser. Firefox asks the first
time a site wants them; allow it. For **Zoom**, open the meeting link,
and when Zoom offers to open its app, cancel and choose **Join from
your browser**.

Zoom's own Linux app (its download, and its Flatpak) is only for PCs
(x86-64), not ARM64, so it doesn't run on Lepton; the browser is the way.

The camera and microphone are the ones the [Camera](camera.html) uses:
a microphone plugged in (a USB one) first, else a Bluetooth headset's,
else a Mac's own. The Camera can record while you're in a call: both
hear the microphone. One plugged in during a call is there for the next
call, or when the site asks again.

### Sharing your screen

**Share screen** (Meet's "Present now", Zoom's "Share Screen"): when
Firefox asks, choose to share a window or the screen and **Allow**.
Then the desktop asks what to share:

| To share | Do |
|---|---|
| one window | click it |
| part of the screen | drag across it |
| the whole screen | press Enter, or click the desktop |
| nothing | press Esc |

A notice says what is being shared, and it stays shared until you stop
sharing in the call (or close the tab, or Firefox). The call sees it
about ten times a second, as you see it. A shared window follows the
window when you move it, shows what is over it, and shows nothing while
minimized. Change the screen's resolution, or resize a shared window,
and the call goes on at the new size, a moment later. (A tab of
Firefox's own, shared from Firefox's list, needs none of this.)

Firefox reads a shared screen from PipeWire, as on other Linux desktops:
Lepton runs PipeWire (it comes with Firefox) while the screen is shared,
and Photon puts the screen into it. A Firefox installed before this
gets PipeWire by itself: it's downloaded the next time you start
Firefox, and in place the time after (or at once: `sudo app update
firefox`, with Firefox closed). If sharing fails, the notice says why,
and `~/.cache/lepton/screen-cast.log` has PipeWire's own words.

Not yet: the internal microphones of a MacBook Pro 13" M1, which give
silence: use a USB microphone or a headset.

## Spotify, Netflix and other DRM sites

Spotify's web player, Netflix, Disney+, Amazon Prime Video and other
streaming sites play protected music and video, which needs Widevine, a
DRM plugin from Google. Firefox downloads it by itself on x86-64 Linux,
but Mozilla has no build of it for ARM64, so Lepton gets it for you:

    sudo widevine install

and restart Firefox. It downloads Google Chrome for ARM64 Linux from
Google's repository (about 140 MB), takes Widevine out of it and deletes
the rest; Widevine is Google's software, under Google's terms, so it
comes from Google rather than with Lepton. `widevine` says which version
you have; `sudo widevine update` gets a newer one when Chrome has one.

Widevine is built for glibc, and Lepton's apps use musl: it loads
through gcompat (which comes with Firefox), and Lepton resolves the few
relocations musl's loader doesn't do when it installs it. DRM is on in
Lepton's Firefox, so sites play without asking. A Firefox installed
before this needs its new packages first: `sudo app update firefox`,
with Firefox closed.

<!-- commands: app firefox widevine -->
