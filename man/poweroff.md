## DESCRIPTION

Turn the machine off: tell everyone logged in, stop the apps that are
open (Firefox opens its tabs again next time), unmount USB drives and
sshfs mounts (one still in use is made read-only; one whose server
doesn't answer within 10 seconds is let go), stop the services (and
wait for the programs they run, such as PostgreSQL's server and Tor,
to have exited: you needn't stop any first), write
everything to the data partition and remount it read-only, and power
off. Pressing the
power button does the same. Only root may power off: use `sudo
poweroff`.

## SEE ALSO

reboot(1), sync(1), eject(1)
