#!/usr/bin/env python3
"""Check native Lua globals and literal owned module dependencies before packaging."""

import argparse
from pathlib import Path
import re
import shutil
import subprocess

from export_vanilla_sources import tokens


ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"
GENERATED = CLIENT / "KnoxAtlas/BuiltinSnapshotsData"
GENERATED_NAMES = {"Metadata.lua", *(f"Part{number:02d}.lua" for number in range(1, 6))}


def check(path, compiler):
    source = path.read_text(encoding="utf-8")
    if not re.search(r"\b(?:next|require)\b", source):
        return
    result = subprocess.run([compiler, "-l", "-p", str(path)], text=True,
                            capture_output=True, timeout=20, check=True)
    if re.search(r"\bGETGLOBAL\b[^\n]*;\s+next\s*$", result.stdout, re.MULTILINE):
        raise ValueError(str(path) + ": global next is unavailable in native Kahlua; use Tables.any, pairs, or ipairs")
    instructions = []
    for line in result.stdout.splitlines():
        match = re.match(r"\s*\d+\s+\[(\d+)\]\s+(\w+)\s+([^;]*?)(?:\s*;\s*(.*))?$", line)
        if match:
            instructions.append((match[1], match[2], match[3].split(), match[4]))
        else:
            instructions.append(None)
    for load, argument, call in zip(instructions, instructions[1:], instructions[2:]):
        if not load or not argument or not call:
            continue
        line, operation, registers, comment = load
        if operation != "GETGLOBAL" or comment != "require":
            continue
        register = int(registers[0])
        if argument[1] != "LOADK" or int(argument[2][0]) != register + 1:
            continue
        if call[1] not in {"CALL", "TAILCALL"} or call[2][:2] != [str(register), "2"]:
            continue
        literal = tokens(argument[3] or "")
        if len(literal) != 2 or literal[0].kind != "string":
            continue
        module = literal[0].value
        if module.startswith("KnoxAtlas/") and not (CLIENT / (module + ".lua")).is_file():
            raise ValueError(f"{path}:{line}: missing owned Lua module {module}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", type=Path)
    args = parser.parse_args()
    compiler = shutil.which("luac5.1")
    if not compiler:
        parser.error("luac5.1 is required")
    paths = args.paths or [path for directory in (ROOT / "Contents", ROOT / "tests")
                           for path in directory.rglob("*.lua")
                           if path.parent != GENERATED or path.name not in GENERATED_NAMES]
    try:
        for path in paths:
            check(path, compiler)
    except (OSError, ValueError, subprocess.SubprocessError) as failure:
        parser.exit(1, str(failure) + "\n")
    print(f"PASS native Lua global compatibility and literal owned dependencies for {len(paths)} source files")


if __name__ == "__main__":
    main()
