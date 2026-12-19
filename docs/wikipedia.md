---
title: Wikipedia, offline
order: 18
section: desktop
summary: The whole of Wikipedia on a drive of yours, read in Firefox without the internet: one file to download, then the Start menu's Wikipedia finds it and opens it.
---

# Wikipedia, offline

Wikipedia fits on a drive: every article, with its pictures, in one
file. **Wikipedia**, in the Start menu of the
[classic desktop](desktop.html#the-classic-desktop), finds that file on
a drive you plugged in, or in your home, and opens it in Firefox, with
its search. No internet needed. Or, from a terminal:

```sh
wikipedia            # find it, and open it in Firefox
wikipedia list       # the files it found
wikipedia stop       # stop serving it (it stops by itself at power-off)
```

[Kiwix](https://kiwix.org) reads the file. It's an app, installed the
first time (`sudo app install kiwix-tools`); the terminal window that
opens offers to do it.

## Getting the file

Kiwix makes these files, called ZIM files, from Wikipedia every few
months, in many languages. They're listed at
[download.kiwix.org/zim/wikipedia](https://download.kiwix.org/zim/wikipedia/).
In English (sizes of late 2026):

| Name starts with | What's in it | Size |
|---|---|---|
| `wikipedia_en_all_maxi` | every article, with pictures | 119 GB |
| `wikipedia_en_all_nopic` | every article, without pictures | 49 GB |
| `wikipedia_en_all_mini` | every article's introduction | 13 GB |
| `wikipedia_en_top_maxi` | the most read articles, with pictures | 7 GB |

The pictures are smaller than on the website, and there are no videos.
Download the one you chose, with its date, to the drive:

```sh
cd /media/BACKUP
wget -c https://download.kiwix.org/zim/wikipedia/wikipedia_en_all_maxi_2026-08.zim
```

It says how much it has and how long is left; all of it takes hours. If
it's cut off, or you stop it with Ctrl-C, the same line goes on from
where it was (that's what `-c` is for). `wikipedia list` says whether a
file is complete. To check every byte of it against Kiwix's checksum:

```sh
curl -sL https://download.kiwix.org/zim/wikipedia/wikipedia_en_all_maxi_2026-08.zim.sha256 | shasum -c
```

The drive can be exFAT, ext4 or NTFS. FAT32 can't hold a file over
4 GB ([formatting a drive](storage.html)).

## Where it looks

On every mounted drive, and in its folders (not in the folders inside
those); and in your home folder, `~/Downloads`, `~/Documents`,
`~/Wikipedia` and `~/zim`. One file opens at its front page. With
several, the page that opens lists them all: Kiwix has Wiktionary,
Wikivoyage, Project Gutenberg's books and
[much more](https://download.kiwix.org/zim/) as ZIM files too, and any
of them works here.

To update, download the newer file and delete the old one.

## While it runs

Kiwix runs as you, and answers only on this computer
(`http://127.0.0.1:8484/`, or another port if that one is taken), so
bookmarks in it keep working while it runs. It goes on after you close
Firefox; `wikipedia stop` ends it.

[Ejecting](storage.html) the drive stops it first, so the drive isn't
"in use". If you pull the drive out, it stops by itself.

Links to other websites in the articles still need the internet.

To let your phone or another computer read it, run Kiwix's server
yourself, on every address:

```sh
kiwix-serve -p 8080 /media/BACKUP/wikipedia_en_all_maxi_2026-08.zim
```

<!-- commands: wikipedia -->
