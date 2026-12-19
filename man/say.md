## DESCRIPTION

Speak text aloud: the words given, a file (`-f`), standard input when
nothing else is given (a pipe, or what you type until Ctrl+D), or the
clipboard (`-c`). The voice is espeak-ng, the `speech` app (`sudo app
install speech`; `say` offers to install it). The sound goes where
Lepton's other sounds go, at the system's volume.

The language is the text's own when its script names it (Hangul is
Korean, kana Japanese, Thai, Devanagari Hindi, Arabic, Hebrew; Arabic
script with Pashto's own letters is Pashto, Cyrillic is Russian or, with
і, ї, є or ґ, Ukrainian...), else
the input source's in use (`keyboard`), else English. Long text is read
a sentence or so at a time: the first is heard at once, and Ctrl+C stops
it within a sentence.

## OPTIONS

- `-v LANG` (`--voice`): the language: one of `say --voices` (the input
  sources' languages: `en`, `ko`, `ja`, `th`, `hi`, `bn`, `ta`, `my`,
  `ar`, `he`, `vi`, `ru`, `uk`), or another of espeak-ng's voices (`fr`, `de`,
  `es`, `en-gb`...). There is no Khmer, Lao or Pashto
  voice: `say` says so and stops.
- `-r WPM` (`--rate`): words a minute, 80 to 500 (175 is the usual).
- `-f FILE` (`--input-file`): read FILE (`-`: standard input).
- `-c` (`--clipboard`): read the clipboard.
- `-o FILE.wav` (`--output-file`): write the speech to a WAV file
  instead of playing it.
- `--voices`: the languages, and which have a voice.
- `--stop`: silence what the desktop is saying (as Ctrl does).

## EXAMPLES

    say Hello there
    say -f notes.txt
    ls | say
    say -c
    say -v ko 안녕하세요
    say -r 260 -f chapter.txt
    say -o hello.wav Hello

## EXIT STATUS

0 when it was said, 1 when it couldn't be (no voice for the language,
the speech app missing), 2 for a wrong option.

## SEE ALSO

dictate(1), play(1), volume(1)
