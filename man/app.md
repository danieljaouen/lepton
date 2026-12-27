## DESCRIPTION

Install, update and remove native Linux apps, built from Alpine Linux's
packages: `firefox`, `typst`, `ffmpeg` (for `play` and `radio`), `snes` (for `snes`),
`imagemagick` (for `magick`), `compressors` (xz and zstd, for `tar`),
`bluetooth`, `postgresql`, `qemu` and others (`app` lists them); and
any of Alpine's packages (about 28,000), found with `app search`, whose
commands then work at the prompt. Apps live on the data partition of
an installed system. Listing, searching and `info` are for everyone;
installing, updating and removing take `sudo`.

## COMMANDS

- `app`, `app list`: the apps, with whether and which version is
  installed.
- `search [-a] [-n N] WORDS`: Alpine's packages whose name or
  description has every word, the closest first (25; `-n N` more);
  documentation, headers and other subpackages only with `-a`.
- `info NAME`: a package's description, home page, license, commands,
  and what it needs (how many packages, how big).
- `install NAME`: download and install an app: one of Lepton's, or any
  Alpine package and what it depends on. A package's commands (and
  those of the packages built with it, as `yt-dlp-core`'s for
  `yt-dlp`) become Lepton commands (not over Lepton's own of the same
  name); scripts run with the app's own interpreter. Not every program
  works on Lepton, graphical (GUI) apps especially: it says so. A
  graphical (Qt or GTK) package gets fonts with it, a GTK one GTK's
  setup (settings' schemas, image loaders, input methods) and Alpine
  3.23's gdk-pixbuf and librsvg; `nmap` comes with its scripting
  engine, `wireshark` with `tshark`. A package whose download is cut
  short is downloaded again.
- `run NAME COMMAND [ARGS]`: run a package's command, also one named
  like a Lepton command.
- `open NAME [FILE...]`: open a graphical app's window on the desktop
  (a package's program of its name: `gimp`), with files, and return at
  once; what it prints goes to `~/.cache/lepton/NAME.log`. The
  desktop's icons open apps that way.
- `update [NAME]`: update an app (all installed apps with no NAME) to
  the latest packages.
- `update-all`: update every installed app, one after another, then say
  which were updated (from which version to which), which were up to
  date and which failed.
- `reinstall NAME`: download and set up all of an app's packages again,
  for an app that is broken or won't start. Close the app first. Your
  settings (Firefox's profile, in your home) are kept.
- `remove NAME`: remove an app (a package, its commands too).

A package's programs run as you, with its libraries: on a terminal
under util-linux's `script` (full-screen programs work), in a pipe as a
plain process. Its install scripts don't run (users it would create,
files in `/etc`, services): command-line programs mostly just work, a
daemon has to be started by hand. The package index is kept for a day.
A package's data (its `/usr/share`) is linked into `/usr/share`, where
its programs look for it, unless something is there already.

## EXAMPLES

    app
    app search json processor
    app info htop
    sudo app install htop
    sudo app install firefox
    sudo app install nmap
    sudo nmap -sS -sV 192.168.1.0/24
    sudo app install wireshark
    sudo wireshark
    sudo app install gimp
    app open gimp photo.jpg
    sudo app update
    sudo app update-all
    sudo app reinstall firefox

## SEE ALSO

firefox(1), typst(1), play(1), snes(1), magick(1), bluetooth(1), lpm(1), https://trylepton.app/docs/apps.html
