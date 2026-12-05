#!/usr/bin/env python3
"""Lab-only: real loot revisits in a single player world (RSP-08 to RSP-10, MEM-07). Never shipped.

The game's own loot respawn does the restocking (zombie.LootRespawn; Restock.lua says how it works). This driver only
plays the visitor, over several rounds, the way a player does:

  survey   walk the player (the REPL moves them: setup) along a grid and write the buildings that hold containers
           on the ground floor, with the containers' room, type and position, to a file
  loot     for each building in the file: move next to a chosen container, have the loot window show it (the
           game's own selectButtonForContainer, what a click on its tab runs), wait until the mod has looked
           (Watch's visit), press the window's "Take All" with a real click, and wait for the transfer and for the
           mod's look at what was left (the container is then looted, as the engine says)
  round    the same for a later day: move the world's age on (GameTime.setNightsSurvived: only the clock), then for each building
           show the container (this is the revisit) and press "Take All" again if it was refilled

The sandbox options of the respawn are set from the REPL by `options` (setup). Nothing here writes to the mod: it reads
Memory, Revisit and Watch through their public tables, the way lab/oracle.lua does, and prints what they say.

  python3 lab/revisit_run.py --root DIR options --interval 1 --max 20
  python3 lab/revisit_run.py --root DIR survey --out buildings.txt --x0 10790 --y0 10090 --x1 10960 --y1 10260
  python3 lab/revisit_run.py --root DIR loot buildings.txt --limit 22
  python3 lab/revisit_run.py --root DIR round buildings.txt --nights 2
  python3 lab/revisit_run.py --root DIR status
"""
import argparse, pathlib, sys, time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools"))
from lab import Lab  # noqa: E402

TAKE_ALL = (508, 153)  # the loot window's Take All button, at 960 x 540 with the window expanded (a click on its pin)

OPTIONS = """
local so = getSandboxOptions()
so:set("HoursForLootRespawn", %s) so:set("MaxItemsForLootRespawn", %s) so:set("SeenHoursPreventLootRespawn", %s)
so:set("ConstructionPreventsLootRespawn", false)
SandboxVars.HoursForLootRespawn = %s SandboxVars.MaxItemsForLootRespawn = %s SandboxVars.SeenHoursPreventLootRespawn = %s
SandboxVars.ConstructionPreventsLootRespawn = false
return AtlasLab.show(require("KnoxAtlas/Restock").rules())
"""

MOVE = """
local x, y = %s, %s
local p = getPlayer()
p:setX(x) p:setY(y) p:setLastX(x) p:setLastY(y) p:setZ(0)
return 1
"""

LOADED = """
local sq = getCell():getGridSquare(math.floor(%s), math.floor(%s), 0)
return sq and "yes" or "no"
"""

# Buildings with containers on the ground floor within R of the player: id|x|y|room|type|nth|items
SURVEY = """
local p = getPlayer()
local cx, cy, R = math.floor(p:getX()), math.floor(p:getY()), %d
local cell, out = getCell(), {}
local Watch = require("KnoxAtlas/Watch")
for x = cx - R, cx + R do for y = cy - R, cy + R do
  local sq = cell:getGridSquare(x, y, 0)
  local b = sq and sq:getBuilding()
  if b then
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
      local o = objs:get(i)
      if not instanceof(o, "IsoWorldInventoryObject") then
        for c = 0, o:getContainerCount() - 1 do
          local con = o:getContainerByIndex(c)
          local key = Watch.key(con)
          if key then
            local d = b:getDef()
            out[#out + 1] = table.concat({ d:getX() .. "," .. d:getY(), x, y, sq:getRoom() and sq:getRoom():getName() or "-", con:getType(), key, con:getItems():size() }, "|")
          end
        end
      end
    end
  end
end end
return table.concat(out, "\\n")
"""

# Shows the container with this key; "floor" first when asked, so that the visit before it ends.
SHOW = """
local key, x, y = "%s", %s, %s
local p = getPlayer()
local sq = getCell():getGridSquare(x, y, 0)
if not sq then return "no square" end
local Watch = require("KnoxAtlas/Watch")
local page = getPlayerLoot(0)
page:refreshBackpacks()
local found
local objs = sq:getObjects()
for i = 0, objs:size() - 1 do
  local o = objs:get(i)
  for c = 0, o:getContainerCount() - 1 do
    local con = o:getContainerByIndex(c)
    if Watch.key(con) == key then found = con end
  end
end
if not found then return "no container" end
if %s then
  for _, b in ipairs(page.backpacks) do if b.inventory:getType() == "floor" then page:selectContainer(b) break end end
  return "floor"
end
page:selectButtonForContainer(found)
return "shown " .. tostring(page.inventoryPane.inventory == found) .. " items " .. found:getItems():size() .. " looted " .. tostring(found:isHasBeenLooted())
"""

STATE = """
local key = "%s"
local Memory, Watch = require("KnoxAtlas/Memory"), require("KnoxAtlas/Watch")
local v = Watch.visits[0]
local r = Memory.find(key, %s, %s)
local page = getPlayerLoot(0)
local con = page.inventoryPane.inventory
return table.concat({ v and tostring(v.counted) or "novisit", con and con:getItems():size() or -1, con and tostring(con:isHasBeenLooted()) or "?", r and r.count or -1, r and tostring(r.looted) or "?", r and string.format("%%.2f", r.at) or "-" }, "|")
"""

# Take what the player carries out of the pack (setup: so that the weight never stops the next Take All).
EMPTY_PACK = """
local p = getPlayer()
local inv = p:getInventory()
local items, gone = inv:getItems(), 0
for i = items:size() - 1, 0, -1 do
  local it = items:get(i)
  -- Whatever the player neither wears nor holds: what Take All brought in, clothing too (worn clothing stays).
  if not p:isEquippedClothing(it) and not p:isEquipped(it) then inv:Remove(it) gone = gone + 1 end
end
return gone
"""

STATUS = """
local Revisit = require("KnoxAtlas/Revisit")
local out = { "rules " .. AtlasLab.show(require("KnoxAtlas/Restock").rules()), "age " .. getGameTime():getWorldAgeHours() }
local keys = {}
for k in pairs(Revisit.groups) do keys[#keys + 1] = k end
table.sort(keys)
for _, k in ipairs(keys) do local g = Revisit.groups[k] out[#out + 1] = "group " .. k .. " s=" .. g.s .. " f=" .. g.f end
for id, sc in pairs(Revisit.scores) do out[#out + 1] = string.format("scope %s n=%d nb=%d nw=%d brier=%.4f base=%.4f", id, sc.n, sc.nb, sc.nw, sc.n > 0 and sc.brier / sc.n or 0, sc.n > 0 and sc.base / sc.n or 0) end
for _, k in ipairs(keys) do
  local a, p = Revisit.advice(k), Revisit.pool(k)
  out[#out + 1] = "advice " .. k .. " " .. AtlasLab.show(a) .. " pool=" .. p.state .. " q=" .. tostring(p.q)
end
local rel
for id in pairs(Revisit.scores) do rel = Revisit.reliability(id .. "|x|1") out[#out + 1] = "reliability " .. id .. " " .. AtlasLab.show(rel) end
return table.concat(out, "\\n")
"""


def lua(lab, code, timeout=30):
    return lab.run_lua(code, timeout)


def goto(lab, x, y):
    lua(lab, MOVE % (x, y))
    for _ in range(60):
        if lua(lab, LOADED % (x, y)) == "yes":
            time.sleep(1.5)
            return True
        time.sleep(1)
    return False


def survey(lab, args):
    seen, rows = {}, []
    if args.points:
        stops = [tuple(int(v) for v in p.split(",")) for p in args.points.split(";")]
    else:
        stops = [(x, y) for y in range(args.y0, args.y1 + 1, args.step) for x in range(args.x0, args.x1 + 1, args.step)]
    for x, y in stops:
        if goto(lab, x, y):
            time.sleep(2.5)
            for line in lua(lab, SURVEY % args.reach, 60).split("\n"):
                f = line.split("|")
                if len(f) == 7 and (f[0], f[5]) not in seen:
                    seen[(f[0], f[5])] = True
                    rows.append(line)
    pathlib.Path(args.out).write_text("\n".join(rows) + "\n")
    print(len(rows), "containers in", len({r.split("|")[0] for r in rows}), "buildings")


def pick(path, limit):
    """One container of the most useful kind per building, and the rooms spread across buildings."""
    by = {}
    for line in pathlib.Path(path).read_text().split("\n"):
        f = line.split("|")
        if len(f) == 7:
            by.setdefault(f[0], []).append(f)
    chosen, rooms = [], {}
    for b, rows in sorted(by.items()):
        rows = [r for r in rows if r[3] not in ("-",) and r[4] not in ("floor",)]
        rows.sort(key=lambda r: (rooms.get(r[3], 0), -int(r[6])))
        if rows:
            chosen.append(rows[0])
            rooms[rows[0][3]] = rooms.get(rows[0][3], 0) + 1
    # spread the rooms: those whose room is rare first
    chosen.sort(key=lambda r: rooms[r[3]])
    return chosen[:limit]


def state(lab, row):
    f = lua(lab, STATE % (row[5], row[1], row[2])).split("|")
    return f


def visit(lab, row, take, log):
    """Moves to the container, shows it, waits for the mod's look, and takes all of it when it holds anything.
    `take` False looks only."""
    bid, x, y, room, ctype, key, _ = row
    if not goto(lab, float(x) + 0.5, float(y) + 0.5):
        log(f"{key}: the square did not load")
        return None
    lua(lab, EMPTY_PACK)
    time.sleep(1.0)
    lua(lab, SHOW % (key, x, y, "true"))
    time.sleep(1.0)
    shown = lua(lab, SHOW % (key, x, y, "false"))
    deadline = time.time() + 20
    st = state(lab, row)
    while st[0] != "true" and time.time() < deadline:
        time.sleep(0.5)
        st = state(lab, row)
    log(f"{key} ({room}, {ctype}): {shown}; the mod's visit {st[0]}, record {st[3]} items looted {st[4]}")
    if take and int(st[1]) > 0:
        lab.x("mousemove", *TAKE_ALL)
        lab.pointer(["click", *map(str, TAKE_ALL)])
        deadline = time.time() + 60
        while time.time() < deadline:
            time.sleep(1)
            st = state(lab, row)
            if int(st[1]) == 0:
                break
        time.sleep(4)
        st = state(lab, row)
        log(f"  taken: {st[1]} left, engine looted {st[2]}, record {st[3]} items looted {st[4]} at {st[5]}")
    return st


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    sub = ap.add_subparsers(dest="cmd", required=True)
    o = sub.add_parser("options")
    o.add_argument("--interval", default="1")
    o.add_argument("--max", default="20")
    o.add_argument("--seen", default="0")
    s = sub.add_parser("survey")
    s.add_argument("--out", required=True)
    s.add_argument("--x0", type=int, default=0)
    s.add_argument("--y0", type=int, default=0)
    s.add_argument("--x1", type=int, default=0)
    s.add_argument("--y1", type=int, default=0)
    s.add_argument("--points", help="x,y;x,y;... instead of a grid")
    s.add_argument("--step", type=int, default=30)
    s.add_argument("--reach", type=int, default=16)
    for name in ("loot", "round"):
        p = sub.add_parser(name)
        p.add_argument("file")
        p.add_argument("--limit", type=int, default=22)
        p.add_argument("--skip", type=int, default=0)
        if name == "round":
            p.add_argument("--nights", type=int, default=2)
    sub.add_parser("status")
    args = ap.parse_args()
    lab = Lab(pathlib.Path(args.root).resolve())

    def log(text):
        print(text, flush=True)

    if args.cmd == "options":
        print(lua(lab, OPTIONS % ((args.interval, args.max, args.seen) * 2)))
    elif args.cmd == "survey":
        survey(lab, args)
    elif args.cmd == "status":
        print(lua(lab, STATUS))
    elif args.cmd == "loot":
        for row in pick(args.file, args.limit + args.skip)[args.skip:]:
            visit(lab, row, True, log)
    elif args.cmd == "round":
        lua(lab, "local gt = getGameTime() gt:setNightsSurvived(gt:getNightsSurvived() + %d) return gt:getWorldAgeHours()" % args.nights)
        log("the world's age moved on %d nights" % args.nights)
        time.sleep(3)
        for row in pick(args.file, args.limit + args.skip)[args.skip:]:
            visit(lab, row, True, log)


if __name__ == "__main__":
    main()
