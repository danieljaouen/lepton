---
title: History expansion and patterns
order: 2
section: shell
summary: Bring back earlier commands with !, match file names with *, ? and [...], and make several words with braces.
---

# History expansion and patterns

## Earlier commands: !

`!` brings back an earlier command, or words from it, as in bash and zsh.
The command is shown before it runs.

```sh
sudo !!                  # the last command again, with sudo
vi !$                    # the last command's last word
cd !$:h                  # its folder (after vi ~/notes/todo.txt: cd ~/notes)
^notes^todo^             # the last command with "notes" replaced by "todo"
!!:gs/old/new/           # ... every "old" replaced
!!:gs/old/new/:p         # show that, without running it
!git                     # the last command starting with git
!?main.ex?               # the last command containing main.ex
!42                      # command 42, as history numbers them
```

A reference has up to three parts, with `:` between them:

| Event | Which command |
|---|---|
| `!!` | the last |
| `!N`, `!-N` | command N, the Nth before this one |
| `!STR`, `!?STR?` | the last that starts with STR, that contains it |
| `!#` | this line so far |

| Word | Which words of it |
|---|---|
| `0`, `N` | the command, the Nth argument |
| `^`, `$` | the first argument, the last |
| `*`, `X-Y`, `X*` | all arguments, a range, from X on |
| `%` | the word `!?STR?` found |

| Modifier | What it does |
|---|---|
| `h`, `t` | the folder part, the file name |
| `r`, `e` | without the extension, the extension alone |
| `s/OLD/NEW/`, `gs/OLD/NEW/` | replace the first OLD, every OLD |
| `&`, `g&` | the last replacement again |
| `u`, `l` | upper case, lower case |
| `q`, `x` | quote it, quote each word |
| `p` | print it without running it |

The `:` can be left out before `^ $ * %`. Nothing is expanded inside
single quotes, after a backslash (`\!`), or where `!` is followed by a
space, `=` or `(`.

## Matching file names

Unquoted `*`, `?` and `[...]` match file names. The word becomes the names
it matches, sorted:

```sh
ls *.jpg             # every .jpg here
cat notes-?.txt      # notes-1.txt, notes-a.txt, ...
ls [a-c]*            # names starting with a, b or c; [!a-c]*: not
ls [[:upper:]]*      # POSIX classes: [:alpha:], [:digit:], ...
ls **/*.ex           # in this folder and every one below
ls */                # just the folders
```

- `*` and `?` don't match a leading dot; `.*` matches dot files.
- In quotes (`"*".txt`) or after a backslash, the characters are
  themselves.
- A pattern that matches nothing is left as it is.
- A variable's value isn't a pattern: with `p='*.md'`, `echo $p` prints
  `*.md`.
- `~` at the start of a word is your home folder. Elsewhere it is just a
  `~`, as in `git reset HEAD~1`.

## Braces

Braces make several words from one, before names are matched: `{a,b,c}`,
`{1..10}`, `{01..10}`, `{a..z}`, `{10..0..2}` (with a step), and nested or
side by side.

```sh
mkdir -p project/{src,test,docs}
cp report.txt{,.bak}     # cp report.txt report.txt.bak
echo photo-{1..3}.jpg    # photo-1.jpg photo-2.jpg photo-3.jpg
```
