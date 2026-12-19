---
title: Dictation
order: 10
section: desktop
summary: Type by speaking, in many languages, and control the desktop and Firefox with your voice.
---

# Dictation

Lepton types what you say and does what you tell it. It all runs on your
machine: nothing you say leaves it. Set it up once (about 200 MB):

```sh
sudo dictate setup
```

Then press **Super+H**, or click the **microphone** in the taskbar, to
turn dictation on or off. The microphone is red while it listens, and
amber while it works out what you said.

## Dictating

Speak, then pause. What you said is typed into the window in use, with
capitals and punctuation. If no text field is in use, it goes to the
[clipboard](clipboard.html).

**The language** is your [input source](keyboard.html)'s. To always use
another, set it: `sudo dictate language fr`. `auto` guesses, and
`keyboard` goes back to following the input source.

**The model** decides how well it understands. `base` is good for English
and the major languages. `small` is much better at the others, and takes
about three times as long:

```sh
sudo dictate setup --model small
dictate model                  # the models there are
sudo dictate model base        # go back
```

## Commands

A phrase that is a command on its own is done, not typed. Say "type"
before it to have it typed. The main ones:

| Say | What happens |
|---|---|
| new tab, close tab, next tab | Firefox's tabs |
| go back, go forward, reload | the page's history |
| search for *words*, go to *address* | search the web, open a site |
| click *words*, find *words* | follow a link, find on the page |
| next link, previous link, click | move between links, follow one |
| scroll down, scroll up, top, bottom | move through the page |
| reader view, read page, read selection | [read aloud](say.html) |
| next window, close window, maximize | windows |
| open *app*, switch to *window* | apps and windows, by name |
| where am I, what time is it | answered aloud |
| new line, backspace, press *key* | keys |
| undo, select all, copy, paste | editing |
| stop, stop listening | stop reading aloud, stop dictation |
| what can I say | a short list, aloud |

`dictate commands` lists them all.

### In your language

The commands are English. Add your own words for them in
`~/.config/lepton/dictation`:

```
새 탭 = new tab
뒤로 = go back
검색 = search for
```

A phrase for a command that takes words takes them after it too: "검색
서울 날씨" searches for 서울 날씨.

## Spoken answers

While dictation is on, Lepton says what it did, and the title of each
window you go to. Press **Ctrl** to stop it talking.
`sudo dictate speak off` turns this off.

## If it hears nothing

Dictation says so when the microphone gives only silence. `camera mic`
shows which microphone Lepton uses and how loud it is, and
`volume mic 90` makes it [louder](sound.html#the-microphone).

<!-- commands: dictate -->
