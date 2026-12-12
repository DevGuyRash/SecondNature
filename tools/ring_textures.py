#!/usr/bin/env python3
"""Maintain the threat ring textures for Defense/Ring.lua (requires Pillow).

The six generated masks are pure white with real alpha, tinted in game.

A crescent is drawn as strips of `band` laid along its arc and closed by `cap` at each end: across a band (its height)
the profile runs from a soft glow into a crisp core and out again, the same at every point along it, so strips of any
length meet without a seam and the cap, a half-disc of the same profile, continues it. `outline` and `outline_cap` are
the hollow version (a searching zombie), `edge` the soft glow along the screen's edge on the side of the most urgent
threat, and `ping` the ring that widens once where a threat is first seen.

The seventh texture, chevron.png, is original artwork: its checked-in PNG is the source.

python3 tools/ring_textures.py --check           # compare without writing
python3 tools/ring_textures.py --output DIR      # build a complete set for review
With no arguments, fill missing generated files in the mod. Never overwrite different art.
"""

import argparse
import hashlib
import math
from pathlib import Path

from PIL import Image

OUT = Path(__file__).resolve().parents[1] / "mods/SecondNature/common/media/textures/SecondNature/Defense"
CHEVRON_SHA256 = "df86cb5c2f827d5167d87743c8dab96371c06ff058a72947d450ea41bafe2af8"
H = 128            # across a band, in pixels (its whole height: glow, core, glow)
CORE = 0.20        # the core's half-height, as a share of H
LINE = 0.055       # an outline's line half-width, as a share of H
GLOW = 0.42        # the glow's strongest alpha, just outside the core
SS = 4             # samples per pixel each way


def smooth(edge0, edge1, x):
    t = min(1.0, max(0.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)


def glow(d):
    """The glow outside the core: strongest at its edge, fading to nothing at the band's edge (d = 0.5)."""
    if d >= 0.5:
        return 0.0
    t = (d - CORE) / (0.5 - CORE)
    return GLOW * (1 - t) ** 2.4


def solid(d):
    """Alpha at distance d (share of H) from the band's centre line."""
    core = 1.0 - smooth(CORE - 0.5 / H, CORE + 0.5 / H, d)
    return max(core, glow(d) if d > CORE else 0.0)


def hollow(d):
    """The outline: a line along each edge of the core, a faint fill between, the same glow outside."""
    line = 1.0 - smooth(LINE - 0.5 / H, LINE + 0.5 / H, abs(d - (CORE - LINE)))
    inside = 0.14 if d < CORE - 2 * LINE else 0.0
    return max(line, inside, glow(d) if d > CORE else 0.0)


def render(w, h, alpha_at):
    img = Image.new("RGBA", (w, h))
    px = img.load()
    for y in range(h):
        for x in range(w):
            a = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    a += alpha_at((x + (sx + 0.5) / SS), (y + (sy + 0.5) / SS))
            px[x, y] = (255, 255, 255, round(255 * a / (SS * SS)))
    return img


def band(profile):
    return render(8, H, lambda x, y: profile(abs(y - H / 2) / H))


def cap(profile):
    # (x = 0 is where the band ends; the half-disc continues its profile outward.)
    return render(H // 2, H, lambda x, y: profile(math.hypot(x, y - H / 2) / H))


def edge():
    w, h = 512, 128
    # (Strongest along its bottom row, which lies on the screen edge, fading inward.)
    return render(w, h, lambda x, y: ((y / h) ** 2.2) * math.sin(math.pi * x / w) ** 1.5 * 0.9)


def ping():
    n = 256
    def a(x, y):
        d = math.hypot(x - n / 2, y - n / 2) / n
        return max(0.0, 1 - abs(d - 0.40) / 0.06) ** 2 if d < 0.5 else 0.0
    return render(n, n, a)


def maintain(out: Path, check: bool) -> None:
    source = OUT / "chevron.png"
    art = source.read_bytes() if source.is_file() else None
    if not art or hashlib.sha256(art).hexdigest() != CHEVRON_SHA256:
        raise ValueError(f"Missing or changed original artwork: {source}. Restore it from Git or review the new art and checksum.")

    images = {"band": band(solid), "cap": cap(solid), "outline": band(hollow),
              "outline_cap": cap(hollow), "edge": edge(), "ping": ping()}
    # Check the entire destination before adding anything. Encoder differences alone
    # are harmless for generated masks, but a changed alpha sample is visible in game.
    missing = []
    for name, expected in images.items():
        path = out / (name + ".png")
        if not path.exists():
            missing.append(path)
            continue
        with Image.open(path) as current:
            if (current.format != "PNG" or current.mode != expected.mode or current.size != expected.size
                    or current.tobytes() != expected.tobytes()):
                raise ValueError(f"Texture differs: {path}. Generate into an empty --output directory to compare.")
    chevron = out / source.name
    if not chevron.exists():
        missing.append(chevron)
    elif chevron.read_bytes() != art:
        raise ValueError(f"Texture differs from the original artwork: {chevron}")

    if check and missing:
        raise ValueError("Missing textures: " + ", ".join(map(str, missing)))
    if missing:
        out.mkdir(parents=True, exist_ok=True)
        for path in missing:
            with path.open("xb") as target:
                if path == chevron:
                    target.write(art)
                else:
                    images[path.stem].save(target, format="PNG")
            print("Wrote", path)
    print(f"Checked {len(images) + 1} ring textures in {out}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="check only, without creating any files")
    parser.add_argument("--output", type=Path, default=OUT, help="destination to check or fill (default: the mod)")
    args = parser.parse_args()
    try:
        maintain(args.output, args.check)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
