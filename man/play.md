## DESCRIPTION

Play videos and music: files, folders, playlists (`.m3u`, `.pls`) and
addresses (`https://...`, HLS streams). On the desktop, a video opens in
a window of its own; in a terminal, a line shows what plays and where it
is. Several files play one after another (a folder: the media in it).

FFmpeg decodes (it's an app: `sudo app install ffmpeg` installs it, about
48 MB). WAV files need no FFmpeg: when every file is one, Lepton plays
them itself, one after another, at the current volume (Ctrl-C stops). Lepton plays the sound itself, on the sound card `volume` sets
(the system volume applies), and draws the pictures itself. Nearly any
format plays: MP4, MKV, WebM, MOV, AVI; MP3, AAC, FLAC, Ogg, Opus, WAV.

With no files and a terminal, `play` lists the folders and media in the
current folder (or `~/Videos`, or `~/Music`) to choose from: Enter (or a
double click) plays a file and those after it, or opens a folder;
Backspace goes up; a click selects and the wheel scrolls. To play
several of your choosing, mark them: Space (or Insert, or a right click)
marks the file selected, here and in other folders, `a` all of this
folder's, Esc unmarks them all; Enter on a file then plays just the
marked ones, in the order you marked them. `/` finds media in every
folder below by typing parts of the name (fzf(1)); Tab there marks
several to play just those. This is the desktop's Media Player.

While a file plays in a terminal, `a` adds more to the playlist: the
same folder view opens (where the file playing is), and Enter adds the
file selected, or the ones marked, at the end of the list. `e` shows
the playlist, ▶ at the file playing: Enter (or a double click) plays the
one selected, `d` (or Delete) removes it (the one playing: the next
plays), `a` adds files, `s` saves the playlist (by a name you type, in
`~/Playlists`), `o` opens a saved one in its place; `q`, Esc or `e`
goes back. What plays goes on meanwhile; the next file starts once
you're back. In the folder view, `p` goes to `~/Playlists`: Enter on a
playlist plays it.

Playlists (`.m3u`, `.m3u8`, `.pls`: other players' too) play what they
list, as `play FILE.m3u8` does; paths in them are relative to the
playlist's folder. An HLS stream's `.m3u8`, or a playlist at an
address, goes to FFmpeg as one stream.

A video's subtitles show in its window: those beside it (`movie.srt` for
`movie.mp4`, else one such as `movie.en.srt`; `.ass`, `.ssa` and `.vtt`
files too), those `--subtitles` names, or those `t` chooses while it
plays. `v` in the window hides them and shows them again (`CC` in its
bar when shown). A file not in UTF-8 is read as Windows-1252, as most
older `.srt` files are.

## OPTIONS

- `--no-video` (`-n`): the sound only, no window.
- `--start TIME` (`-s`): start TIME into the first file: seconds,
  `M:SS` or `H:MM:SS`.
- `--repeat` (`-r`): repeat the list: after the last file, the first
  again (a single file: again and again), until `q`.
- `--repeat-one`: repeat each file: it plays from its start again when
  it ends, until `n`, `p` or `q`.
- `--subtitles FILE` (`--sub`): subtitles for the first file (in place
  of those beside it).

## KEYS

In the terminal and in the window:

- Space: pause, play again.
- Left, Right: 5 seconds back or on; Up, Down: a minute.
- `9`, `0` (or `-`, `+`): the volume (the system's); `m`: mute.
- `n`, `p`: the next or previous file (terminal).
- `a`: add files at the end of the playlist (terminal).
- `e`: the playlist, to play another file, remove files, save it or
  open a saved one (terminal).
- `t`: subtitles for the video playing, chosen in the folder view
  (terminal).
- `r`: repeat the list (`[repeat]`), then the file playing (`[repeat
  one]`), then off again.
- `q`, Esc: stop (in the window: close it).

In the window, also: `f` or a double click fills the screen (Esc
returns); `v` hides the subtitles, or shows them again; a click on the
picture pauses; a click on the bar's progress line goes there. Each
picture is shown at its time in the video, at its frame rate, however
unevenly FFmpeg gives them. (In a virtual machine whose desktop doesn't draw
through KMS, `PHOTON_KMS=0`, the picture is at most 768x672, black
around it.)

## EXAMPLES

    play movie.mp4
    play ~/Music/album
    play ~/Playlists/road-trip.m3u8
    play --start 1:30 talk.webm
    play --subtitles movie.en.srt movie.mkv
    play --no-video concert.mkv
    play --repeat ~/Music/album
    play --repeat-one lullaby.mp3
    play https://example.com/stream.m3u8

## EXIT STATUS

0 when everything played, 1 if a file couldn't be played, 2 for a
mistake in the command, 130 if WAV files were stopped with Ctrl-C.

## FILES

- `~/Playlists/NAME.m3u8`: saved playlists (`#EXTM3U`, then a file's
  full path, or an address, a line).
- `~/.cache/lepton/ffmpeg.log`: what FFmpeg said about files it couldn't
  play.

## SEE ALSO

radio(1), fzf(1), volume(1), beep(1), sound(1), app(1), https://trylepton.app/docs/media.html
