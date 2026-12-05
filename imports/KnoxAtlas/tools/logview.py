#!/usr/bin/env python3
"""Read a KnoxAtlas log as a story instead of as JSON.

  tools/logview.py                      newest log in ~/Zomboid/Logs
  tools/logview.py FILE --ev menu seen  only some kinds of line
  tools/logview.py --trace i12          one interaction, intent to outcome
  tools/logview.py --problems           faults, warnings and failed interactions
  tools/logview.py --full               every field
"""
import argparse, json, pathlib, sys

HIDE = {"n", "t", "g", "lv", "ev", "tr"}


def read(path):
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        start, end = line.find("{"), line.rfind("}")
        if start < 0 or end < start:
            continue
        try:
            yield json.loads(line[start:end + 1])
        except json.JSONDecodeError:
            print("unreadable line:", line[:120], file=sys.stderr)


def short(value, depth=0):
    if isinstance(value, dict):
        if depth > 1:
            return "{...}"
        return "{" + ", ".join(f"{k}={short(v, depth + 1)}" for k, v in value.items()) + "}"
    if isinstance(value, list):
        return "[" + ", ".join(short(v, depth + 1) for v in value[:8]) + (", ..." if len(value) > 8 else "") + "]"
    return str(value)


def show(row, full):
    fields = {k: v for k, v in row.items() if k not in HIDE}
    head = f"{row.get('t', 0) / 1000:9.2f}s {row.get('g', ''):16} {row.get('lv', '?')} {row.get('tr') or '':5} {row.get('ev', ''):9}"
    if full:
        print(head)
        print("    " + json.dumps(fields, indent=2).replace("\n", "\n    "))
    else:
        first = [k for k in ("what", "intent", "ok", "result", "why", "type", "key", "message") if k in fields]
        ordered = first + [k for k in fields if k not in first]
        text = " ".join(f"{k}={short(fields[k])}" for k in ordered)
        print(f"{head} {text[:400]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("file", nargs="?", type=pathlib.Path)
    parser.add_argument("--ev", nargs="+")
    parser.add_argument("--trace")
    parser.add_argument("--problems", action="store_true")
    parser.add_argument("--full", action="store_true")
    args = parser.parse_args()
    path = args.file
    if not path:
        logs = sorted((pathlib.Path.home() / "Zomboid/Logs").rglob("*KnoxAtlas.txt"), key=lambda p: p.stat().st_mtime)
        if not logs:
            sys.exit("no KnoxAtlas log found")
        path = logs[-1]
        print(path)
    for row in read(path):
        if args.ev and row.get("ev") not in args.ev:
            continue
        if args.trace and row.get("tr") != args.trace:
            continue
        if args.problems and not (row.get("lv") in ("W", "E") or row.get("ok") is False):
            continue
        show(row, args.full or bool(args.trace))


if __name__ == "__main__":
    main()
