---
title: How the desktop works (Photon)
order: 13
section: desktop
summary: Photon, the Wayland compositor under the desktop: how it draws, which protocols it speaks, and what it lacks.
---

# How the desktop works: Photon

You don't need this page to use [the desktop](desktop.html). It's for
those who want to know what is under it.

Photon is Lepton's Wayland compositor, written in Elixir. `photon` starts
it with plain windows, and `classic` starts it with the classic desktop.

```sh
photon info                 # the display, clients and windows
photon stats                # how fast the screen is being drawn
photon display              # the displays, and how each is driven
photon stop                 # quit
```

## Drawing

Photon composes the screen with the CPU and redraws only what changed, at
most 60 times a second. It hands each frame to the display whole, through
the kernel's DRM/KMS, so a frame never shows half drawn. A display without
a DRM driver is drawn through its framebuffer device. If a display stays
dark, `PHOTON_KMS=0 classic` uses the framebuffer for all of them.

`photon stats` shows the last ten seconds:

```
Photon, the last 10 s: 412 frames (41.2 a second)
  composing:        3.1 ms on average, 7.6 ms at most
  writing:          2.2 ms on average, 6.0 ms at most
  pixels per frame: 310,544 on average, 1,024,000 at most
```

When frames are quick here but the picture stutters, the time goes to the
VM's host, which copies and shows them.

## Wayland protocols

Photon listens on `$XDG_RUNTIME_DIR/wayland-0`. Terminals inside it set
`WAYLAND_DISPLAY`, so a Wayland program that draws with shared memory can
connect.

| Interface | Version | Notes |
|---|---|---|
| `wl_compositor`, `wl_surface`, `wl_region` | 4 | |
| `wl_shm`, `wl_shm_pool`, `wl_buffer` | 1 | ARGB8888 and XRGB8888, shown opaque |
| `wl_seat`, `wl_pointer`, `wl_keyboard` | 5 | |
| `wl_output` | 2 | one output, the whole desktop |
| `xdg_wm_base`, `xdg_surface`, `xdg_toplevel`, `xdg_popup`, `xdg_positioner` | 1 | |
| `wl_subcompositor`, `wl_subsurface` | 1 | |
| `wl_data_device_manager`, `wl_data_source`, `wl_data_offer` | 3 | clipboard, drag and drop |
| `org_kde_kwin_server_decoration_manager` | 1 | Photon draws the title bars |
| `lepton_shm` | 1 | Lepton's own programs |

## What it doesn't do yet

- Compose with the GPU, or show programs that draw with EGL. (Firefox can
  [use a Mac's GPU](apple-silicon-hardware.html#the-gpu) for its pages.)
- Transparency and touch.
- Telling programs to draw finer on a [scaled display](displays.html#scale):
  they draw at 100%, and Photon scales the picture.
- Pasting the selection with the middle button.
- Arranging displays other than left to right, or changing their
  resolution.

<!-- commands: photon -->
