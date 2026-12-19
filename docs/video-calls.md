---
title: Video calls
order: 2
section: apps
summary: Meet, Teams, Jitsi and Zoom in Firefox, and sharing your screen.
---

# Video calls

Google Meet, Microsoft Teams, Jitsi and Zoom work in
[Firefox](firefox.html). Allow the camera and microphone when it asks.

For **Zoom**, open the meeting's link. When Zoom offers to open its app,
cancel, and choose **Join from your browser**. Its own Linux app isn't
made for ARM64.

Calls use the microphone the [Camera](camera.html#which-microphone) does:
one plugged in first, then a Bluetooth headset's, then a Mac's own. One
plugged in during a call is there for the next.

## Sharing your screen

Choose **Share screen** (Meet: "Present now"), and **Allow** it in
Firefox. The desktop then asks what to share:

| To share | Do |
|---|---|
| one window | click it |
| part of the screen | drag across it |
| the whole screen | press Enter, or click the desktop |
| nothing | press Esc |

It stays shared until you stop in the call, or close the tab. A window
shared this way shows what is over it, and nothing while it is minimized.

If sharing fails, a notice says why, and `~/.cache/lepton/screen-cast.log`
has more.
