---
title: Other Linux systems (chroot)
order: 14
section: system
summary: Run programs of another Linux system, such as Alpine, in a folder of its own.
---

# Other Linux systems: chroot

`chroot` runs a program with another folder as its `/`, where the programs
are another Linux system's. `--alpine` makes such a folder from Alpine
Linux (about 3 MB to download), and `apk` inside installs what you like:

```sh
sudo chroot -m --alpine ~/alpine          # make it, and open its shell (exit leaves)
sudo chroot -m ~/alpine apk add python3   # run a command in it
sudo chroot -m ~/alpine python3 --version
```

`-m` gives it `/proc`, `/sys`, `/dev` and the DNS settings while the
command runs. Most programs need them. What runs inside runs as root.

To install a single Alpine program for use in Lepton, an
[app](apps.html#any-alpine-package) is simpler.

<!-- commands: chroot -->
