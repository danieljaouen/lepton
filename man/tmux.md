## DESCRIPTION

A terminal multiplexer: several shells in windows and panes on one
terminal, in sessions that keep running when you detach. It reads your
`~/.tmux.conf` (the prefix key, `bind` and `unbind`, options, `\;`
chains, `if-shell` and `source-file`) on top of tmux's defaults, where
the prefix is `C-b`.

With no arguments, start a new session; after a reboot, bring back the
saved sessions and attach to the one used last (see SESSIONS AFTER A
REBOOT).

## COMMANDS

- `new [-s NAME] [-n WINDOW] [-d] [COMMAND]`: start a session (detached
  with `-d`) running COMMAND or your shell.
- `attach [-t NAME]`, `a`: attach to session NAME (the newest by
  default).
- `ls`: list the sessions.
- `kill-session -t NAME`: end a session and everything running in it.
- `kill-server`: end every session.
- `list-keys`: list the key bindings.
- `source-file FILE`: read FILE's commands into the running sessions.
- `resurrect save`: save your sessions now (`prefix C-s`).
- `resurrect restore`: bring back saved sessions that aren't running
  (`prefix C-r`).
- `resurrect ls`, `resurrect`: list the saved sessions.

## SESSIONS AFTER A REBOOT

Sessions save themselves (windows, layouts, each pane's folder, what it
showed, and the program its shell ran when it's `le`, `vi`, `man`,
`less`, `top` and the like) when they change, every minute, and at
`poweroff` and `reboot`, as tmux-resurrect and tmux-continuum would.
After a reboot the next tmux command brings them back, and `tmux` with
no arguments attaches to the one you used last. Ending a session (its
last shell exits, `kill-session`, `kill-server`) forgets it.

Options in `~/.tmux.conf`: `set -g @continuum-restore 'off'` (restore
only with `prefix C-r`), `set -g @resurrect-capture-pane-contents 'off'`
(leave out what panes showed), `set -g @resurrect-processes 'ssh psql'`
(more programs to run again; `':all:'` any, `'false'` none).

## KEYS

After the prefix: `d` detach, `c` new window, `n`/`p` next and previous
window, `0`-`9` select window, `%` and `"` split, arrow keys move
between panes, `x` kill pane, `z` zoom, `[` copy mode, `]` paste, `:`
command prompt, `?` list keys, `C-s` save the
sessions, `C-r` restore them. Your `~/.tmux.conf` may change any of
these; `keys tmux` shows the result.

In copy mode (vi keys with `mode-keys vi`), the motions are vi's: `w`
`b` `e` by words and `W` `B` `E` by blank-separated WORDS (across
lines), `f` `F` `t` `T` to a character (`;` `,` again), `%` the
matching bracket, `{` and `}` by paragraph, `0` `^` `$`, `g` `G`, `H`
`M` `L`, `C-u` `C-d` `C-b` `C-f`, `C-e` `C-y`, and a count first
repeats one (`3w`). `v` or `Space` starts a selection (`V` whole
lines, `o` its other end) and `y` or `Enter` copies it to the clipboard
shared with the editor and `pbcopy`; `D` copies to the line's end.
With `mouse on`, over a pane whose program doesn't take the mouse, the
wheel scrolls back in copy mode (leaving it at the bottom), a click
enters copy mode at that spot, and a drag selects and copies.

Closing a pane (`kill-pane`) ends its shell and everything started in
it.

Inside a session (`$TMUX` set), a new session in the same terminal is
refused, as in tmux; `TMUX= tmux` (or `unset TMUX`) nests one anyway,
and `tmux new -d` is always allowed.

With `set -g mouse on`, a click selects the pane under it, and programs
that ask for the mouse (`le`) get clicks, drags and the wheel in their
pane. A click on a window's name in the status line selects that
window; the wheel over the status line goes to the next or previous one.

The status line follows `status-left`, `status-right`, `status-style`,
the window formats and their lengths when `~/.tmux.conf` sets them,
with tmux's `#S`, `#{...}`, `#(command)` (every `status-interval`
seconds), `#[style]` and `strftime` codes; `#{battery_percentage}` is
the battery's charge. Otherwise it looks as tmux-themepack's powerline
theme, with the battery's charge on the right on a laptop.

## FILES

- `~/.tmux.conf`: configuration.
- `~/.local/share/tmux/resurrect/NAME.json`: session NAME, saved.

## SEE ALSO

keys(1), le(1), lsh(1), https://trylepton.app/docs/tmux.html
