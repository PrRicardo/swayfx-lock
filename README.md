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

- **Clock opacity quirk (Noctalia 5.8.0):** the lockscreen clock's fade-in
  freezes at ~13% opacity (flat `#3D3D3D`) because the lock surface stops
  rendering ~1.5 s after lock ("lock surface ready for sleep") and widget
  spawn animations only advance on rendered frames. Config color
  (`color = "#FFFFFF"` or any hex) is ignored while frozen; one early render
  came out white. Workaround in place: invisible per-output "tick driver"
  widgets (`depth-tick@<out>`, `type = "clock"`, `format = "{:%S}"`,
  `color = "#00000000"`) whose per-second `wantsSecondTicks` updates keep
  frames flowing. If a future Noctalia fixes the freeze, the tickers can be
  deleted. Suspected upstream bug — worth reporting with the screenshots.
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
