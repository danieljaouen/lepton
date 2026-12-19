---
title: Reading aloud
order: 11
section: desktop
summary: Hear text, files and web pages read aloud, and use the desktop without seeing the screen.
---

# Reading aloud

`say` speaks text. It comes with [dictation](speech.html)
(`sudo dictate setup`).

```sh
say Hello there
say -f notes.txt
fortune | say
say -c                     # the clipboard
say -v ko 안녕하세요         # in Korean
say -r 260 -f chapter.txt  # faster (175 words a minute is the usual)
say -o hello.wav Hello     # into a sound file
```

It finds the language from the script, or from your
[input source](keyboard.html). `-v` chooses one, and `say --voices` lists
them. There is no voice for Khmer, Lao or Pashto. C-c stops it.

On the desktop, with dictation on, say "read page", "read selection" or
"read clipboard". Say "reader view" first, to hear a web page's article
alone.

## Without seeing the screen

With the keyboard and your voice, you can use the desktop and Firefox:

1. Log in, start the desktop with `classic`, and press Super+H:
   "Dictation on".
2. "Open Firefox". Each window's title is said as you go to it. "Search
   for the news", then "click *words*" follows the link with those words.
3. "Reader view", then "read page", for an article. "Go back" returns.
4. In a terminal, what you dictate is typed at the prompt, and "press
   enter" runs it. Add `| say` to a command to hear its output.

Lepton isn't a screen reader: it doesn't describe buttons and menus, or
say where you are in a page.

<!-- commands: say -->
