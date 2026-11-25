#!/usr/bin/env python3
"""Build the Workshop-layout archive. The same inputs always give the same bytes."""
import argparse, hashlib, pathlib, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]


def files():
    yield from (ROOT / "workshop.txt", ROOT / "preview.png")
    yield from sorted(p for p in (ROOT / "Contents").rglob("*") if p.is_file())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=pathlib.Path, default=ROOT / "dist/KnoxAtlas.zip")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(args.output, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in files():
            info = zipfile.ZipInfo("KnoxAtlas/" + path.relative_to(ROOT).as_posix(), (2026, 1, 1, 0, 0, 0))
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, path.read_bytes())
    data = args.output.read_bytes()
    print(f"{args.output}  {len(data):,} bytes  sha256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
