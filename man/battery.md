## DESCRIPTION

Show the system's battery: how full it is, whether it's charging, and
how long it lasts (to empty while discharging, to full while charging),
as the kernel reports it (`/sys/class/power_supply`; on a Mac with
Apple silicon, the SMC's battery). A keyboard's or a mouse's battery
isn't the system's: `bluetoothctl` shows those of Bluetooth devices.

The classic desktop shows the battery in its taskbar too, and Lepton
warns when it runs low: a notification at 10%, and at 5% a critical one
and a line on every terminal.

Charging and saving power (the CPU's speed, idle cores, devices not in
use) are the kernel's own business; `power` sets what the lid does.

## OPTIONS

- `-s`: the percentage only (`83%`), for scripts and status lines.

## EXIT STATUS

0 with a battery; 1 without one (a desktop computer, a virtual machine);
2 for a usage error.

## EXAMPLES

    battery
    battery -s

## SEE ALSO

power(1), poweroff(1), notify-send(1), https://trylepton.app/docs/apple-silicon-hardware.html
