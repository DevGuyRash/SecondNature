-- Index partitions (DAT-05). Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/index_partitions.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Loot = require "SecondNature/Map/Loot"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"

local Sightings = require "SecondNature/Map/Sightings"
local Work = require "SecondNature/Core/Runtime/Work"
local Journal = require "SecondNature/Map/Journal"
local Revisit = require "SecondNature/Map/Revisit"
local Others = require "SecondNature/Map/Others"
local Log = T.quietLog()

-- The stand-ins for the game that the core's Store and the modules over it need.
local game = T.installGame()

local list, item, building, town2, index = T.list, T.item, T.building, T.town2, T.index

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installUI()
T.loadKeepingEnv("SecondNature/Map/Game")

-- Index partitions (DAT-05) -----------------------------------------------------------------------
-- What depends on what is the requirement's own example: the loot tables on the loot options and the
-- mods, the roads and buildings on the map and the mods.
local Index = require "SecondNature/Map/Index"
local function names(t) return table.concat(t, ",") end
test("partitions: a changed loot option affects the loot tables only; the map, the buildings and what is built from them", function()
    eq(names(Index.affected({ "loot" })), "loot")
    eq(names(Index.affected({ "map" })), "buildings,basements,roads,regions", "the basements are made from the buildings; the Region zones are read from the map")
    eq(names(Index.affected({ "mods" })), "items,recipes,models,definitions,buildings,basements,loot,roads,regions")
    eq(names(Index.affected({ "game" })), "items,recipes,models,definitions,buildings,basements,loot,roads,regions")
    eq(names(Index.affected({})), "")
end)
test("partitions: a fingerprint that cannot be read, or was never read, is not a change; a change is acted on once", function()
    Index.seen = {}
    eq(#Index.changes({ loot = "a", game = "g" }), 0, "first reading")
    eq(#Index.changes({ loot = nil, game = "g" }), 0, "unreadable now")
    eq(Index.seen.loot, "a", "and what was seen is kept")
    eq(names(Index.changes({ loot = "b", game = "g" })), "loot")
    eq(#Index.changes({ loot = "b", game = "g" }), 0, "the same again")
    eq(#Index.changes({ map = "m" }), 0, "a key not seen before has nothing to differ from")
end)

-- A loot index for the new options: only a sledgehammer; the old one (index()) has nails and a hammer.
local function newLootStarter(log, steps)
    return function(done, failed)
        log[#log + 1] = "loot"
        local step = Loot.builder({ modifier = function() return 1 end, multiplier = 1, rollsMultiplier = 1,
            suburbs = { toolstore = { shelves = { rolls = 1, items = { "Sledge", 20 } } } } })
        local n = 0
        Work.add("loot", function() n = n + 1 return n > steps and step() end, done, failed)
    end
end
local function resetIndexState()
    Index.seen, Index.building, Index.failed, Index.rebuilt, Index.starters, Index.ready = {}, {}, {}, {}, {}, true
    Index.stale, Index.fresh = {}, {}
    Work.queue, Work.front = {}, {}
end
local function likely()
    local out = {}
    for _, r in ipairs((Search.run("kind:item evidence:likely", 0, 0, 20))) do out[#out + 1] = r.title end
    table.sort(out)
    return table.concat(out, ",")
end
test("partitions: a loot rebuild is built aside; the old index stays whole until the last step, and only loot is built", function()
    index() resetIndexState()
    eq(likely(), "Hammer,Nails")
    local log, fresh, stale = {}, {}, {}
    Index.stale[1] = function(n) stale[#stale + 1] = names(n) end
    Index.fresh[1] = function(n) fresh[#fresh + 1] = names(n) end
    for _, n in ipairs(Index.names()) do Index.starters[n] = function() log[#log + 1] = "WRONG " .. n end end
    Index.starters.loot = newLootStarter(log, 5)
    Index.remember({ loot = "A", map = "m" })
    local changed, rebuilt = Index.check({ loot = "B", map = "m" }, "test")
    eq(names(changed), "loot") eq(names(rebuilt), "loot") eq(table.concat(log, ","), "loot", "no other partition was started")
    eq(Index.ready, false) eq(stale[1], "loot") eq(#fresh, 0)
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    for _ = 1, 3 do
        Work.tick(1, 1)
        eq(Index.ready, false) eq(likely(), "Hammer,Nails", "while it is built the old index is read, all of it")
        eq(Loot.ready, true)
    end
    for _ = 1, 400 do Work.tick(3, 3) end
    getTimestampMs = nil
    eq(Index.ready, true) eq(#fresh, 1) eq(fresh[1], "loot")
    eq(likely(), "Sledgehammer", "then the new one, none of the old")
end)
test("partitions: a search running while loot is rebuilt is cancelled, never finished on a mix, and asks again on the new data", function()
    index() resetIndexState()
    local clock3, shown = 0, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local job = Search.job("kind:item evidence:likely", 0, 0, 20, {})
    Work.now("search", job.step, function() shown = job end)
    eq(Work.busy("search"), true, "the search is under way, not finished in its first slice")
    eq(shown, nil)
    local log = {}
    Index.starters.loot = newLootStarter(log, 0)
    Index.remember({ loot = "A" })
    Index.check({ loot = "B" }, "test")
    eq(Work.busy("search"), false, "cancelled when the data under it went stale")
    for _ = 1, 400 do Work.tick(3, 3) end
    eq(shown, nil, "its answer is never shown")
    eq(Index.ready, true)
    -- Asked again, as the search box does when the index is ready again.
    eq(likely(), "Sledgehammer")
    getTimestampMs = nil
end)
test("partitions: a partition changed while it is being built starts over; a failed one is tried again with the next", function()
    index() resetIndexState()
    local log, finish = {}, true
    Index.starters.loot = function(done, failed) log[#log + 1] = "loot" Work.add("loot", function() return finish end, done, failed) end
    Index.starters.roads = function(done, failed) log[#log + 1] = "roads" Work.add("roads", function() error("boom") end, done, failed) end
    local realPrint, clock3 = print, 0
    print = function() end
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "loot", "roads" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.roads, true) eq(Index.ready, false, "a partition that failed is not served as built")
    finish = false
    Index.rebuild({ "loot" }, "two")
    eq(table.concat(log, ","), "loot,roads,loot,roads", "the failed roads were tried again with the loot")
    -- Changed again before it was done: the unfinished loot job is replaced, not kept beside the new one.
    Index.rebuild({ "loot" }, "three")
    print, getTimestampMs = realPrint, nil
    local n = 0
    for _, j in ipairs(Work.queue) do if j.name == "loot" then n = n + 1 end end
    eq(n, 1)
end)
test("partitions: a stale index tells the game, which says so once and is not ready until it is rebuilt", function()
    resetIndexState()
    -- What requiring Game registered went with the reset: load it afresh to register its hooks again.
    package.loaded["SecondNature/Map/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "SecondNature/Map/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value = { FoodLootNew = 1, RollsMultiplier = 1, LootItemRemovalList = "" }
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return 1.5 end }
    end
    getSpecificPlayer, getNumActivePlayers = function() return {} end, function() return 1 end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local started = {}
    Index.starters.loot = function(done) started[#started + 1] = done end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    eq(#Game.checkIndex("test", false), 0) eq(#told, 0) eq(Game.ready, true)
    value.FoodLootNew = 2
    eq(names(Game.checkIndex("test", false)), "loot")
    eq(#told, 1) eq(told[1], "UI_SecondNature_map_indexRebuilding") eq(Game.ready, false) eq(#started, 1)
    eq(#Game.checkIndex("test", false), 0) eq(#told, 1, "told once, not on every check") eq(#started, 1)
    -- An option this build lacks reads as unknown, not as zero.
    eq(string.find(Game.lootFingerprint(), "MedicalLootNew=?", 1, true) ~= nil, true)
    eq(string.find(Game.lootFingerprint(), "FoodLootNew=2;", 1, true) ~= nil, true)
    started[1]()
    eq(Game.ready, true)
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
    getNumActivePlayers = nil
end)

test("partitions: a partition that fails stops what is made from it, and both are built again with the next change", function()
    index() resetIndexState()
    local log, fail = {}, true
    Index.starters.buildings = function(done, failed) log[#log + 1] = "buildings" Work.add("buildings", function() if fail then error("boom") end return true end, done, failed) end
    -- The linker never ends by itself here: it is still queued when the buildings fail.
    Index.starters.basements = function(done, failed) log[#log + 1] = "basements" Work.add("basements", function() return not fail end, done, failed) end
    Index.starters.loot = function(done, failed) log[#log + 1] = "loot" Work.add("loot", function() return true end, done, failed) end
    local realPrint, clock3 = print, 0
    print = function() end
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "buildings", "basements" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.buildings, true) eq(Index.failed.basements, true, "not linked against the old buildings and called done")
    eq(Work.busy("basements"), false, "its job was stopped")
    fail = false
    log = {}
    Index.rebuild({ "loot" }, "two")
    eq(table.concat(log, ","), "buildings,basements,loot", "the failed buildings are tried again, and the basements made from them with them")
    for _ = 1, 20 do Work.tick(3, 3) end
    print, getTimestampMs = realPrint, nil
    eq(Index.ready, true)
end)
test("partitions: with a partition failed the rest is used and the failure said; it is tried again 10 s after, then 20 s, at most five times", function()
    index() resetIndexState()
    Index.retries, Index.retryAt = 0, nil
    local fails, fresh, now = 2, {}, 0
    Index.clock = function() return now end
    Index.fresh[1] = function(n, epoch, failed) fresh[#fresh + 1] = names(n) .. "/" .. names(failed or {}) end
    Index.starters.loot = function(done, failed) Work.add("loot", function() if fails > 0 then fails = fails - 1 error("boom") end return true end, done, failed) end
    Index.starters.items = function(done) Work.add("items", function() return true end, done) end
    Index.starters.recipes = function(done) Work.add("recipes", function() return true end, done) end
    local realPrint, clock3 = print, 0
    print = function() end
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "items", "loot" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(fresh[1], "items,recipes/loot", "told what was built (recipes are made from the items) and what failed") eq(Index.ready, false) eq(names(Index.failedNames()), "loot")
    -- It failed at 0: not before 10 s.
    eq(Index.retryDue(9999), false)
    eq(Index.retryDue(10000), true, "tried again 10 s after it failed")
    now = 10000
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(fresh[2], "/loot", "failed again")
    eq(Index.retryDue(29999), false)
    eq(Index.retryDue(30000), true, "then twice as long (20 s) after that")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(fresh[3], "loot/") eq(Index.ready, true) eq(#Index.failedNames(), 0)
    eq(Index.retryDue(1e9), false, "nothing to try again")
    -- One that never succeeds: five tries, then only a change of the game's data.
    fails = 1e9
    Index.rebuild({ "loot" }, "two")
    for _ = 1, 5 do Work.tick(3, 3) end
    local tries = 0
    for _ = 1, 20 do
        now = now + 400000
        if Index.retryDue(now) then tries = tries + 1 for _ = 1, 5 do Work.tick(3, 3) end end
    end
    eq(tries, 5, "tried five times, not for the whole session")
    Index.rebuild({ "loot" }, "changed")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.retryDue(now + 10000), true, "a change of the game's data gives it its tries again")
    print, getTimestampMs, Index.clock = realPrint, nil, nil
end)
test("partitions: the wait before a retry counts from the failure, even while another partition is still built", function()
    index() resetIndexState()
    Index.retries, Index.retryAt = 0, nil
    local now, finishRoads = 0, nil
    Index.clock = function() return now end
    Index.starters.loot = function(done, failed) Work.add("loot", function() error("boom") end, done, failed) end
    Index.starters.roads = function(done) finishRoads = done end
    local realPrint, clock3 = print, 0
    print = function() end
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "loot", "roads" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.loot, true)
    now = 60000
    eq(Index.retryDue(now), false, "not while the roads are still built")
    finishRoads()
    eq(Index.retryDue(now), true, "due since 10 s after the loot failed at 0")
    print, getTimestampMs, Index.clock = realPrint, nil, nil
end)
test("partitions: a roads read that fails part way does not put the half read in place", function()
    index() resetIndexState()
    local installed = "old roads"
    Index.starters.roads = function(done, failed)
        Work.add("streets", function() error("a street file would not read") end, nil, failed)
        Work.add("roads", function() installed = "half the roads" return true end, done, failed)
    end
    local realPrint, clock3 = print, 0
    print = function() end
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "roads" }, "one")
    for _ = 1, 10 do Work.tick(3, 3) end
    print, getTimestampMs = realPrint, nil
    eq(Index.failed.roads, true) eq(installed, "old roads", "what it had is kept")
end)
test("partitions: the loot multiplier moving with the days rebuilds the loot only in steps of 0.05, and says why", function()
    resetIndexState()
    package.loaded["SecondNature/Map/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "SecondNature/Map/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value, multiplier = { FoodLootNew = 1, MaximumDiminishedLoot = 50, DaysUntilMaximumDiminishedLoot = 30 }, 1
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return multiplier end }
    end
    getSpecificPlayer, getNumActivePlayers = function() return {} end, function() return 1 end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local started = 0
    Index.starters.loot = function(done) started = started + 1 done() end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    -- Day 1 of 30 to 50%: 1 - 50*1/30/100, about 0.983; rounds to 1.00 still.
    multiplier = 1 - 50 * 1 / 30 / 100
    eq(#Game.checkIndex("test", false), 0) eq(started, 0)
    -- Day 2: about 0.967, which is 0.95 to the nearest 0.05.
    multiplier = 1 - 50 * 2 / 30 / 100
    eq(names(Game.checkIndex("test", false)), "lootScale") eq(started, 1)
    eq(told[#told], "UI_SecondNature_map_lootThinning", "said as the days passing, not a setting changed")
    -- An option changed is a setting changed.
    value.DaysUntilMaximumDiminishedLoot = 60
    eq(names(Game.checkIndex("test", false)), "loot") eq(told[#told], "UI_SecondNature_map_indexRebuilding") eq(started, 2)
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
    getNumActivePlayers = nil
end)
test("partitions: a route being worked out when what it reads goes stale is worked out again; a preview and pick-all stopped are said", function()
    resetIndexState()
    package.loaded["SecondNature/Map/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "SecondNature/Map/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value = { FoodLootNew = 1 }
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return 1 end }
    end
    getSpecificPlayer, getNumActivePlayers = function() return {} end, function() return 1 end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    town2() px, py = 100, 10
    -- Legs worked out in the background, as in the game.
    Route.env.later = function(step, done, failed) Work.add("route", step, done, failed) end
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    eq(Route.busy, true) eq(Route.legs[1].waiting, true)
    Work.add("routePreview", function() return false end)
    Work.add("pickAll", function() return false end)
    local finish = nil
    Index.starters.loot = function(done) finish = done end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    value.FoodLootNew = 2
    Game.checkIndex("test", false)
    -- The loot is not read by a route or a preview: they go on. Pick-all reads it: stopped, and said.
    eq(Work.busy("route"), true) eq(Work.busy("routePreview"), true) eq(Work.busy("pickAll"), false)
    local said = table.concat(told, ",")
    eq(string.find(said, "UI_SecondNature_map_pickAllStopped", 1, true) ~= nil, true)
    eq(string.find(said, "UI_SecondNature_map_previewStopped", 1, true), nil)
    local version = Route.version
    finish()
    eq(Route.version, version, "the route left running is not started over when the loot is ready")
    -- The buildings are read by both: stopped, the preview said, and the route asked again when ready.
    Index.starters.buildings = function(done) finish = done end
    Index.starters.basements = function(done) done() end
    -- Only the way to one stop being worked out: asked again as it was asked, not the whole route.
    local stopId = Route.plan.stops[1].id
    Route.calculate("one leg", { only = { [stopId] = true } })
    eq(Route.busy, true)
    local realCalculate, asked = Route.calculate, nil
    Route.calculate = function(reason, scope) asked = scope return realCalculate(reason, scope) end
    Index.rebuild({ "buildings" }, "test")
    eq(Work.busy("route"), false) eq(Work.busy("routePreview"), false)
    eq(string.find(table.concat(told, ","), "UI_SecondNature_map_previewStopped", 1, true) ~= nil, true, "the before and after asked for is said stopped")
    finish()
    eq(Game.ready, true)
    eq(Work.busy("route"), true, "asked again when the index is ready")
    Route.calculate = realCalculate
    eq(asked and asked.only and asked.only[stopId], true, "with the scope it was asked with")
    for _ = 1, 400 do Work.tick(3, 3) end
    eq(Route.busy, false) eq(Route.legs[1].waiting, nil, "the leg is worked out, not left waiting")
    Route.env.later = nil
    Route.clear()
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText, getTimestampMs = s1, s2, s3, s4, nil
    getNumActivePlayers = nil
end)

test("a submenu being filled when the index went stale is filled again when pointed at, from the new index only", function()
    index() resetIndexState()
    -- The menu of the map's "nearest" entry (a submenu worked out when pointed at), through the core's Menu over the game's context menu.
    T.installUI()
    local Menu = require "SecondNature/Core/UI/Menu"
    local Actions = T.loadKeepingEnv("SecondNature/Map/UI/Actions")
    local Game = require "SecondNature/Map/Game"
    local entry
    for _, e in ipairs(Actions.map) do if e.id == "nearest" then entry = e end end
    eq(entry ~= nil, true)
    local savedGame = { ready = Game.ready, loaded = Game.loaded, discovered = Game.discovered }
    Game.ready, Game.loaded = true, true
    Game.discovered = function() return function() return true end end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ctx = { x = 0, y = 0, playerIndex = 0, surface = "world" }
    local survivor = { getPlayerNum = function() return 0 end }
    getSpecificPlayer = function() return survivor end
    local realCore = getCore
    getCore = function() local core = realCore() core.getOptionMeasurementFormat = function() return "Metric" end return core end
    local menu = ISContextMenu.get(0, 10, 10)
    Menu.fill(menu, { entry }, ctx)
    local option = menu.options[1]
    local sub = menu:getSubMenu(option.subOption)
    local function names(m) local out = {} for _, o in ipairs(m.options) do out[#out + 1] = o.name end return table.concat(out, "|") end
    eq(names(sub), "Working...", "until pointed at it says it is working")
    menu:highlight(option, true)
    eq(#Work.front + #Work.queue, 1, "being filled")
    -- The index goes stale: the job is cancelled; the data is being replaced (the toolstores are not where they were).
    local finish
    Index.starters.loot = function(done) finish = done end
    Index.rebuild({ "loot" }, "test")
    eq(#Work.front + #Work.queue, 0, "the menu's job is cancelled")
    local rebuilt = World.builder(list({ building(300, 0, "toolstore") }))
    while not rebuilt() do end
    menu:highlight(option, true)
    eq(#Work.front + #Work.queue, 0, "not asked again while the index is being built")
    local doneLoot = finish
    finish = nil
    doneLoot()
    menu:highlight(option, true)
    for _ = 1, 20 do Work.tick(3, 3) end
    eq(Index.ready, true)
    -- Filled from the index as it is now, not as it was: the one toolstore left is at (300, 0) to (310, 10), its middle 305 and 5
    -- tiles from the player at (0, 0): sqrt(305^2 + 5^2) = 305.04, so "305 m". (The old index had two, the nearest at 55 m.) No other
    -- kind of place is in the index, so no other row is offered.
    eq(names(sub), "UI_SecondNature_map_cat_tools  -  305 m")
    Game.ready, Game.loaded, Game.discovered = savedGame.ready, savedGame.loaded, savedGame.discovered
    getTimestampMs, getSpecificPlayer, getCore = nil, nil, realCore
end)

-- The save rounds (Rounds) through stand-ins that record the order and the ledger. The stand-ins here: files are saved in the order the round calls them, each
-- written whole unless it is named in `refuse`, and the memory is written when it is dirty.
local function roundHarness()
    local Game = require "SecondNature/Map/Game"
    local h = { Game = Game, order = {}, refuse = {}, ledgers = {}, hour = 5 }
    local Files = require "SecondNature/Map/Files"
    local saved = { ready = Files.ready, saveJob = Files.saveJob, save = Files.save, memJob = Memory.saveJob, memSave = Memory.save, loaded = Game.loaded,
        gt = getGameTime, ms = getTimestampMs }
    Files.saveJob = function(name, rows)
        h.order[#h.order + 1] = name
        local out = { ok = false, stop = function() end }
        return function()
            if h.during then local f = h.during h.during = nil f(name) end
            out.ok = not h.refuse[name]
            if out.ok and name == "rounds" then h.ledgers[#h.ledgers + 1] = rows[1] end
            return true
        end, out
    end
    Files.save = function(name, rows)
        h.order[#h.order + 1] = name
        if h.refuse[name] then return false end
        if name == "rounds" then h.ledgers[#h.ledgers + 1] = rows[1] end
        return true
    end
    Memory.saveJob = function(upTo) h.order[#h.order + 1] = "memory" return function() return true end, { written = 0, held = 0, abandon = function() end } end
    Memory.save = function() h.order[#h.order + 1] = "memory" return 0 end
    -- The world is known whatever the server says (a multiplayer world is settled by the core's Owner over some seconds).
    Files.ready, Game.loaded = function() return true end, true
    getGameTime = function() return { getWorldAgeHours = function() return h.hour end } end
    local clock = 0
    getTimestampMs = function() clock = clock + 1 return clock end
    Work.queue, Work.front = {}, {}
    h.run = function() for _ = 1, 40 do Work.tick(5, 5) end end
    -- A round of the periodic save, or of the full one.
    h.periodic = function() Memory.dirty = true h.order = {} Game.saveSoon() h.run() end
    h.full = function() Memory.dirty = true h.order = {} T.fullSave(Game, "test") end
    -- Only the files of the round (the plans and preferences are written after it).
    local of = { others = true, journal = true, revisit = true, rounds = true, memory = true }
    h.names = function()
        local out = {}
        for _, n in ipairs(h.order) do if of[n] then out[#out + 1] = n end end
        return table.concat(out, ",")
    end
    h.last = function() return h.ledgers[#h.ledgers] end
    h.restore = function()
        Files.ready, Files.saveJob, Files.save, Memory.saveJob, Memory.save, Game.loaded = saved.ready, saved.saveJob, saved.save, saved.memJob, saved.memSave, saved.loaded
        getGameTime, getTimestampMs = saved.gt, saved.ms
        Memory.dirty = false
        Others.reset() Journal.reset() Revisit.reset() require("SecondNature/Map/Rounds").reset()
    end
    Others.reset() Journal.reset() Revisit.reset() require("SecondNature/Map/Rounds").reset()
    return h
end
-- What the kept "rounds" entry does at a load, at hour `now`.
local function mendStale(Game, now)
    local k = nil
    for _, entry in ipairs(Game.KEPT) do if entry.name == "rounds" then k = entry end end
    local saved = getGameTime
    getGameTime = function() return { getWorldAgeHours = function() return now end } end
    k.after(k.module)
    getGameTime = saved
end

test("saving: the sightings of other players reach the disk before the ledger and the container memory, in a periodic round and in the full save, each once", function()
    resetIndexState()
    local h = roundHarness()
    local ok, why = pcall(function()
        Others.dirty = true
        h.periodic()
        eq(h.names(), "others,rounds,memory")
        eq(h.last().files.others.r, 1) eq(h.last().files.others.at, 5, "the hour the rows were taken") eq(h.last().memory, 1)
        h.hour = 6
        Others.dirty = true
        h.full()
        eq(h.names(), "others,rounds,memory", "the full save in the same order, the sightings written once")
        eq(h.last().files.others.r, 2) eq(h.last().files.others.at, 6) eq(h.last().memory, 2)
    end)
    h.restore()
    if not ok then error(why, 0) end
end)

test("saving: sightings that cannot be written round after round never hold the memory back; after a restart the span since they were written is not known", function()
    resetIndexState()
    local wasClient = isClient
    isClient = function() return true end -- sightings of other players are for a multiplayer world
    local h = roundHarness()
    local Rounds = require "SecondNature/Map/Rounds"
    local ok, why = pcall(function()
        h.hour = 8
        Others.dirty = true
        h.periodic()
        eq(h.last().files.others.at, 8, "the last whole write")
        h.refuse.others = true
        for round = 1, 5 do
            h.hour = 10 + round
            Others.dirty = true
            h.periodic()
            eq(h.names(), "others,rounds,memory", "round " .. round .. ": the memory is written")
            eq(Others.dirty, true, "and the sightings are still to write")
        end
        eq(h.last().files.others.r, 1, "never stamped again") eq(h.last().files.others.at, 8) eq(h.last().memory, 6)
        -- In this session the sightings in memory are whole.
        eq(Others.near(0, 0, nil, 9, 11), "unseen")
        -- A restart that finds the ledger so: from 8 to the restart, nothing is known; before 8 it is as it was.
        mendStale(h.Game, 20)
        eq(Others.near(0, 0, nil, 9, 11), "lost") eq(Others.near(0, 0, nil, 19, 20), "lost") eq(Others.near(0, 0, nil, 6, 7), "unseen")
        eq(Others.gaps[1], 8) eq(Others.gaps[2], 20)
        -- The sightings written at last: stamped whole again.
        h.refuse.others = nil
        h.hour = 21
        h.periodic()
        eq(h.last().files.others.r, 7) eq(h.last().files.others.at, 21)
        eq(#Rounds.stale(), 0)
    end)
    isClient = wasClient
    h.restore()
    if not ok then error(why, 0) end
end)

test("saving: a full save writes the container memory whether or not the journal could be written, and the ledger says the journal is older", function()
    resetIndexState()
    local h = roundHarness()
    local ok, why = pcall(function()
        Journal.dirty = true
        h.refuse.journal = true
        h.full()
        eq(h.names(), "journal,rounds,memory", "the memory is not held back")
        eq(Journal.dirty, true, "and the journal is still to write")
        eq(h.last().memory, 1) eq(h.last().files.journal, nil, "never written whole") eq(h.last().files.others.r, 1, "the rest is stamped")
        h.hour = 6
        h.refuse.journal = nil
        h.full()
        eq(h.names(), "journal,rounds,memory")
        eq(h.last().files.journal.r, 2) eq(h.last().files.journal.at, 6)
    end)
    h.restore()
    if not ok then error(why, 0) end
end)

test("saving: the hour a file is stamped with is when its rows were taken, not when the write finished", function()
    resetIndexState()
    local h = roundHarness()
    local ok, why = pcall(function()
        h.hour = 70
        Journal.dirty = true
        -- Time passes while the journal is written.
        h.during = function() h.hour = 70.5 end
        h.periodic()
        eq(h.last().files.journal.at, 70, "taken at 70, written after") eq(h.last().files.revisit.at, 70)
    end)
    h.restore()
    if not ok then error(why, 0) end
end)

test("saving: a file the round does not write because it is clean is as whole as one it wrote; a file never stamped is not older than anything", function()
    resetIndexState()
    local h = roundHarness()
    local Rounds = require "SecondNature/Map/Rounds"
    local ok, why = pcall(function()
        -- A ledger that holds no stamp for the sightings (a world without any): they are not stale, whatever the memory's round.
        Rounds.load({ { t = "rounds", memory = 3, files = { journal = { r = 1, at = 2 } } } })
        eq(#Rounds.stale(), 1) eq(Rounds.stale()[1].name, "journal")
        Journal.dirty = true
        h.hour = 9
        h.periodic()
        eq(h.names(), "journal,rounds,memory")
        local ledger = h.last()
        eq(ledger.memory, 4) eq(ledger.files.journal.r, 4) eq(ledger.files.revisit.r, 4, "clean, and stamped with the round") eq(ledger.files.others.r, 4)
    end)
    h.restore()
    if not ok then error(why, 0) end
end)

-- A partition's builder leaves what is there alone until its last step (no half-built partition is visible).
test("partitions: items, recipes and buildings are built aside and put in place whole", function()
    index()
    local oldGroups, oldBuildings = Items.groups, World.buildings
    local step = Items.builder(list({ item("Saw", "Base.Saw", "Tool"), item("Axe", "Base.Axe", "Tool") }))
    step()
    eq(Items.groups, oldGroups, "a step in: the old groups")
    eq(Items.byName["Saw"], nil)
    eq(Items.byName["Nails"] ~= nil, true)
    step() eq(step(), true)
    eq(#Items.groups, 2) eq(Items.byName["Nails"], nil) eq(Items.byType["Base.Axe"].name, "Axe")
    local wstep = World.builder(list({ building(0, 0, "bedroom"), building(500, 0, "kitchen") }))
    wstep()
    eq(World.buildings, oldBuildings, "the old buildings until the last step")
    wstep() eq(wstep(), true)
    eq(#World.buildings, 2) eq(World.count, 2) eq(World.byRoom.toolstore, nil)
    local Recipes = require "SecondNature/Map/Recipes"
    local old = Recipes.list
    local rstep = Recipes.builder({ size = function() return 0 end }, nil)
    eq(Recipes.list, old, "recipes untouched until done")
    while not rstep() do end
    eq(#Recipes.list, 0)
end)

T.finish()
