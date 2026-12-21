#!/usr/bin/env python3
"""depthcut — cut the wallpaper subject (rembg) and composite per-output
lock-screen canvases that align with Noctalia's crop-fill wallpaper.

Artifacts under ~/.local/share/depthlock/:
  cache/subject-<hash>.png   full-resolution transparent subject cut
  subject-<connector>.png     output-sized transparent canvas (sticker source)

The cover-crop math mirrors Noctalia's fill_mode = "crop": scale to cover,
centered crop. Geometry is computed in the output's LOGICAL pixels
(rotation swaps w/h, scale divides) so the canvas matches the lock
surface 1:1 at any output scale.
"""

import argparse
import glob
import hashlib
import json
import os
import subprocess
import sys
import tomllib
from pathlib import Path

HOME = Path.home()
SHARE = HOME / ".local/share/depthlock"
CACHE = SHARE / "cache"
SETTINGS_TOML = HOME / ".local/state/noctalia/settings.toml"

MODEL = os.environ.get("DEPTHCUT_MODEL", "u2netp")
MATTING = os.environ.get("DEPTHCUT_MATTING", "") not in ("", "0", "no", "false")


def log(msg: str) -> None:
    print(f"[depthcut] {msg}", file=sys.stderr)


def sway_outputs() -> list[dict]:
    """Active outputs from sway, trying SWAY_SOCK then every socket in the runtime dir."""
    socks: list[str] = []
    env = os.environ.get("SWAY_SOCK")
    if env:
        socks.append(env)
    socks += sorted(glob.glob(f"/run/user/{os.getuid()}/sway-ipc.*.sock"))

    for sock in socks:
        try:
            r = subprocess.run(
                ["swaymsg", "-s", sock, "-t", "get_outputs"],
                capture_output=True, text=True, timeout=5,
            )
        except Exception:
            continue
        if r.returncode != 0 or "[" not in r.stdout:
            continue
        try:
            return json.loads(r.stdout[r.stdout.index("["):])
        except json.JSONDecodeError:
            continue
    sys.exit("[depthcut] no live sway socket found")


def wallpapers(state: dict) -> tuple[str | None, dict]:
    """(default wallpaper path, per-connector overrides) from Noctalia settings.toml."""
    w = state.get("wallpaper", {})
    default = w.get("default", {}).get("path") or w.get("last", {}).get("path")
    return default, w.get("monitors", {})


def cut_cache_path(src: Path) -> Path:
    mtime = src.stat().st_mtime if src.exists() else 0
    key = hashlib.sha1(f"{src}|{mtime}|{MODEL}|{MATTING}".encode()).hexdigest()[:16]
    return CACHE / f"subject-{key}.png"


def cut_subject(src: Path, dst: Path) -> None:
    from rembg import new_session, remove
    from PIL import Image

    log(f"cutting {src.name} (model {MODEL}, matting {MATTING}) …")
    session = new_session(MODEL)
    out = remove(Image.open(src), session=session, alpha_matting=MATTING)
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_suffix(".tmp.png")
    out.save(tmp)
    tmp.replace(dst)
    log(f"cut cached: {dst}")


def composite(src: Path, cut: Path, out_w: int, out_h: int, dst: Path) -> None:
    from PIL import Image

    img = Image.open(cut)
    s = max(out_w / img.width, out_h / img.height)
    sw, sh = round(img.width * s), round(img.height * s)
    x, y = (sw - out_w) // 2, (sh - out_h) // 2
    canvas = img.resize((sw, sh), Image.LANCZOS).crop((x, y, x + out_w, y + out_h))

    # Harden the alpha channel: zero the feathered fringe so layers behind
    # (the clock plate) don't bleed through semi-transparent subject pixels,
    # while keeping a short ramp for anti-aliased edges.
    # DEPTHCUT_ALPHA_HARD=0 disables the pass.
    hard = int(os.environ.get("DEPTHCUT_ALPHA_HARD", "110"))
    if hard > 0:
        floor = 28
        lut = [
            0 if a <= floor else (255 if a >= hard else round((a - floor) * 255 / (hard - floor)))
            for a in range(256)
        ]
        canvas.putalpha(canvas.getchannel("A").point(lut))

    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_suffix(".tmp.png")
    canvas.save(tmp)
    tmp.replace(dst)
    log(f"{dst.name}: cover-crop scale {s:.3f} offset ({x},{y}) <- {src.name}")


def regen(only: str | None = None) -> int:
    state = tomllib.loads(SETTINGS_TOML.read_text()) if SETTINGS_TOML.exists() else {}
    default, monitors = wallpapers(state)
    if not default and not monitors:
        log(f"no wallpaper configured in {SETTINGS_TOML}")
        return 1

    made = 0
    walls: dict[str, str] = {}
    for o in sway_outputs():
        conn = o["name"]
        if not o.get("active"):
            continue
        if only and conn != only:
            continue
        mode = o.get("current_mode") or {}
        out_w, out_h = mode.get("width"), mode.get("height")
        if not out_w or not out_h:
            continue
        # The lock surface is configured in the output's LOGICAL geometry:
        # rotation (transform 90/270) swaps width/height, scale divides.
        # The canvas must match the surface 1:1, or the sticker lands
        # stretched (the Image fill defaults to Stretch). Re-run wallcut
        # after any layout/transform change.
        transform = str(o.get("transform") or "normal")
        if transform in ("90", "270", "flipped-90", "flipped-270"):
            out_w, out_h = out_h, out_w
        scale = o.get("scale") or 1.0
        out_w = round(out_w / scale)
        out_h = round(out_h / scale)

        path = (monitors.get(conn) or {}).get("path") or default
        if path and not path.startswith("color:"):
            walls[conn] = path
        dst = SHARE / f"subject-{conn}.png"
        if not path or path.startswith("color:"):
            if dst.exists():
                dst.unlink()
                log(f"{dst.name}: removed (wallpaper is a solid color)")
            continue
        src = Path(os.path.expanduser(path))
        if not src.exists():
            log(f"{conn}: wallpaper missing: {src}")
            continue

        cut = cut_cache_path(src)
        if not cut.exists():
            cut_subject(src, cut)
        composite(src, cut, out_w, out_h, dst)
        made += 1

    # per-connector wallpaper map for the lockshell daemon (read at lock time)
    if walls:
        WALLS = SHARE / "walls.json"
        tmp = WALLS.with_suffix(".tmp")
        tmp.write_text(json.dumps(walls, indent=1))
        tmp.replace(WALLS)
        log(f"walls.json: {len(walls)} outputs")
    return 0 if made else 1


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["regen"], nargs="?", default="regen")
    ap.add_argument("--output", "-o", help="only this connector")
    args = ap.parse_args()
    sys.exit(regen(args.output))


if __name__ == "__main__":
    main()
