---
title: Wi-Fi
order: 2
section: network
summary: Join Wi-Fi networks from the shell or the desktop, and which USB adapters work.
---

# Wi-Fi

```sh
wifi scan                       # networks in range: signal, security, band
sudo wifi connect MyNetwork     # asks for the passphrase
sudo wifi connect Cafe ""       # an open network
wifi                            # the network you're on, and your address
sudo wifi forget MyNetwork
```

Lepton saves the networks you join, and connects to them again by itself.
When there is none saved, it asks for one at startup; `sudo wifi setup`
asks again.

It joins WPA2, WPA2/WPA3 and open networks. WPA3-only, enterprise (802.1X)
and hidden networks aren't supported.

## On the classic desktop

The taskbar shows the signal. Click it for the networks in range, and
click one to join it: a small window asks for the passphrase, and for your
password. Networks with a padlock need a passphrase. Below them is the list
of your [VPNs](vpn.html).

## Adapters

A virtual machine has no Wi-Fi of its own, and doesn't need it: it uses
your Mac's network. To use Wi-Fi in the VM all the same, plug in a USB
adapter and [pass it to the VM](usb.html#in-utm). These work:

- MediaTek MT7601U, MT7610U, MT7612U, MT7921AU
- Realtek RTL8188, 8192, 8811, 8812, 8814, 8821, 8822, 8851, 8852
- Ralink RT2800, RT3070, RT5370
- Atheros AR9271, AR7010, AR9170

On a [Mac with Apple silicon](apple-silicon-hardware.html#wi-fi-and-bluetooth)
itself, use the Mac's own Wi-Fi. `wifi` says why when there is none.

<!-- commands: wifi -->
