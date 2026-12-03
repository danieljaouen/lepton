## DESCRIPTION

Restart the machine. Like poweroff(1), it first stops the apps that
are open (Firefox opens its tabs again next time), unmounts USB drives
and sshfs mounts, stops the services (waiting for PostgreSQL and Tor
to have exited) and writes everything to disk. Then the kernel shuts
every driver down, which stops its device (a Mac's Wi-Fi chip), and the
machine restarts (a Mac through its SMC). Only root may reboot: use
`sudo reboot`.

## SEE ALSO

poweroff(1)
