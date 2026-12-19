---
title: Terminal windows
order: 2
section: desktop
summary: Copy and paste, text size and the mouse in the desktop's terminal windows.
---

# Terminal windows

Alt+Return, or **Terminal** on the classic desktop, opens a window with
your [shell](shell.html). Everything that works on the console works here.

| Key or action | What it does |
|---|---|
| drag, double-click | select text, a word, and copy it |
| Ctrl+Shift+C, Ctrl+Shift+V | copy the selection again, paste |
| Shift+drag | select in a program that uses the mouse, such as `le` |
| Ctrl+=, Ctrl+-, Ctrl+0 | bigger text, smaller, the usual size |
| Shift+Return | a new line in the command, without running it |

Pasted lines wait for Return before they run.

Closing a window ends its shell and what runs in it. Apps such as Firefox
keep running. To keep a session, use [tmux](tmux.html).

From a shell, inside or outside the desktop:

```sh
photon term                 # open another terminal window
photon term le notes.txt    # ... running a command
```
