---
title: Typing Korean and Japanese
order: 7
section: desktop
summary: Compose Hangul, and type romaji into kana and kanji, in Firefox and terminal windows.
---

# Typing Korean and Japanese

Add them as [input sources](keyboard.html#input-sources) and switch with
**Super+Space**:

```sh
keyboard add ko ja
```

They work in Firefox, other GTK programs, and terminal windows. What you
are composing shows underlined, or on a lighter background, until it is
entered.

## Korean

Korean uses the 2-set layout printed on Korean keyboards: `r` is ㄱ, `k` is
ㅏ, and Shift gives the doubled consonants (`R` is ㄲ) and ㅒ ㅖ.

| Keys | Text |
|---|---|
| `gks` | 한 |
| `gksrnrdj` | 한국어 |
| `dkssudgktpdy` | 안녕하세요 |

Backspace takes back one letter of the syllable.

To type English for a moment, press the **Hangul** key, **Right Alt** or
**Shift+Space**. Press it again for Hangul.

## Japanese

Type romaji, and press **Space** to convert the kana to kanji. Return
enters the text. The first time, Lepton downloads the dictionary (about
10 MB).

| Keys | Kana | Space |
|---|---|---|
| `nihongo` | にほんご | 日本語 |
| `watashihagakuseidesu` | わたしはがくせいです | 私は学生です |
| `toukyouniikimasu` | とうきょうにいきます | 東京に行きます |

`nn` or `n'` is ん before a vowel, `xa` is small ぁ, `-` is ー, `[` and `]`
are 「」, and `/` is ・.

While converting, the word being changed is highlighted:

| Key | What it does |
|---|---|
| Space, ↓ | the next candidate; the second time, a list |
| Shift+Space, ↑ | the candidate before |
| 1 to 9 | the candidate with that number |
| ←, → | the word before, after |
| Shift+←, Shift+→ | make the word shorter, longer |
| F7, F6 | katakana, hiragana |
| Return | enter it all |
| Backspace, Esc | back to the kana |

The words you choose come first the next time.

Before converting, Return enters the kana as they are, F7 makes them
katakana, and Esc throws them away.

To type English for a moment, press **Right Alt** or **Shift+Space**. On a
Japanese keyboard, use **英数** and **かな**, or 半角/全角.
