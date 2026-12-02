## DESCRIPTION

The battery, and what the power key and the lid do.

With no arguments (or `status`), show the battery (as `battery` does),
what the power key does, and what closing the lid does.

The **power key** (a laptop's, a Mac's, or a virtual machine's: UTM's
stop button) powers off cleanly, as `poweroff` does: apps quit, tmux
sessions are saved, the disks are flushed.

Closing the **lid** does what `power lid` sets:

- `display-off` (the default): the screen's backlight goes off, and
  comes back when the lid opens.
- `poweroff`: power off cleanly, as the power key does.
- `nothing`: carry on as if it were open.

Only root changes it; it's kept on an installed system. Sleep (suspend)
isn't there yet.

## OPTIONS

- `status`: the battery and both settings (the default).
- `lid`: what closing the lid does.
- `lid ACTION`: set it: `display-off`, `poweroff` or `nothing`.

## EXIT STATUS

0 on success; 1 when someone other than root sets the lid; 2 for a
usage error or an unknown action.

## EXAMPLES

    power
    sudo power lid poweroff
    sudo power lid display-off

## SEE ALSO

battery(1), poweroff(1), https://trylepton.app/docs/apple-silicon.html
