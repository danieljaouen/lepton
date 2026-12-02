---
title: The multiplexer (tmux)
order: 4
section: shell
summary: tmux sessions, windows and panes, driven by your ~/.tmux.conf.
---

# The multiplexer: tmux

`tmux` interprets your `~/.tmux.conf`:

- `set -g prefix C-t` (your prefix) and every `bind` / `unbind`,
  including `-r` (repeat), `-n` (root table) and `-T copy-mode-vi`;
- `\;` command chains;
- `mode-keys vi`, `history-limit 100000`, `monitor-activity` and
  `set-titles`;
- `if-shell "uname | grep -q Linux" "source-file ~/.tmux.linux.conf"`.
  The test runs in `lsh`, so the Linux branch is taken and `Y` in copy
  mode pipes to `xclip`.

Your zoom hack (`+`/`-`, built on `new-window -d -n tmux-zoom` and
cross-window `swap-pane`) works as written. `@themepack
powerline/default/cyan` sets the status line colours. TPM isn't run:
what tmux-resurrect and tmux-continuum do is built in (below).

## The status line

With nothing set, the status line looks as tmux-themepack's powerline
theme does: the session and the windows on the left; on the right the
battery's charge (on a laptop), the time, the date and the host.

Your own `status-left` and `status-right` replace it, as in tmux, with
`status-style` (or `status-bg` and `status-fg`), `status-left-length`
and `status-right-length`, `window-status-format`,
`window-status-current-format`, their styles and
`window-status-separator`. In them:

- `#S`, `#W`, `#I`, `#P`, `#H`, `#h`, `#T`, `#F` (and `##` for a `#`);
- `#{session_name}`, `#{window_name}`, `#{window_index}`,
  `#{pane_index}`, `#{host}`, `#{host_short}`, `#{pane_title}`,
  `#{window_flags}`, `#{client_prefix}` and `#{battery_percentage}`;
  `#{?client_prefix,PREFIX,}` (one or the other), `#{=21:pane_title}`
  (the first 21 characters);
- `#(command)`: the first line it prints, run by `lsh` as you every
  `status-interval` seconds (15 unless set): `#(battery -s)`, say;
- `#[fg=colour235,bg=colour252,bold]`: colours (names, `colour0` to
  `colour255`, `#rrggbb`, `default`) and `bold`, `dim`, `underscore`,
  `italics`, `reverse`, `none`;
- `%H:%M` and the rest of `strftime`.

For example:

    set -g status-style "bg=colour235,fg=colour250"
    set -g status-left "#[fg=colour148,bold] #S #[default]"
    set -g status-right "#{battery_percentage} #[fg=colour136]%H:%M %d-%b-%y"

## Sessions

Sessions keep running after you detach with `prefix d`. Reattach with
`tmux attach` (or `tmux attach -t NAME`); `tmux ls` lists them.

`kill-pane` ends the pane's shell and everything running in it,
background jobs too; `kill-session` does that for every pane.

Inside a session, `tmux` won't start another one in the same terminal
("sessions should be nested with care"), as tmux won't. To nest one on
purpose, run `TMUX= tmux` (or `unset TMUX` first); `tmux new -d` (in the
background) is always allowed. With the same prefix at both levels,
press it twice for the inner session (`C-t C-t c`), when your
`~/.tmux.conf` binds the prefix to `send-prefix`.

## Sessions come back after a reboot

What tmux-resurrect and tmux-continuum do, Lepton's tmux does by itself.
Each session saves itself in `~/.local/share/tmux/resurrect/` (one
`NAME.json` per session) when its windows or panes change, every minute
when something else did, and at `poweroff` and `reboot`. After a reboot
(or a crash), the next `tmux` command brings the sessions back:

- `tmux` attaches to the session you used last (it starts a new one only
  when there was nothing to bring back); `tmux attach` does the same, and
  `tmux ls` lists them;
- each comes back with its windows (names, numbers, the active one), its
  panes in the same layout, and each pane's shell in the folder it was in;
- each pane shows what it showed (its last 2000 lines), with a new prompt
  below. `set -g @resurrect-capture-pane-contents 'off'` leaves that out;
- a pane whose shell was running `le`, `vi`, `vim`, `emacs`, `man`,
  `less`, `more`, `tail`, `top`, `htop`, `irc`, `irssi`, `weechat` or
  `mutt` runs it again, as tmux-resurrect does (quit it and you're at its
  shell). `set -g @resurrect-processes 'ssh psql'` adds programs,
  `':all:'` runs whatever was running and `'false'` none. A pane started
  with a command (`tmux new 'le notes.org'`) runs its command again.

Ending a session on purpose (`exit` in its last pane, `kill-session`,
`kill-server`) forgets it. `set -g @continuum-restore 'off'` stops the
automatic restore; then `prefix C-r` (or `tmux resurrect restore`)
brings the sessions back when you want them. `prefix C-s` (or `tmux
resurrect save`) saves at once, and `tmux resurrect ls` lists what's
saved.

## Copy mode

`prefix [` enters vi copy mode: move with the vi keys (`{` and `}` by
paragraph, to the blank line before or after), `v` starts a
selection and `y` copies it to the clipboard shared with the editor,
`pbcopy` and `pbpaste` (and with your computer's clipboard over OSC 52).

## The mouse

With `set -g mouse on` (as in your tmux.conf), a click selects the pane
under it, and programs that ask for the mouse, such as `le`, get clicks,
drags and the wheel in their pane. In the status line, a click on a
window's name (`0:zsh`, `1:notes*` ...) switches to that window, and the
wheel there goes to the next or previous one: open a window with
`prefix c`, name it with `prefix ,`, and click the other to go back.

## Moving between the editor and panes

With the Spacemacs **tmux layer** enabled, `C-h/j/k/l` in `le` moves
between editor windows and, at an edge, on to the neighbouring tmux pane.

Every binding loaded from your configuration is on the
[key bindings page](keybindings.html#tmux).

<!-- commands: tmux -->
