## DESCRIPTION

The battery, sleep, and what the power key and the lid do.

With no arguments (or `status`), show the battery (as `battery` does),
what the power key does, and what closing the lid does.

The **power key** (a laptop's, a Mac's, or a virtual machine's: UTM's
stop button) powers off cleanly, as `poweroff` does: apps quit, tmux
sessions are saved, the disks are flushed.

Closing the **lid** does what `power lid` sets:

- `suspend` (the default on a Mac with Apple silicon): sleep
  (suspend-to-idle) until the lid opens or a key is pressed. Woken with
  the lid still closed, it sleeps again after a few seconds.
- `display-off` (the default elsewhere): the screen's backlight goes
  off, and comes back when the lid opens.
- `poweroff`: power off cleanly, as the power key does.
- `nothing`: carry on as if it were open.

Only root changes it; it's kept on an installed system.

`power suspend` sleeps now: the disks are flushed first, and on waking
the desktop is drawn again and Wi-Fi reconnects. Only root, and only
where the kernel can sleep (`/sys/power/state`).

## OPTIONS

- `status`: the battery and both settings (the default).
- `suspend`: sleep now, until the lid opens or a key is pressed.
- `lid`: what closing the lid does.
- `lid ACTION`: set it: `suspend`, `display-off`, `poweroff` or
  `nothing`.

## EXIT STATUS

0 on success; 1 when someone other than root sets the lid or suspends,
or the kernel can't sleep; 2 for a usage error or an unknown action.

## EXAMPLES

    power
    sudo power suspend
    sudo power lid poweroff
    sudo power lid display-off

## SEE ALSO

battery(1), poweroff(1), https://trylepton.app/docs/apple-silicon-hardware.html
