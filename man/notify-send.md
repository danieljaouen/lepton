## DESCRIPTION

Show a notification on the desktop (Photon or the classic desktop): a
box at the top right with TITLE in bold and TEXT under it, wrapped onto
up to three lines. Notifications stack, newest on top (five at most);
each goes after a few seconds (longer for more text), or when you click
it. A critical one stays until clicked, with a red edge.

Anyone logged in can send one, from a terminal window, a script, or an
SSH session. `notifications` lists the ones shown lately.

Apps' notifications show the same way: Lepton serves the desktop
notification service (`org.freedesktop.Notifications`) on each app's
D-Bus session bus, so Firefox's (a download finished, a site's alerts)
come up here too.

## OPTIONS

- `-u LEVEL`, `--urgency LEVEL`: `low`, `normal` (the default) or
  `critical` (stays until clicked).
- `-t MS`, `--expire-time MS`: how long it stays, in milliseconds (0:
  until clicked).
- `-a APP`, `--app-name APP`: the app it's from, shown above the title.
- `-r ID`, `--replace-id ID`: update notification ID (from `-p`)
  instead of showing a new one: a progress message, say.
- `-p`, `--print-id`: print the notification's ID.
- `-w`, `--wait`: wait until it goes, then print `expired`, `dismissed`
  (clicked) or `closed`.
- `-i`, `-c`: an icon and a category, accepted and not used.

## EXIT STATUS

0 when shown; 1 when no desktop is running; 2 for a usage error.

## EXAMPLES

    notify-send "Backup done" "3 files copied to /media/BACKUP"
    make && notify-send Build passed || notify-send -u critical Build failed
    id=$(notify-send -p Copying 10%); notify-send -r $id Copying 90%
    notify-send -w -t 0 "Ready?" && echo answered

## SEE ALSO

notifications(1), screenshot(1), https://trylepton.app/docs/screenshots.html#notifications
