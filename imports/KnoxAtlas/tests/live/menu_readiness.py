#!/usr/bin/env python3
"""Match declared menu regions against original SHA-bound journal preframes."""

import argparse
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import subprocess
import time

import readback

POLICY = {"glyph_iou": 0.85, "core_luminance": 0.80, "local_contrast": 0.50}
STABILITY_SECONDS = 0.5
REGIONS = ({"load"}, {"saved-game", "play"})


@dataclass(frozen=True)
class Gate:
    binding: dict
    reference: Path
    regions: tuple


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read(path, maximum=1048576):
    return readback.bounded_read(Path(path), maximum)


def image(path, geometry):
    data = read(path, 16777216)
    if (len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR"
            or int.from_bytes(data[16:20], "big") != geometry["WIDTH"]
            or int.from_bytes(data[20:24], "big") != geometry["HEIGHT"]):
        raise ValueError("menu readiness requires the original complete PNG dimensions")
    return sha(data)


def entries(data):
    value = readback.decode(data)
    if (not isinstance(value, dict) or set(value) != {"schema", "entries"} or type(value["schema"]) is not int
            or value["schema"] != 1 or not isinstance(value["entries"], list) or not 1 <= len(value["entries"]) <= 4):
        raise ValueError("menu readiness requires schema 1 with explicit initial-journal entries")
    seen = set()
    for entry in value["entries"]:
        if (not isinstance(entry, dict) or set(entry) != {"journal", "journal_sha256", "action", "preframe_sha256", "regions"}
                or entry["journal"] not in {"enter", "reopen-enter"} or type(entry["action"]) is not int
                or not 0 <= entry["action"] < 128 or not isinstance(entry["regions"], dict)
                or set(entry["regions"]) not in REGIONS):
            raise ValueError("invalid menu readiness action or required regions")
        for key in ("journal_sha256", "preframe_sha256"):
            text = entry[key]
            if not isinstance(text, str) or len(text) != 64 or any(char not in "0123456789abcdef" for char in text):
                raise ValueError("menu readiness requires original SHA-256 bindings")
        identity = (entry["journal"], entry["action"])
        if identity in seen:
            raise ValueError("duplicate menu readiness action")
        seen.add(identity)
    return value["entries"]


def bound_gate(entry, data, plan_sha):
    if sha(data) != entry["journal_sha256"]:
        raise ValueError("menu readiness journal SHA-256 changed")
    rows = [readback.decode(line) for line in data.splitlines() if line.strip()]
    if entry["action"] >= len(rows):
        raise ValueError("menu readiness action is outside its journal")
    row = rows[entry["action"]]
    geometry = row.get("geometry")
    if (row.get("command") != "click" or row.get("value") is not None
            or not isinstance(geometry, dict) or set(geometry) != {"X", "Y", "WIDTH", "HEIGHT"}
            or any(type(number) is not int or number < 0 for number in geometry.values())
            or geometry["WIDTH"] < 640 or geometry["HEIGHT"] < 480
            or not isinstance(row.get("xy"), list) or len(row["xy"]) != 2
            or any(type(number) is not int for number in row["xy"])):
        raise ValueError("menu readiness requires an existing click and complete recorded geometry")
    if row.get("preframe_sha256") != entry["preframe_sha256"] or not isinstance(row.get("preframe"), str):
        raise ValueError("menu readiness reference differs from its original journal preframe")
    reference = Path(row["preframe"])
    if not reference.is_absolute() or image(reference, geometry) != entry["preframe_sha256"]:
        raise ValueError("menu readiness reference SHA-256 changed")
    for rectangle in entry["regions"].values():
        if (not isinstance(rectangle, list) or len(rectangle) != 4 or any(type(number) is not int for number in rectangle)
                or min(rectangle[:2]) < 0 or min(rectangle[2:]) <= 0
                or rectangle[0] + rectangle[2] > geometry["WIDTH"] or rectangle[1] + rectangle[3] > geometry["HEIGHT"]):
            raise ValueError("menu readiness region must fit its original complete frame")
    control = entry["regions"]["load" if "load" in entry["regions"] else "play"]
    if not (control[0] <= row["xy"][0] < control[0] + control[2] and control[1] <= row["xy"][1] < control[1] + control[3]):
        raise ValueError("menu readiness control region must contain the original click")
    binding = {**entry, "plan_sha256": plan_sha, "geometry": geometry,
               "input": {key: row.get(key) for key in ("command", "value", "xy")}}
    return Gate(binding, reference, tuple(entry["regions"].items()))


def plan(path, journals):
    data = read(path)
    declared = entries(data)
    required = {name for name in journals if name in {"enter", "reopen-enter"}}
    if {entry["journal"] for entry in declared} != required:
        raise ValueError("menu readiness plan must cover every executed initial journal")
    result = {}
    for name in required:
        selected = [entry for entry in declared if entry["journal"] == name]
        loads = [entry for entry in selected if set(entry["regions"]) == REGIONS[0]]
        plays = [entry for entry in selected if set(entry["regions"]) == REGIONS[1]]
        if len(loads) != 1 or len(plays) != 1 or loads[0]["action"] >= plays[0]["action"]:
            raise ValueError("each initial journal requires Load before the saved-game header and Play")
        for entry in selected:
            result[(name, entry["action"])] = bound_gate(entry, journals[name], sha(data))
    return data, result


def gate(path, journal_path, action, journal_name=None):
    data, journal = read(path), read(journal_path)
    matching = [entry for entry in entries(data) if entry["journal_sha256"] == sha(journal) and entry["action"] == action
                and (journal_name is None or entry["journal"] == journal_name)]
    if len(matching) != 1:
        raise ValueError("requested menu readiness action must resolve exactly once")
    return bound_gate(matching[0], journal, sha(data))


def gray(frame, rectangle, remaining):
    x, y, width, height = rectangle
    seconds = remaining()
    if seconds <= 0:
        raise ValueError("menu readiness reached the existing work deadline")
    result = subprocess.run(["convert", str(frame), "-crop", f"{width}x{height}+{x}+{y}", "+repage",
                             "-colorspace", "gray", "-depth", "8", "gray:-"],
                            stdin=subprocess.DEVNULL, capture_output=True, check=True, timeout=seconds)
    if len(result.stdout) != width * height:
        raise ValueError("menu readiness crop dimensions differ from the declared region")
    return result.stdout


def scores(required, frame, remaining):
    if image(required.reference, required.binding["geometry"]) != required.binding["preframe_sha256"]:
        raise ValueError("menu readiness reference SHA-256 changed")
    frame_sha = image(frame, required.binding["geometry"])
    regions = {}
    for name, rectangle in required.regions:
        reference, observed = gray(required.reference, rectangle, remaining), gray(frame, rectangle, remaining)
        mask = {index for index, value in enumerate(reference) if value >= 179}
        core = [index for index, value in enumerate(reference) if value >= 230]
        background = [index for index, value in enumerate(reference) if value <= 60]
        if not mask or not core or not background:
            raise ValueError("menu readiness reference lacks glyph, core, or background pixels")
        current = {index for index, value in enumerate(observed) if value >= 179}
        luminance = sum(observed[index] for index in core) / len(core) / 255
        values = {"glyph_iou": len(mask & current) / len(mask | current), "core_luminance": luminance,
                  "local_contrast": luminance - sum(observed[index] for index in background) / len(background) / 255}
        regions[name] = {"rectangle": rectangle, "scores": values,
                         "matched": all(values[key] >= threshold for key, threshold in POLICY.items())}
    if (image(required.reference, required.binding["geometry"]) != required.binding["preframe_sha256"]
            or image(frame, required.binding["geometry"]) != frame_sha):
        raise ValueError("menu readiness image changed during scoring")
    return {"matched": all(region["matched"] for region in regions.values()), "regions": regions, "frame_sha256": frame_sha}


def admit(required, capture, remaining, observations):
    stable_since = None
    final = False
    while True:
        if remaining() <= 0:
            raise ValueError("menu readiness reached the existing work deadline")
        frame, geometry = capture(final)
        result = scores(required, frame, remaining)
        now = time.monotonic()
        observation = {"frame": str(frame), "final": final,
                       "observed_epoch": time.time(), "observed_monotonic": now, **result}
        observations.append(observation)
        if result["matched"]:
            if stable_since is None:
                stable_since = now
            observation["stable_seconds"] = now - stable_since
            if final:
                if remaining() <= 0:
                    raise ValueError("menu readiness reached the existing work deadline")
                return frame, geometry
            if now - stable_since >= STABILITY_SECONDS:
                final = True
                continue
        else:
            stable_since = None
            final = False
            observation["stable_seconds"] = 0
        time.sleep(min(0.1, max(0, remaining())))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", required=True, type=Path)
    parser.add_argument("--journal", required=True, type=Path)
    parser.add_argument("--action", required=True, type=int)
    parser.add_argument("--journal-name", choices=["enter", "reopen-enter"])
    parser.add_argument("--frame", required=True, type=Path)
    args = parser.parse_args()
    end = time.monotonic() + 15
    required = gate(args.plan, args.journal, args.action, args.journal_name)
    result = scores(required, args.frame, lambda: max(0, end - time.monotonic()))
    print(json.dumps({"binding": required.binding, "policy": POLICY, **result}, sort_keys=True))
    return 0 if result["matched"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
