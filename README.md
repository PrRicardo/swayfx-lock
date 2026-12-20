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

## Status (2026-12-20, verified live)

**Working:** subject cutout is pixel-aligned with the wallpaper (no double
edges), z-order is `clock → subject → login box` (widget order = stacking),
auth/login box untouched. Placements tried: top-center, screen-center,
right-edge (featured default: `cx 1750, cy 320`, time peeks past the ear).

Lock test cycle used during development (no password needed):

```sh
WAYLAND_DISPLAY=wayland-1 noctalia msg session lock
WAYLAND_DISPLAY=wayland-1 grim -o DP-1 shot.png
loginctl unlock-session 3        # Noctalia honors logind Unlock
```

Cut-quality previews: `~/.local/share/depthlock/preview-<out>.jpg`
(subject on checkerboard). Upgrade quality with
`DEPTHCUT_MODEL=birefnet-general-lite wallcut` (224 MB model) if needed.

## Quirks discovered (do not re-trip on these)

- **Clock fade-in freeze (Noctalia 5.8.0, suspected upstream bug):** the
  lockscreen clock's spawn fade-in freezes at ~25% opacity — flat neutral
  gray (#3D-#42) — and the configured `color` is ignored while frozen.
  The lock surface stops rendering ~1.5 s after lock ("lock surface ready
  for sleep") and nothing revives the animation. Ruled out as causes:
  explicit hex colors, shadow on/off, 8 s waits, transitions off /
  fade-only, grace periods, per-second tick-driver widgets, continuous
  frame-tick driver widgets (transparent audio_visualizer). Exactly one
  early render came out pure white (255) and never reproduced. The sticker
  (static image) is unaffected — only the animating clock suffers.
  The tint overlay renders BELOW the widget layer, so it is not a dimming
  of widget content. Worth an upstream report with our screenshots:
  https://github.com/noctalia-dev/noctalia/issues
- **Clock text scales to its box** (the "fitted scale" box-fit pass), so the
  iOS-scale size is pure config: `box_height` ≈ 1.5× the wanted glyph height.
- Lockscreen widgets' settings live in the editor-owned
  `~/.local/state/noctalia/settings.toml`; declarative `~/.config/noctalia/*.toml`
  is overridden there, and Noctalia **file-watches** settings.toml — edits
  apply live, even on the locked screen.
- `widget_order` = z-order: later entries stack on top; the login box always
  stays interactive/authenticating on top of widget content.
- HDMI-A-1 is currently disconnected: its widgets are retained but inactive;
  `wallcut` generates its canvas only when the output exists again.
- The lockscreen widget edit-mode preview (Settings → Lock Screen →
  Toggle Editor) shows only the dimmed desktop + login-box ghosts — not the
  other widgets.
- Screenshot recipe while locked: `grim -o <output>` works under
  ext-session-lock (same-user screencopy); unlock via
  `loginctl unlock-session <id>` (wayland session id from
  `loginctl list-sessions`).
- The `/tmp/opencode/gallery-old` webserver survived its session as a zombie
  serving a stale directory: a fresh `python3 -m http.server` from any
  current shell serves the live files (see Gallery below).

## Gallery

Screenshots served by the existing webserver (python http.server :8000,
docroot `/tmp/opencode/gallery-old`): <http://localhost:8000/> — index.html
with captions, full-res PNG + downscaled JPG per shot.

## Next step (if the gray-clock quirk annoys)

The planned Luau plugin upgrade: a `depthlock` desktop/lockscreen widget
rendering `ui.label { fontSize ≈ 200, color = "on_surface" }` — explicit
font sizing instead of the box-fit, bypassing the frozen built-in clock
path. The segmentation pipeline and sticker overlay stay as-is.

## Debugging

```sh
wallcut cache                     # cached artifacts
DEPTHCUT_MODEL=birefnet-general-lite wallcut    # better cut
WAYLAND_DISPLAY=wayland-1 noctalia msg session lock   # test lock
WAYLAND_DISPLAY=wayland-1 noctalia msg config-reload
```
