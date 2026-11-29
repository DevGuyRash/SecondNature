-- Index partitions (DAT-05). Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] index_partitions
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Loot = require "KnoxAtlas/Loot"
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Items = require "KnoxAtlas/Items"
local Search = require "KnoxAtlas/Search"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Store = require "KnoxAtlas/Store"
local Sightings = require "KnoxAtlas/Sightings"
local Work = require "KnoxAtlas/Work"
local Journal = require "KnoxAtlas/Journal"
local Revisit = require "KnoxAtlas/Revisit"
local Others = require "KnoxAtlas/Others"
local Log = T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local list, item, building, town2, index = T.list, T.item, T.building, T.town2, T.index

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installFonts()
T.loadKeepingEnv("KnoxAtlas/Game")

-- Index partitions (DAT-05) -----------------------------------------------------------------------
-- What depends on what is the requirement's own example: the loot tables on the loot options and the
-- mods, the roads and buildings on the map and the mods.
local Index = require "KnoxAtlas/Index"
local function names(t) return table.concat(t, ",") end
test("partitions: a changed loot option affects the loot tables only; the map, the buildings and what is built from them", function()
    eq(names(Index.affected({ "loot" })), "loot")
    eq(names(Index.affected({ "map" })), "buildings,basements,roads,regions", "the basements are made from the buildings; the Region zones are read from the map")
    eq(names(Index.affected({ "mods" })), "items,recipes,models,buildings,basements,loot,roads,regions")
    eq(names(Index.affected({ "game" })), "items,recipes,models,buildings,basements,loot,roads,regions")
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
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "loot", "roads" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.roads, true) eq(Index.ready, false, "a partition that failed is not served as built")
    finish = false
    Index.rebuild({ "loot" }, "two")
    eq(table.concat(log, ","), "loot,roads,loot,roads", "the failed roads were tried again with the loot")
    -- Changed again before it was done: the unfinished loot job is replaced, not kept beside the new one.
    Index.rebuild({ "loot" }, "three")
    print, getTimestampMs, Log.snapshot = realPrint, nil, snapshot
    local n = 0
    for _, j in ipairs(Work.queue) do if j.name == "loot" then n = n + 1 end end
    eq(n, 1)
end)
test("partitions: a stale index tells the game, which says so once and is not ready until it is rebuilt", function()
    resetIndexState()
    -- What requiring Game registered went with the reset: load it afresh to register its hooks again.
    package.loaded["KnoxAtlas/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value = { FoodLootNew = 1, RollsMultiplier = 1, LootItemRemovalList = "" }
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return 1.5 end }
    end
    getSpecificPlayer = function() return {} end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local started = {}
    Index.starters.loot = function(done) started[#started + 1] = done end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    eq(#Game.checkIndex("test", false), 0) eq(#told, 0) eq(Game.ready, true)
    value.FoodLootNew = 2
    eq(names(Game.checkIndex("test", false)), "loot")
    eq(#told, 1) eq(told[1], "UI_KnoxAtlas_indexRebuilding") eq(Game.ready, false) eq(#started, 1)
    eq(#Game.checkIndex("test", false), 0) eq(#told, 1, "told once, not on every check") eq(#started, 1)
    -- An option this build lacks reads as unknown, not as zero.
    eq(string.find(Game.lootFingerprint(), "MedicalLootNew=?", 1, true) ~= nil, true)
    eq(string.find(Game.lootFingerprint(), "FoodLootNew=2;", 1, true) ~= nil, true)
    started[1]()
    eq(Game.ready, true)
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
end)

test("partitions: a partition that fails stops what is made from it, and both are built again with the next change", function()
    index() resetIndexState()
    local log, fail = {}, true
    Index.starters.buildings = function(done, failed) log[#log + 1] = "buildings" Work.add("buildings", function() if fail then error("boom") end return true end, done, failed) end
    -- The linker never ends by itself here: it is still queued when the buildings fail.
    Index.starters.basements = function(done, failed) log[#log + 1] = "basements" Work.add("basements", function() return not fail end, done, failed) end
    Index.starters.loot = function(done, failed) log[#log + 1] = "loot" Work.add("loot", function() return true end, done, failed) end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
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
    print, getTimestampMs, Log.snapshot = realPrint, nil, snapshot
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
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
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
    print, getTimestampMs, Log.snapshot, Index.clock = realPrint, nil, snapshot, nil
end)
test("partitions: the wait before a retry counts from the failure, even while another partition is still built", function()
    index() resetIndexState()
    Index.retries, Index.retryAt = 0, nil
    local now, finishRoads = 0, nil
    Index.clock = function() return now end
    Index.starters.loot = function(done, failed) Work.add("loot", function() error("boom") end, done, failed) end
    Index.starters.roads = function(done) finishRoads = done end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "loot", "roads" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.loot, true)
    now = 60000
    eq(Index.retryDue(now), false, "not while the roads are still built")
    finishRoads()
    eq(Index.retryDue(now), true, "due since 10 s after the loot failed at 0")
    print, getTimestampMs, Log.snapshot, Index.clock = realPrint, nil, snapshot, nil
end)
test("partitions: a roads read that fails part way does not put the half read in place", function()
    index() resetIndexState()
    local installed = "old roads"
    Index.starters.roads = function(done, failed)
        Work.add("streets", function() error("a street file would not read") end, nil, failed)
        Work.add("roads", function() installed = "half the roads" return true end, done, failed)
    end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "roads" }, "one")
    for _ = 1, 10 do Work.tick(3, 3) end
    print, getTimestampMs, Log.snapshot = realPrint, nil, snapshot
    eq(Index.failed.roads, true) eq(installed, "old roads", "what it had is kept")
end)
test("partitions: the loot multiplier moving with the days rebuilds the loot only in steps of 0.05, and says why", function()
    resetIndexState()
    package.loaded["KnoxAtlas/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value, multiplier = { FoodLootNew = 1, MaximumDiminishedLoot = 50, DaysUntilMaximumDiminishedLoot = 30 }, 1
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return multiplier end }
    end
    getSpecificPlayer = function() return {} end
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
    eq(told[#told], "UI_KnoxAtlas_lootThinning", "said as the days passing, not a setting changed")
    -- An option changed is a setting changed.
    value.DaysUntilMaximumDiminishedLoot = 60
    eq(names(Game.checkIndex("test", false)), "loot") eq(told[#told], "UI_KnoxAtlas_indexRebuilding") eq(started, 2)
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
end)
test("partitions: a route being worked out when what it reads goes stale is worked out again; a preview and pick-all stopped are said", function()
    resetIndexState()
    package.loaded["KnoxAtlas/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value = { FoodLootNew = 1 }
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return 1 end }
    end
    getSpecificPlayer = function() return {} end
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
    eq(string.find(said, "UI_KnoxAtlas_pickAllStopped", 1, true) ~= nil, true)
    eq(string.find(said, "UI_KnoxAtlas_previewStopped", 1, true), nil)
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
    eq(string.find(table.concat(told, ","), "UI_KnoxAtlas_previewStopped", 1, true) ~= nil, true, "the before and after asked for is said stopped")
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
end)

test("a submenu being filled when the index went stale is filled again when pointed at, from the new index only", function()
    resetIndexState()
    local Menus = require "KnoxAtlas/ui/Menus"
    -- Stand-ins for the game's context menu: options, submenus, clear.
    local function newMenu()
        local m = { options = {}, subs = {} }
        function m:addOption(name, target, fn, param) local o = { name = name, subOption = #self.options + 1 } self.options[#self.options + 1] = o return o end
        function m:addSubMenu(option, sub) self.subs[option.subOption] = sub end
        function m:getSubMenu(i) return self.subs[i] end
        function m:clear() self.options = {} end
        function m:isOptionSingleMenu() return false end
        function m:setOptionChecked() end
        return m
    end
    local saved = { ISContextMenu = ISContextMenu, JoypadState = JoypadState, getTimestampMs = getTimestampMs, getText = getText }
    ISContextMenu = { getNew = function() return newMenu() end }
    JoypadState = { players = {} }
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    getText = function(key) return key end
    local data, finish = "old", false
    local action = { id = "lazy", label = "Lazy", job = function()
        local out, seen = {}, data
        return function() if finish then out.value = seen return true end return false end, out
    end, children = function(ctx, out) return { { id = "v", label = out.value, run = function() end } } end }
    local menu = newMenu()
    Menus.fill(menu, { action }, { surface = "test" })
    local option = menu.options[1]
    local sub = menu.subs[option.subOption]
    option.onHighlight(nil, nil, true)
    eq(#Work.front + #Work.queue, 1, "being filled")
    -- The index goes stale: the job is cancelled; the data is being replaced.
    Index.starters.loot = function(done) finish = done end
    Index.rebuild({ "loot" }, "test")
    local doneLoot = finish
    finish = false
    data = "new"
    option.onHighlight(nil, nil, true)
    eq(#Work.front + #Work.queue, 0, "not asked again while the index is being built")
    doneLoot()
    finish = true
    option.onHighlight(nil, nil, true)
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(sub.options[1] and sub.options[1].name, "new", "filled from the new index")
    ISContextMenu, JoypadState, getTimestampMs, getText = saved.ISContextMenu, saved.JoypadState, saved.getTimestampMs, saved.getText
end)

test("saving: sightings of other players reach the disk before the container memory, which waits when they could not be written", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { saveJob = Store.saveJob, save = Store.save, memJob = Memory.saveJob, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local order, othersOk = {}, true
    Store.stamp = function() return true end
    Store.saveJob = function(name, rows)
        order[#order + 1] = name
        local out = { ok = false, stop = function() end }
        return function() out.ok = (name ~= "others") or othersOk return true end, out
    end
    Store.save = function(name) order[#order + 1] = name return true end
    Memory.saveJob = function() order[#order + 1] = "memory" return function() return true end, { written = 0, abandon = function() end } end
    Memory.save = function() order[#order + 1] = "memory" return 0 end
    Store.world, Game.loaded = "test", true
    local realGameTime = getGameTime
    getGameTime = function() return { getWorldAgeHours = function() return 5 end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local function run() for _ = 1, 20 do Work.tick(5, 5) end end
    local ok, why = pcall(function()
    Others.reset() Others.dirty = true
    Game.saveSoon() run()
    eq(order[1], "others", "the sightings first") eq(order[2], "memory", "then the memory")
    -- Sightings that could not be written: the memory waits, and they are kept to write.
    order, othersOk = {}, false
    Others.dirty = true
    Game.saveSoon() run()
    eq(table.concat(order, ","), "others", "the memory was not written over sightings that were lost") eq(Others.dirty, true)
    -- The full save too.
    order, othersOk = {}, true
    Others.dirty = true
    Game.save("test")
    eq(order[1], "others") eq(order[2], "memory")
    end)
    -- Put back whether or not it passed: a stand-in left in place would fail the tests after it.
    Store.saveJob, Store.save, Memory.saveJob, Memory.save, Store.world, Game.loaded, Store.stamp = saved.saveJob, saved.save, saved.memJob, saved.memSave, saved.world, saved.loaded, saved.stamp
    getTimestampMs, getGameTime = nil, realGameTime
    Others.reset()
    if not ok then error(why, 0) end
end)

test("saving: sightings that cannot be written three rounds running are marked lost and the memory is saved; not held back for good", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { saveJob = Store.saveJob, save = Store.save, memJob = Memory.saveJob, world = Store.world, loaded = Game.loaded, stamp = Store.stamp, gt = getGameTime }
    local order, hour = {}, 10
    Store.stamp = function() return true end
    Store.saveJob = function(name)
        order[#order + 1] = name
        local out = { ok = false, stop = function() end }
        return function() out.ok = (name ~= "others") return true end, out
    end
    Store.save = function(name) order[#order + 1] = name return true end
    Memory.saveJob = function() order[#order + 1] = "memory" return function() return true end, { written = 0, abandon = function() end } end
    Store.world, Game.loaded, Game.othersFailures = "test", true, 0
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local function run() for _ = 1, 30 do Work.tick(5, 5) end end
    local ok, why = pcall(function()
    Others.reset() Others.Lost.reset() Others.savedAt = 8
    local function memorySaved() for _, n in ipairs(order) do if n == "memory" then return true end end return false end
    local function wrote(name) for _, n in ipairs(order) do if n == name then return true end end return false end
    for round = 1, 2 do
        order = {} Others.dirty = true hour = 10 + round
        Game.saveSoon() run()
        eq(memorySaved(), false, "round " .. round .. ": the memory waits")
    end
    eq(Others.near(0, 0, nil, 9, 11), "unseen", "nothing marked lost yet")
    order = {} Others.dirty = true hour = 13
    Game.saveSoon() run()
    eq(memorySaved(), true, "the third round saves the memory")
    eq(wrote("otherslost"), true, "after the lost mark was written")
    -- In this session the sightings in memory are whole: nothing is lost here. The mark, from 8
    -- (the last write) to 13, is for a restart.
    eq(Others.near(0, 0, nil, 9, 11), "unseen")
    eq(Others.Lost.spans[1], 8) eq(Others.Lost.spans[2], 13)
    -- The sightings written at last: the mark goes.
    Store.saveJob = function(name) order[#order + 1] = name local out = { ok = false, stop = function() end } return function() out.ok = true return true end, out end
    order = {} Others.dirty = true hour = 14
    Game.saveSoon() run()
    eq(#Others.Lost.spans, 0, "cleared once they are written")
    end)
    Store.saveJob, Store.save, Memory.saveJob, Store.world, Game.loaded, Store.stamp, getGameTime = saved.saveJob, saved.save, saved.memJob, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Others.reset() Others.Lost.reset() Game.othersFailures = 0
    if not ok then error(why, 0) end
end)

test("saving: the lost mark for sightings that could not be written is on disk, and back after a restart", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { gt = getGameTime, save = Store.save }
    local hour = 12
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    files = {} Store.open(10)
    Others.reset() Others.Lost.reset() Others.savedAt = 8
    -- The sightings file cannot be written; any other can.
    Store.save = function(name, rows) if name == "others" then return false end return saved.save(name, rows) end
    eq(Game.markOthersLost(), true, "the mark itself was written")
    -- A restart: the files read back as Game reads them, the sightings first, then the mark.
    Others.reset() Others.Lost.reset()
    Others.load(Store.load("others") or {})
    Others.Lost.load(Store.load("otherslost") or {})
    eq(Others.near(0, 0, nil, 9, 11), "lost", "between the last write (8) and now (12): not known after the restart")
    eq(Others.near(0, 0, nil, 6, 7), "unseen", "before it: as it was")
    -- Not even the mark can be written: the memory is held back (false).
    Store.save = function() return false end
    eq(Game.markOthersLost(), false)
    Store.save, getGameTime = saved.save, saved.gt
    Others.reset() Others.Lost.reset()
end)
test("saving: a full save writes the container memory only when the journal and the revisits it may be newer than were written", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    getGameTime = function() return { getWorldAgeHours = function() return 5 end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local wrote, refuse = {}, {}
    Store.stamp = function() return true end
    Store.save = function(name) wrote[#wrote + 1] = name return not refuse[name] end
    Memory.save = function() wrote[#wrote + 1] = "memory" return 0 end
    Store.world, Game.loaded = "test", true
    local function has(name) for _, n in ipairs(wrote) do if n == name then return true end end return false end
    Journal.dirty = true refuse.journal = true
    Game.save("test")
    eq(has("memory"), false, "the journal was not written: the memory is not written over it")
    eq(Journal.dirty, true, "and the journal is still to write")
    wrote, refuse = {}, {}
    Game.save("test")
    eq(has("journal"), true) eq(has("memory"), true, "once it is written, the memory is")
    Store.save, Memory.save, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.memSave, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
end)

test("saving: a journal that cannot be written three rounds running does not hold the memory back; the span is a gap in the journal after a restart", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, saveJob = Store.saveJob, memJob = Memory.saveJob, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local hour = 20
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local memory = 0
    local ok, why = pcall(function()
        files = {} Store.open(10)
        Store.stamp = function() return true end
        -- The journal file cannot be written; the rest can (the real Store writes them).
        Store.saveJob = function(name, rows)
            if name == "journal" then local out = { ok = false, stop = function() end } return function() return true end, out end
            return saved.saveJob(name, rows)
        end
        Memory.saveJob = function() memory = memory + 1 return function() return true end, { written = 0, abandon = function() end } end
        Store.world, Game.loaded = Store.world, true
        Game.derivedFailures, Game.derivedSavedAt = 0, 18
        Game.Unsaved.reset()
        local function round() Journal.dirty = true hour = hour + 1 Game.saveSoon() for _ = 1, 40 do Work.tick(5, 5) end end
        round() round()
        eq(memory, 0, "two rounds: the memory waits")
        round()
        eq(memory, 1, "the third: the span is kept and the memory saved")
        -- A restart: the journal as on disk (nothing), then the kept span read back after it.
        Journal.reset()
        Game.Unsaved.load(Store.load("unsaved") or {})
        local gap = Journal.entries[#Journal.entries]
        assert(gap and gap.kind == "gap", "a gap in the journal")
        eq(gap.why, "unsaved") eq(gap.since, 18, "since the journal was last written") eq(gap.at, 23)
    end)
    Store.save, Store.saveJob, Memory.saveJob, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.saveJob, saved.memJob, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Journal.reset() Game.Unsaved.reset() Game.derivedFailures = 0
    if not ok then error(why, 0) end
end)
test("saving: sightings marked lost start when this session last wrote them, or when it began, never at hour 0", function()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { gt = getGameTime, save = Store.save }
    local hour = 50
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    Store.save = function() return true end
    Others.reset() Others.Lost.reset()
    -- Loaded at hour 50 (Game.KEPT's after for the sightings), nothing written since.
    for _, k in ipairs(Game.KEPT) do if k.name == "others" and k.after then k.after(Others) end end
    hour = 60
    eq(Game.markOthersLost(), true)
    -- The mark (for a restart) covers this session since it began (50), not earlier sessions' time.
    eq(Others.Lost.spans[1], 50, "since the session began, never hour 0") eq(Others.Lost.spans[2], 60)
    Store.save, getGameTime = saved.save, saved.gt
    Others.reset() Others.Lost.reset() Others.savedAt = nil
end)

test("saving: spans kept for an unwritable journal are merged past 20, never dropped; cleared by a full save that writes it; the last write is when its rows were taken", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, saveJob = Store.saveJob, memJob = Memory.saveJob, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local hour = 100
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ok, why = pcall(function()
        Store.stamp = function() return true end
        local written = {}
        Store.save = function(name, rows) written[name] = rows return true end
        -- 25 failed sessions' spans, one hour each, 1..2, 3..4, ... 49..50.
        Game.Unsaved.reset()
        for i = 1, 25 do
            Game.derivedSavedAt, hour = 2 * i - 1, 2 * i
            eq(Game.markDerivedLost({ "journal" }), true)
        end
        local rows = Game.Unsaved.rows_
        eq(#rows, 20)
        -- The oldest six made one (1..12), the rest as they were: every hour lost is still covered.
        eq(rows[1].since, 1) eq(rows[1].at, 12) eq(rows[2].since, 13) eq(rows[20].at, 50)
        -- A full save that writes the journal: the spans go, and the file is written empty.
        Store.world, Game.loaded = "test", true
        Memory.save = function() return 0 end
        Journal.dirty = true hour = 60
        Game.save("test")
        eq(#Game.Unsaved.rows_, 0) eq(written.unsaved and #written.unsaved, 0, "the kept spans cleared on disk")
        -- The time of the last write is when the rows were taken, not when the write finished.
        Store.saveJob = function(name, rows)
            local out = { ok = false, stop = function() end }
            return function() hour = hour + 0.5 out.ok = true return true end, out -- time passes while it is written
        end
        Memory.saveJob = function() return function() return true end, { written = 0, abandon = function() end } end
        hour = 70 Journal.dirty = true
        Game.saveSoon() for _ = 1, 40 do Work.tick(5, 5) end
        eq(Game.derivedSavedAt, 70, "taken at 70, written after")
    end)
    Store.save, Store.saveJob, Memory.saveJob, Memory.save, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.saveJob, saved.memJob, saved.memSave, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Journal.reset() Game.Unsaved.reset() Game.derivedFailures = 0
    if not ok then error(why, 0) end
end)

test("saving: an unsaved gap is shown from its own file, never written into the journal (an older version would set it aside); earlier sessions' spans stay; revisits alone leave no gap", function()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save }
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local wrote = {}
    Store.save = function(name, rows) wrote[name] = rows return true end
    local ok, why = pcall(function()
        Journal.reset() Game.Unsaved.reset()
        Game.Unsaved.load({ { t = "gap", since = 80, at = 90 } })
        local gap = Journal.entries[#Journal.entries]
        eq(gap.why, "unsaved") eq(gap.transient, true)
        for _, row in ipairs(Journal.rows()) do assert(row.why ~= "unsaved", "not in the journal file") end
        -- This session's span, then the journal written: only this session's goes.
        Game.derivedSavedAt = 95
        eq(Game.markDerivedLost({ "journal" }), true)
        eq(#Game.Unsaved.rows_, 2)
        Game.Unsaved.written()
        eq(#Game.Unsaved.rows_, 1) eq(Game.Unsaved.rows_[1].since, 80, "the earlier session's span stays")
        -- Revisit counts not written: fewer pairs counted, no journal gap.
        wrote = {}
        eq(Game.markDerivedLost({ "revisit" }), true)
        eq(wrote.unsaved, nil, "no gap written for revisits alone") eq(#Game.Unsaved.rows_, 1)
        -- Past the journal's retention (28 days by default, 672 hours), a span is let go at load.
        getGameTime = function() return { getWorldAgeHours = function() return 1000 end } end
        Journal.reset() Game.Unsaved.reset()
        Game.Unsaved.load({ { t = "gap", since = 1, at = 2 } })
        eq(#Game.Unsaved.rows_, 0)
    end)
    Store.save, getGameTime = saved.save, saved.gt
    Journal.reset() Game.Unsaved.reset()
    if not ok then error(why, 0) end
end)

test("saving: an earlier session's span merged past 20 stays one of the earlier session's; the full save writes the sightings once, with their mark handled", function()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { gt = getGameTime, save = Store.save, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ok, why = pcall(function()
        getGameTime = function() return { getWorldAgeHours = function() return 200 end } end
        local written = {}
        Store.save = function(name, rows) written[#written + 1] = name return true end
        -- 20 spans from earlier sessions, then one of this session's: the oldest two merge.
        local rows = {}
        for i = 1, 20 do rows[i] = { t = "gap", since = i * 2, at = i * 2 + 1 } end
        Game.Unsaved.reset() Game.Unsaved.load(rows)
        Game.derivedSavedAt = 190
        eq(Game.markDerivedLost({ "journal" }), true)
        eq(#Game.Unsaved.rows_, 20) eq(Game.Unsaved.rows_[1].since, 2) eq(Game.Unsaved.rows_[1].at, 5) eq(Game.Unsaved.rows_[1].loaded, true)
        Game.Unsaved.written()
        eq(#Game.Unsaved.rows_, 19, "only this session's span went") eq(Game.Unsaved.rows_[1].since, 2, "the merged earlier ones stay")
        -- A full save: the sightings are written once, by the step that clears their mark.
        Others.reset() Others.Lost.reset() Others.Lost.add(150, 160) Others.dirty = true
        Store.world, Game.loaded, Store.stamp = "test", true, function() return true end
        Memory.save = function() return 0 end
        written = {}
        Game.save("test")
        local n = 0
        for _, name in ipairs(written) do if name == "others" then n = n + 1 end end
        eq(n, 1, "written once") eq(#Others.Lost.spans, 0, "the mark cleared with it")
    end)
    Store.save, Memory.save, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.memSave, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Game.Unsaved.reset() Others.reset() Others.Lost.reset()
    if not ok then error(why, 0) end
end)

test("saving: gaps shown from unsaved.txt never push real journal entries out nor mark it changed; the journal written clears this session's spans even when the revisits are not", function()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, saveJob = Store.saveJob, memJob = Memory.saveJob, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    getGameTime = function() return { getWorldAgeHours = function() return 900 end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ok, why = pcall(function()
        Journal.reset()
        for i = 1, Journal.MOST do Journal.entries[i] = { kind = "change", at = 800 + i / 10, since = 700, key = "k" .. i, added = { a = 1 } } end
        Journal.dirty = false
        Game.Unsaved.reset()
        Game.Unsaved.load({ { t = "gap", since = 600, at = 610 }, { t = "gap", since = 620, at = 630 } })
        local real = 0
        for _, e in ipairs(Journal.entries) do if not e.transient then real = real + 1 end end
        eq(real, Journal.MOST, "every real entry kept") eq(Journal.dirty, false, "nothing new to write")
        eq(#Journal.rows(), Journal.MOST)
        -- This session's span; then a round where the journal is written and the revisits are not.
        Game.derivedSavedAt = 880
        Store.save = function() return true end
        eq(Game.markDerivedLost({ "journal" }), true)
        eq(#Game.Unsaved.rows_, 3)
        local Revisit = require "KnoxAtlas/Revisit"
        Store.stamp = function() return true end
        Store.saveJob = function(name, rows) local out = { ok = (name ~= "revisit"), stop = function() end } return function() return true end, out end
        Memory.saveJob = function() return function() return true end, { written = 0, abandon = function() end } end
        Store.world, Game.loaded = "test", true
        Journal.dirty, Revisit.dirty = true, true
        Game.saveSoon() for _ = 1, 40 do Work.tick(5, 5) end
        eq(#Game.Unsaved.rows_, 2, "this session's span went with the journal written") eq(Game.derivedSavedAt, 900)
    end)
    Store.save, Store.saveJob, Memory.saveJob, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.saveJob, saved.memJob, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Journal.reset() Game.Unsaved.reset() Game.derivedFailures = 0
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
    local Recipes = require "KnoxAtlas/Recipes"
    local old = Recipes.list
    local rstep = Recipes.builder({ size = function() return 0 end }, nil)
    eq(Recipes.list, old, "recipes untouched until done")
    while not rstep() do end
    eq(#Recipes.list, 0)
end)

T.finish()
