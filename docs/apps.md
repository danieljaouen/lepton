---
title: Apps and Alpine packages
order: 3
section: apps
summary: Install, update and remove apps, and any of Alpine Linux's 28,000 packages.
---

# Apps and Alpine packages

Lepton's own programs come with it. Others are **apps**, installed when
you want them, from [Alpine Linux](https://alpinelinux.org/)'s packages:

| Command | What it does |
|---|---|
| `app` | the apps there are, and the versions you have |
| `sudo app install NAME` | install one |
| `sudo app update [NAME]` | update one, or all |
| `sudo app reinstall NAME` | set a broken one up again |
| `sudo app remove NAME` | remove it |

Each app is in a folder of its own, `/var/lib/lepton/apps/NAME`, and
removing it takes everything away but your files. On the live ISO, apps
are in memory and gone after a restart.

## Lepton's apps

Most install themselves when you first use what needs them.

| App | What it is for |
|---|---|
| `firefox` | [Firefox](firefox.html) {#starting-firefox} |
| `ffmpeg` | [videos, music](media.html), the [Camera](camera.html) and [dictation](speech.html) |
| `mupdf` | the [Reader](reader.html) |
| `imagemagick` | [Photo](photo.html) and [editing images](images.html) |
| `speech`, `dictation` | [dictation](speech.html) and [reading aloud](say.html) |
| `snes` | [SNES games](snes.html) |
| `monero` | the [Monero](monero.html) wallet |
| `typst` | [Typst](typst.html) documents |
| `bluetooth` | [Bluetooth](bluetooth.html) |
| `postgresql` | the [PostgreSQL](postgresql.html) database |
| `docker` | [Docker](docker.html) |
| `qemu` | [virtual machines](virtual-machines.html) |
| `tor` | [Tor](tor.html) |
| `claude-code` | what [Claude Code](claude-code.html) needs |
| `mix-tools` | git and live reload, for [`mix`](elixir.html) |
| `compressors` | xz and zstd, for [`tar`](archives.html) |
| `mesa` | [a Mac's GPU](apple-silicon-hardware.html#the-gpu) |

## Any Alpine package

Alpine has about 28,000 packages, and their commands work at Lepton's
prompt:

```sh
app search json processor        # find one by what it does
app info htop                    # what it is, its commands, its size
sudo app install htop
htop
echo '{"a": 1}' | jq .a          # in pipes too
```

Most command-line programs work: `htop`, `jq`, `ripgrep`, `python3`,
`nodejs`, `vim`, `yt-dlp`. Graphical ones sometimes don't; [GIMP](#gimp)
and Wireshark do.

- A package never replaces one of Lepton's commands. To run its own `ls`,
  say, use `app run PACKAGE ls`.
- `man NAME` shows the program's own manual page.
- Its settings go in `/etc`, and your changes to them are
  [kept](persistence.html).
- A server has to be started by hand, or as a [service](services.html):
  Alpine's setup scripts aren't run.

## Graphical programs: GIMP {#gimp}

[GIMP](https://www.gimp.org), the image editor, has an icon on the
desktop and in the Start menu: the first click installs it (about
110 MB to download), the next ones open it. Or:

```sh
sudo app install gimp
app open gimp              # its window, and the prompt is yours again
app open gimp photo.jpg    # with a picture
```

`app open` opens any graphical package's window that way, and what the
program prints goes to `~/.cache/lepton/NAME.log`. Typed at the prompt,
`gimp` runs in the terminal, as other packages' commands do, until you
close it.

A GTK program gets what Alpine's setup scripts would have done for it,
as Firefox does: its settings' schemas, its image loaders and input
methods. Its images are decoded by Alpine 3.23's gdk-pixbuf and librsvg:
newer ones hand that to helper programs in a sandbox, which Lepton doesn't
run.

Some have pages here: [Rust and C](rust.html),
[nmap and Wireshark](nmap.html), [Wikipedia](wikipedia.html).

<!-- commands: app -->

## See also

- [Firefox's updates](firefox.html#updates) {#updates}
- [Firefox](firefox.html#how-it-fits-in) {#whats-different-from-firefox-elsewhere}
- [Video calls](video-calls.html) {#video-calls-zoom-meet-teams}
