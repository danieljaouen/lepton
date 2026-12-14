---
title: Videos, music and radio
order: 16
section: desktop
summary: The media player (play) for videos and music, and internet radio (radio), on the desktop and in a terminal.
---

# Videos, music and radio

Lepton plays videos and music with `play`, and internet radio with
`radio`. Both are on the classic desktop's Start menu (Media Player,
Radio) and its icons, and both work in a plain terminal too.

## FFmpeg, once

FFmpeg does the decoding: it reads nearly every format there is (MP4,
MKV, WebM, MOV and AVI; MP3, AAC, FLAC, Ogg, Opus and WAV; HLS streams).
It's an [app](apps.html), installed once, as root:

```
sudo app install ffmpeg
```

Or just open the Media Player or the Radio (or run `play` or `radio`):
without FFmpeg, they ask whether to install it, and do, with your
password. That's 110 packages from Alpine Linux, about 47 MB to download (110 MB
installed). FFmpeg turns files into sound and pictures; Lepton does the
rest itself: the sound goes to the sound card through Lepton's
[sound](sound.html) (so the system volume and the card you chose apply),
and the pictures are drawn into a window on the desktop.

## Videos and music: play

```
play movie.mp4
play ~/Music/album
play --start 1:30 talk.webm
```

On the desktop, a video opens in a window, with a bar under it: the
position, a progress line to click, the volume. In a terminal (or for
music), a line shows what plays:

```
▶ [2/12] Nina Simone - Feeling Good  1:12 / 2:57 [========------------] vol 60%
```

Several files play one after another; a folder plays the media in it.
`play` alone, in a terminal, lists the folders and media files where
you are (or in `~/Videos`, or `~/Music`): Enter (or a double click)
plays one and those after it, a click selects, the wheel scrolls. `/`
finds media in every folder below by typing parts of a name, as
[fzf](fzf.html) does; Tab there marks several to play. That's what the
Start menu's Media Player opens.

**Choosing several.** To play just the files you choose, mark them
first: Space (or Insert, or a right click) marks the file selected and
moves to the next; `a` marks all of a folder's files (again: unmarks
them); Esc unmarks them all. A ✓ shows each, and the bottom line how
many. Marks stay as you go into other folders (Enter on a folder still
opens it), so a playlist can come from several. Enter on a file then
plays the marked ones, in the order you marked them.

**Adding while it plays.** `a`, while something plays, opens the same
folder view, at the folder of the file playing, and the music (or
video) plays on. Enter adds the file selected at the end of the
playlist (mark several first to add those); `q` goes back without
adding. The status line shows the longer list (`[1/5]`), and `n` goes
on to what you added.

**The playlist.** `e` shows the whole list, ▶ at the file playing.
Enter (or a double click) plays the one selected; `d` (or Delete)
removes it from the list (the one playing: it stops, and the next
plays); `a` adds files, as above; `q`, Esc or `e` goes back. What plays
goes on while you're there (if it ends meanwhile, the next starts once
you're back).

**Saving and opening playlists.** In the playlist (`e`), `s` saves it:
type a name (the one it was opened as is there already, to save it
again) and Enter; it's kept as `~/Playlists/NAME.m3u8`. `o` opens a
saved one in place of the list playing, from its first file. In the
folder view, `p` goes to `~/Playlists`, where Enter on a playlist plays
it; from the command line, `play ~/Playlists/NAME.m3u8`, or `open
~/Playlists/NAME.m3u8` (on the desktop: in a Media Player window of its
own).

The files are M3U playlists, the kind most players read and write: a
file's full path a line. Other players' playlists (`.m3u`, `.m3u8`,
`.pls`) open the same way, wherever they are, paths in them taken from
the playlist's folder. (An HLS stream's `.m3u8`, and a playlist at an
address, are streams: they play as one, through FFmpeg.)

With a video in front, click the Media Player's window (the terminal)
first to use `a`, `e` and `t`: the keys there are the playlist's.

<!-- commands: play -->

The keys, in the terminal and in the window:

| Key | What it does |
|---|---|
| Space | pause, play again |
| Left, Right | 5 seconds back or on |
| Up, Down | a minute on or back |
| `9`, `0` | the volume down or up (`m` mutes) |
| `n`, `p` | the next or previous file (terminal) |
| `a` | add files at the end of the playlist (terminal) |
| `e` | the playlist: play another, remove files, save it, open a saved one (terminal) |
| `r` | repeat: the list, then this file, then off again |
| `t` | subtitles for the video playing, chosen in the folder view (terminal) |
| `v` | hide the subtitles, or show them again (window) |
| `f`, double click | fill the screen (window; Esc returns) |
| `q`, Esc | stop (in the window: close it) |

A click on the picture pauses; a click on the progress line goes there.
A video fills its window, or the screen. (In a virtual machine whose
desktop doesn't draw through KMS, `PHOTON_KMS=0`, it is at most 768
pixels wide and 672 tall, black around it: UTM's display stopped showing
a bigger moving picture drawn that way. See [How the screen is
drawn](desktop.html#how-the-screen-is-drawn).)
When a video ends, its window stays, on its last picture: Space (or a
click) plays it again; closing the window ends it, and `play` goes on to
the next file. `open video.mp4` opens a video (or music) in the Media
Player too.

**Repeat.** `r` repeats the list (`[repeat]` on the status line,
`repeat` in a video's bar): after the last file, the first plays again
(a single file: it again and again; a video goes on without waiting for
its window to be closed). `r` again repeats the one file playing
(`[repeat one]`): from its start each time it ends, a video in the same
window. `r` once more turns it off. To start that way: `play --repeat
FILES...` or `play --repeat-one FILE`. Internet radio isn't repeated.

**Subtitles.** A video's subtitles are shown in its window, drawn into
the picture (by FFmpeg, with libass):

- **Found beside it:** `movie.srt` for `movie.mp4`, else one such as
  `movie.en.srt`. `.ass`, `.ssa` and `.vtt` files work too.
- **Named:** `play --subtitles FILE VIDEO` uses FILE instead.
- **Chosen while it plays:** `t` in the Media Player's window (the
  terminal) opens the folder view at the video's folder; Enter shows
  the file chosen, from where the video is.

`v` in the video's window hides them and shows them again; its bar says
`CC` while they're shown. A file not in UTF-8 is read as Windows-1252,
the encoding of most older `.srt` files.

**Smooth pictures.** FFmpeg gives a video's pictures in bursts, some
close together and some far apart. The window shows each one at its
time in the video, at the video's frame rate, so it moves evenly.

## Internet radio: radio

`radio`, in a terminal (or Radio, on the Start menu), shows your
stations; a few listener-supported ones are there to begin with. Enter
plays one; the song playing shows at the bottom, and changes as the next
starts. Space stops it, and plays again.

`/` searches [Radio Browser](https://www.radio-browser.info)'s directory
of about 50,000 stations, by name and by genre: try `jazz`, `bbc` or
`lofi`. Tab switches between your stations and what was found; `a` adds
the one chosen to yours, `d` removes one of yours. The mouse works too: a
click selects a station, a double click plays it, the wheel scrolls, and
a click on a tab shows it. What happened shows
on the bottom line for a few seconds, then the keys are back.

From the command line:

```
radio groove                  # play one of yours (the start of its name)
radio search ambient          # what Radio Browser knows
radio add "Groove Salad" https://ice2.somafm.com/groovesalad-128-mp3
radio rm "Groove Salad"
radio list
```

<!-- commands: radio -->

Your stations are in `~/.config/lepton/radio`, a name, a tab and an
address a line; edit it as you like.

A station's stream is read the way radio players read it, asking for
the titles that come with it (SHOUTcast and Icecast send each song's as
it starts). Playlists (`.pls`, `.m3u`) and HLS streams work too. If a
stream drops, `radio` opens it again.

With a [proxy](proxy.html) set, Radio goes through it: the directory
search and the stations' streams alike.

## When something doesn't play

- "FFmpeg isn't installed": `sudo app install ffmpeg`.
- "no sound card": the pictures still play, without sound. In a virtual
  machine, add a sound device (see [Sound](sound.html)).
- "the sound card didn't open": something outside Lepton's mixer holds
  the card. Sound from Firefox, games and the Radio plays alongside
  the Media Player.
- Anything else: FFmpeg's words about it are in
  `~/.cache/lepton/ffmpeg.log`.
