---
title: Printing
order: 12
section: desktop
summary: Print to network printers from the shell and from Firefox.
---

# Printing

Lepton prints to network printers: AirPrint and IPP Everywhere ones, which
is most of those made in the last ten years. It finds them by itself.

```sh
printers                     # the printers, and choose your default
lp notes.txt                 # print
lp -d office -n 2 report.pdf # on a given printer, two copies
lpstat -p -o                 # printers, and the jobs waiting
cancel office-3              # cancel a job
```

On the desktop, **Start → Printers** chooses your default, and Firefox's
**Print** lists the same printers.

You can print PDF files, JPEG pictures and plain text.

## Adding a printer by hand

For a printer on another network:

```sh
sudo lpadmin -p office -v ipp://192.168.1.50/ipp/print -D "Office laser"
sudo lpadmin -d office      # the system's default
sudo lpadmin -x office      # remove it
```

## When nothing prints

`lpinfo -v` lists the printers found right now, and `svc logs cups` says
why a job failed. <http://localhost:631/> shows the jobs in Firefox.

USB printers, printers that take neither PDF nor JPEG, and sharing
printers with other computers aren't supported.

<!-- commands: printers lp lpr lpstat cancel lpadmin lpoptions lpinfo cupsd -->
