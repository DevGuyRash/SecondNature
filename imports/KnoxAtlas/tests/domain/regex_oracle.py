#!/usr/bin/env python3
"""Compare the declared byte-regex subset with independent Python re results."""

import itertools
from pathlib import Path
import random
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SEED = 711529
LUA_DRIVER = r'''
package.path = arg[1] .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local Regex = require "KnoxAtlas/Regex"
local function unhex(value)
    return (value:gsub("..", function(byte) return string.char(tonumber(byte, 16)) end))
end
for line in io.lines() do
    local pattern, flags, inputs = line:match("([^\t]*)\t([^\t]*)\t(.*)")
    local program, compileError = Regex.compile(unhex(pattern), flags)
    if not program then
        print("COMPILE ERROR " .. tostring(compileError))
    else
        local answers = {}
        for value in (inputs .. "|"):gmatch("(.-)|") do
            local result, matchError = Regex.match(program, unhex(value))
            if matchError then answers[#answers + 1] = "E"
            else answers[#answers + 1] = result and "1" or "0" end
        end
        print(table.concat(answers))
    end
end
'''


def oracle_pattern(pattern, flags):
    if "m" in flags:
        return pattern
    translated = bytearray()
    in_class = False
    escaped = False
    for byte in pattern:
        if escaped:
            translated.append(byte)
            escaped = False
        elif byte == 92:
            translated.append(byte)
            escaped = True
        elif byte == 91:
            in_class = True
            translated.append(byte)
        elif byte == 93:
            in_class = False
            translated.append(byte)
        elif byte == 36 and not in_class:
            translated.extend(rb"\Z")
        else:
            translated.append(byte)
    return bytes(translated)


def patterns(rng):
    explicit = [
        b"", b"a", b"A", b".", b"^.$", b"^..$", b"^$", b"a$", b"^a", b"^a$",
        b"a|b", b"(?:a|b)c", b"a?", b"a*", b"a+", b"a{0}", b"a{2}", b"a{0,2}",
        b"a{1,}", b"a{0,2}?", b"(a|aa)*b", b"(a?)*", b"(?:){0,3}", b"(ab|a)*",
        rb"\d+", rb"\D", rb"\w+", rb"\W", rb"\s", rb"\S", rb"\ba\b",
        rb"[aB]", rb"[^aB]", rb"[a-c]", rb"[A-Z]", rb"[^\W_]", rb"[^\d]", rb"\x41",
        rb"a\$", rb"[$]", rb"\n", rb"\t", rb"\0", rb"[\b]", b"a\nb",
    ]
    atoms = [b"a", b"B", b"0", b"_", b".", b"[ab]", b"[^a]", b"[A-C]", b"[0-2]",
             rb"\d", rb"\D", rb"\w", rb"\W", rb"\s", rb"\S", rb"\x41"]
    repeats = [b"", b"?", b"*", b"+", b"{0}", b"{2}", b"{0,2}", b"{1,3}", b"{1,}", b"*?"]

    def expression(depth):
        pieces = []
        for _ in range(rng.randrange(1, 4)):
            atom = rng.choice(atoms)
            if depth and rng.randrange(4) == 0:
                atom = b"(?:" + expression(depth - 1) + b")"
            pieces.append(atom + rng.choice(repeats))
        value = b"".join(pieces)
        if depth and rng.randrange(3) == 0:
            value = b"(?:" + value + b"|" + expression(depth - 1) + b")"
        return value

    generated = set(explicit)
    while len(generated) < 180:
        value = expression(2)
        if rng.randrange(3) == 0:
            value = b"^" + value
        if rng.randrange(3) == 0:
            value += b"$"
        generated.add(value)
    return sorted(generated)


def inputs(rng):
    alphabet = b"aAB0_ \n"
    values = {b"", b"a\n", b"\na\n", b"aa\nbb", b"\n\n", b"\t", b"\r\n", b"\0", b"\x08",
              b"ab" * 6, b"a" * 20 + b"b", b"a" * 20, "é".encode(), "É".encode(), "猫".encode()}
    values.update(bytes(value) for length in (1, 2) for value in itertools.product(alphabet, repeat=length))
    values.update(bytes(rng.choice(alphabet) for _ in range(rng.randrange(3, 13))) for _ in range(45))
    return sorted(values)


def main():
    lua = shutil.which("lua5.1")
    if lua is None:
        raise SystemExit("UNAVAILABLE: lua5.1 is required for the independent regex oracle")
    rng = random.Random(SEED)
    texts = inputs(rng)
    cases = [(pattern, flags) for pattern in patterns(rng) for flags in ("", "i", "m", "s", "im", "ims")]
    expected = []
    payload = []
    for pattern, flags in cases:
        options = re.ASCII
        for flag, option in (("i", re.IGNORECASE), ("m", re.MULTILINE), ("s", re.DOTALL)):
            if flag in flags:
                options |= option
        compiled = re.compile(oracle_pattern(pattern, flags), options)
        expected.append("".join("1" if compiled.search(value) is not None else "0" for value in texts))
        payload.append(pattern.hex() + "\t" + flags + "\t" + "|".join(value.hex() for value in texts))
    with tempfile.TemporaryDirectory(prefix="knoxatlas-regex-") as directory:
        driver = Path(directory) / "oracle.lua"
        driver.write_text(LUA_DRIVER)
        process = subprocess.run([lua, str(driver), str(ROOT)], input="\n".join(payload) + "\n",
                                 text=True, capture_output=True, timeout=180, check=True)
    actual = process.stdout.splitlines()
    if len(actual) != len(cases):
        raise AssertionError(f"Lua returned {len(actual)} pattern rows for {len(cases)} cases: {process.stderr}")
    failures = []
    for (pattern, flags), wanted, observed in zip(cases, expected, actual):
        if len(observed) != len(texts):
            failures.append(f"pattern={pattern!r} flags={flags!r}: {observed}")
            continue
        for value, answer, result in zip(texts, wanted, observed):
            if result != answer:
                failures.append(f"pattern={pattern!r} flags={flags!r} input={value!r}: expected {answer}, got {result}")
    if failures:
        for failure in failures[:30]:
            print("FAIL: " + failure)
        raise AssertionError(f"{len(failures)} byte-regex mismatches; seed={SEED}")
    print(f"PASS: {len(cases) * len(texts)} independent byte-regex comparisons, "
          f"{len(cases)} pattern/flag cases, {len(texts)} inputs, seed={SEED}")
    print("Python re uses bytes and ASCII folding. Absolute $ is translated to \\Z outside multiline mode.")
    print("Lua 5.1 domain evidence only. Native Kahlua and real-game behavior remain separate checks.")


if __name__ == "__main__":
    main()
