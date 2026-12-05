"""Draw the HUD's shape textures: a soft-edged disc, ring and tick, white on transparent.

The HUD tints them at draw time and cuts them into quarters (drawSubTexture)
for rounded corners and pill-shaped bars of any size, so these two cover every
rounded shape it draws. Output: mods/SecondNature/common/media/ui/SecondNature/hud/ui/.

Needs Pillow (a development tool; the results are committed).
"""

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "mods/SecondNature/common/media/ui/SecondNature/hud/ui"
SIZE, SCALE = 64, 8


def shape(ring: float | None) -> Image.Image:
    big = SIZE * SCALE
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    draw.ellipse((0, 0, big - 1, big - 1), fill=255)
    if ring:
        inset = ring * SCALE
        draw.ellipse((inset, inset, big - 1 - inset, big - 1 - inset), fill=0)
    mask = mask.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    image = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
    image.putalpha(mask)
    return image


def check() -> Image.Image:
    big = SIZE * SCALE
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    points = [(0.18 * big, 0.52 * big), (0.42 * big, 0.76 * big), (0.84 * big, 0.26 * big)]
    draw.line(points, fill=255, width=int(0.14 * big), joint="curve")
    for x, y in (points[0], points[2]):
        r = 0.07 * big
        draw.ellipse((x - r, y - r, x + r, y + r), fill=255)
    mask = mask.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    image = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
    image.putalpha(mask)
    return image


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    shape(None).save(OUT / "disc.png")
    # A ring 6 px wide at 64 px: about a 1 px border at the HUD's 6 px corner radius.
    shape(6.0).save(OUT / "ring.png")
    # A tick for the settings window's checkboxes.
    check().save(OUT / "check.png")
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
