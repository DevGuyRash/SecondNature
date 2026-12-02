-- Lab-only RSP-04/MEM-07/DAT-05: client clock, away gaps, restock uncertainty and invalidation.
-- Run: tools/lab.py --root R lua - < lab/serverstate.lua
-- Reads only by default. SERVERBATCH_INDEX="before" captures references, "after" compares
-- after a real server sandbox edit; all setup changes only a lab world (serverbatch.md).
-- SERVERBATCH_AWAY_EXPECT=0 or 1 checks away gaps since SERVERBATCH_SINCE (world hours).
if not isClient() then return "FAIL client expected true; measured false" end
local J = require "KnoxAtlas/Journal"
local R = require "KnoxAtlas/Restock"
local O = require "KnoxAtlas/Options"
local I = require "KnoxAtlas/Index"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local now = getGameTime():getWorldAgeHours()
local out = {}
local function check(name, got, want)
    out[#out + 1] = string.format("%s: expected %s; measured %s %s", name, tostring(want), tostring(got), got == want and "OK" or "FAIL")
end
out[#out + 1] = string.format("client world hours measured %.6f; compare bracketed server readings", now)
check("world setting persisted", O.get("arrive"), 30)
check("world setting source", O.source("arrive"), "world")
local rules = R.rules()
check("server interval", rules.interval, 3)
check("server seen hours", rules.seenHours, 1)
check("mechanics verified", R.verdict and R.verdict.state, "verified")
-- Pure prediction with fixed inputs, not a claim about any real container or zone.
-- Hand: at 51.75, next multiple of 3 is 54; 54 - 51.75 = 2.25.
local a = R.status(rules, { at = 51.5, items = 0 }, { zone = "TownZone", built = false, safehouse = false }, 51.75)
check("fixed example waiting", a.state, "waiting")
check("fixed example hours", a.hours, 2.25)
-- At 54.5 a check boundary passed, but whether anybody was there is unknown.
local b = R.status(rules, { at = 51.5, items = 0 }, { zone = "TownZone", built = false, safehouse = false }, 54.5)
check("fixed example past check", b.state, "possible")
check("unknown occupancy/phase", b.unsure, true)
if SERVERBATCH_SINCE == nil or SERVERBATCH_AWAY_EXPECT == nil then
    out[#out + 1] = "BLOCKED away comparison: set SERVERBATCH_SINCE and SERVERBATCH_AWAY_EXPECT from the batch record after reconnect"
else
    local n = 0
    for _, e in ipairs(J.entries) do
        if e.kind == "gap" and e.why == "away" and e.at > SERVERBATCH_SINCE then
            n = n + 1
            out[#out + 1] = string.format("away interval: expected at-since >1; measured since %.6f at %.6f delta %.6f", e.since, e.at, e.at - e.since)
        end
    end
    check("new away gaps", n, SERVERBATCH_AWAY_EXPECT)
end
if SERVERBATCH_INDEX == "before" then
    if I.busy() or not I.ready then return table.concat(out, "\n") .. "\nBLOCKED: wait for index ready" end
    SERVERBATCH_REFS = { items = Items.byType, buildings = World.buildings, epoch = I.epoch }
    out[#out + 1] = "index baseline captured; expected ready with no rebuild in progress"
elseif SERVERBATCH_INDEX == "after" then
    if not SERVERBATCH_REFS then return table.concat(out, "\n") .. "\nBLOCKED: before snapshot missing (Lua restarted?)" end
    check("index ready", I.ready, true)
    check("index idle", I.busy(), false)
    check("epoch advanced", I.epoch > SERVERBATCH_REFS.epoch, true)
    check("items same table", Items.byType == SERVERBATCH_REFS.items, true)
    check("buildings same table", World.buildings == SERVERBATCH_REFS.buildings, true)
    out[#out + 1] = "Record log fingerprint changed partitions: expected loot alone for FoodLootNew; lootRule alone for RuralLooted"
end
return table.concat(out, "\n")
