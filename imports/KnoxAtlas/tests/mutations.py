"""Demonstrate the requested gaps against 6bc83b6 and the working tests, entirely in memory.

Run with python3 tests/mutations.py. Shipped files are read, never written. Each Lua
process installs a package loader for one mutated module and runs an existing spec.
"""

import argparse
import pathlib
import shlex
import subprocess


ROOT = pathlib.Path(__file__).resolve().parents[1]
BASE = "6bc83b6"
CLIENT = "Contents/mods/KnoxAtlas/42/media/lua/client/"


def source(path, before=False):
    if before:
        return subprocess.run(
            ["/usr/bin/git", "show", f"{BASE}:{path}"], cwd=ROOT,
            capture_output=True, text=True, check=True,
        ).stdout
    return (ROOT / path).read_text()


def lua_string(text):
    equals = ""
    while f"]{equals}]" in text:
        equals += "="
    # Initial newline is discarded by Lua, preserving a leading newline in text.
    return f"[{equals}[\n{text}]{equals}]"


def run(code):
    return subprocess.run(
        ["lua5.1", "-"], input=code, text=True, capture_output=True,
        cwd=ROOT, timeout=120,
    )


# Expectations of a "before" spec (at BASE) that the shipped code has since changed on purpose, for reasons other
# than the gap a case demonstrates: each is replaced in that spec, by hand, so that "before" is BASE's spec for
# everything but them and passes on the unmutated code. Each must occur exactly once.
REBASE = {
    # 2.6.0 (#113): a plain export's collection counts the members it carries (one of the fixture's three), no longer the
    # search's total of 12, which told how many were held back.
    "export_whitelist": [
        ('    c.query, c.members, c.t = nil, { c.members[1] }, "collection"\n',
         '    c.query, c.members, c.t, c.total = nil, { c.members[1] }, "collection", 1\n'),
    ],
}


def spec_source(spec, before):
    text = source("tests/spec/" + spec + ".lua", before)
    if before:
        for old, new in REBASE.get(spec, []):
            assert text.count(old) == 1, (spec, old)
            text = text.replace(old, new)
    return text


def spec_code(spec, before, module, old, new):
    path = CLIENT + module + ".lua"
    shipped = source(path)
    assert shipped.count(old) == 1, (path, old)
    mutated = shipped.replace(old, new)
    return f"""
package.path = 'tests/?.lua;{CLIENT}?.lua;' .. package.path
package.preload.lib = assert(loadstring({lua_string(source('tests/lib.lua', before))}, '@tests/lib.lua'))
table.insert(package.loaders, 1, function(name)
    if name == {lua_string(module)} then return assert(loadstring({lua_string(mutated)}, '@{path}')) end
end)
arg = {{ [1] = '' }}
assert(loadstring({lua_string(spec_source(spec, before))}, '@tests/spec/{spec}.lua'))()
"""


def demonstrate(label, make_code):
    for before in (True, False):
        result = run(make_code(before))
        expected_pass = before
        if (result.returncode == 0) != expected_pass:
            raise AssertionError(f"{label}: {'before' if before else 'after'}\n{result.stdout}\n{result.stderr}")
        if not before:
            failure = next((line for line in result.stdout.splitlines() if line.startswith("FAIL ")), "runner rejected the child/selector")
            print(f"{label}: before PASS; after FAIL — {failure}")


def runner_code(before, child=None, selector="util_json"):
    # Keep the runner's real shell command and status suffix; replace only its child.
    # The child exits while loading a mutated shipped Log module, after a forged passing summary.
    setup = ""
    if child is not None:
        replacement = "lua5.1 -e " + shlex.quote(child)
        setup = f"""
local popen = io.popen
io.popen = function(command)
    command = command:gsub('lua5%.1 tests/spec/util_json%.lua', function() return {lua_string(replacement)} end)
    return popen(command)
end
"""
    return setup + f"""
arg = {{ [1] = '', [2] = {lua_string(selector)} }}
assert(loadstring({lua_string(source('tests/run.lua', before))}, '@tests/run.lua'))()
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", default="", help="run labels beginning with this prefix")
    args = parser.parse_args()
    cases = [
        ("1 shared near: NaN trip mean", "lab_b7_fixes", "KnoxAtlas/Travel",
         "s.mean = s.mean + d / s.n", "s.mean = 0/0"),
        ("1 route oracle: NaN route cost", "route_oracle", "KnoxAtlas/Roads",
         "length = 0, cost = last.cost,", "length = 0, cost = 0/0,"),
        ("1 watch progress: NaN passage time", "watch_doors_progress", "KnoxAtlas/Access",
         "if u then out.used = { t = u.t / 10, kind = u.kind, dir = u.dir } end",
         "if u then out.used = { t = u.t / 10, kind = u.kind, dir = u.dir } if not Access.mutationSeen then out.used.t = 0/0 Access.mutationSeen = true end end"),
        ("3 export: lose optional stop rule", "export_whitelist", "KnoxAtlas/Places",
         "local t = copy(plan)", "local t = copy(plan) for _, s in ipairs(t.stops or {}) do s.optional = nil end"),
        ("4 sightings: shared serializer overwrites encounter start", "lab_b7_more", "KnoxAtlas/Sightings",
         't = "cell", cx = c.cx, cy = c.cy, n = c.n, at = c.at, from = c.from',
         't = "cell", cx = c.cx, cy = c.cy, n = c.n, at = c.at, from = c.at'),
        ("5 modal: invented method", "lab_b6_fixes", "KnoxAtlas/ui/Ask",
         'function Ask.confirm(intent, text, fn)', 'function Ask.confirm(intent, text, fn)\n    ISModalDialog:new(0,0,380,120,"test",true):inventedMethod()'),
        ("5 modal: missing initialisation", "lab_b6_fixes", "KnoxAtlas/ui/Ask",
         '    box:initialise()\n    local yes, no', '    local yes, no'),
        ("6 search: crash after recording reveal setting", "lab_b1_fixes", "KnoxAtlas/ui/SearchBox",
         '    local x, y = Game.position()\n    local job = Search.job(text,',
         '    error("mutated runSearch failure")\n    local x, y = Game.position()\n    local job = Search.job(text,'),
        ("7 recipe: omit large needsall row", "search_scopes", "KnoxAtlas/ui/Actions",
         '    itemRows("needs", entry.ins)',
         '    itemRows("needs", entry.ins)\n    if entry.key == "Pile" then for i = #rows, 1, -1 do if rows[i].id == "needsall" then table.remove(rows, i) end end end'),
        ("8 snapshot: omit square floor", "perf_memory_watch", "KnoxAtlas/Snap",
         'z = sq:getZ(), room =', 'room ='),
        ("9 guard: suppress intermittent fault reports", "util_json", "KnoxAtlas/Log",
         'if fault.reports < REPORTS and (fault.n <= 3 or resting) then',
         'if name ~= "sometimes" and fault.reports < REPORTS and (fault.n <= 3 or resting) then'),
    ]
    cases.insert(1, ("1 shared near: numeric string trip mean", "lab_b7_fixes", "KnoxAtlas/Travel",
                     "s.mean = s.mean + d / s.n", "s.mean = tostring(s.mean + d / s.n)"))
    selected = 0
    for label, spec, module, old, new in cases:
        if not label.startswith(args.only):
            continue
        selected += 1
        for before in (True, False):
            result = run(spec_code(spec, before, module, old, old))
            if result.returncode:
                raise AssertionError(f"unmutated {label}\n{result.stdout}\n{result.stderr}")
        demonstrate(label, lambda before: spec_code(spec, before, module, old, new))

    if "2".startswith(args.only):
        selected += runner_demonstrations()
    if not selected:
        # A prefix that matches nothing demonstrates nothing; passing would claim otherwise.
        raise SystemExit(f"--only {args.only!r} selects no demonstration")
    print(f"{selected} demonstration(s) run")


def runner_demonstrations():
    """The runner's demonstrations (group 2); returns how many ran."""
    log = source(CLIENT + "KnoxAtlas/Log.lua")
    child = "io.write('1 passed, 0 failed\\n'); os.exit(7)\n" + log
    demonstrate("2 child exits 7 after passing summary", lambda before: runner_code(before, child))
    demonstrate("2 unmatched selector", lambda before: runner_code(before, selector="no_such_spec"))
    for before in (True, False):
        result = run(runner_code(before, "os.exit(0)"))
        assert result.returncode != 0, "a missing summary must fail"
    print("2 missing summary: rejected before and after (existing protection retained)")
    return 3


if __name__ == "__main__":
    main()
