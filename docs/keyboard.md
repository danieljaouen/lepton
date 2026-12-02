---
title: Languages and keyboards
order: 13
section: desktop
summary: Type Korean, Thai, Hindi, Arabic and other languages on the desktop. Choose input sources with keyboard, switch with Super+Space, compose Hangul in Firefox, make Caps Lock a Ctrl, swap Alt and Cmd, set the pointer's speed and choose natural or traditional scrolling, in Settings or with commands.
---

# Languages and keyboards

Accented letters (é ü ñ č) type everywhere with Alt, on the console as
well as on the desktop: see [Typing accents](accents.html).

## Settings

The Start menu's **Settings** (or `settings` in a terminal) shows the
pointer's speed, scrolling, Caps Lock and the Alt/Cmd swap on one
screen. Choose one with the arrow keys and change it with ←/→, Enter or
a click (a click on the speed bar sets the speed there). Each change
takes effect at once and is kept across reboots; the commands below set
the same things.

<!-- commands: settings mouse -->

## Pointer speed

The pointer's speed goes from 1 (slowest) to 10 (fastest), 5 by default,
for the mouse and the touchpad:

    mouse speed 7

`mouse speed +1` and `mouse speed -1` go a step faster or slower, and
`mouse speed` says what it is. On a display wider than 1280 pixels, such
as a MacBook's (2560) or a 4K monitor, the pointer also moves as much
faster, so the same movement crosses as much of the screen.

## Scrolling

Scrolling is **natural** by default, as on a Mac or an iPad: swipe up (or
turn the wheel down) and the page moves up with your fingers. For the
other way, where turning the wheel down shows what is below, as on Linux
and Windows:

    mouse scroll traditional

`mouse scroll natural` sets it back, and `mouse` says which it is. It
applies to Firefox, terminal windows and `le` at once, and is kept
across reboots.

## Caps Lock as Ctrl

To make Caps Lock another Ctrl, as many Emacs and Vim users do (and as a
Mac can, in System Settings: Keyboard, Keyboard Shortcuts, Modifier
Keys):

    keyboard caps ctrl

It works on the desktop, for Photon's shortcuts and every program, and on
the text console, so it is the same on a PC with Lepton on its own disk
as in a VM. The setting is the system's and is kept across reboots.
`keyboard caps lock` makes it Caps Lock again, and `keyboard caps` says
which it is.

In UTM, or over SSH, the keys come from the Mac: there, Caps Lock is
whatever macOS makes it, so set it on the Mac as well.

## Alt and Super (Cmd) swapped

On a Mac's keyboard, Cmd sits beside the space bar, where a PC has Alt,
and Lepton gets it as Super. To have it act as Alt (Alt+Tab, Alt+Enter,
Alt+e for accents, Alt+drag to move a window) and Option as Super:

    keyboard swap-alt on

On the desktop the Alt and Super keys trade places, left and right, for
Photon's shortcuts and every program. The text console has no use for
Super, so there the Super keys type as Alt too and Alt stays Alt. The
setting is kept across reboots; `keyboard swap-alt off` puts the keys
back, and `keyboard swap-alt` says which it is.

macOS keeps some Cmd shortcuts for itself (Cmd+Tab, Cmd+Space) unless
UTM has captured the keyboard; those never reach Lepton.

## Input sources

The desktop types US English until you add other input sources: a
keyboard layout (Thai, Hindi, Arabic, ...) or Korean. Add them with
`keyboard`:

    keyboard add ko th
    keyboard

```
* us  English (US)
  ko  Korean (Hangul, 2-set)
  th  Thai
Super+Space: the next one.
Korean: the Hangul key, Right Alt or Shift+Space switch between Hangul and English.
```

With more than one, **Super+Space** moves to the next source, and the
classic taskbar shows the one in use (EN, KO, TH, ...) beside the clock:
click it to move to the next. The choice is the system's, and is kept
across reboots.

<!-- commands: keyboard -->

## Sources

| ID | Source |
|---|---|
| `us` | English (US) |
| `ko` | Korean: the 2-set (Dubeolsik) keyboard, composed into Hangul |
| `th` | Thai (Kedmanee) |
| `hi` | Hindi (InScript) |
| `bn` | Bengali |
| `ta` | Tamil (InScript) |
| `km` | Khmer |
| `lo` | Lao |
| `my` | Burmese |
| `ar` | Arabic |
| `he` | Hebrew |
| `vi` | Vietnamese |

The layouts are xkeyboard-config's, the ones other Linux desktops use,
with their plain and Shift characters. You can have up to three besides
English. English stays the first layout, so shortcuts (Ctrl+C, Ctrl+T in
Firefox) are where they always are, whatever you type with.

## Korean

Korean uses the US keys, with the 2-set layout printed on Korean
keyboards: `r` is ㄱ, `k` is ㅏ, and Shift gives the doubled consonants
(`R` is ㄲ) and ㅒ ㅖ. As you type, the jamo compose into a syllable,
shown underlined while it can still change:

| Keys | Text |
|---|---|
| `gks` | 한 |
| `gksrnrdj` | 한국어 |
| `dkssudgktpdy` | 안녕하세요 |

A vowel after a final consonant takes the consonant into the next
syllable, as on any Korean keyboard (`ekfr` is 닭, `ekfrk` is 달가).
Backspace takes back one jamo at a time. Space, Return, punctuation, a
click or another window finish the syllable.

To type English without leaving Korean, press the **Hangul** key, **Right
Alt** (where a Korean keyboard has its 한/영 key) or **Shift+Space**; the
indicator shows `A`. Press it again for Hangul.

Hangul is composed in programs that take composed text: Firefox and other
GTK programs, through Wayland's text-input protocol. In Lepton's own
windows (terminal windows, `le`) the keys type English: they don't take
composed text yet, though they show Korean text. To show Korean pages, Firefox comes with the fonts
(see [Apps](apps.html)).

## In Lepton's own windows

The layouts type in terminal windows too: the shell and `le` get the
characters. Terminal windows, title bars and the taskbar draw with the
built-in Terminus font, and with GNU Unifont's glyphs for what Terminus
lacks: Chinese, Japanese and Korean, Thai, Devanagari, Arabic and the
rest of Unicode's first 65,536 characters. They are bitmaps, one glyph
per character: scripts whose letters join or reorder (Devanagari,
Arabic) show their characters one by one, not shaped as Firefox shows
them.

Chinese, Japanese and Korean characters take two columns, as in other
terminals: the shell's line editor, `le`, `ls` and terminal windows
count them so, and so do terminals you reach Lepton from over SSH.

## Not yet

- Japanese and Chinese input, which needs converting from kana or pinyin
  with a dictionary.
- Layouts' AltGr (third level) characters and dead keys (the accents
  above work in every layout).
- Layouts on the text console (outside the desktop).
