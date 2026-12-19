---
title: Screenshots and notifications
order: 4
section: desktop
summary: Take pictures of the desktop, a window or a region, and show notices of your own.
---

# Screenshots and notifications

## Screenshots

| Keys | On a Mac's keyboard | What it takes |
|---|---|---|
| Print | Super+Shift+3 | the whole desktop |
| Shift+Print | Super+Shift+4 | a region: drag it, or click a window; Esc cancels |
| Alt+Print | Super+Shift+5 | the window in use |

They go to `~/Pictures`, named by the time. In UTM, macOS may keep the
Super+Shift keys for itself; the command always works:

```sh
screenshot                  # the whole desktop
screenshot -w               # the window in use
screenshot -s shot.png      # pick a region, and name the file
screenshot -d 5             # after five seconds
screenshot -g 0,0,800x600   # a rectangle: X,Y,WIDTHxHEIGHT
screenshot -D 2             # the second display
```

The pointer and notifications are left out.

## Notifications

Notices come up at the top right and go after a few seconds. Click one to
dismiss it. Urgent ones, with a red edge, stay until you click them. Show
your own with `notify-send`:

```sh
notify-send "Backup done" "3 files copied"
long-job && notify-send "Done" || notify-send -u critical "Failed"
notify-send -t 0 "Stays until clicked"
notifications                                  # the last 100
```

<!-- commands: screenshot notify-send notifications -->
