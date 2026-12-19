---
title: Videos and music
order: 4
section: apps
summary: The media player (play) for files, folders and playlists, with subtitles and repeat.
---

# Videos and music

`play`, or **Media Player** on the desktop, plays nearly every format
there is. It needs FFmpeg, and offers to install it the first time (about
47 MB).

```sh
play movie.mp4
play ~/Music/album
play --start 1:30 talk.webm
play                          # choose from your files
```

A video opens in a window on the desktop. In a terminal, a line shows what
plays.

## Keys while it plays

Keys marked *terminal* are for the Media Player's terminal window, not the
video's. Click it first.

| Key | What it does |
|---|---|
| Space | pause, and go on |
| Left, Right | 5 seconds back, or on |
| Up, Down | a minute on, or back |
| `9`, `0`, `m` | volume down, up, mute |
| `n`, `p` | the next, previous file (terminal) |
| `a` | add files to the playlist (terminal) |
| `e` | show the playlist (terminal) |
| `r` | repeat the list, then this file, then off |
| `t` | choose subtitles (terminal) |
| `v` | hide or show subtitles (video) |
| `f`, double-click | full screen (video) |
| `q`, Esc | stop |

A click on the picture pauses, and a click on the line under it goes
there.

## Choosing files

In the list of files, Enter plays one and those after it, and `/`
[finds](fzf.html) media in every folder below. To play just some, mark
them with Space (`a`: all of the folder), then press Enter.

## Playlists

Press `e` to see the playlist. Enter plays a file, `d` removes one, `a`
adds some, `s` saves the list in `~/Playlists`, and `o` opens a saved one.

```sh
play ~/Playlists/evening.m3u8
```

Other players' playlists (`.m3u`, `.m3u8`, `.pls`) work too.

## Subtitles

`movie.srt` is found beside `movie.mp4`, and so is `movie.en.srt`. `.ass`,
`.ssa` and `.vtt` work too. To name a file:

```sh
play --subtitles FILE movie.mp4
```

## When something doesn't play

- **"no sound card"**: the video plays without sound. Give the VM a
  [sound device](sound.html#in-a-virtual-machine).
- Anything else: FFmpeg's own words are in `~/.cache/lepton/ffmpeg.log`.

For internet radio, see [Radio](radio.html).

<!-- commands: play -->
