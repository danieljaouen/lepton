---
title: Wikipedia, offline
order: 14
section: apps
summary: Keep the whole of Wikipedia on a drive, and read it in Firefox without the internet.
---

# Wikipedia, offline

All of Wikipedia fits in one file. Download it once, and **Wikipedia** in
the Start menu finds it on a drive or in your home, and opens it in
Firefox. Or, from a terminal:

```sh
wikipedia            # find it, and open it
wikipedia list       # the files it found, and whether they're complete
wikipedia stop       # stop serving it
```

The first time, it installs [Kiwix](https://kiwix.org), which reads the
file.

## Getting the file

Choose one at
[download.kiwix.org/zim/wikipedia](https://download.kiwix.org/zim/wikipedia/).
In English, in late 2026:

| Name starts with | What's in it | Size |
|---|---|---|
| `wikipedia_en_all_maxi` | every article, with pictures | 119 GB |
| `wikipedia_en_all_nopic` | every article, without pictures | 49 GB |
| `wikipedia_en_all_mini` | every article's introduction | 13 GB |
| `wikipedia_en_top_maxi` | the most read articles, with pictures | 7 GB |

```sh
cd /media/BACKUP
wget -c https://download.kiwix.org/zim/wikipedia/wikipedia_en_all_maxi_2026-08.zim
```

It can take hours. If it's cut off, the same command goes on from there.
To check the file afterwards:

```sh
curl -sL https://download.kiwix.org/zim/wikipedia/wikipedia_en_all_maxi_2026-08.zim.sha256 | shasum -c
```

The drive can be exFAT, ext4 or NTFS, but not FAT32, which can't hold a
file over 4 GB.

## Where to put it

At the top of a drive, or in a folder there; or in your home,
`~/Downloads`, `~/Documents`, `~/Wikipedia` or `~/zim`.

Kiwix has [other libraries](https://download.kiwix.org/zim/) too, such as
Wiktionary and Project Gutenberg. With several files, the first page lists
them all.

## From your phone

It answers only on this computer. To let others on your network read it:

```sh
kiwix-serve -p 8080 /media/BACKUP/wikipedia_en_all_maxi_2026-08.zim
```

<!-- commands: wikipedia -->
