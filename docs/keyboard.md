---
title: Languages and keyboards
order: 6
section: desktop
summary: Type Greek, Hebrew, Arabic, Russian, Ukrainian, Thai, Hindi and other languages, and switch between keyboards.
---

# Languages and keyboards

For accented letters (é ü ñ), you don't need another keyboard: see
[Typing accents](accents.html). For Korean and Japanese, see
[their own page](korean-japanese.html).

## Input sources

The desktop types US English until you add others. Click the **keyboard**
beside the taskbar's clock and choose one, or:

```sh
keyboard add ru uk
keyboard                # yours, with a * at the one in use
```

**Super+Space** moves to the next one. The choice is kept.
[Dictation](speech.html) follows it.

| ID | Language | ID | Language |
|---|---|---|---|
| `us` | English (US) | `ar` | Arabic |
| `ko` | [Korean](korean-japanese.html#korean) | `ps` | Pashto |
| `ja` | [Japanese](korean-japanese.html#japanese) | `he` | Hebrew |
| `th` | Thai (Kedmanee) | `vi` | Vietnamese |
| `hi` | Hindi (InScript) | `ru` | Russian |
| `bn` | Bengali | `uk` | Ukrainian |
| `ta` | Tamil (InScript) | `km` | Khmer |
| `lo` | Lao | `my` | Burmese |
| `el` | [Greek](#greek) | | |

They are the standard layouts of Linux desktops. You can have up to three
besides English, Korean and Japanese. Shortcuts such as Ctrl+C stay where
they are on a US keyboard, and so do the commands in
[`le`](editor.html#other-keyboard-layouts).

## Where the letters are

- **Hebrew**: the standard Israeli layout (`t` is א, `c` is ב).
- **Russian and Ukrainian**: ЙЦУКЕН, as on Windows. Russian ё is left of
  `1`. In Ukrainian, і is on `s`, ї on `]`, є on `'` and ґ on `\`.
- **Greek** {#greek}: the standard Greek layout (`a` is α, `w` is ς, `q`
  is ;, the Greek question mark). The key right of `l` (`;` on a US
  keyboard) is the tonos: press it, then the vowel (`; a` → ά, `; A` → Ά).
  With Shift it is the dialytika (`: i` → ϊ); both, in either order, then
  ι or υ give ΐ and ΰ. The key again, or Space, types the mark itself.
  In [`le`](editor.html#other-keyboard-layouts)'s normal and visual mode the
  key is `;` and `:`, as on a US keyboard.
- **Pashto**: Afghanistan's standard layout. Letters of one shape share a
  key, the second with Shift: `a` ش and `A` ښ, `j` ت and `J` ټ, `n` د and
  `N` ډ, `k` ن and `K` ڼ, `o` خ and `O` ځ, `p` ح and `P` څ. Others: `m` ړ,
  `.` ږ, `'` ګ, `x` ې, `z` ۍ. `B` types the zero-width non-joiner.

## Right to left

Hebrew, Arabic, Persian, Urdu and Pashto run right to left in terminal
windows, in the shell, `le`, `tmux` and what programs print, and Arabic
letters join. Each row still starts at the left, with the Hebrew or Arabic
turned round in place. In `le`, a line of prose that begins with such a
letter [starts at the right](editor.html#hebrew-and-arabic).

Files hold the text in the order you typed it, and copying gives it back
that way.

## Not yet

- Chinese input.
- Characters typed with AltGr.
- Layouts on the text console, outside the desktop.
- Full shaping of Indian, Burmese and Khmer scripts in terminal windows.
  Firefox has it.

<!-- commands: keyboard -->

## See also

- [Settings](settings.html): Caps Lock, Alt and Cmd, the pointer and
  scrolling {#settings}{#alt-and-super-cmd-swapped}
