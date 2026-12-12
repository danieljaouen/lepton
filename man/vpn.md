## DESCRIPTION

Connect to a VPN: WireGuard, from the configuration file your VPN
provider gives (`wg-quick`'s format: `[Interface]` and `[Peer]`). While
it's up, what its `AllowedIPs` cover goes through the tunnel: with
`0.0.0.0/0` and `::/0`, every connection, UDP included, while the local
network stays reachable. An address family the VPN doesn't carry is
turned away rather than going around it. Its `DNS` servers are the
system's while it's up. The VPN connected stays chosen: Lepton connects
it again at boot, until `vpn down`.

The classic desktop's Wi-Fi list has the saved VPNs: click one to
connect it, the connected one to disconnect, and **Add VPN...** to save
and connect a provider's file.

## COMMANDS

- `vpn`, `vpn status`: the connection (its server, last handshake and
  traffic, your public key, DNS) and the saved VPNs.
- `list`: the saved VPNs, and which is connected.
- `add [--up] [NAME] FILE`: save a WireGuard file, named after the file
  unless NAME is given; `-` for FILE reads it from standard input; with
  no FILE in a terminal, asks for it. `--up` connects it then. Root only.
- `up NAME` (`connect`): connect NAME (disconnecting another), and
  again after each restart. Root only.
- `down` (`off`, `disconnect`): disconnect, and stay disconnected. Root
  only.
- `remove NAME` (`rm`): forget a saved VPN. Root only.

## FILES

- `/var/lib/lepton/vpn/NAME.conf`: the saved VPNs (root only: they hold
  your private key).
- `/var/lib/lepton/vpn/active`: the VPN connected at boot.

## NOTES

Lines Lepton doesn't use (`PostUp`, `PreDown`, `Table`, `SaveConfig`)
are named by `vpn add`: it runs no commands from the file. The tunnel is
the interface `vpn0`, whose packets are marked 51820; routing rules at
priorities 32760 and 32761 send the rest to table 51820.

## EXAMPLES

    sudo vpn add ~/Downloads/se-sto.conf
    sudo vpn up se-sto
    vpn
    sudo vpn add work - < work.conf
    sudo vpn down

## SEE ALSO

proxy(1), dns(1), wifi(1), torrent(1), https://trylepton.app/docs/vpn.html
