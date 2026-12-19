---
title: Internet radio
order: 5
section: apps
summary: Play internet radio stations, and find new ones among 50,000.
---

# Internet radio

`radio`, or **Radio** on the desktop, shows your stations. It needs
FFmpeg, and offers to install it the first time.

| Key | What it does |
|---|---|
| Enter | play the station |
| Space | stop, and play again |
| `/` | search about 50,000 stations, by name or genre |
| Tab | switch between your stations and the ones found |
| `a`, `d` | add it to yours, remove it |

The song playing shows at the bottom. If a stream drops, `radio` opens it
again.

From the shell:

```sh
radio groove                  # play one of yours
radio search ambient
radio add "Groove Salad" https://ice2.somafm.com/groovesalad-128-mp3
radio rm "Groove Salad"
radio list
```

Your stations are in `~/.config/lepton/radio`. The search uses
[Radio Browser](https://www.radio-browser.info)'s directory.

<!-- commands: radio -->
