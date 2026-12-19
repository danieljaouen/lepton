---
title: nmap and Wireshark
order: 13
section: network
summary: Scan networks and look at their packets.
---

# nmap and Wireshark

Both are [Alpine packages](apps.html#any-alpine-package). Raw scans and
capturing packets need `sudo`.

```sh
sudo app install nmap
nmap -p 22,80,443 192.168.1.10       # are these ports open?
sudo nmap -sS -sV 192.168.1.0/24     # scan a network, with service versions
sudo nmap -O 192.168.1.10            # guess the system
```

```sh
sudo app install wireshark           # about 630 MB
sudo wireshark                       # on the desktop; pick an interface
sudo tshark -i wlan0 -c 20           # in a terminal
sudo dumpcap -D                      # list the interfaces
```

Without `sudo`, Wireshark still opens capture files. Scan only networks
that are yours, or whose owner agreed.
