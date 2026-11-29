## DESCRIPTION

List the desktop notifications shown lately, oldest first, with the time
each came, the app it's from and what it said: Lepton's own (a drive
mounted or repaired, a screenshot saved, a torrent added), those sent
with `notify-send`, and apps' (Firefox's). The desktop keeps the last
100 until it stops. `notifications clear` forgets them.

## OPTIONS

- `-n N`: just the last N.

## EXAMPLES

    notifications
    notifications -n 5
    notifications clear

## SEE ALSO

notify-send(1)
