## DESCRIPTION

Connect to Wi-Fi networks and manage the saved ones. Lepton connects to
the saved networks by itself whenever a Wi-Fi adapter is present.
Looking and scanning are for everyone; connecting and forgetting take
`sudo`.

## COMMANDS

- `wifi`, `wifi status`: the adapter, the network you are connected to
  and your address, and the saved networks.
- `scan [IFACE]`: the networks in range, with their signal, security
  and band.
- `connect SSID [PASSPHRASE]`: save the network and connect to it. You
  are asked for the passphrase if you leave it out (Enter for an open
  network); a saved network needs none.
- `forget [SSID]`: forget a saved network (all of them with no SSID).
- `setup`: choose a network from a list of those around (arrow keys or
  its number, then Enter; `r` scans again; "Other network" to type a
  name) and connect, interactively. Lepton asks the same at startup when
  nothing is saved.

On the classic desktop, clicking the Wi-Fi signal lists the networks in
range, and the saved VPNs (vpn(1)) to connect or disconnect.

## EXAMPLES

    wifi scan
    sudo wifi connect "Home Network"
    sudo wifi forget "Cafe"

## SEE ALSO

ip(1), dhclient(1), ping(1), vpn(1), https://trylepton.app/docs/networking.html
