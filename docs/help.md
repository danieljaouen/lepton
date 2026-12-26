---
title: Finding help
order: 8
section: shell
summary: help, manual pages, and finding the command for a task with apropos.
---

# Finding help

`help` lists every command, and `help CMD` gives one's usage in a line or
two (`CMD --help` says the same, and doesn't run it). `man CMD` shows its
manual page, with every option and examples.
Every command has one, and so does each shell builtin.

When you don't know the command, `apropos` searches the pages:

```sh
man ls                  # in the pager: Space, /search, q to quit
apropos usb             # pages whose name or summary mentions usb
apropos -t "caps lock"  # ... or whose text does
apropos -a disk usb     # pages that mention both
whatis grep             # grep's one-line summary
```

The same [manual pages](man.html) are on this site.

`keys` shows the key bindings loaded from your
[dotfiles](dotfiles.html), `neofetch` sums up the system, and `credits`
says who made Lepton.

<!-- commands: help man apropos whatis keys neofetch -->
