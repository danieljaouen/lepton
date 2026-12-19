---
title: Languages and keyboards
order: 13
section: desktop
summary: Type Japanese, Korean, Hebrew, Thai, Hindi, Arabic, Pashto, Russian, Ukrainian and other languages on the desktop. Choose input sources with keyboard or the taskbar's keyboard menu, switch with Super+Space, type romaji into kana and kanji and compose Hangul in Firefox and terminal windows, make Caps Lock a Ctrl, swap Alt and Cmd, set the pointer's speed and choose natural or traditional scrolling, in Settings or with commands.
---

# Languages and keyboards

Accented letters (é ü ñ č) type everywhere with Alt, on the console as
well as on the desktop: see [Typing accents](accents.html).

## Settings

The Start menu's **Settings** (or `settings` in a terminal) shows the
pointer's speed, scrolling, Caps Lock, the Alt/Cmd swap and the
classic desktop's dark mode and wallpaper (see
[the desktop](desktop.html#wallpaper-and-dark-mode)) on one screen. Choose one with the arrow keys and change it with ←/→, Enter or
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
keyboard layout (Hebrew, Thai, Hindi, Arabic, Pashto, Russian,
Ukrainian, ...), Korean or Japanese.

The classic taskbar's **keyboard**, beside the clock, shows the one in
use (EN, あ for Japanese, 한 for Korean, HE, TH, ...). Click it for the
menu of sources, each by its name in its own language (English, 日本語,
עברית, 한국어, ไทย, العربية, ...): yours first, the one in use
highlighted, then the others, greyed. Click one to type with it; one
that isn't yours yet is added first.

Or add them with `keyboard`:

    keyboard add ko th
    keyboard

```
* us  English (US)
  ko  Korean (Hangul, 2-set)
  th  Thai
Super+Space: the next one.
Korean: the Hangul key, Right Alt or Shift+Space switch between Hangul and English.
```

With more than one, **Super+Space** moves to the next source. The
choice is the system's, and is kept across reboots.
[Dictation](speech.html) (Super+H) follows it: it understands the
language of the source in use.

<!-- commands: keyboard -->

## Sources

| ID | Source |
|---|---|
| `us` | English (US) |
| `ko` | Korean: the 2-set (Dubeolsik) keyboard, composed into Hangul |
| `ja` | Japanese: romaji typed into kana, converted to kanji |
| `th` | Thai (Kedmanee) |
| `hi` | Hindi (InScript) |
| `bn` | Bengali |
| `ta` | Tamil (InScript) |
| `km` | Khmer |
| `lo` | Lao |
| `my` | Burmese |
| `ar` | Arabic |
| `ps` | Pashto |
| `he` | Hebrew |
| `vi` | Vietnamese |
| `ru` | Russian |
| `uk` | Ukrainian |

The layouts are xkeyboard-config's, the ones other Linux desktops use,
with their plain and Shift characters. You can have up to three besides
English (Korean and Japanese don't count: they type with the US keys).
English stays the first layout, so shortcuts (Ctrl+C, Ctrl+T in
Firefox) are where they always are, whatever you type with.

## Hebrew

Hebrew (`he`) is the standard Israeli layout, as printed on Hebrew
keyboards: `t` is א, `c` is ב, `d` is ג, `a` is ש, and so on; the number
row stays. It types in every window, Firefox and terminal windows
alike, and runs right to left in both.

## Pashto

    keyboard add ps

Pashto (`ps`, پښتو) is Afghanistan's standard layout. Letters that share
a shape mostly share a key, with Shift for the second: `a` is ش and `A`
ښ, `j` ت and `J` ټ, `n` د and `N` ډ, `k` ن and `K` ڼ, `o` خ and `O` ځ,
`p` ح and `P` څ, `f` ب and `F` پ, `d` ی and `D` ي. Pashto's others have
keys of their own: `m` ړ, `.` ږ, `'` ګ, `x` ې, `z` ۍ. The number row
types ۱ to ۰.

`B` (Shift and the ذ key) types the zero-width non-joiner, which keeps
two letters of a word apart without a space.

It types in every window, right to left, and its letters join in
terminal windows, the Text Editor and the taskbar as in Firefox, with
their rings and dots. [Dictation](speech.html) takes Pashto too.
Lepton's own menus and messages are in English.

## Russian and Ukrainian

    keyboard add ru uk

Russian (`ru`, Русский) and Ukrainian (`uk`, Українська) are the standard
ЙЦУКЕН layouts, as printed on keyboards and as on Windows and other Linux
desktops. In Russian ё is the key left of `1`. In Ukrainian that key is
the apostrophe, і is on `s`, ї on `]`, є on `'` and ґ on `\`. Full stop
and comma are the key left of the right Shift, plain and with Shift. Caps
Lock types capitals.

[Dictation](speech.html) takes both, and `say` reads both aloud.

## Right to left

Terminal windows draw Hebrew and Arabic (Persian, Urdu and Pashto too)
right to left, in the shell, in `le`, in `tmux` and in what programs print:

- A row of the terminal starts at the left, as always, and the Hebrew in
  it is turned round in place: `echo` stays where it is and the words
  after it read from right to left. Numbers and English inside them run
  left to right, and brackets face the right way.
- Arabic letters join, each in its own column. A zero-width non-joiner
  between two keeps them apart, as in Persian's می‌خواهم.
- The words of a table, or of `ls`'s columns, stay in their columns.
- The text itself is in the order you typed it: in files, when you
  select and copy, and to every program. The cursor, a click and a
  selection are where the text is, so selecting a Hebrew word goes from
  right to left. In the shell, ← and → go back and on through the text.

In `le`, a line of prose that begins with a Hebrew or Arabic letter
starts at the right edge (see [the editor](editor.html#hebrew-and-arabic)).

A program that turns the text round itself can say so, as in other
terminals that do this (`ESC [ 8 l`; `ESC [ 8 $ p` asks).

## Commands in `le`, whatever the layout

In normal, visual and visual block mode, `le`'s commands are the keys
where they are on a US keyboard, so you don't have to switch back to
English to use them: with Hebrew, the `i` key types ן, and ן inserts. It
works with every source above, Korean and Japanese included. See
[the editor](editor.html#other-keyboards).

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
taskbar shows `A`. Press it again for Hangul.

## Japanese

Japanese types romaji, as Japanese input methods do: the kana show
underlined as you type (`nihongo` is にほんご), and **Space** converts
them to kanji (日本語). Return enters the text.

    keyboard add ja

The first time, `keyboard add ja` (or picking 日本語 in the taskbar's
menu) downloads the dictionary conversion uses: SKK-JISYO.L, the SKK
project's large dictionary (about 10 MB; GPL), kept in Lepton's state
directory. Until it is there (offline, say) Japanese types kana, and
Space offers hiragana or katakana.

| Keys | Kana | Space |
|---|---|---|
| `nihongo` | にほんご | 日本語 |
| `kanji` | かんじ | 漢字 |
| `watashihagakuseidesu` | わたしはがくせいです | 私は学生です |
| `toukyouniikimasu` | とうきょうにいきます | 東京に行きます |

Romaji as usual: `shi` or `si` し, `chi` or `ti` ち, `tsu` or `tu` つ,
`fu` ふ, `ja` じゃ, `kya` きゃ; a doubled consonant is っ (`kitte` きって);
`n` before a consonant is ん (`kanji`), and `nn` or `n'` ん before a
vowel or `y` (`konnnichiha` こんにちは, `kin'en` きんえん); `xa` or `la`
small ぁ, `xtu` っ. `-` is ー, `.` 。, `,` 、, `[` and `]` 「」, `/` ・.

**Converting.** Space splits the reading into words and converts each,
leaving particles and endings in kana (は, を, です, ます), the word
being changed highlighted. Then:

| Key | Does |
|---|---|
| Space or ↓ | the word's next candidate; the second time, the list of them, under the text cursor |
| Shift+Space or ↑ | the candidate before |
| 1 to 9 | the candidate with that number in the list |
| ← → | the word before or after |
| Shift+← Shift+→ | the word one kana shorter or longer (the rest is split again) |
| F7, F6 | the word in katakana, in hiragana |
| Return | enters it all |
| Backspace or Esc | back to the kana |

Typing on enters what is converted and starts anew. The words you
choose are remembered and come first next time.

Before converting: Return enters the kana as they are, Backspace takes
back a letter, Esc throws the reading away, F7 makes it katakana
(`konpyu-ta-` F7 is コンピューター).

To type English without leaving Japanese, press **Right Alt** or
**Shift+Space** (the taskbar shows `A`; again for Japanese), or on a
Japanese keyboard **英数** (Eisū) for English and **かな** (Kana) for
Japanese, as on a Mac; 半角/全角 switches too.

## Where they compose

Korean and Japanese compose in programs that take composed text:
Firefox and other GTK programs, through Wayland's text-input protocol,
and Lepton's terminal windows, so the shell, `le` and every program in a
terminal get Hangul, kana and kanji. A terminal window shows what is
being composed at its cursor, on a lighter background (the word being
converted reversed), and the Japanese candidates open under it; the
program gets the text when it is entered. Shortcuts (Ctrl+C, Ctrl+X in
`le`) go on to the program as always: what was composed is entered
first. To show Korean and Japanese pages, Firefox comes with the fonts
(see [Apps](apps.html)).

## In Lepton's own windows

The layouts type in terminal windows too: the shell and `le` get the
characters. Terminal windows, title bars and the taskbar draw with the
built-in Terminus font, and with GNU Unifont's glyphs for what Terminus
lacks: Chinese, Japanese and Korean, Thai, Devanagari, Hebrew, Arabic
and the rest of Unicode's first 65,536 characters. They are bitmaps,
one glyph per character. Hebrew and Arabic run right to left and Arabic
letters join, in terminal windows, the taskbar and its menus. Indian and
Burmese scripts and Khmer, whose letters combine, are simpler than in
Firefox: a terminal window draws each letter narrow enough for one
column, its signs over it, and the taskbar puts vowel signs written
first before their letter.

Chinese, Japanese and Korean characters take two columns, as in other
terminals: the shell's line editor, `le`, `ls` and terminal windows
count them so, and so do terminals you reach Lepton from over SSH.

## Not yet

- Chinese input, which needs converting from pinyin with a dictionary.
- Layouts' AltGr (third level) characters and dead keys (the accents
  above work in every layout).
- Layouts on the text console (outside the desktop).
