---
title: Your dotfiles, applied
order: 5
section: start
summary: How Lepton reads Spacemacs, tmux, zsh, starship and git configuration.
---

# Your dotfiles, applied

Lepton is configured by a dotfiles repository. Each program reads its
native file:

| File | Read by | What it gives you |
|---|---|---|
| `~/.spacemacs`, `~/.spacemacs.d/*.el` | `le` | key bindings, settings, theme ([editor](editor.html)) |
| `~/.tmux.conf`, `~/.tmux.linux.conf` | `tmux` | prefix, key tables, options ([tmux](tmux.html)) |
| `~/.zshrc` | `lsh` | aliases, exports, options ([shell](shell.html#your-zshrc)) |
| `~/.config/starship.toml` | `lsh` | the prompt ([shell](shell.html#the-prompt)) |
| `~/.gitconfig` | `git` | identity, aliases, settings ([git](git.html)) |
| `~/.iex.exs` | `iex` | your IEx helpers ([Elixir](elixir.html)) |

`keys` (or `keys editor|tmux|git|shell`) prints what was loaded. What
Lepton reads but can't apply shows there as "not supported". The
[key bindings page](keybindings.html) is made from the same output.

The published ISO is built with
[Daniel Jaouen's dotfiles](https://github.com/danieljaouen/dotfiles). To
build one with yours, use `mix lepton.iso --dotfiles PATH`.
