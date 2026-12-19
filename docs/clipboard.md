---
title: The clipboard
order: 7
section: shell
summary: One clipboard for the shell, tmux, the editor and Firefox, shared with your Mac in UTM.
---

# The clipboard

Lepton has one clipboard. `pbcopy` and `pbpaste` (also `xclip`, `xsel`,
`wl-copy` and `wl-paste`), tmux's copy mode, the editor and the programs
on the [desktop](desktop.html) share it.

```sh
echo hello | pbcopy
pbpaste > note.txt
```

| Where | Copy | Paste |
|---|---|---|
| the shell | `pbcopy` | `pbpaste` |
| a [terminal window](terminal-windows.html) | drag over text, or Ctrl+Shift+C | Ctrl+Shift+V |
| Firefox | Ctrl+C | Ctrl+V |
| [tmux](tmux.html) | copy mode, `y` | `C-t ]` |
| [the editor](editor.html) | `y` | `p` |

Only text is shared. Anything else a program copies goes only to other
programs on the desktop.

## With your Mac, in UTM

{#sharing-it-with-your-mac-utm}In UTM, Lepton's clipboard and your Mac's are one: copy on the Mac and
paste in Lepton, or the other way round. A public key copied on the Mac
goes straight in:

```sh
pbpaste >> ~/.ssh/authorized_keys
```

This is UTM's **Clipboard Sharing** (VM settings → **Sharing**), on by
default. If `pbpaste` has nothing after you copy on the Mac, check that
setting and restart the VM.

Over SSH or a serial console, what you copy in Lepton also reaches your
computer's clipboard, if its terminal supports OSC 52.

<!-- commands: pbcopy pbpaste -->
