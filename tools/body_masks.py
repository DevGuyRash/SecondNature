"""Cut the HUD body figure into one mask per body part.

Input: one silhouette per figure (art/hud/male.png, art/hud/female.png), the
shape in white on a transparent background (or white on black, read by
brightness). Output, for each figure, under
mods/SecondNature/common/media/ui/SecondNature/hud/<figure>/:

- body.png: the whole silhouette, white with soft edges, on a fixed canvas;
- outline.png: a soft ring along the silhouette's edge;
- <BodyPartType>.png: that part of the silhouette, trimmed to its box;

and SecondNature/Autopilot/Hud/BodyRegions.lua with every part's box on the canvas, so
the HUD draws each part exactly where it lies on body.png.

The parts follow the game's BodyPartType and the mod's front-view grid
(Wounds.map, 12 x 24): head, neck, torso upper and lower, groin, and each
arm and leg in three. The cuts come from the shape itself: the arms are what
lies outside the torso on each row, the armpits are where they leave it, the
crotch is where the legs part. The survivor's right is on the viewer's left.

Needs Pillow and numpy (a development tool; the results are committed).
"""

import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
UI = ROOT / "mods/SecondNature/common/media/ui/SecondNature/hud"
LUA = ROOT / "mods/SecondNature/common/media/lua/client/SecondNature/Autopilot/Hud/BodyRegions.lua"
CANVAS = (400, 900)  # width, height: the figure fits inside with a margin
MARGIN = 10
PARTS = ["Head", "Neck", "Torso_Upper", "Torso_Lower", "Groin",
         "UpperArm_R", "ForeArm_R", "Hand_R", "UpperArm_L", "ForeArm_L", "Hand_L",
         "UpperLeg_R", "LowerLeg_R", "Foot_R", "UpperLeg_L", "LowerLeg_L", "Foot_L"]


def coverage(path: Path) -> np.ndarray:
    """How much of each pixel the figure covers, 0..1."""
    image = Image.open(path).convert("RGBA")
    rgba = np.asarray(image).astype(np.float32) / 255.0
    alpha = rgba[..., 3]
    if alpha.min() < 0.99:
        return alpha
    return rgba[..., :3].mean(axis=2)  # white on black


def normalise(cover: np.ndarray) -> np.ndarray:
    """The figure scaled into the canvas, feet at the bottom margin, centred."""
    rows = np.where(cover.max(axis=1) > 0.5)[0]
    cols = np.where(cover.max(axis=0) > 0.5)[0]
    crop = cover[rows[0]:rows[-1] + 1, cols[0]:cols[-1] + 1]
    width, height = CANVAS
    scale = min((height - 2 * MARGIN) / crop.shape[0], (width - 2 * MARGIN) / crop.shape[1])
    size = (max(1, round(crop.shape[1] * scale)), max(1, round(crop.shape[0] * scale)))
    small = Image.fromarray((crop * 255).astype(np.uint8)).resize(size, Image.Resampling.LANCZOS)
    canvas = Image.new("L", CANVAS, 0)
    canvas.paste(small, ((width - size[0]) // 2, height - MARGIN - size[1]))
    return np.asarray(canvas).astype(np.float32) / 255.0


def runs(row: np.ndarray):
    """(start, end) of each filled stretch on a row, end exclusive."""
    filled = np.concatenate([[False], row, [False]])
    edges = np.flatnonzero(filled[1:] != filled[:-1])
    return list(zip(edges[0::2], edges[1::2]))


def label(cover: np.ndarray) -> np.ndarray:
    """Each pixel's part, by index into PARTS (-1 outside the figure)."""
    solid = cover > 0.5
    rows = np.where(solid.any(axis=1))[0]
    top, bottom = rows[0], rows[-1]
    tall = bottom - top + 1
    centre = int(np.round(np.mean(np.where(solid.any(axis=0))[0])))
    at = lambda grid_row: top + grid_row * tall / 24.0  # noqa: E731 - a row of the 12 x 24 grid
    parts = np.full(solid.shape, -1, dtype=np.int16)
    index = {name: i for i, name in enumerate(PARTS)}
    side = lambda x: "R" if x < centre else "L"  # noqa: E731 - viewer's left is the survivor's right

    # The armpits: the first row below the shoulders where the arms stand apart.
    armpit = None
    for y in range(int(at(4.5)), int(at(12))):
        if len(runs(solid[y])) >= 3:
            armpit = y
            break
    if armpit is None:
        raise SystemExit("No gap between arms and torso: the pose needs the arms away from the body")
    torso = [r for r in runs(solid[armpit]) if r[0] <= centre < r[1]][0]
    # The crotch: the first row below the hips where the middle is empty.
    crotch = next(y for y in range(int(at(10)), int(at(16))) if not solid[y, centre])

    arm_pixels = {"R": [], "L": []}
    for y in range(top, bottom + 1):
        row_runs = runs(solid[y])
        # Below the crotch the leg on each side is the stretch nearest the middle;
        # anything further out is a hand hanging beside it.
        legs = set()
        for key in ("R", "L"):
            mine = [r for r in row_runs if side((r[0] + r[1] - 1) // 2) == key]
            if mine:
                legs.add(min(mine, key=lambda r: abs((r[0] + r[1]) / 2 - centre)))
        for start, end in row_runs:
            for x in range(start, end):
                if y < at(3):
                    name = "Head"
                elif y < at(4):
                    name = "Neck"
                elif y < crotch:
                    # The torso is the middle stretch; above the armpits it keeps their width.
                    inner = (start <= centre < end) and (y >= armpit or torso[0] <= x < torso[1])
                    if inner:
                        name = "Torso_Upper" if y < at(8) else "Torso_Lower" if y < at(11) else "Groin"
                    else:
                        arm_pixels[side(x)].append((y, x))
                        continue
                else:
                    # Below the crotch: the legs, unless it is a hand hanging beside them.
                    if (start, end) not in legs:
                        arm_pixels[side(x)].append((y, x))
                        continue
                    leg = "UpperLeg_" if y < at(18) else "LowerLeg_" if y < at(23) else "Foot_"
                    name = leg + side(x)
                parts[y, x] = index[name]

    # Each arm in three along its length: shoulder to elbow, to the wrist, the hand.
    for key, pixels in arm_pixels.items():
        if not pixels:
            continue
        ys = [p[0] for p in pixels]
        first, last = min(min(ys), int(at(4))), max(ys)
        length = last - first + 1
        for y, x in pixels:
            along = (y - first) / length
            name = ("UpperArm_" if along < 0.42 else "ForeArm_" if along < 0.79 else "Hand_") + key
            parts[y, x] = index[name]

    # Soft edge pixels take the part of the nearest solid neighbour.
    edge = (cover > 0.02) & (parts < 0)
    for y, x in zip(*np.where(edge)):
        window = parts[max(0, y - 2):y + 3, max(0, x - 2):x + 3]
        found = window[window >= 0]
        if found.size:
            parts[y, x] = np.bincount(found).argmax()
    return parts


def save(alpha: np.ndarray, path: Path):
    rgba = np.zeros(alpha.shape + (4,), dtype=np.uint8)
    rgba[..., :3] = 255
    rgba[..., 3] = (np.clip(alpha, 0, 1) * 255).astype(np.uint8)
    Image.fromarray(rgba, "RGBA").save(path, optimize=True)


def build(figure: str, source: Path) -> dict:
    cover = normalise(coverage(source))
    parts = label(cover)
    out = UI / figure
    out.mkdir(parents=True, exist_ok=True)
    save(cover, out / "body.png")
    # The outline: the silhouette less itself shrunk, softened a little.
    solid = Image.fromarray(((cover > 0.5) * 255).astype(np.uint8))
    inner = np.asarray(solid.filter(ImageFilter.MinFilter(7))).astype(np.float32) / 255.0
    ring = np.clip(cover - inner, 0, 1)
    ring = np.asarray(Image.fromarray((ring * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.6))).astype(np.float32) / 255.0
    save(ring, out / "outline.png")
    boxes = {}
    for i, name in enumerate(PARTS):
        mask = np.where(parts == i, cover, 0.0)
        ys, xs = np.where(mask > 0.02)
        if ys.size == 0:
            raise SystemExit(f"{figure}: no pixels for {name}")
        y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
        save(mask[y0:y1, x0:x1], out / f"{name}.png")
        boxes[name] = (int(x0), int(y0), int(x1 - x0), int(y1 - y0))
    return boxes


def lua_table(regions: dict) -> str:
    lines = ["-- Generated by tools/body_masks.py from art/hud/*.png. Do not edit by hand.",
             "-- Each body part's box on the figure's canvas, in canvas pixels:",
             "-- {x, y, width, height}; the part's image is hud/<figure>/<part>.png.",
             "return {",
             f"    canvas = {{{CANVAS[0]}, {CANVAS[1]}}},"]
    for figure, boxes in regions.items():
        lines.append(f"    {figure} = {{")
        for name in PARTS:
            x, y, w, h = boxes[name]
            lines.append(f"        {name} = {{{x}, {y}, {w}, {h}}},")
        lines.append("    },")
    lines.append("}")
    return "\n".join(lines) + "\n"


def preview(regions: dict, path: Path):
    """Both figures side by side on the HUD's dark background, each part tinted its own colour."""
    width, height = CANVAS
    sheet = Image.new("RGBA", (width * 2 + 30, height + 20), (18, 19, 21, 255))
    import colorsys
    hues = [tuple(int(c * 255) for c in colorsys.hsv_to_rgb(i / len(PARTS), 0.55, 0.92)) for i in range(len(PARTS))]
    for column, (figure, boxes) in enumerate(regions.items()):
        origin = (10 + column * (width + 10), 10)
        for i, name in enumerate(PARTS):
            x, y, w, h = boxes[name]
            mask = Image.open(UI / figure / f"{name}.png").getchannel("A")
            tint = Image.new("RGBA", mask.size, hues[i] + (255,))
            tint.putalpha(mask)
            sheet.alpha_composite(tint, (origin[0] + x, origin[1] + y))
        ring = Image.open(UI / figure / "outline.png")
        sheet.alpha_composite(ring, origin)
    sheet.convert("RGB").save(path, optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--art", type=Path, default=ROOT / "art/hud")
    parser.add_argument("--preview", type=Path, default=ROOT / "art/hud/regions-preview.png")
    options = parser.parse_args()
    regions = {figure: build(figure, options.art / f"{figure}.png") for figure in ("male", "female")}
    LUA.parent.mkdir(parents=True, exist_ok=True)
    LUA.write_text(lua_table(regions))
    preview(regions, options.preview)
    print("Wrote", LUA.relative_to(ROOT), "and", UI.relative_to(ROOT), "and", options.preview.relative_to(ROOT))


if __name__ == "__main__":
    main()
