#!/usr/bin/env python3
"""Fuzzes the shared pattern matcher (Core/Lang/Regex.lua) against Python's re module.

  python3 tools/fuzz_regex.py [--seed N] [--count N] [--long]

verify runs it as the check `map-regex-fuzz` with the defaults (a seeded run of 300 patterns, a few seconds); the long run,
`--count 8000 --long --seed N`, is on demand.

Patterns are generated, seeded and reproducible, from the syntax Core/Lang/Regex.lua documents
(literals, ., [...] and [^...], \\d \\w \\s \\D \\W \\S \\t, \\b, ^ $, ( ) (?: ), |, * + ?
{m} {m,} {m,n}, lazy ?, \\ before punctuation), and half of them are then mutated one
to three characters at a time into anything at all. Each is compiled by the shipped
module (in standard Lua 5.1, tools/fuzz_regex.lua) and by Python
(re.IGNORECASE | re.ASCII, the mod ignores case and knows only ASCII classes), and
matched on generated texts: random ones, ones built from the pattern so that it
matches, and long ones. What is checked:

  - agreement: where both accept a pattern, every answer the mod gives (match or no
    match) is the one Python gives for re.search on the same text;
  - the step limit: "slow" (nil) is the only other answer, and no call costs more than
    CEILING Lua VM instructions however long the text (counted by a debug hook, not by
    the module's own accounting);
  - refusal: a pattern Python refuses is refused by the mod too, a generated pattern in
    the documented syntax is refused only for a documented limit, and a refusal is one
    of the module's own messages (anything else is a Lua error that escaped);
  - no crash: an error thrown by compile or matches is a failure.

Texts have no newline: Python's . and $ treat one specially and the mod's names never
hold one. Python's own backtracking is cut off after ORACLE_SECONDS; such texts are
counted and left out, never taken as an answer.

Exits 1 on any failure, printing the seed and the case so it can be replayed.
"""
import argparse, pathlib, random, re, signal, subprocess, sys, warnings

ROOT = pathlib.Path(__file__).resolve().parents[1]
warnings.simplefilter("ignore")  # FutureWarning about possible set operations in later Pythons

# One call of matches may cost at most this many Lua VM instructions, whatever the
# pattern and however long the text (the --long run tries 3000 characters). It is a
# tripwire, not a measure of the game: when written, the worst call seen in 32,000
# patterns was 84,000 instructions, about 0.5 ms in reference Lua 5.1 on the machine it
# was written on; Kahlua's speed was not measured. Search tries a pattern on up to
# Search.STEP_UNITS = 40 records a step, so this bound alone does not keep a search
# step under 2 ms on long texts. The fuzzer prints the worst cost it saw.
CEILING = 100000
ORACLE_SECONDS = 0.2
FLAGS = re.IGNORECASE | re.ASCII

# Refusals the module documents (its fail() messages and compile's own checks).
REFUSALS = [r"empty", r"too long", r"ends with a backslash", r"\\. is not supported", r"\[ without \]",
            r"\\b inside \[ \]", r"bad range", r"range backwards", r"too many brackets",
            r"\(\?\.\.\.\) is not supported", r"\( without \)", r". has nothing to repeat",
            r"repeat count too large", r"cannot repeat that", r"\) without \(", r"too complex",
            r"a repeat cannot be repeated.*", r"\{ that is not a repeat count.*"]
# Refusals that are limits: a pattern in the documented syntax may meet them.
LIMITS = {"too long", "too complex", "repeat count too large", "too many brackets"}

LETTERS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
TEXT_CHARS = LETTERS + "0123456789" + "      " + "\t_-.,'!#@:/()[]{}*+?^$|\\`~=<>\"&%;"
LITERALS = LETTERS + "0123456789 _-,'!#@:/=<>\"&%;~`"
PUNCT_ESCAPES = ".*+?()[]{}|\\^$-/,!#@:"


class Gen:
    """Builds a pattern and keeps a way to make a text it matches."""

    def __init__(self, rng):
        self.rng = rng

    def pattern(self, depth=0):
        r = self.rng
        alts = [self.sequence(depth) for _ in range(1 if r.random() < 0.75 or depth > 2 else r.randint(2, 3))]
        return "|".join(a[0] for a in alts), ("alt", [a[1] for a in alts])

    def sequence(self, depth):
        r = self.rng
        parts = [self.item(depth) for _ in range(r.choice([0, 1, 1, 2, 2, 3, 3, 4, 5]))]
        return "".join(p[0] for p in parts), ("seq", [p[1] for p in parts])

    def item(self, depth):
        r = self.rng
        text, node, repeatable = self.atom(depth)
        if repeatable and r.random() < 0.35:
            q = r.choice(["*", "+", "?", "{m}", "{m,}", "{m,n}"])
            if q == "*": lo, hi = 0, None
            elif q == "+": lo, hi = 1, None
            elif q == "?": lo, hi = 0, 1
            else:
                big = r.random() < 0.05
                lo = r.randint(0, 60 if big else 4)
                hi = None if q == "{m,}" else lo if q == "{m}" else lo + r.randint(0, 60 if big else 4)
                q = "{%d}" % lo if q == "{m}" else "{%d,}" % lo if q == "{m,}" else "{%d,%d}" % (lo, hi)
            if r.random() < 0.15:
                q += "?"
            text, node = text + q, ("rep", node, lo, hi)
        return text, node

    def atom(self, depth):
        r = self.rng
        roll = r.random()
        if roll < 0.40:
            c = r.choice(LITERALS)
            return c, ("lit", c), True
        if roll < 0.47:
            c = r.choice(PUNCT_ESCAPES)
            return "\\" + c, ("lit", c), True
        if roll < 0.53:
            return ".", ("any",), True
        if roll < 0.63:
            e = r.choice("dwsDWSt")
            return "\\" + e, ("class", e), True
        if roll < 0.66:
            return "\\b", ("edge",), False
        if roll < 0.69:
            return "^", ("start",), False
        if roll < 0.72:
            return "$", ("stop",), False
        if roll < 0.85 and depth < 3:
            text, node = self.pattern(depth + 1)
            return ("(?:" if r.random() < 0.3 else "(") + text + ")", node, True
        return self.charset()

    def charset(self):
        r = self.rng
        items, members = [], []
        for _ in range(r.randint(1, 4) if r.random() < 0.9 else r.randint(5, 20)):
            roll = r.random()
            if roll < 0.35:
                c = r.choice(LITERALS.replace("-", ""))
                items.append(c); members.append(("lit", c))
            elif roll < 0.55:
                c = r.choice("]\\^-[")
                items.append("\\" + c); members.append(("lit", c))
            elif roll < 0.75:
                e = r.choice("dwsDWS")
                items.append("\\" + e); members.append(("class", e))
            else:
                lo = r.choice("aAm0!@ZXx")
                hi = chr(min(126, ord(lo) + r.randint(0, 40)))
                while hi in "]\\^-[": hi = chr(ord(hi) + 1)
                items.append(lo + "-" + hi); members.append(("range", lo, hi))
        invert = r.random() < 0.3
        return "[" + ("^" if invert else "") + "".join(items) + "]", ("set", invert, members), True


def mutate(rng, pattern):
    """One to three edits from characters that make syntax."""
    nasty = "()[]{}|*+?\\^$.-,0123456789:=!<>dDwWsSbBtnxPk"
    p = list(pattern)
    for _ in range(rng.randint(1, 3)):
        roll = rng.random()
        at = rng.randint(0, len(p))
        if roll < 0.5 or not p:
            p.insert(at, rng.choice(nasty))
        elif roll < 0.75:
            del p[min(at, len(p) - 1)]
        else:
            p[min(at, len(p) - 1)] = rng.choice(nasty)
    return "".join(p)


class Oracle:
    class Late(Exception):
        pass

    def __init__(self):
        signal.signal(signal.SIGALRM, self._late)
        self.late = 0

    def _late(self, *_):
        raise Oracle.Late()

    def search(self, compiled, text):
        signal.setitimer(signal.ITIMER_REAL, ORACLE_SECONDS)
        try:
            return compiled.search(text) is not None
        except Oracle.Late:
            self.late += 1
            return None
        finally:
            signal.setitimer(signal.ITIMER_REAL, 0)


def texts_for(rng, pattern, compiled, long_run):
    out = []
    for _ in range(4):
        out.append("".join(rng.choice(TEXT_CHARS) for _ in range(rng.randint(0, 24))))
    # Texts the pattern matches, found by trying literal pieces of it in context.
    pieces = re.findall(r"[A-Za-z0-9 ]+", pattern)
    for _ in range(3):
        bits = [rng.choice(pieces) if pieces and rng.random() < 0.6 else rng.choice(TEXT_CHARS) for _ in range(rng.randint(1, 5))]
        t = "".join(bits)
        if rng.random() < 0.5:
            t = t.swapcase()
        out.append(t)
    out.append(rng.choice(["", " ", "a", "A", "_", "0"]))
    # Long texts: the work of a call must not grow with them.
    for n in ((200, 1000, 3000) if long_run else (300,)):
        unit = rng.choice(pieces) if pieces and rng.random() < 0.5 else "".join(rng.choice(TEXT_CHARS) for _ in range(rng.randint(1, 6)))
        unit = unit or "a"
        out.append((unit * (n // len(unit) + 1))[:n])
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seed", type=int, default=20261128)
    parser.add_argument("--count", type=int, default=300, help="patterns to try (CI runs the default)")
    parser.add_argument("--long", action="store_true", help="also try texts of 1000 and 3000 characters")
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args()

    rng = random.Random(args.seed)
    gen, oracle = Gen(rng), Oracle()
    cases = []  # (pattern, documented syntax?, python compiled or error, texts)
    for i in range(args.count):
        pattern = ""
        while pattern == "":  # an empty pattern is refused by Query before it gets here
            pattern, _ = gen.pattern()
        documented = True
        if i % 2 == 1:
            pattern, documented = mutate(rng, pattern), False
        try:
            compiled = re.compile(pattern, FLAGS)
        except (re.error, OverflowError, RecursionError) as e:
            compiled = e
        texts = texts_for(rng, pattern, compiled, args.long) if not isinstance(compiled, Exception) else []
        cases.append((pattern, documented, compiled, texts))

    feed = []
    for pattern, _, _, texts in cases:
        feed.append("P " + pattern.encode().hex())
        feed += ["T " + t.encode().hex() for t in texts]
    run = subprocess.run(["lua5.1", str(ROOT / "tools/fuzz_regex.lua")], cwd=ROOT, input="\n".join(feed) + "\n",
                         capture_output=True, text=True)
    if run.returncode != 0:
        print("the Lua driver failed:", run.stderr.strip())
        return 1
    answers = iter(run.stdout.splitlines())

    failures, stats = [], {"patterns": 0, "both accept": 0, "both refuse": 0, "mod refuses only": 0,
                           "calls": 0, "agree": 0, "slow": 0, "slow on 40 characters or fewer": 0, "oracle late": 0, "matches": 0}
    worst = (0, None, None)
    refusal = re.compile("^(" + "|".join(REFUSALS) + ")$")

    def fail(what, pattern, text=None):
        shown = text if text is None or len(text) <= 60 else text[:60] + f"... ({len(text)} characters)"
        failures.append(f"{what}: pattern {pattern!r}" + ("" if text is None else f" text {shown!r}"))

    for pattern, documented, compiled, texts in cases:
        stats["patterns"] += 1
        line = next(answers).split(" ")
        if line[1] != "ok":
            for _ in texts:
                next(answers)
        if line[1] == "crash":
            fail("compile threw " + bytes.fromhex(line[2]).decode(errors="replace"), pattern)
            continue
        mod_ok = line[1] == "ok"
        why = bytes.fromhex(line[2]).decode(errors="replace") if not mod_ok else None
        python_ok = not isinstance(compiled, Exception)
        if not mod_ok and not refusal.match(why):
            fail(f"refused with an unknown message {why!r} (a Lua error?)", pattern)
        if mod_ok and not python_ok:
            fail(f"accepted a pattern Python refuses ({compiled})", pattern)
            continue
        if not mod_ok:
            stats["both refuse" if not python_ok else "mod refuses only"] += 1
            if python_ok and documented and why not in LIMITS:
                fail(f"refused a pattern in the documented syntax ({why})", pattern)
            continue
        stats["both accept"] += 1
        for text in texts:
            got, cost = next(answers).split(" ")[1:3]
            cost = int(cost)
            stats["calls"] += 1
            if cost > worst[0]:
                worst = (cost, pattern, text)
            if got == "crash":
                fail("matches threw", pattern, text)
                continue
            if cost > CEILING:
                fail(f"one call cost {cost} instructions, over the ceiling of {CEILING}", pattern, text)
            if got == "nil":
                stats["slow"] += 1
                stats["slow on 40 characters or fewer"] += len(text) <= 40
                continue
            want = oracle.search(compiled, text)
            if want is None:
                stats["oracle late"] += 1
                continue
            stats["matches"] += want
            if (got == "1") != want:
                fail(f"answered {'match' if got == '1' else 'no match'}, Python says {'match' if want else 'no match'}", pattern, text)
            else:
                stats["agree"] += 1

    if not args.quiet or failures:
        print(f"regex fuzz seed {args.seed}: " + ", ".join(f"{v} {k}" for k, v in stats.items())
              + f"; worst call {worst[0]} instructions ({worst[1]!r} on {len(worst[2] or '')} characters)")
    for f in failures[:40]:
        print("FUZZ", f)
    if failures:
        print(f"{len(failures)} disagreement(s); replay with --seed {args.seed} --count {args.count}" + (" --long" if args.long else ""))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
