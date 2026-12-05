-- Units for Reloading: the rack-free rule, the speeds and seeds the game's timings give, the XP watch
-- and stall budget, wants, receipt serialisation, and the restore planner over a matrix of start states
-- with the step lists worked out by hand. No game or Controller: plain tables in, plain steps out.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
package.loaded["SecondNature/Autopilot/Grid"] = {favorite = function() return false end}
package.loaded["SecondNature/Autopilot/Saved"] = {set = function(player, key, value) player.data[key] = value; return true end}
package.loaded["SecondNature/Autopilot/ScoutMemory"] = {storageSuffix = function() return nil end}
package.loaded["SecondNature/Autopilot/Registry"] = {get = function() return nil end, isPlanned = function(id) return id == "reloading" end, isPlannable = function(id) return id == "reloading" end}
package.loaded["SecondNature/Autopilot/Supplies"] = {}
package.loaded["SecondNature/Autopilot/Options"] = {}
package.loaded["SecondNature/Autopilot/Coexist"] = {owner = function() return nil end}
package.loaded["SecondNature/Autopilot/Alerts"] = {notice = function() end}
package.loaded["SecondNature/Autopilot/Log"] = {event = function() end, error = function() end}
function instanceof() return false end
local Firearms = require "SecondNature/Autopilot/Firearms"
local Runner = require "SecondNature/Autopilot/Runner"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Wants = require "SecondNature/Autopilot/Wants"
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end
local function near(a, b) return math.abs(a - b) < 1e-9 end

test("a magazine seats without racking when a round is chambered or it holds less than one shot", function()
    local g = {chambered = false, perShot = 1}
    assert(Firearms.quiet(g, 0) and not Firearms.quiet(g, 1) and not Firearms.quiet(g, 15))
    g.chambered = true
    assert(Firearms.quiet(g, 15))
    assert(Firearms.quiet({chambered = false, perShot = 3}, 2) and not Firearms.quiet({chambered = false, perShot = 3}, 3), "a burst gun's shot is three rounds")
end)

test("speed is 0.8 + 0.1 x level - 0.05 x panic, and a round takes 625 ms at level 0", function()
    assert(near(Firearms.speed(0, 0), 0.8) and near(Firearms.speed(10, 0), 1.8) and near(Firearms.speed(5, 2), 1.2))
    assert(near(Firearms.seed("fill", 0, 0).ms / 2, 625), "a round in and a round out are 625 ms each")
end)

test("the seeds rank loose over fill over insert at level 0 as 2.4, 1.6 and 1.2 raw XP a second, and keep that order at 5 and 10", function()
    local function perSecond(method, level)
        local s = Firearms.seed(method, level, 0)
        return s.xp / s.ms * 1000
    end
    assert(math.abs(perSecond("loose", 0) - 2.4) < 0.01 and math.abs(perSecond("fill", 0) - 1.6) < 0.01 and math.abs(perSecond("insert", 0) - 1.185) < 0.01)
    for _, level in ipairs({0, 4, 5, 10}) do
        assert(perSecond("loose", level) > perSecond("fill", level) and perSecond("fill", level) > perSecond("insert", level), "order at level " .. level)
    end
end)

test("the odds are 1 in 2 per round filling and 1 per insert below level 5, then 1 in 5 and 1 in 3", function()
    local chance, xp = Firearms.odds("fill", 4)
    assert(chance == 0.5 and xp == 4)
    chance, xp = Firearms.odds("fill", 5)
    assert(chance == 0.2 and xp == 1)
    chance, xp = Firearms.odds("insert", 4); assert(chance == 1 and xp == 4)
    chance, xp = Firearms.odds("insert", 5); assert(near(chance, 1 / 3) and xp == 1)
    chance = Firearms.odds("loose", 9); assert(near(chance, 1 / 3))
end)

test("the XP watch sets a method aside after 10 rounds at 1 in 2, 31 at 1 in 5, 18 at 1 in 3 and 1 when it always pays", function()
    assert(Runner.watchLimit(0.5) == 10 and Runner.watchLimit(0.2) == 31 and Runner.watchLimit(1 / 3) == 18 and Runner.watchLimit(1) == 1)
    assert((0.5) ^ 10 < 0.001 and (0.5) ^ 9 >= 0.001 and (0.8) ^ 31 < 0.001 and (0.8) ^ 30 >= 0.001)
end)

test("the stall budget is 15 seconds or four times the usual gap, whichever is longer", function()
    assert(Runner.stallBudgetFor(625) == 15000 and Runner.stallBudgetFor(0) == 15000 and Runner.stallBudgetFor(nil) == 15000)
    assert(Runner.stallBudgetFor(5000) == 20000 and Runner.stallBudgetFor(1900) == 15000)
end)

test("wants: a family makes the want for a type once, and an unknown id is nothing", function()
    local want = Wants.get("rounds:Base.Bullets9mm")
    assert(want and want.bulk and want.stock and want.param == "Base.Bullets9mm" and Wants.get("rounds:Base.Bullets9mm") == want)
    assert(Wants.get("magazine:Base.9mmClip").stock and not Wants.get("magazine:Base.9mmClip").bulk and Wants.get("gun").stock == false)
    assert(Wants.get("nothing:here") == nil and Wants.get(nil) == nil and Wants.get("rounds") == nil)
    assert(Wants.define({id = "x", label = "x"}) == false and Wants.define({id = "gun", label = "g", match = function() end}) == false)
end)

test("a receipt keeps only numbers, strings and booleans, in tables of them", function()
    local kept = Receipt.plain({a = 1, b = "x", c = true, d = function() end, e = {f = 2, g = {}, h = print}, [{}] = 3, nan = 0 / 0})
    assert(kept.a == 1 and kept.b == "x" and kept.c == true and kept.d == nil and kept.e.f == 2 and kept.e.h == nil and kept.nan == nil)
    local player = {data = {}}
    function player:getModData() return self.data end
    Receipt.save(player, "reloading", {startedAt = 5, guns = {{id = 7}}})
    assert(Receipt.owed(player) and Receipt.owed(player, "reloading") and not Receipt.owed(player, "other"))
    assert(Receipt.get(player, "reloading").guns[1].id == 7)
    Receipt.clear(player, "reloading")
    assert(not Receipt.owed(player) and player.data[Receipt.key] == nil, "nothing owed leaves nothing saved")
    player.data[Receipt.key] = {v = 99, receipts = {x = {}}}
    assert(not Receipt.owed(player), "another layout is not read")
end)

-- The restore planner -------------------------------------------------------------------------------------
local function gun(id, over)
    local g = {id = id, type = "Base.Pistol", key = "Base.Bullets9mm", fed = true, clip = true, clipType = "Base.9mmClip", clipCount = 15,
        count = 15, chambered = false, jammed = false, perShot = 1, max = 15, hasChamber = true}
    for k, v in pairs(over or {}) do g[k] = v end
    return g
end
local function liveGun(g, over)
    local l = {id = g.id, ref = "gun" .. g.id, clip = g.clip, clipCount = g.clip and g.count or 0, count = g.count, chambered = g.chambered,
        jammed = g.jammed, perShot = g.perShot, fed = g.fed, hasChamber = g.hasChamber, max = g.max, inMain = true}
    for k, v in pairs(over or {}) do l[k] = v end
    return l
end
local function mag(id, count, over)
    local m = {id = id, ref = "mag" .. id, type = "Base.9mmClip", key = "Base.Bullets9mm", count = count, max = 15, inMain = true}
    for k, v in pairs(over or {}) do m[k] = v end
    return m
end
local function record(guns, mags, over)
    local r = {guns = guns, mags = mags or {}, keys = {["Base.Bullets9mm"] = true}, rounds = {}, parked = {}, hands = {primary = false, secondary = false}}
    for k, v in pairs(over or {}) do r[k] = v end
    return r
end
local function live(guns, mags, main, over)
    local l = {guns = guns, mags = mags, rounds = {["Base.Bullets9mm"] = {main = main or 0, total = main or 0, items = {}}}, hands = {primary = false}}
    for _, g in ipairs(guns) do if g.id == 1 then l.hands.primary = false end end
    for k, v in pairs(over or {}) do l[k] = v end
    return l
end
local function kinds(r, l, options)
    local seen = {}
    local step = Firearms.plan(r, l, options)
    return step and step.kind, step
end

test("nothing is done when everything is as it started", function()
    local g = gun(1)
    assert(kinds(record({g}, {}), live({liveGun(g)}, {}, 0)) == nil)
end)

test("a gun that started jammed is left jammed; one that started clear is racked clear", function()
    local g = gun(1, {jammed = true})
    assert(kinds(record({g}, {}), live({liveGun(g)}, {}, 0)) == nil)
    local k, step = kinds(record({gun(1)}, {}), live({liveGun(gun(1), {jammed = true})}, {}, 0))
    assert(k == "rack" and step.why == "unjam")
end)

test("a gun left with a different magazine in it has it ejected first, and the original is seated again", function()
    -- Started: a 15-round magazine seated, chambered. Now: an empty magazine seated, and the original (15) lying in the inventory.
    local g = gun(1, {chambered = true})
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = true, clipCount = 0, count = 0})}, {mag(10, 15)}, 0)
    local k, step = kinds(r, l)
    assert(k == "eject" and step.gun == "gun1", "the wrong magazine comes out: " .. tostring(k))
    -- Ejected: the empty one is now loose too. Of the two, the 15-round one is seated.
    l = live({liveGun(g, {clip = false, clipCount = 0, count = 0})}, {mag(10, 15), mag(11, 0)}, 0)
    k, step = kinds(r, l)
    assert(k == "insert" and step.mag == "mag10", "the 15-round magazine goes in, not the empty one: " .. tostring(k) .. tostring(step and step.mag))
end)

test("a spare that started empty is unloaded, one that started full is loaded until full, and a partial one is loaded to exactly its count", function()
    local spare = {id = 10, type = "Base.9mmClip", count = 0, max = 15, key = "Base.Bullets9mm"}
    local g = gun(1, {clip = false, count = 0})
    local r = record({}, {spare})
    -- Started empty, now holds 9: unload it (to 0).
    local k, step = kinds(r, live({}, {mag(10, 9)}, 6))
    assert(k == "unload-mag" and step.mag == "mag10")
    -- Started full: 15 loose, empty magazine: load until full, no staging.
    spare.count = 15
    k, step = kinds(r, live({}, {mag(10, 0)}, 15))
    assert(k == "load-mag" and step.amount == 15, "full needs no staging: " .. tostring(k))
    -- Started with 6: 15 loose in the main inventory, empty magazine: set 9 aside, then load, then carry them back.
    spare.count = 6
    k, step = kinds(r, live({}, {mag(10, 0)}, 15))
    assert(k == "park" and step.count == 9, "park the surplus 9: " .. tostring(k) .. tostring(step and step.count))
    k, step = kinds(r, live({}, {mag(10, 0)}, 6))
    assert(k == "load-mag" and step.amount == 6, "exactly 6 in the main inventory: load")
    r.parked["Base.Bullets9mm"] = 9
    r.parks = {["Base.Bullets9mm"] = {where = "bag", ids = {1, 2, 3, 4, 5, 6, 7, 8, 9}}}
    local here = {}
    for index = 1, 9 do here[index] = {ref = "r" .. index, holder = "bag"} end
    k = kinds(r, live({}, {mag(10, 6)}, 0, {parkedHere = {["Base.Bullets9mm"] = here}}))
    assert(k == "unpark", "then the 9 come back: " .. tostring(k))
    r.parked["Base.Bullets9mm"], r.parks = 0, {}
    assert(kinds(r, live({}, {mag(10, 6)}, 9)) == nil, "restored")
end)

test("a pump shotgun that started unchambered is cleared by a rack with the tube empty, never loaded back to a chambered state", function()
    local g = gun(1, {fed = false, clip = false, clipType = nil, key = "Base.ShotgunShells", type = "Base.Shotgun", count = 0, max = 6})
    local r = record({g}, {}, {keys = {["Base.ShotgunShells"] = true}})
    local function liveWith(over, main)
        local l = live({liveGun(g, over)}, {}, 0)
        l.rounds = {["Base.ShotgunShells"] = {main = main, total = main, items = {}}}
        return l
    end
    local k = kinds(r, liveWith({count = 5, chambered = true}, 3))
    assert(k == "unload-gun", "tube first: " .. tostring(k))
    k = kinds(r, liveWith({count = 0, chambered = true}, 8))
    assert(k == "rack", "then the chamber: " .. tostring(k))
    assert(kinds(r, liveWith({count = 0, chambered = false}, 8)) == nil)
end)

test("a revolver that held 3 rounds is unloaded, set apart and loaded back to exactly 3", function()
    local g = gun(1, {fed = false, clip = false, clipType = nil, key = "Base.Bullets38", type = "Base.Revolver", count = 3, max = 6, hasChamber = false})
    local r = record({g}, {}, {keys = {["Base.Bullets38"] = true}})
    local function liveWith(count, main)
        local l = live({liveGun(g, {count = count, hasChamber = false})}, {}, 0)
        l.rounds = {["Base.Bullets38"] = {main = main, total = main, items = {}}}
        return l
    end
    assert(kinds(r, liveWith(6, 6)) == "unload-gun")
    local k, step = kinds(r, liveWith(0, 15))
    assert(k == "park" and step.count == 12)
    k, step = kinds(r, liveWith(0, 3))
    assert(k == "load-gun" and step.amount == 3)
    assert(kinds(r, liveWith(3, 12)) == nil)
end)

test("in place, only putting the original magazine back is done; everything else waits", function()
    local g = gun(1, {chambered = true})
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = false, clipCount = 0, count = 0})}, {mag(10, 15)}, 0)
    local k, step = kinds(r, l, {quick = true})
    assert(k == "insert" and step.mag == "mag10")
    l = live({liveGun(g, {clip = false, count = 0})}, {mag(10, 9)}, 6)
    k, step = kinds(r, l, {quick = true})
    assert(k == "insert" and step.mag == "mag10", "a chambered gun seats the magazine it has, count notwithstanding: the full restore sets the count")
    local unchambered = gun(1, {chambered = false})
    l = live({liveGun(unchambered, {clip = false, count = 0})}, {mag(10, 9)}, 6)
    assert(kinds(record({unchambered}, {}), l, {quick = true}) == nil, "never one that would rack an unchambered gun")
end)

test("a step that cannot be done says so rather than looping: no magazine with the right count to seat", function()
    local g = gun(1)
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = false, count = 0})}, {}, 0)
    local k, step = kinds(r, l)
    assert(k == "short" and step.why:find("rounds to seat again", 1, true), tostring(k))
end)

test("the hands go back and a gun that hung on the hotbar is hung again once", function()
    local g = gun(1, {attached = {index = 2, slot = "Holster", type = "HolsterRight"}})
    local r = record({g}, {}, {hands = {primary = 42, secondary = false}})
    local l = live({liveGun(g)}, {}, 0, {hands = {primary = 1}})
    local k, step = kinds(r, l)
    assert(k == "hands" and step.item == 42, "what was held before is held again")
    l.hands.primary = 42
    k, step = kinds(r, l)
    assert(k == "attach" and step.attached.index == 2)
    l = live({liveGun(g, {attached = 2})}, {}, 0, {hands = {primary = 42}})
    assert(kinds(r, l) == nil, "hung again, seen on the gun itself: nothing more is planned")
end)

test("the card names how a gun ended against how it started", function()
    local g = gun(1, {chambered = false})
    local notes = Firearms.differences(record({g}, {}), live({liveGun(g, {chambered = true})}, {}, 0))
    assert(#notes == 1 and notes[1]:find("chambered now; it was not", 1, true), notes[1])
    assert(#Firearms.differences(record({g}, {}), live({liveGun(g)}, {}, 0)) == 0)
end)

test("a pump shotgun that started unchambered with shells in the tube is declared impossible, not unloaded and loaded again", function()
    -- ISReloadWeaponAction racks a gun with a chamber when its staged rounds run out: two staged shells end as one in the tube, one chambered.
    local g = gun(1, {fed = false, clip = false, clipType = nil, key = "Base.ShotgunShells", type = "Base.Shotgun", count = 2, max = 5})
    local r = record({g}, {}, {keys = {["Base.ShotgunShells"] = true}})
    local l = live({liveGun(g, {count = 0})}, {}, 0)
    l.rounds = {["Base.ShotgunShells"] = {main = 2, total = 2, items = {}}}
    local k, step = kinds(r, l)
    assert(k == "short" and step.why:find("chambering", 1, true), tostring(k))
end)

test("an empty magazine that was seated and an empty spare that was loose: the one the matching assigned is seated, the spare stays loose", function()
    -- Started: gun 1 holds an empty magazine; an empty spare (id 20) is loose. Now the gun's is out: the live magazines are
    -- the spare (id 20, listed first) and the one the eject made (id 30). Both hold 0; only 30 is the gun's.
    local g = gun(1, {clipCount = 0, count = 0})
    local r = record({g}, {{id = 20, type = "Base.9mmClip", count = 0, max = 15, key = "Base.Bullets9mm"}})
    local l = live({liveGun(g, {clip = false, count = 0, clipCount = 0})}, {mag(20, 0), mag(30, 0)}, 0)
    local k, step = kinds(r, l)
    assert(k == "insert" and step.mag == "mag30", "the spare is its own target: " .. tostring(step and step.mag))
end)

test("the counts could not be put right: the magazine is still seated, the spare is not asked for, and rounds are left where they are", function()
    local g = gun(1, {clipCount = 6, count = 6, chambered = true})
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = false, count = 0, clipCount = 0})}, {mag(10, 0), mag(11, 4)}, 9)
    local k, step = kinds(r, l, {skipCounts = true})
    assert(k == "insert" and step.mag == "mag11", "the fullest that seats quietly: " .. tostring(step and step.mag))
    r.parked["Base.Bullets9mm"] = 3
    r.parks = {["Base.Bullets9mm"] = {where = "floor", piles = {{x = 0, y = 0, z = 0}}, ids = {1, 2, 3}}}
    l = live({liveGun(g)}, {mag(10, 0)}, 0, {parkedHere = {["Base.Bullets9mm"] = {{ref = "a"}, {ref = "b"}, {ref = "c"}}},
        floor = {["Base.Bullets9mm"] = {reachable = true}}})
    local k2, s2 = kinds(r, l, {skipCounts = true})
    assert(k2 == "unpark" and s2.count == 3, "rounds set down still come back with the counts given up: " .. tostring(k2))
end)

test("rounds set down on the floor that would not fit in the main inventory are not waited for (the game's pick-up refuses): the restore says so and goes on; with room they come back", function()
    local g = gun(1, {clipCount = 6, count = 6, chambered = true})
    local r = record({g}, {})
    r.parked["Base.Bullets9mm"] = 3
    r.parks = {["Base.Bullets9mm"] = {where = "floor", piles = {{x = 0, y = 0, z = 0}}, ids = {1, 2, 3}}}
    local l = live({liveGun(g)}, {mag(10, 0)}, 0, {parkedHere = {["Base.Bullets9mm"] = {{ref = "a"}, {ref = "b"}, {ref = "c"}}},
        floor = {["Base.Bullets9mm"] = {reachable = true, fits = false}}})
    local step = Firearms.plan(r, l, {skipCounts = true})
    assert(step and step.kind == "short" and step.why:find("stay where they were placed", 1, true), "they are left, said: " .. tostring(step and step.kind))
    l.floor["Base.Bullets9mm"].fits = true
    local k = kinds(r, l, {skipCounts = true})
    assert(k == "unpark", "with room they come back: " .. tostring(k))
end)

test("with the counts given up a loose-round gun is still loaded back from the rounds at hand, never left emptier than it started", function()
    local g = gun(1, {fed = false, clip = false, clipType = nil, key = "Base.Bullets38", type = "Base.Revolver", count = 3, max = 6, hasChamber = false})
    local r = record({g}, {}, {keys = {["Base.Bullets38"] = true}})
    local l = live({liveGun(g, {count = 0})}, {}, 0)
    l.rounds = {["Base.Bullets38"] = {main = 22, total = 22, items = {}}}
    local k = kinds(r, l, {skipCounts = true})
    assert(k == "load-gun", "loaded from the 22 carried: " .. tostring(k))
    l.rounds["Base.Bullets38"].main = 0
    assert(kinds(r, l, {skipCounts = true}) == nil, "with no rounds at hand there is nothing to load")
end)

test("several calibres are set aside as separate records, each with its own place, and come back each from its own", function()
    local k9, k38 = "Base.Bullets9mm", "Base.Bullets38"
    local r = record({}, {}, {keys = {[k9] = true, [k38] = true}})
    r.parked = {[k9] = 3, [k38] = 2}
    r.parks = {[k9] = {where = "bag", ids = {1, 2, 3}}, [k38] = {where = "floor", piles = {{x = 5, y = 5, z = 0}}, ids = {4, 5}}}
    local l = live({}, {}, 0, {parkedHere = {[k9] = {{ref = "a", holder = "bag"}, {ref = "b", holder = "bag"}, {ref = "c", holder = "bag"}},
        [k38] = {}}, floor = {[k38] = {reachable = false}}})
    local first = Firearms.plan(r, l)
    assert((first.kind == "unpark" and first.key == k9 and first.count == 3) or (first.kind == "wait" and first.key == "wait:" .. k38),
        "each calibre by its own place: " .. first.kind .. " " .. tostring(first.key))
    r.parked[k9], r.parks[k9], l.parkedHere[k9] = 0, nil, {}
    local wait = Firearms.plan(r, l)
    assert(wait.kind == "wait" and wait.key == "wait:" .. k38, "the floor ones are out of reach: wait, the receipt kept")
    l.floor[k38].reachable, l.parkedHere[k38] = true, {{ref = "d", world = "w"}, {ref = "e", world = "w"}}
    local k, step = kinds(r, l)
    assert(k == "unpark" and step.key == k38 and step.count == 2, "the other calibre from its own place")
end)

test("rounds set aside in a bag are already in the carried total: the card does not count them twice", function()
    local r = record({}, {}, {totals = {["Base.Bullets9mm"] = {sum = 20, guns = {}}}})
    local l = live({}, {mag(10, 5)}, 15, {allGuns = {}})
    l.rounds["Base.Bullets9mm"].total = 15
    r.parked["Base.Bullets9mm"], r.parks = 0, {["Base.Bullets9mm"] = {where = "bag", ids = {1}}}
    assert(#Firearms.differences(r, l) == 0, "5 in the magazine and 15 anywhere in the inventory, bag included, are the 20 it started with")
    r.parks = {["Base.Bullets9mm"] = {where = "floor", piles = {{x = 0, y = 0, z = 0}}, ids = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}}}
    l.rounds["Base.Bullets9mm"].total = 5
    assert(#Firearms.differences(r, l) == 0, "5 in the magazine, 5 carried and 10 lying on the floor, set down by the plan, are the 20")
end)

test("with the counts given up on, a seated magazine of the right kind stays: it is never ejected only to be seated again", function()
    local g = gun(1, {clipCount = 7, count = 7, chambered = true})
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = true, clipCount = 0, count = 0, magType = "Base.9mmClip"})}, {}, 7)
    assert(kinds(r, l, {skipCounts = false}) == "eject", "with counts to restore, the wrong one comes out")
    assert(kinds(r, l, {skipCounts = true}) == nil, "with them given up on it stays")
end)

test("a pile in reach is picked up while another is out of it; the wait is for the other", function()
    local k = "Base.Bullets9mm"
    local r = record({}, {}, {parked = {[k] = 5}, parks = {[k] = {where = "floor", piles = {{x = 0, y = 0, z = 0}, {x = 9, y = 9, z = 0}}, ids = {1, 2, 3, 4, 5}}}})
    local l = live({}, {}, 0, {floor = {[k] = {reachable = false}}, parkedHere = {[k] = {{ref = "a"}, {ref = "b"}}}})
    local step = Firearms.plan(r, l)
    assert(step.kind == "unpark" and step.count == 2, "what is in reach comes first: " .. tostring(step.kind))
    r.parked[k], l.parkedHere[k] = 3, {}
    assert(Firearms.plan(r, l).kind == "wait", "then the wait is for the pile out of reach")
end)

test("a magazine left in a bag is its own target and takes no other magazine's count", function()
    -- Started: a 7-round magazine in a bag (id 20), a 15-round one in the main inventory (id 10). Now the main one holds 3.
    local r = record({}, {{id = 20, type = "Base.9mmClip", count = 7, max = 15, key = "Base.Bullets9mm"},
        {id = 10, type = "Base.9mmClip", count = 15, max = 15, key = "Base.Bullets9mm"}})
    local l = live({}, {mag(20, 7, {inMain = false}), mag(10, 3)}, 12)
    local k, step = kinds(r, l)
    assert(k == "load-mag" and step.mag == "mag10" and step.amount == 12, "the practised one is loaded to 15: " .. tostring(k) .. " " .. tostring(step and step.amount))
    l = live({}, {mag(20, 7, {inMain = false}), mag(10, 15)}, 0)
    assert(kinds(r, l) == nil and #Firearms.differences(r, l) == 0, "and nothing is left to do or to report")
    l = live({}, {mag(20, 7, {inMain = false}), mag(10, 9)}, 6)
    assert(#Firearms.differences(r, l) == 1, "a count that did not come back is reported")
end)

test("both hands go back: a two-handed item first, then a second item in the other hand", function()
    local g = gun(1)
    local two = record({g}, {}, {hands = {primary = 42, secondary = 42}})
    local l = live({liveGun(g)}, {}, 0, {hands = {primary = 1, secondary = false}})
    local k, step = kinds(two, l)
    assert(k == "hands" and step.two and step.item == 42 and step.hand == "primary")
    l.hands = {primary = 42, secondary = 42}
    assert(kinds(two, l) == nil)
    local pair = record({g}, {}, {hands = {primary = 7, secondary = 8}})
    l.hands = {primary = 7, secondary = false}
    k, step = kinds(pair, l)
    assert(k == "hands" and step.hand == "secondary" and step.item == 8, "the other hand: " .. tostring(k))
    l.hands = {primary = 1, secondary = 8}
    k, step = kinds(pair, l)
    assert(k == "hands" and step.hand == "primary" and step.item == 7)
end)

test("rounds set down on the floor are carried back only when they are in reach", function()
    local g = gun(1, {clip = false, count = 0})
    local r = record({}, {}, {parked = {["Base.Bullets9mm"] = 2}, parks = {["Base.Bullets9mm"] = {where = "floor", piles = {{x = 0, y = 0, z = 0}}, ids = {1, 2}}}})
    local l = live({}, {}, 0, {floor = {["Base.Bullets9mm"] = {reachable = false}}, parkedHere = {["Base.Bullets9mm"] = {}}})
    local k, step = kinds(r, l)
    assert(k == "wait" and step.why:find("waiting to be next to", 1, true), "out of reach it waits, the receipt kept: " .. tostring(k))
    l.floor["Base.Bullets9mm"].reachable, l.parkedHere["Base.Bullets9mm"] = true, {{ref = "a"}, {ref = "b"}}
    k, step = kinds(r, l)
    assert(k == "unpark" and step.count == 2, "only the two that were set down, not the square's own")
end)

test("a pinned item survives a save as its type, and an unknown policy is the default", function()
    local ids, policy, pin = Runner.parse("reloading|alternate|magazine=Base.9mmClip")
    assert(ids[1] == "reloading" and policy == "alternate" and pin.magazineType == "Base.9mmClip")
    assert(Runner.spec(Runner.new({"reloading"}, "alternate", {pin = {magazineId = 3, magazineType = "Base.9mmClip"}})) == "reloading|alternate|magazine=Base.9mmClip:3")
    assert(select(2, Runner.parse("reloading|nonsense")) == "alternate")
end)


test("a favourite magazine is never the one to seat, in the full restore or the quick one", function()
    local g = gun(1, {chambered = true})
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = false, clipCount = 0, count = 0})}, {mag(10, 15, {favorite = true})}, 0)
    local k = kinds(r, l)
    assert(k == "short", "with only a favourite to seat, nothing is seated: " .. tostring(k))
    k = kinds(r, l, {quick = true})
    assert(k == nil, "nor in place")
    l = live({liveGun(g, {clip = false, clipCount = 0, count = 0})}, {mag(10, 15, {favorite = true}), mag(11, 15)}, 0)
    local _, step = kinds(r, l)
    assert(step.mag == "mag11", "the ordinary one goes in")
end)

test("in place, a magazine seated with the wrong count is left alone while danger lasts: never seated and ejected in turn", function()
    local g = gun(1, {chambered = true})
    local r = record({g}, {})
    local l = live({liveGun(g, {clip = true, clipCount = 14, count = 14})}, {}, 0)
    assert(kinds(r, l, {quick = true}) == nil, "the quick path does not eject; the full restore does, later")
    assert(kinds(r, l) == "eject")
end)

test("a jammed loose-round gun gives up its tube before it is racked; a missing gun is said", function()
    local g = gun(1, {fed = false, clip = false, clipType = nil, key = "Base.ShotgunShells", type = "Base.Shotgun", count = 0, max = 5})
    local r = record({g}, {}, {keys = {["Base.ShotgunShells"] = true}})
    local l = live({liveGun(g, {count = 4, chambered = true, jammed = true})}, {}, 3)
    l.rounds = {["Base.ShotgunShells"] = {main = 3, total = 3, items = {}}}
    assert(kinds(r, l) == "unload-gun", "the vanilla rack drops the jammed round and chambers another from a loaded tube")
    l = live({liveGun(g, {count = 0, chambered = true, jammed = true})}, {}, 7)
    l.rounds = {["Base.ShotgunShells"] = {main = 7, total = 7, items = {}}}
    assert(kinds(r, l) == "rack")
    local missing = kinds(r, live({}, {}, 0))
    assert(missing == "short", "a gun the receipt names that is not there is not a success: " .. tostring(missing))
end)

test("magazines whose counts are swapped between the items are put right, each item to its own count", function()
    local r = record({}, {{id = 10, type = "Base.9mmClip", count = 4, max = 15, key = "Base.Bullets9mm"},
        {id = 11, type = "Base.9mmClip", count = 6, max = 15, key = "Base.Bullets9mm"}})
    local l = live({}, {mag(10, 6), mag(11, 4)}, 0)
    local k, step = kinds(r, l)
    assert(k == "unload-mag", "work is scheduled: " .. tostring(k))
    assert(#Firearms.differences(r, l) == 2, "and the difference is reported twice: " .. #Firearms.differences(r, l))
end)

test("a lost round is reported: every round of a type is counted at the end as at the start", function()
    local g = gun(1, {fed = false, clip = false, clipType = nil, key = "Base.ShotgunShells", type = "Base.Shotgun", count = 0, max = 5})
    local r = record({g}, {}, {keys = {["Base.ShotgunShells"] = true}, totals = {["Base.ShotgunShells"] = {sum = 8, guns = {1}}}})
    local l = live({liveGun(g, {count = 0})}, {}, 7)
    l.allGuns = {{id = 1, key = "Base.ShotgunShells", count = 0, chambered = false}}
    l.rounds = {["Base.ShotgunShells"] = {main = 7, total = 7, items = {}}}
    local notes = Firearms.differences(r, l)
    assert(#notes == 1 and notes[1]:find("1 round", 1, true) and notes[1]:find("missing", 1, true), notes[1])
    l.rounds["Base.ShotgunShells"].total = 8
    assert(#Firearms.differences(r, l) == 0)
end)

print("FIREARMS PASS " .. passes .. " cases")
