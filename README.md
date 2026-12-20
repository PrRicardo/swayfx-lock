# noctalia-depthlock

iOS-style depth lock screen for sway/swayfx + Noctalia: a big clock sitting
behind the wallpaper's subject, like Ryoku's Stage "Depth" mode — implemented
entirely with Noctalia's own lock screen (no second locker, no PAM work).

## How it works

```
Noctalia lock surface (per output)
├── wallpaper            [lockscreen] blur_intensity 0, tint 0.1 (crisp)
├── depth-clock@<out>    lockscreen widget, type "clock" (settings.toml)
├── depth-subject@<out>  lockscreen widget, type "sticker", transparent PNG
└── lockscreen-login-box@<out>  Noctalia auth panel (untouched)
```

- `lib/depthcut.py` — the mini-ryostage: `rembg` (u2netp default, BiRefNet via
  `DEPTHCUT_MODEL`) cuts the wallpaper subject; the cut is cover-cropped with
  Noctalia's `fill_mode = "crop"` geometry (scale to cover, centered) and
  pasted on a transparent output-sized canvas: `~/.local/share/depthlock/subject-<connector>.png`.
  Because canvas and box share the output's aspect ratio, the sticker's
  aspect-fit lands pixel-aligned on the wallpaper.
- `wallcut` — wrapper: regenerates canvases (`wallcut [connector]`), flocked
  `hook` mode for Noctalia's `wallpaper_changed` (+ `config-reload` so the
  sticker re-reads files).
- `~/.config/noctalia/depthlock.toml` — `[lockscreen]` blur/tint + the hook.
- `~/.local/state/noctalia/settings.toml` — `[lockscreen_widgets]` with the
  clock + sticker widgets (editor-managed file; manual additions there).

Wallpaper source of truth: `[wallpaper.default]` / `[wallpaper.monitors.<out>]`
in Noctalia's settings.toml. Geometry: `swaymsg -t get_outputs` (physical
mode; scale 1.0 on all outputs here).

## Setup

```sh
python -m venv ~/.local/share/depthlock/venv
~/.local/share/depthlock/venv/bin/pip install "rembg[cpu]"
~/Documents/Coding/noctalia-depthlock/wallcut          # generate canvases
WAYLAND_DISPLAY=wayland-1 noctalia msg config-reload    # apply widget config
```

## Status (2026-12-20)

- Pipeline working: u2netp model cached in `~/.rembg/`, subject cut 38.8%
  coverage, canvases for DP-1 + DP-2 (HDMI-A-1 currently disconnected — its
  widgets exist but stay inactive; `wallcut` picks it up when it returns).
- Config validated + reloaded: widgets enabled, blur 0.
- **Awaiting first live lock test** — spike checklist:
  1. Built-in `clock` widget font size — if it can't reach iOS scale, the
     planned upgrade is a small Luau plugin widget (`ui.label fontSize ≈ 200`).
  2. Subject alignment vs. the wallpaper (crop-fill centered math, `ui_scale`
     interplay).
  3. Z-order: sticker over clock, login box on top (widget_order = stacking?).
  4. Sticker file reload after `wallcut hook` regen (config-reload covers it).
- Cut-quality preview: `~/.local/share/depthlock/preview-<out>.jpg`
  (subject on checkerboard). Upgrade quality with
  `DEPTHCUT_MODEL=birefnet-general-lite wallcut` (224 MB model) if needed.

## Debugging

```sh
wallcut cache                     # cached artifacts
DEPTHCUT_MODEL=birefnet-general-lite wallcut    # better cut
WAYLAND_DISPLAY=wayland-1 noctalia msg session lock   # test lock
WAYLAND_DISPLAY=wayland-1 noctalia msg config-reload
```
