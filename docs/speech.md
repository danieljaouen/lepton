---
title: Dictation and speech
order: 18
section: desktop
summary: Dictate text and commands in any language Lepton has a keyboard for (Super+H, the taskbar's microphone), use the desktop and Firefox by voice, and hear text read aloud (say), without needing to see the screen.
---

# Dictation and speech

Lepton can type what you say, do what you tell it ("new tab", "go back",
"search for ...", "next window", "read page"), answer aloud, and read
text to you. With the keyboard, that is enough to use the desktop and
Firefox without seeing the screen. It all runs on your machine: nothing
you say leaves it.

Set it up once, as root (it downloads about 200 MB):

```sh
sudo dictate setup
```

That installs three apps (FFmpeg, which reads the microphone; Whisper,
which understands speech; espeak-ng, the voice) and Whisper's `base`
model. Then **Super+H** (Cmd+H on a Mac keyboard, unless Alt and Cmd
are swapped; a keyboard's microphone key works too) or a click on the
**microphone** in the classic taskbar's tray turns dictation on, and
again off. The microphone is grey when dictation is off, red while it
listens, bright red while it hears you, and amber while it works out
what you said.

If the microphone gives nothing at all a few seconds after dictation
turns on (it is muted or unplugged, or the kernel can't read it: some
Macs' built-in microphones), dictation says so, aloud and in a notice,
rather than listening to silence. `camera mic` shows which microphone
Lepton uses and records a few seconds from it. A USB microphone behind
a USB 3 hub may not appear at all (the hub's USB 2 half missing): plug
it into the computer itself.

<!-- commands: dictate say -->

## Dictating

Speak, and pause: what you said is typed into the window that has the
focus (a Firefox text field, a terminal, the editor) when you pause.
Whisper adds the capitals and the punctuation. If no text field has the
focus, the text goes to the clipboard instead, to paste.

**The language** is your input source's (see
[Languages and keyboards](keyboard.html)): switch with Super+Space and
dictation switches too. Every language Lepton has a keyboard for can be
dictated: English, Korean, Japanese, Thai, Hindi, Bengali, Tamil, Khmer,
Lao, Burmese, Arabic, Pashto, Hebrew, Vietnamese, Russian and
Ukrainian. Whisper knows some
of them less well than others, Pashto among them: expect to correct more,
and use a larger model (below). To dictate another language all the
time, set it (`sudo dictate language fr`), or let Whisper guess from what it hears (`sudo dictate language auto`; slower, and wrong more
often on short phrases). `sudo dictate language keyboard` goes back to
following the input source.

**The model** decides how well Whisper understands you. `base` (142 MB)
is good for English and the major languages; `small` (466 MB) is much
better at Korean, Japanese, Thai and the other languages, and takes
about three times as long (on an M1, about two seconds for a sentence).
Get another with
`sudo dictate setup --model small`; `dictate model` lists them and
`sudo dictate model NAME` chooses among those downloaded.

## Commands

A phrase that is a command on its own is done rather than typed. Say
`type` before one to have it typed ("type new tab").

| Say | What happens |
|---|---|
| new tab, close tab, next tab, previous tab | Firefox's tabs |
| go back, go forward, reload | the page's history |
| search for *words* | the words in the address bar: Firefox searches |
| go to *address* | an address ("go to wikipedia dot org") |
| click *words* | the link with those words is followed (Firefox's quick find for links) |
| find *words* | find on the page |
| next link, previous link, click | move between links, buttons and fields (Tab, Shift+Tab), follow one (Enter) |
| scroll down, scroll up, top, bottom | move through the page |
| reader view | Firefox's reader view: the article alone, without the rest of the page |
| read page, read selection, read clipboard | read aloud (below) |
| zoom in, zoom out, normal size | the page's size |
| address bar | to the address bar |
| next window, close window, maximize | the desktop's windows |
| open *app*, launch *app*, switch to *window* | open one of the desktop's apps (below), or go to a window by its title |
| start menu | the Start menu |
| where am I, list windows, what time is it | answered aloud |
| new line, new paragraph, backspace, press *key* | keys (enter, tab, escape, space, the arrows, page up, page down, home, end, delete, F5) |
| undo, redo, select all, copy, cut, paste | editing |
| stop | stop reading aloud (Ctrl does too) |
| stop listening | dictation off |
| what can I say | a short list, aloud |

`dictate commands` lists every phrase.

### Opening apps

"Open" (or "launch") and an app's name opens any app on the desktop:
the ones in the Start menu and on the desktop, and its drives (a
window that's already open gets the focus instead). Say it as you
would: "open Firefox", "open the terminal", "open the text editor app".
The everyday names work too: "open the web browser" or "the internet"
(Firefox), "the command line" (Terminal), "task manager" (System
Monitor), "the music player" (Media Player), "password manager"
(Passwords), "system preferences" (Settings), "Super Nintendo" (SNES).
"Open" and a website's address goes there: "open example dot com".

### Commands in your language

The commands are English: in another language, Whisper writes them in
that language and they would be typed. Give them your own words in
`~/.config/lepton/dictation`, one a line, `PHRASE = COMMAND`:

```
# Korean
새 탭 = new tab
뒤로 = go back
검색 = search for
다음 링크 = next link
읽어 줘 = read page
받아쓰기 꺼 = stop listening
```

A phrase for a command that takes words (`search for`, `go to`,
`click`, `find`, `open`, `switch to`, `type`, `press`) takes the words
after it too: "검색 서울 날씨" searches for 서울 날씨.

## Spoken answers

While dictation is on, Lepton says what it did ("New tab", "Back"),
answers questions ("where am I" says the window's title), and says the
title of each window that gets the focus (Alt+Tab, a click, "next
window"). Press **Ctrl** to stop it talking. `sudo dictate speak off`
turns the answers off (questions are then answered in a notice).

While Lepton speaks, dictation doesn't listen: the microphone would hear
the speakers. Headphones don't need this, but it applies to them too.

## Reading aloud

`say` speaks text: words, a file, what is piped to it, or the clipboard.

```sh
say Hello there
say -f notes.txt
fortune | say
say -c                     # the clipboard
say -v ko 안녕하세요         # Korean
say -r 260 -f chapter.txt  # faster: words a minute (175 is the usual)
say -o hello.wav Hello     # into a WAV file
```

The language comes from the text's own script (Hangul is Korean, kana
Japanese, Thai, Devanagari, Arabic, Hebrew, Cyrillic as Russian or
Ukrainian by its letters...); Latin letters are read
in your input source's language. `-v` chooses: a language of
`say --voices`, or one of espeak-ng's other voices (`-v fr`, `-v de`,
`-v en-gb`). espeak-ng has no Khmer, Lao or Pashto voice, and `say`
tells you so (Arabic script is taken for Pashto when it has one of
Pashto's own letters, such as ښ or ځ). Ctrl+C stops `say`;
it reads long text a sentence or so at a time, so it starts at once.

On the desktop, with dictation on:

- **read page**: Lepton selects the page (Ctrl+A), copies it and reads
  it; in **reader view** first, that's the article alone.
- **read selection**: what you selected.
- **read clipboard**: what you copied.

Firefox's own "read aloud" (in reader view) and pages that speak (the
Web Speech API) use a speech service Lepton doesn't have, and stay off.

## Without seeing the screen

A way to work, by voice and keyboard:

1. Log in, and start the desktop (`classic`). Super+H: "Dictation on".
2. "Open Firefox": its title is said as it gets the focus. "Search for
   the news". Firefox doesn't say where you are in a page, so go to
   what you know is there: "click *words*" follows the link with those
   words, "find *words*" goes to them. "Reader view", then "read page",
   for an article; "go back" to return.
3. "Next window" says each window's title as you go; "list windows"
   says them all.
4. In a terminal, what you dictate is typed at the prompt; "press
   enter" runs it; `say -c` or a pipe into `say` reads results aloud
   (`ls | say`).

Lepton isn't a screen reader: it doesn't describe what is on the screen,
Firefox's buttons and menus, or where the keyboard is in a page. What it
reads is text: pages, files, the clipboard, window titles.
