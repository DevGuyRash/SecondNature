-- Restock rules, revisits, pooling across groups and respawn hypotheses. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] revisit_restock
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Util = require "KnoxAtlas/Util"
local Restock = require "KnoxAtlas/Restock"
local Roads = require "KnoxAtlas/Roads"
local Memory = require "KnoxAtlas/Memory"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
local Travel = require "KnoxAtlas/Travel"
T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local town2 = T.town2

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function names()
    local out = {}
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do out[#out + 1] = s.name end
    return table.concat(out, ",")
end
local function stopNamed(name) for _, s in ipairs(Route.plan.stops) do if s.name == name then return s end end end
local function seen(items, at, extra)
    local n = 0
    for _, v in pairs(items) do n = n + v end
    local r = { key = "10,10,0:crate:0", x = 10, y = 10, z = 0, type = "crate", building = "b1", items = items, count = n, at = at }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end

-- Restock: zombie.LootRespawn.checkChunk / respawnInChunk / respawnInContainer -----
local rules = { interval = 168, maxItems = 5, seenHours = 0, construction = true }
local town = { zone = "TownZone", seenHours = 999, built = false }
local function status(c, place, now, r) return Restock.status(r or rules, c, place or town, now) end
test("restock is off when the sandbox interval is 0", function() eq(status({ at = 0, items = 0 }, nil, 999, { interval = 0, maxItems = 5, seenHours = 0 }).state, "off") end)
test("restock check passes at each multiple of the interval", function()
    eq(status({ at = 100, items = 2, looted = true }, nil, 167.9).state, "waiting")
    near(status({ at = 100, items = 2, looted = true }, nil, 150).hours, 18)
    eq(status({ at = 100, items = 2, looted = true }, nil, 168).state, "possible")
    eq(status({ at = 170, items = 2, looted = true }, nil, 300).state, "waiting", "seen after the last check")
end)
test("a container holding the limit does not restock, one fewer does", function()
    eq(status({ at = 0, items = 5, looted = true }, nil, 200).state, "blocked")
    eq(status({ at = 0, items = 4, looted = true }, nil, 200).state, "possible")
end)
test("only town zones and trailer parks restock", function()
    for _, zone in ipairs({ "TownZone", "TownZones", "TrailerPark" }) do eq(status({ at = 0, items = 0, looted = true }, { zone = zone }, 200).state, "possible", zone) end
    for _, zone in ipairs({ "Forest", "Nav", "Vegitation" }) do eq(status({ at = 0, items = 0, looted = true }, { zone = zone }, 200).state, "never", zone) end
    -- The game skips a square with no zone (LootRespawn: getZone() null jumps past the respawn).
    eq(Restock.status(rules, { at = 0, items = 0 }, { zone = nil }, 200).state, "never", "no zone at the square")
    -- Where it is could not be asked at all: not known, not "never".
    eq(Restock.status(rules, { at = 0, items = 0 }, nil, 200).state, "unknown", "the lookup did not happen")
end)
test("a claimed safehouse does not restock when the server says so", function()
    local r = { interval = 168, maxItems = 5, seenHours = 0, safehouse = true }
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", safehouse = true }, 200, r).why, "safehouse")
    r.safehouse = false
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", safehouse = true }, 200, r).state, "possible")
end)
test("untouched, player-built and construction containers are excluded", function()
    eq(status({ at = 0, items = 0, looted = false }, nil, 200).why, "untouched")
    eq(status({ at = 0, items = 0, looted = true, playerMade = true }, nil, 200).why, "playerMade")
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", built = true }, 200).why, "construction")
end)
test("with a seen-hours rule a passed check is only ever a maybe", function()
    local r = { interval = 168, maxItems = 5, seenHours = 24, construction = false }
    eq(status({ at = 100, items = 0, looted = true }, nil, 150, r).state, "waiting")
    local s = status({ at = 100, items = 0, looted = true }, nil, 200, r)
    eq(s.state, "possible") eq(s.unsure, true)
    eq(status({ at = 100, items = 0, looted = true }, nil, 200).unsure, nil)
end)
test("a rule the game does not have is unknown, not off", function()
    eq(status({ at = 0, items = 0 }, nil, 999, { maxItems = 5, seenHours = 0 }).state, "unknown")
    eq(status({ at = 0, items = 0 }, nil, 999, { interval = 168, seenHours = 0 }).state, "unknown")
end)
test("a client that cannot know about looting does not call it untouched", function()
    eq(status({ at = 0, items = 0 }, nil, 200).state, "possible")
end)

-- Versioned restock mechanics (RSP-02): the table of what 42.22.2's zombie.LootRespawn does, checked against the build --
test("the restock rules are verified on the build they were read from, and unverified on any other", function()
    local options = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    local function check(build, client, drop)
        return Restock.verify({ build = build, client = client, option = function(name) if name == drop then return nil end return options[name] end,
            serverOption = function(name) return name == "SafehousePreventsLootRespawn" and true or nil end })
    end
    -- "42.22.2 3d39148846" is what the game gave in this build (docs/capabilities.json); anything may follow it.
    eq(check("42.22.2 3d39148846", false).state, "verified")
    eq(check("42.22.2 3d39148846 something else", true).state, "verified")
    local other = check("42.23.0 3d39148846", false)
    eq(other.state, "unverified") eq(other.why[1], "build 42.23.0 3d39148846")
    eq(check("42.22.21 3d39148846", false).state, "unverified", "a longer number that starts with the same digits is another build")
    eq(check("42.22.2 ffffffffff", false).why[1], "revision of 42.22.2", "the same number from another revision")
    eq(check("42.22", false).state, "unverified")
    local lacking = check("42.22.2 3d39148846", false, "MaxItemsForLootRespawn")
    eq(lacking.state, "unverified") eq(lacking.why[1], "option MaxItemsForLootRespawn", "a build without an option it reads is not this build")
    local noServer = Restock.verify({ build = "42.22.2 3d39148846", client = true, option = function(name) return options[name] end, serverOption = function() return nil end })
    eq(noServer.why[1], "server option SafehousePreventsLootRespawn", "a multiplayer client reads the server's safehouse rule")
    eq(Restock.verify({ build = "42.22.2 3d39148846", client = false, option = function(name) return options[name] end, serverOption = function() error("single player has no server options") end }).state, "verified")
end)
test("on an unverified build nothing is claimed about restocking, not even that it is off", function()
    local r = { interval = 168, maxItems = 5, seenHours = 0, construction = true, unverified = true }
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "unverified")
    r.interval = 0
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "unverified", "an interval of 0 is only 'off' where the table says so")
    r.unverified = nil
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "off")
end)
test("the table names exactly the options the code reads, and every fact says where it was read from", function()
    local asked = {}
    local realOptions = getSandboxOptions
    getSandboxOptions = function() return { getOptionByName = function(_, name) asked[#asked + 1] = name return { getValue = function() return 1 end } end } end
    local realClient = isClient
    isClient = function() return false end
    Restock.verdict = nil
    Restock.rules()
    getSandboxOptions, isClient = realOptions, realClient
    table.sort(asked)
    local declared = {}
    for _, o in ipairs(Restock.MECHANICS.options) do declared[#declared + 1] = o.name end
    table.sort(declared)
    eq(table.concat(asked, ","), table.concat(declared, ","), "what Restock.rules reads against what the table declares")
    local ids = {}
    for _, f in ipairs(Restock.MECHANICS.facts) do
        assert(f.id and #f.rule > 20 and #f.where > 10, "a fact without its rule or its source: " .. tostring(f.id))
        ids[#ids + 1] = f.id
    end
    -- The facts read from the class (javap -c zombie.LootRespawn, 42.22.2), in the order of the code.
    eq(table.concat(ids, ","), "side,off,schedule,zone,construction,seen,safehouse,container,comparator,yield")
    eq(Restock.MECHANICS.build, "42.22.2")
end)
test("the comparator in the table is the one the code applies: fewer than the limit, not at most", function()
    -- respawnInContainer: `if (size >= max) return;`, so 4 of 5 may refill and 5 of 5 may not.
    eq(Restock.MECHANICS.facts[9].id, "comparator")
    eq(status({ at = 0, items = 4, looted = true }, nil, 200).state, "possible")
    eq(status({ at = 0, items = 5, looted = true }, nil, 200).state, "blocked")
end)


-- Revisits ---------------------------------------------------------------------------------
local Revisit = require "KnoxAtlas/Revisit"
test("revisit groups: a Beta(1,1) mean, one outcome per building and window, rules generations apart", function()
    Revisit.reset()
    local key = Revisit.groupKey(Revisit.generation({ interval = 0, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    eq(Revisit.estimate(key), 0.5, "no evidence: the prior's half")
    eq(Revisit.observe(key, "b1", 100, true), "counted")
    eq(Revisit.observe(key, "b1", 110, true), "correlated", "the same building in the same day is the same evidence")
    eq(Revisit.observe(key, "b1", 130, false), "counted", "the next day is another window")
    eq(Revisit.observe(Revisit.groupKey(Revisit.generation({ interval = 0, maxItems = 5, seenHours = 0 }), false, "bedroom", 30), "b1", 135, true), "correlated",
        "another room in the same building and day is the same refill")
    local p, n = Revisit.estimate(key)
    near(p, 2 / 4, 1e-9, "(1 + 1) / (2 + 2)") eq(n, 2)
    local other = Revisit.groupKey(Revisit.generation({ interval = 24, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    eq(other ~= key, true) eq(select(2, Revisit.estimate(other)), 0, "a new rules generation starts with nothing")
    eq(Revisit.groupKey("g", false, "kitchen", 30) ~= Revisit.groupKey("g", true, "kitchen", 30), true, "single player and multiplayer apart")
    eq(Revisit.bucket(23), 1) eq(Revisit.bucket(24), 2) eq(Revisit.bucket(5000), 5)
end)
test("revisit advice is words until enough outcomes, buildings and windows, and forecasts beating a half", function()
    Revisit.reset()
    local key = "g|sp|kitchen|2"
    eq(Revisit.advice(key).text, "revisit_sparse")
    -- 120 outcomes, 30 buildings, 12 windows, new contents 4 times in 5: forecasts learn it.
    for i = 1, 120 do Revisit.observe(key, "b" .. (i % 30), i * 24, i % 5 ~= 0) end
    local a = Revisit.advice(key)
    eq(a.text, "revisit_likely") eq(Revisit.calibrated(key), true)
    near(a.p, 80, 1, "about 4 in 5, as a percentage now")
    local other = "h|sp|kitchen|2"
    for i = 1, 10 do Revisit.observe(other, "z", 10000 + i * 24, i % 2 == 0) end
    eq(Revisit.calibrated(other), false, "outcomes under other rules do not calibrate these")
    Revisit.reset()
    for i = 1, 120 do Revisit.observe(key, "only", i * 24, i % 5 ~= 0) end
    eq(Revisit.calibrated(key), false, "one building is not enough, however many visits") eq(Revisit.advice(key).p, nil)
    local rows = Revisit.rows()
    Revisit.load(rows)
    eq(select(2, Revisit.estimate(key)), 120, "kept") eq(Revisit.scope(key).nb, 1)
    eq(Revisit.observe(key, "only", 120 * 24, true), "correlated", "a building and day already counted is not counted again after a reload")
    Revisit.reset()
end)

-- Pooling across groups, world generations and rules followed during play (RSP-09, RSP-12, DAT-02) ----------------
-- A scope with enough evidence across buildings and windows, and groups of given outcomes, as saved rows.
local function pooled(groups, scope)
    local rows = { { t = "scope", id = scope or "g|sp", n = 100, brier = 0, base = 0, buildings = { "a", "b", "c", "d" }, windows = { 1, 2, 3 } } }
    -- Each group's outcomes came from two windows (as saved since pooling counts the windows
    -- of the outcomes it borrows), unless the test says otherwise.
    for key, sf in pairs(groups) do rows[#rows + 1] = { t = "group", key = key, s = sf[1], f = sf[2], w = sf[3] or { 1, 2 } } end
    Revisit.load(rows)
end
test("a sparse group borrows from compatible groups beside it, with a prior worth a few outcomes only", function()
    -- Three kinds of room at the same elapsed time found new contents 8, 6 and 7 times in 10. Together 21 in 30:
    -- a Beta(1, 1) prior makes their mean (1 + 21) / (2 + 30) = 22/32 = 0.6875, worth 30 / 5 = 6 outcomes.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    local pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "pooled") near(pool.mean, 0.6875, 1e-9) near(pool.strength, 6, 1e-9) eq(pool.outcomes, 30) eq(pool.groups, 3)
    -- Agreement check: Q = 2 * (8 - 7)^2 / (10 * 0.7 * 0.3) = 0.952 against 5.991 (chi-square, 2 degrees of freedom).
    near(pool.q, 2 / 2.1, 1e-9)
    local p, n = Revisit.estimate("g|sp|garage|2")
    near(p, 0.6875, 1e-9, "no outcomes of its own: the prior's mean") eq(n, 0)
    Revisit.groups["g|sp|garage|2"] = { s = 1, f = 1 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    -- (6 * 0.6875 + 1) / (6 + 2) = 5.125 / 8, not the (1 + 1) / (2 + 2) = 0.5 of a Beta(1, 1) prior.
    p, n = Revisit.estimate("g|sp|garage|2")
    near(p, 0.640625, 1e-9) eq(n, 2)
    -- The group's own outcomes are not also the prior's: asking about a member leaves it out; and
    -- the garage's 2 are too few to test, so they do not lend either: bedroom 10 + store 10.
    eq(Revisit.pool("g|sp|kitchen|2").outcomes, 20)
    -- A group in another time bucket, mode or rules generation is not a sibling.
    eq(Revisit.pool("g|sp|garage|3").state, "own") eq(Revisit.pool("g|mp|garage|2").state, "own") eq(Revisit.pool("h|sp|garage|2").state, "own")
    Revisit.reset()
end)
test("a group that agrees with the others is pooled with them; one that does not is split off and the answer widened", function()
    -- Siblings 8, 6 and 7 in 10 and this group 9 in 10: p-bar = 30 / 40 = 0.75, Q = (0.25 + 2.25 + 0.25 + 2.25) / 1.875 = 2.667 against 7.815.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 }, ["g|sp|garage|2"] = { 9, 1 } })
    local pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "pooled") near(pool.q, 2.6667, 1e-3)
    near((Revisit.estimate("g|sp|garage|2")), (6 * 0.6875 + 9) / (6 + 10), 1e-9, "(6 * 22/32 + 9) / 16")
    -- Siblings 9, 1 and 5 in 10: p-bar = 0.5, Q = (16 + 16 + 0) / 2.5 = 12.8 against 5.991: they are not one model.
    pooled({ ["g|sp|kitchen|2"] = { 9, 1 }, ["g|sp|bedroom|2"] = { 1, 9 }, ["g|sp|store|2"] = { 5, 5 } })
    pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "split") near(pool.q, 12.8, 1e-9)
    near((Revisit.estimate("g|sp|garage|2")), 0.5, 1e-9, "a split group borrows nothing")
    eq(Revisit.advice("g|sp|garage|2").text, "revisit_conflict", "and has no estimate of its own to give yet")
    Revisit.groups["g|sp|garage|2"] = { s = 12, f = 0 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    local a = Revisit.advice("g|sp|garage|2")
    eq(a.conflict, true) eq(a.p, nil, "no percentage while the groups disagree, however well calibrated") eq(a.text, "revisit_likely")
    Revisit.reset()
end)
test("pooling needs enough groups, outcomes, buildings and windows, and says words, never a percentage, for what it borrowed", function()
    -- One sibling only: nothing is borrowed.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 } })
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    -- Two siblings with 4 outcomes between them: not enough.
    pooled({ ["g|sp|kitchen|2"] = { 3, 1 }, ["g|sp|bedroom|2"] = { 0, 0 } })
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    -- Enough outcomes from one building and one window: a crowd in one place is one piece of evidence.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    Revisit.scores["g|sp"].buildings, Revisit.scores["g|sp"].nb, Revisit.scores["g|sp"].nw = { a = true }, 1, 1
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    Revisit.scores["g|sp"].nb, Revisit.scores["g|sp"].nw = 4, 3
    local a = Revisit.advice("g|sp|garage|2")
    eq(a.text, "revisit_pooled_likely") eq(a.pooled, true) eq(a.n, 30) eq(a.p, nil, "words only: the numbers are the others'")
    -- What a group borrowed is there only while it has little of its own: its own ten outcomes speak for themselves.
    Revisit.groups["g|sp|garage|2"] = { s = 8, f = 2 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    eq(Revisit.advice("g|sp|garage|2").text, "revisit_likely")
    Revisit.reset()
end)
test("pooled groups are the same after saving and loading, and a let-go group leaves its parent", function()
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    local rows = Revisit.rows()
    Revisit.load(rows)
    near(Revisit.pool("g|sp|garage|2").mean, 0.6875, 1e-9)
    local most = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 3
    -- A fourth group under other rules makes room by letting go of one of those: the other-scope one first.
    Revisit.observe("h|sp|kitchen|2", "bx", 1, true)
    Revisit.MOST_GROUPS = most
    local left = 0
    for _ in pairs(Revisit.members["g|sp|*|2"] or {}) do left = left + 1 end
    eq(left, 2, "the group that was let go is no longer anyone's sibling")
    Revisit.reset()
end)
test("a changed world starts a new generation, apart from the old, and unknown is not a change", function()
    Revisit.reset()
    local rules = { interval = 168, maxItems = 5, seenHours = 0 }
    eq(Revisit.generation(rules), "168/5/0", "generation 0 keeps the key evidence was kept under before")
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY", seed = "abc", cells = "0,0,5,5" })), "first")
    Revisit.observe(Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30), "b1", 100, true)
    local old = Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30)
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY", seed = "abc", cells = "0,0,5,5" })), "same")
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY" })), "same", "a multiplayer client cannot read the seed: not known is not changed")
    eq(Revisit.world.seed, "abc", "and what was known stays known")
    local result, changed = Revisit.noteWorld({ maps = "Muldraugh, KY;Riverside, KY", seed = "abc" })
    eq(result, "changed") eq(table.concat(changed, ","), "maps") eq(Revisit.worldEpoch, 1)
    eq(Revisit.generation(rules), "168/5/0/w1")
    local new = Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30)
    eq(select(2, Revisit.estimate(new)), 0, "the new generation starts with nothing") eq(select(2, Revisit.estimate(old)), 1, "and the old one is kept, not deleted")
    result, changed = Revisit.noteWorld({ maps = "Muldraugh, KY;Riverside, KY", seed = "other" })
    eq(result, "changed") eq(changed[1], "seed") eq(Revisit.generation(rules), "168/5/0/w2")
    Revisit.load(Revisit.rows())
    eq(Revisit.worldEpoch, 2, "kept") eq(Revisit.world.seed, "other") eq(select(2, Revisit.estimate(old)), 1)
    eq(Revisit.accept({ t = "world", epoch = -1 }), nil) eq(Revisit.accept({ t = "world", epoch = 1, maps = 5 }), nil)
    Revisit.reset()
    eq(Revisit.worldEpoch, 0, "starting over is a new history")
end)
test("a container seen under another world generation is a new baseline, not a change", function()
    Memory.reset()
    Memory.observe(seen({ Axe = 1 }, 10), true)
    local r, change, old, rebased = Memory.observe(seen({ Nail = 5 }, 50, { epoch = 1 }), true)
    eq(change, nil) eq(rebased, true) eq(r.epoch, 1) eq(r.change, nil) eq(Memory.countOf(old, "Axe"), 1)
    r, change, old, rebased = Memory.observe(seen({ Nail = 7 }, 90, { epoch = 1 }), true)
    eq(rebased, false) eq(change.added.Nail, 2, "compared again from the visit after")
    Memory.reset()
end)
test("a change in the loot rules, during play or between sessions, is noticed and separates evidence", function()
    Revisit.reset()
    local rules = { interval = 168, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    eq((Revisit.noteRules(rules)), "first")
    eq((Revisit.noteRules(rules)), "same")
    eq((Revisit.noteRules({ interval = 168, maxItems = 5, seenHours = 0, safehouse = false })), "same", "an option that cannot be read now is not a change")
    local result, changed = Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = true, safehouse = false })
    eq(result, "changed") eq(table.concat(changed, ","), "interval") eq(Revisit.rulesEpoch, 0, "the interval is in a group's key already")
    eq(Revisit.generation({ interval = 72, maxItems = 5, seenHours = 0 }), "72/5/0")
    result, changed = Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = false })
    eq(result, "changed") eq(changed[1], "construction") eq(Revisit.rulesEpoch, 1, "what the construction rule says is not in the key: a generation of its own")
    eq(Revisit.generation({ interval = 72, maxItems = 5, seenHours = 0 }), "72/5/0/r1")
    Revisit.load(Revisit.rows())
    eq(Revisit.rulesEpoch, 1) eq(Revisit.rulesSeen.construction, false) eq((Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = false })), "same", "a change between sessions is noticed against what was kept")
    eq((Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = true })), "changed")
    eq(Revisit.rulesEpoch, 2)
    eq(Revisit.accept({ t = "rules", epoch = 1, construction = "yes" }), nil)
    Revisit.reset()
end)
test("every change of the loot rules, A to B and back to A, is a new serial; a changed world does not throw away what was weighed about the interval", function()
    Revisit.reset()
    local a = { interval = 168, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    local b = { interval = 72, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    eq((Revisit.noteRules(a)), "first") eq(Revisit.rulesSerial, 0)
    eq((Revisit.noteRules(b)), "changed") eq(Revisit.rulesSerial, 1)
    eq((Revisit.noteRules(a)), "changed") eq(Revisit.rulesSerial, 2, "the same numbers again are not the same time")
    eq((Revisit.noteRules(a)), "same") eq(Revisit.rulesSerial, 2)
    Revisit.load(Revisit.rows())
    eq(Revisit.rulesSerial, 2, "kept")
    Revisit.reset()
    Revisit.weigh(100, true) Revisit.weigh(100, true)
    local n = Revisit.hypo.n
    Revisit.noteWorld({ maps = "A" }) Revisit.noteWorld({ maps = "B" })
    eq(Revisit.hypo.n, n, "what was weighed is kept: the interval is a rule of the server, not of how the world was generated")
    Revisit.reset()
end)
test("a generation that is no longer used does not leave its scores behind, nor an empty parent", function()
    Revisit.reset()
    local most = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 2
    Revisit.observe("old|sp|kitchen|2", "b1", 1, true)
    Revisit.observe("new|sp|kitchen|2", "b1", 30, true)
    eq(Revisit.scores["old|sp"] ~= nil, true) eq(Revisit.members["old|sp|*|2"] ~= nil, true)
    -- A third group: past the most, the one of the other generation goes, and with it its scope and parent.
    Revisit.observe("new|sp|bedroom|2", "b2", 60, false)
    Revisit.MOST_GROUPS = most
    eq(Revisit.groups["old|sp|kitchen|2"], nil) eq(Revisit.scores["old|sp"], nil) eq(Revisit.members["old|sp|*|2"], nil)
    eq(Revisit.scores["new|sp"] ~= nil, true, "the scope being used keeps its scores") eq(Revisit.scores["new|sp"].n, 3 - 1)
    -- A scope with scores but no group left in a saved file is not read back.
    local rows = Revisit.rows()
    rows[#rows + 1] = { t = "scope", id = "stray|sp", n = 5, brier = 1, base = 1, buildings = { "x" }, windows = { 1 } }
    Revisit.load(rows)
    eq(Revisit.scores["stray|sp"], nil) eq(Revisit.scores["new|sp"] ~= nil, true)
    Revisit.reset()
end)


-- Respawn interval hypotheses -------------------------------------------------------------------
local Hypotheses = require "KnoxAtlas/Hypotheses"
test("hypotheses: revisits narrow the interval to a range; beyond every candidate is something else, not the largest", function()
    local h = Hypotheses.new()
    eq(Hypotheses.range(h), nil, "no revisits, nothing to say")
    -- True interval two days: nothing new after a day, something new after three days.
    for _ = 1, 8 do Hypotheses.observe(h, 30, false) Hypotheses.observe(h, 80, true) end
    local r = Hypotheses.range(h, 0.8, 10)
    eq(r[1], 48) eq(r[2], 72, "two to three days")
    -- True interval past every candidate: nothing new even after six weeks.
    local g = Hypotheses.new()
    for _ = 1, 12 do Hypotheses.observe(g, 1000, false) end
    local none, why = Hypotheses.range(g, 0.8, 10)
    eq(none, nil) eq(why, "never", "no respawn fits best (0.95 a revisit against 0.5 for 30 days); the largest candidate is not offered")
    -- No respawn, revisits from 6 to 120 hours, nothing new: never beats every interval.
    local n = Hypotheses.new()
    for k = 1, 30 do Hypotheses.observe(n, 6 + (k % 20) * 6, false) end
    eq(select(2, Hypotheses.range(n, 0.8, 10)), "never")
    local sum = 0
    for _, w in ipairs(g.w) do sum = sum + w end
    near(sum, 1, 1e-9, "shares add up to one")
end)

test("review: a detour is compared with the route as it is from where the player is now", function()
    Roads.build({}) px, py = 0, 0
    Route.goTo({ name = "A", x = 500, y = 0 })
    Route.pause()
    px, py = 250, 0
    local got
    Route.preview(function() return Route.addStop({ name = "B", x = 375, y = 100 }, "best") end, function(p) got = p end)
    near(got.before, 250, 1e-6, "250 left, not the 500 planned from the start")
    near(got.length - got.before, math.sqrt(125 ^ 2 + 100 ^ 2) * 2 - 250, 1e-6, "the detour by straight lines")
end)
test("review: a route deleted and saved again under its name does not take up the old trip", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q1", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Run"))
    Route.plan.stops[1].done = true
    Places.removeRoute("Run")
    Places.saveRoute("Run", { stops = { { id = 1, name = "New", x = 9, y = 9 } }, vias = {}, avoid = {} })
    Places.keepProgress(Route.plan)
    eq(Places.progress.Run, nil, "the old trip is not the new route's")
end)
test("review: the time interval uses t for 11 degrees; a new rules generation can learn when groups are full", function()
    Travel.load({})
    for _ = 1, 12 do Travel.addLeg(100, 120) end
    local lo = Travel.interval(100)
    near(lo, 120 * math.exp(-1.796 * 0.1 * math.sqrt(1 + 1 / 12)), 1e-6)
    Revisit.reset()
    local saved = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 3
    for i = 1, 3 do Revisit.observe("old|sp|r" .. i .. "|1", "b" .. i, i * 24, true) end
    Revisit.observe("new|sp|kitchen|1", "z", 9999, true)
    eq(select(2, Revisit.estimate("new|sp|kitchen|1")), 1, "it learns; the smallest old group made room")
    Revisit.MOST_GROUPS = saved
    Revisit.reset()
    Travel.load({})
end)

test("explore seed 7: the way back stays last when it was reached and the order is shortened", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 300, y = 100 }) Route.addStop({ name = "B", x = 100, y = 100 }, "last") Route.addStop({ name = "C", x = 200, y = 100 }, "last")
    Route.setReturn(true)
    Route.setDone(stopNamed("Back"), true)
    Route.optimise()
    eq(Route.plan.stops[#Route.plan.stops].back, true, "still last")
    Route.reverse()
    eq(Route.plan.stops[#Route.plan.stops].back, true)
end)

test("explore seed 3: a saved route whose order held only because a stop was reached is put right on load", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    Route.setDone(stopNamed("A"), true) Route.moveStop(stopNamed("B"), 1)
    eq(names(), "B,A", "allowed while A is reached")
    Places.saveRoute("Loop", Route.export())
    Route.load(Places.findRoute("Loop"))
    eq(Route.orderProblem(Route.plan.stops), nil, "the rule holds on the new trip") eq(names(), "A,B") eq(Route.lastRepair, 1)
end)

test("explore seed 11: two stops cannot each come after the other, even while one is reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setDone(stopNamed("B"), true)
    eq(Route.setRule(stopNamed("A"), "after", stopNamed("B").id), true, "allowed: B is reached")
    local ok, why = Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    eq(ok, false, "a loop is refused") eq(why, "after")
    Route.setReturn(true)
    ok = Route.setRule(stopNamed("A"), "after", stopNamed("Back").id) eq(ok, false, "nothing comes after the way back")
end)
test("review: the interval model counts a tick inside a gap shorter than the interval", function()
    local h = Hypotheses.new()
    -- Revisits every 30 hours under a 72-hour rule: 30/72 of them straddle a tick and half
    -- of those refill, about 1 in 4 (7 of 30 here). Worked by hand from the likelihoods,
    -- the shortest range holding 80% of the belief in intervals is 2 to 7 days.
    for k = 1, 30 do Hypotheses.observe(h, 30, k % 4 == 0) end
    local r = Hypotheses.range(h, 0.8, 10)
    eq(r and r[1], 48) eq(r and r[2], 168, "the real interval, 72, is inside")
end)

test("repairing a loaded order never moves a locked stop, and says when a rule is left broken", function()
    local A = { id = 1, name = "A" }
    local B = { id = 2, name = "B", after = 1 }
    local L = { id = 3, name = "L", locked = true }
    local stops = { B, L, A }
    local moves, kept = Route.repairOrder(stops)
    eq(moves, 0) eq(kept, false, "B would have to cross L") eq(stops[2], L, "L where it was")
    stops = { B, A, L }
    moves, kept = Route.repairOrder(stops)
    eq(moves, 1) eq(kept, true) eq(stops[1], A) eq(stops[3], L)
end)
test("renaming a saved route renames the trip being followed on it, for saving and undo", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q", x = 100, y = 100 }, { id = 2, name = "R", x = 200, y = 100 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Run"))
    Route.moveStop(Route.plan.stops[2], 1)
    Route.dirty = false
    Places.renameRoute("Run", "Jog")
    eq(Route.plan.name, "Jog") eq(Route.dirty, true, "saved with the new name")
    Route.undoLast()
    eq(Route.plan.name, "Jog", "undo keeps the name it has now")
end)

test("revisit pairs past the most kept: the first counted go first, never the window being counted", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 3
    Revisit.observe("g|sp|k|1", "a", 0, true) Revisit.observe("g|sp|k|1", "b", 24, true) Revisit.observe("g|sp|k|1", "c", 48, true)
    Revisit.observe("g|sp|k|1", "d", 72, true)
    eq(Revisit.seenCount, 3, "kept to the most") eq(Revisit.seen["g|sp/a@0"], nil, "the first counted went") eq(Revisit.seen["g|sp/d@3"], true)
    for _, b in ipairs({ "e", "f", "g" }) do Revisit.observe("g|sp|k|1", b, 72, true) end
    eq(Revisit.observe("g|sp|k|1", "e", 73, true), "correlated", "pairs of the window being counted are kept, past the most if need be")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

test("nothing is saved while saved places are still being read", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Jog", { stops = { { id = 1, name = "Q", x = 1, y = 1 } }, vias = {}, avoid = {} })
    local step = Places.loadJob()
    step() -- part way
    eq(Places.loading, true)
    Places.add("Mid-load", 5, 5, 0, "map_star")
    while not step() do end
    eq(Places.findRoute("Jog") ~= nil, true, "the route not yet read was not written over")
    eq(Places.loading, false)
end)
test("revisit pairs survive many windows past the most kept and read back", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 5
    for w = 0, 30 do Revisit.observe("g|sp|k|1", "b", w * 24, true) end
    eq(Revisit.seenCount, 5)
    local seen = 0
    for _, r in ipairs(Revisit.rows()) do if r.t == "seen" then seen = seen + 1 end end
    eq(seen, 5, "all kept pairs are written")
    Revisit.load(Revisit.rows())
    eq(Revisit.observe("g|sp|k|1", "b", 30 * 24, true), "correlated", "and read back")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

test("revisit pairs at the real limit: more than three times over, all kept pairs are saved and eviction keeps going", function()
    Revisit.reset()
    for k = 0, 6499 do Revisit.observe("g|sp|k|1", "b" .. (k % 50), math.floor(k / 50) * 24, true) end
    eq(Revisit.seenCount <= Revisit.MOST_SEEN + 50, true, "bounded")
    local seen = 0
    for _, r in ipairs(Revisit.rows()) do if r.t == "seen" then seen = seen + 1 end end
    eq(seen, Revisit.seenCount, "every kept pair is written")
    Revisit.reset()
end)

test("coordinates typed in any common way are read; anything else is not", function()
    local function c(text) return { Util.parseCoords(text) } end
    local r = c("10835, 10144") eq(r[1], 10835) eq(r[2], 10144) eq(r[3], nil)
    r = c("10835 10144 1") eq(r[3], 1, "a third number is the floor")
    r = c("x:10835 y:10144 z:-1") eq(r[1], 10835) eq(r[3], -1)
    r = c("(10835,10144)") eq(r[2], 10144)
    eq(Util.parseCoords("axe 2"), nil, "words are not coordinates")
    eq(Util.parseCoords("10835"), nil, "one number is not a point")
    eq(Util.parseCoords("10835, 10144, 1, 2"), nil)
    eq(Util.parseCoords("10835.5, 10144"), nil, "squares are whole numbers")
    eq(Util.parseCoords("200000, 1"), nil, "off any map")
    eq(Util.parseCoords("10835, 10144, 99"), nil, "no such floor")
    r = c("y:10144 x:10835 z:1") eq(r[1], 10835, "labels in any order") eq(r[2], 10144) eq(r[3], 1)
    eq(Util.parseCoords("x:1 x:2 y:3"), nil, "a label twice")
    eq(Util.parseCoords("10835,10144--1"), nil, "a stray minus")
    eq(Util.parseCoords("10835 10144 1-2"), nil)
end)

T.finish()
