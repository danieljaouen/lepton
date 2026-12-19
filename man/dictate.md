## DESCRIPTION

Dictation: what you say is typed into the window that has the focus, or
done when it is a command ("new tab", "go back", "search for the news",
"next window", "read page", "open the terminal": any app on the desktop,
by the name you'd call it), on the desktop. **Super+H**, a keyboard's
microphone key, or the classic taskbar's microphone turns it on and off.

`sudo dictate setup` installs what it needs (the `ffmpeg`, `dictation`
and `speech` apps) and downloads a speech model, once. Everything runs
on the machine: nothing you say leaves it.

The language is the input source's in use (Super+Space changes both),
unless one is set. While dictation is on, Lepton answers aloud: what it
did, the title of each window that gets the focus. Ctrl stops it
talking. `dictate commands` lists the commands; your own phrases, in any
language, go in `~/.config/lepton/dictation`, a line each:
`PHRASE = COMMAND`.

`dictate` alone (or `status`) says whether it is on, its language,
model, spoken answers and microphone, and what it still needs.

When the microphone gives only silence a few seconds after dictation
turns on, dictation says so (aloud, and in a notice); `camera mic`
tests it. When the microphone can't be read at all, the notice (and
`/var/log/messages`) says why.

## SUBCOMMANDS

`dictate on`, `dictate off`
:   Turn dictation on or off (as Super+H).

`dictate setup [--model MODEL]`
:   Install the apps and download the model (`base` unless named); root.

`dictate model [MODEL]`
:   The models (tiny, base, small, medium, large-v3-turbo: bigger is
    better and slower), which are downloaded and which is used; or use
    MODEL (downloaded; root).

`dictate language [LANG|keyboard|auto]`
:   The language: a code (`ko`, `ja`, `fr`...), `keyboard` (the input
    source's: the default) or `auto` (Whisper guesses); root to change.

`dictate speak [on|off]`
:   Spoken answers (on by default); root to change.

`dictate commands`
:   The phrases that are commands.

`dictate FILE.wav`
:   Print what is said in FILE.wav.

## FILES

- `~/.config/lepton/dictation`: your phrases for the commands.
- `/var/lib/lepton/dictation/`: the settings and the models.

## EXAMPLES

    sudo dictate setup
    sudo dictate setup --model small
    dictate on
    sudo dictate language ko
    dictate commands
    dictate memo.wav

## SEE ALSO

say(1), camera(1), keyboard(1), firefox(1)
