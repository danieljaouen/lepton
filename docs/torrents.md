---
title: Torrents
order: 11
section: network
summary: Download from magnet links and .torrent files, and share your own files.
---

# Torrents

```
torrent add 'magnet:?xt=urn:btih:...'
torrent add ubuntu.iso.torrent
torrent
```

Quote a magnet link, since it holds `&`. Files go into `~/Downloads`;
`-d DIR` chooses another folder. Downloads go on after you close `torrent`
or log out.

`torrent` alone shows your torrents. It's the desktop's **Torrents** too.

| Key | What it does |
|---|---|
| `a` | add one: paste a link, or press `C-t` to pick a file |
| Space | stop or start it |
| `d`, `D` | remove it, remove it and its files |
| `/` | find one by name |
| `q` | quit |

From the shell, name a torrent by its number or part of its name:

```
torrent list
torrent stop 1
torrent start 1
torrent rm 2            # its files stay (--delete: they go too)
torrent info file.torrent
```

## From Firefox

Click a magnet link in [Firefox](firefox.html), or open a `.torrent` file,
and it goes straight to Torrents.

## Sharing your own files

```
torrent create -t udp://tracker.opentrackr.org:1337/announce ~/Photos/trip
torrent add -d ~/Photos trip.torrent
```

`create` makes a `.torrent` file and prints its magnet link. Adding it,
with `-d` set to the folder the files are in, shares them.

## Who sees your address

Trackers and other people downloading the same files see your address. A
[VPN](vpn.html) hides it from all of them. A [proxy](proxy.html) hides it
only in part: UDP trackers and the DHT, BitTorrent's shared directory, are
reached directly.

Others can connect to you on port 6881. Behind a router they can't, nor
while the [firewall](firewall.html) is on unless you allow the ports
(`sudo firewall allow 6881-6889`), but downloading works the same.

<!-- commands: torrent -->
