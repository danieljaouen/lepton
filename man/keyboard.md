## DESCRIPTION

Choose the input sources you type with on the desktop (Photon): keyboard
layouts, Korean and Japanese. With more than one, Super+Space moves to
the next one. The classic taskbar's keyboard, beside the clock, shows
the one in use (EN, あ, 한, HE, TH, ...); a click on it opens a menu of
every source, each by its name in its own language (English, 日本語,
עברית, 한국어, ...): pick one to type with it (one that isn't yours is
added). The setting is the system's and is kept across reboots.

The sources:

- `us`: English (US), always the first XKB group, so shortcuts such as
  Ctrl+C keep their keys in every layout.
- `ko`: Korean, the standard 2-set (Dubeolsik) keyboard. Letters compose
  into Hangul syllables as you type, shown underlined until each one is
  done; Backspace takes back one jamo. The Hangul key, Right Alt (a
  Korean keyboard's 한/영 key) or Shift+Space switch between Hangul and
  English (the taskbar shows `A`).
- `ja`: Japanese. Romaji type kana, shown underlined (`nihongo`
  にほんご); Space converts them to kanji (日本語), split into words, and
  again shows the next candidate and their list (1 to 9 picks one, ←
  and → move between words, Shift+← and Shift+→ resize one, F7
  katakana, F6 hiragana); Return enters the text, Backspace or Esc goes
  back to the kana. Choices are remembered. Right Alt, Shift+Space,
  半角/全角, or a Japanese keyboard's 英数 and かな keys switch between
  Japanese and English. Adding it downloads the dictionary conversion
  uses (SKK-JISYO.L, about 10 MB; without it, kana only).
- `th` Thai, `hi` Hindi (InScript), `bn` Bengali, `ta` Tamil (InScript),
  `km` Khmer, `lo` Lao, `my` Burmese, `ar` Arabic, `ps` Pashto, `he`
  Hebrew, `vi` Vietnamese, `ru` Russian, `uk` Ukrainian, `el` Greek: the layouts of xkeyboard-config, as on other Linux
  desktops. At most three besides English (Korean and Japanese don't
  count).

Korean and Japanese compose in programs that take composed text
(Firefox and other GTK programs, through Wayland's text-input
protocol) and in Lepton's terminal windows, which show what is being
composed at the cursor (so the shell and `le` get Hangul, kana and
kanji). The other layouts type in every window, and terminal windows
show their text (Unifont's glyphs, where Terminus has none), Hebrew and
Arabic right to left. `le`'s commands are the same keys in every layout:
with Hebrew, ן is `i` in normal mode.

Greek's tonos key (where US has ;) is a dead key: it, then a vowel, types
ά; with Shift, the dialytika (ϊ); both give ΐ. It composes in terminal
windows and Firefox, whether or not the Alt accents are on. Where `le`
takes commands (normal and visual mode), the key is `;` and `:`.

Caps Lock can be another Ctrl (`keyboard caps ctrl`), on the desktop
and on the text console (the kernel's keymap, as `loadkeys` would set
it). Kept across reboots. In a VM or over SSH the key comes from the
other computer, so make it Ctrl there as well (on a Mac: System
Settings, Keyboard, Keyboard Shortcuts, Modifier Keys).

Alt and Super can trade places (`keyboard swap-alt on`), so a Mac's
Cmd, beside the space bar where a PC has Alt, is Alt and Option is
Super: on the desktop for Photon's shortcuts and every program. The
text console has no use for Super, so there the Super keys type as Alt
too. Kept across reboots.

Accents type everywhere, not only on the desktop (the text console,
terminal windows, SSH, tmux, Firefox): Alt and an accent key, then the
letter, as with Option on a Mac. Alt+e acute (Alt+e e: é), Alt+` grave,
Alt+i circumflex, Alt+u umlaut (ü), Alt+n tilde (ñ), Alt+h háček (č),
Alt+, cedilla or ogonek (ç ą), Alt+k ring (å), Alt+m macron (ā), Alt+g
breve (ă), Alt+z dot above (ż), Alt+= double acute (ő). Shift gives the
capital; Space, or the accent key again, the accent alone. One key: Alt+c
ç, Alt+s ß, Alt+l ł, Alt+o ø, Alt+' æ, Alt+q œ, Alt+$ €, Alt+# £, and more
(`keyboard accents`).

## COMMANDS

- `keyboard`: the input sources, with `*` at the one in use.
- `list`: every source there is, with its name in its own language
  (`+`: one of yours).
- `use ID`: switch to a source.
- `next`: switch to the next one (as Super+Space does).
- `add ID...`, `remove ID...`: add or remove sources (adding `ja`
  downloads its dictionary, once).
- `set ID...`: use exactly these sources.
- `accents`: the accent keys, and whether they are on.
- `accents on`, `accents off`: turn them on or off (off: the Alt keys go
  to programs as they are, for programs that use them). Kept across
  reboots.
- `caps`: what Caps Lock is.
- `caps ctrl`: make Caps Lock another Ctrl; `caps lock`: Caps Lock again.
- `swap-alt`: whether Alt and Super are swapped.
- `swap-alt on`: swap them (Cmd on a Mac is Alt); `swap-alt off`: as
  they were.

## EXAMPLES

    keyboard add ja he
    keyboard add ko
    keyboard set us ko th
    keyboard use ko
    keyboard add ps
    keyboard add ru uk
    keyboard list
    keyboard accents
    keyboard accents off
    keyboard caps ctrl
    keyboard swap-alt on

## SEE ALSO

photon(1), classic(1), firefox(1), https://trylepton.app/docs/accents.html, https://trylepton.app/docs/keyboard.html
