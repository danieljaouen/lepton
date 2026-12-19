---
title: The multiplexer (tmux)
order: 4
section: shell
summary: tmux sessions, windows and panes, driven by your ~/.tmux.conf, that come back after a reboot.
---

# The multiplexer: tmux

`tmux` splits a terminal into windows and panes, and keeps them running
when you leave. It reads your `~/.tmux.conf`. With Lepton's
[dotfiles](dotfiles.html) the prefix is `C-t`:

| Keys | What they do |
|---|---|
| `C-t c`, `C-t n`, `C-t ,` | a new window, the next one, rename it |
| `C-t v`, `C-t s` | split the pane side by side, or top and bottom |
| `C-h` `C-j` `C-k` `C-l` | move between panes, and [le](editor.html)'s windows |
| `C-t [` | [copy mode](#copy-mode) |
| `C-t d` | detach |

The [key bindings page](keybindings.html#tmux) has the rest.

## Sessions

```sh
tmux                 # start, or go back to the session you used last
tmux ls              # list them
tmux attach -t NAME  # go back to one
tmux kill-session    # end one, and everything running in it
```

To run a session inside another on purpose, use `TMUX= tmux`. Press the
prefix twice for the inner one.

## Sessions come back after a reboot

Lepton's tmux does by itself what tmux-resurrect and tmux-continuum do.
After a reboot or a crash, the next `tmux` brings your sessions back: their
windows and layout, each pane's folder, and what it showed.

Panes that ran `le`, `vi`, `vim`, `emacs`, `man`, `less`, `more`, `tail`,
`top`, `htop`, `irc`, `irssi`, `weechat` or `mutt` run them again, and so
do panes you started with a command. Ending a session on purpose forgets
it.

| In `~/.tmux.conf` | Effect |
|---|---|
| `set -g @resurrect-processes 'ssh psql'` | run these again too (`':all:'`: everything; `'false'`: nothing) |
| `set -g @resurrect-capture-pane-contents 'off'` | don't bring back what panes showed |
| `set -g @continuum-restore 'off'` | restore only when you ask, with `C-t C-r` |

`C-t C-s` saves at once, and `tmux resurrect ls` lists what is saved.

## Copy mode

`C-t [` enters copy mode. Move with the vi keys, press `v` to start a
selection, and `y` to copy it to the [clipboard](clipboard.html).

| Keys | Move |
|---|---|
| `h` `j` `k` `l` | a character or line |
| `w` `b` `e`, `W` `B` `E` | by words, by words between blanks |
| `0` `^` `$` | the line's start, first non-blank, end |
| `f` `F` `t` `T`, then `;` `,` | to a character on the line, and again |
| `%`, `{` `}` | the matching bracket, the paragraph before or after |
| `g` `G`, `H` `M` `L` | top or bottom of the history, of the view |
| `C-u` `C-d`, `C-b` `C-f` | half a page, a page |
| `/` `?`, `n` `N` | search, again |

A count repeats a motion (`3w`). `V` selects whole lines, `o` goes to the
selection's other end, and `D` copies to the line's end.

## The mouse

With `set -g mouse on`, a click selects a pane or, in the status line, a
window. The wheel scrolls back through a pane's history, and a drag copies
what you select. Programs that use the mouse, such as `le`, get it
instead; hold Shift to select text there.

## The status line

Without settings of your own, it looks like tmux-themepack's powerline
theme, with the battery's charge, the time, the date and the host.
`status-left`, `status-right` and the `window-status` options change it,
as in tmux:

```
set -g status-style "bg=colour235,fg=colour250"
set -g status-left "#[fg=colour148,bold] #S #[default]"
set -g status-right "#{battery_percentage} #[fg=colour136]%H:%M %d-%b-%y"
```

They take tmux's short forms (`#S`, `#W`, `#H`), `#{...}` names,
`#(command)`, `#[style]` and the time (`%H:%M`). `man tmux` lists them.

tmux plugins (TPM) aren't run.

<!-- commands: tmux -->
