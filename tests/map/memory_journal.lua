-- Memory, the journal, revisits as counted from a baseline, the loot window's watch and the saving of them. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/memory_journal.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Json = require "SecondNature/Core/Lang/Json"
local Log = require "SecondNature/Core/Runtime/Log"
local Tables = require "SecondNature/Core/Lang/Tables"
local Body = require "SecondNature/Core/Body/Body"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Places = require "SecondNature/Map/Places"
local Files = require "SecondNature/Map/Files"
local Store = require "SecondNature/Core/Data/Store"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Access = require "SecondNature/Map/Access"
local Work = require "SecondNature/Core/Runtime/Work"
local Revisit = require "SecondNature/Map/Revisit"
local Index = require "SecondNature/Map/Index"
local Others = require "SecondNature/Map/Others"
local Rounds = require "SecondNature/Map/Rounds"
T.quietLog()

-- The stand-ins for the game that the core's Store and the modules over it need: the files are the game's, in memory (`game.files`).
local game = T.installGame()
local function wipe() game.files = {} end

local list = T.list

local function resetIndexState()
    Index.seen, Index.building, Index.failed, Index.rebuilt, Index.starters, Index.ready = {}, {}, {}, {}, {}, true
    Index.stale, Index.fresh = {}, {}
    Work.queue, Work.front = {}, {}
end

-- The rows of a file written as the lines they are (as a file of the module is, but for lines a test makes by hand, some of them
-- unreadable): the core's Store puts its header and the copies round them.
local function putLines(name, lines)
    local step, out = Files.saveJob(name, lines, nil, true)
    Work.finish(step)
    eq(out.ok, true, "a file of lines: " .. name)
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for its ISUI classes.
T.S.load("core/ui/doubles.lua")
T.loadKeepingEnv("SecondNature/Map/Game")

-- Memory -----------------------------------------------------------------------------
local function seen(items, at, extra)
    local n = 0
    for _, v in pairs(items) do n = n + v end
    local r = { key = "world:10:10:0:#0:furn_crate:0:crate", x = 10, y = 10, z = 0, type = "crate", building = "b1", items = items, count = n, at = at }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end
test("a difference on a new visit is a change; during a visit it is the player", function()
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1), true)
    local r, change = Memory.observe(seen({ Axe = 2 }, 2), false) eq(change, nil)
    r, change = Memory.observe(seen({ Axe = 1, Nail = 5 }, 30), true)
    eq(change.added.Nail, 5) eq(change.removed.Axe, 1) eq(change.since, 2)
end)
test("remembered items are found, nearest first, and ignored ones are not", function()
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1), true) Memory.observe(seen({ Axe = 3 }, 1, { key = "world:2:2:0:#0:furn_c:0:crate", x = 900, y = 10 }), true)
    local rows = Memory.holding({ "Axe" }, 800, 10) eq(rows[1].count, 3) eq(#rows, 2)
    Memory.setFlag(rows[1].record, "ignored", true) eq(#Memory.holding({ "Axe" }, 800, 10), 1)
    Memory.observe(seen({ Axe = 3 }, 5, { key = "world:2:2:0:#0:furn_c:0:crate", x = 900, y = 10 }), true) eq(#Memory.holding({ "Axe" }, 800, 10), 1, "still ignored after another look")
end)
test("a building is done when every counted container was seen", function()
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    eq(Memory.progress(b), nil) Memory.markBuilding("b1", "entered", 1) eq(Memory.progress(b), "entered")
    Memory.markBuilding("b1", "known", 2) Memory.observe(seen({}, 1), true) eq(Memory.progress(b), "partial")
    Memory.observe(seen({}, 1, { key = "world:2:2:0:#0:furn_c:0:crate" }), true) eq(Memory.progress(b), "partial", "counted with part of it not loaded")
    Memory.markBuilding("b1", "whole", true) eq(Memory.progress(b), "done")
    Memory.forget(Memory.find("world:2:2:0:#0:furn_c:0:crate", 10, 10)) eq(Memory.progress(b), "partial")
    eq(#Memory.inBuilding(b), 1)
    Memory.markBuilding("b1", "done", true) eq(Memory.progress(b), "marked", "the player's word is told apart")
end)
test("a container that is gone stops counting and being offered, until it is seen again", function()
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    Memory.markBuilding("b1", "known", 1) Memory.markBuilding("b1", "whole", true)
    local record = Memory.observe(seen({ Axe = 1 }, 1), true) eq(Memory.progress(b), "done")
    Memory.setGone(record) Memory.setGone(record)
    eq(Memory.buildings.b1.seen, 0) eq(#Memory.holding({ "Axe" }, 0, 0), 0) eq(Memory.progress(b), nil)
    wipe() Memory.save() Memory.load()
    eq(Memory.buildings.b1.seen, 0, "still gone after a restart") eq(#Memory.holding({ "Axe" }, 0, 0), 0)
    Memory.observe(seen({ Axe = 2 }, 5), true) eq(Memory.buildings.b1.seen, 1) eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 2)
end)
test("a different container where a gone one stood does not inherit its history", function()
    -- Expected by hand from MEM-05: a coordinate and a type are not an identity; what was seen to leave is not what stands there now.
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    local first = Memory.observe(seen({ Axe = 1 }, 1), true)
    Memory.setFlag(first, "mine", true) Memory.setFlag(first, "note", "good stuff")
    Memory.setGone(first)
    local record, change, old = Memory.observe(seen({ Axe = 1 }, 50), true)
    eq(change, nil, "no change is made up against the one that left") eq(old, nil, "nothing to compare with")
    eq(record.first, 50) eq(record.mine, nil) eq(record.note, nil)
    assert(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10) == record, "the slot is the new one's")
    local aside = Memory.find("world:10:10:0:#0:furn_crate:0:crate~1", 10, 10)
    assert(aside == first and aside.gone and aside.note == "good stuff" and aside.mine and aside.first == 1, "what the player wrote is kept, set aside")
    eq(Memory.total, 2) eq(Memory.buildings.b1.seen, 1) eq(#Memory.holding({ "Axe" }, 0, 0), 1)
    wipe() Memory.save() Memory.load()
    eq(Memory.total, 2) eq(Memory.find("world:10:10:0:#0:furn_crate:0:crate~1", 10, 10).note, "good stuff") eq(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10).first, 50)
    eq(Memory.buildings.b1.seen, 1, "recounted: only the live one")
    -- Another one at the same place later takes the next free name.
    Memory.setGone(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10))
    Memory.observe(seen({}, 90), true) assert(Memory.find("world:10:10:0:#0:furn_crate:0:crate~2", 10, 10))
end)
test("a piece of furniture put down again keeps who it is, not what it held", function()
    -- The game empties a container before it can be picked up and a placed one starts empty (ISMoveableSpriteProps, IsoObject:isObjectNoContainerOrEmpty).
    Memory.reset() local token = {}
    local r = Memory.observe(seen({ Axe = 2 }, 1), true)
    Memory.setFlag(r, "mine", true) Memory.setFlag(r, "note", "good stuff")
    eq(Memory.lift(token, { { type = "crate", record = r } }), true)
    eq(r.gone, true) eq(Memory.buildings.b1.seen, 0) eq(#Memory.holding({ "Axe" }, 0, 0), 0)
    local at = seen({}, 100, { key = "world:50:50:0:#0:furn_crate:0:crate", x = 50, y = 50 })
    local out = Memory.lower(token, { at })
    local n = out[1]
    eq(n.first, 1) eq(n.mine, true) eq(n.note, "good stuff") eq(n.playerMade, true) eq(n.count, 0) eq(n.change, nil) eq(n.at, 100)
    eq(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10), nil, "its old record went with it")
    eq(Memory.total, 1) eq(Memory.buildings.b1.seen, 1) eq(Memory.carried[token], nil)
    -- Put down on its own square (turned round): the same record, in place.
    local t2 = {}
    Memory.lift(t2, { { type = "crate", record = n } })
    out = Memory.lower(t2, { seen({}, 120, { key = "world:50:50:0:#0:furn_crate:0:crate", x = 50, y = 50 }) })
    eq(out[1].first, 1) eq(out[1].mine, true) eq(Memory.total, 1) eq(Memory.buildings.b1.seen, 1)
    assert(Memory.find("world:50:50:0:#0:furn_crate:0:crate", 50, 50) == out[1])
end)
test("a piece that was not lifted here starts fresh, and what held its slot is set aside", function()
    Memory.reset()
    local stale = Memory.observe(seen({ Axe = 3 }, 1), true)
    Memory.setFlag(stale, "note", "old")
    local out = Memory.lower({}, { seen({}, 60) })
    local n = out[1]
    eq(n.first, 60) eq(n.note, nil) eq(n.playerMade, true) eq(n.change, nil)
    assert(stale.gone and stale.key == "world:10:10:0:#0:furn_crate:0:crate~1" and stale.note == "old" and stale.first == 1)
    eq(#Memory.holding({ "Axe" }, 0, 0), 0, "nothing of the old one is offered") eq(Memory.total, 2) eq(Memory.buildings.b1.seen, 1)
    eq(Memory.lower(nil, { seen({}, 61, { key = "world:20:20:0:#0:furn_crate:0:crate", x = 20, y = 20 }) })[1].first, 61)
end)
test("containers of a piece are paired only where the pairing is certain", function()
    Memory.reset()
    local a = Memory.observe(seen({ Axe = 1 }, 1, { key = "world:1:1:0:#0:furn_fridge:0:fridge", type = "fridge", x = 1, y = 1 }), true)
    local c = Memory.observe(seen({ Axe = 1 }, 2, { key = "world:1:1:0:#0:furn_freezer:0:freezer", type = "freezer", x = 1, y = 1 }), true)
    local t = {}
    Memory.lift(t, { { type = "fridge", record = a }, { type = "freezer", record = c } })
    -- Put down with the containers in the other order: types pair, positions do not matter.
    local out = Memory.lower(t, { seen({}, 9, { key = "world:5:5:0:#0:furn_freezer:0:freezer", type = "freezer", x = 5, y = 5 }), seen({}, 9, { key = "world:5:5:0:#0:furn_fridge:0:fridge", type = "fridge", x = 5, y = 5 }) })
    eq(out[1].first, 2) eq(out[2].first, 1)
    -- Two crates lifted, put down as three or one: not known which is which.
    Memory.reset()
    local r1 = Memory.observe(seen({}, 1, { key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1 }), true)
    local r2 = Memory.observe(seen({}, 2, { key = "world:1:1:0:#0:furn_crate:1:crate", x = 1, y = 1 }), true)
    t = {} Memory.lift(t, { { type = "crate", record = r1 }, { type = "crate", record = r2 } })
    out = Memory.lower(t, { seen({}, 9, { key = "world:7:7:0:#0:furn_crate:0:crate", x = 7, y = 7 }) })
    eq(out[1].first, 9, "one put down of two lifted") assert(r1.gone and r2.gone)
    -- Two of the same type pair in order.
    Memory.reset()
    r1 = Memory.observe(seen({}, 1, { key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1 }), true)
    r2 = Memory.observe(seen({}, 2, { key = "world:1:1:0:#0:furn_crate:1:crate", x = 1, y = 1 }), true)
    t = {} Memory.lift(t, { { type = "crate", record = r1 }, { type = "crate", record = r2 } })
    out = Memory.lower(t, { seen({}, 9, { key = "world:7:7:0:#0:furn_crate:0:crate", x = 7, y = 7 }), seen({}, 9, { key = "world:7:7:0:#0:furn_crate:1:crate", x = 7, y = 7 }) })
    eq(out[1].first, 1) eq(out[2].first, 2)
    -- A container never seen has no history to take; the one seen still does.
    Memory.reset()
    r2 = Memory.observe(seen({}, 2, { key = "world:1:1:0:#0:furn_crate:1:crate", x = 1, y = 1 }), true)
    t = {} Memory.lift(t, { { type = "crate", record = nil }, { type = "crate", record = r2 } })
    out = Memory.lower(t, { seen({}, 9, { key = "world:7:7:0:#0:furn_crate:0:crate", x = 7, y = 7 }), seen({}, 9, { key = "world:7:7:0:#0:furn_crate:1:crate", x = 7, y = 7 }) })
    eq(out[1].first, 9) eq(out[2].first, 2)
    Memory.reset() eq(Memory.lift({}, { { type = "crate" } }), false, "nothing remembered, nothing carried") eq(#Memory.carriedOrder, 0)
end)
test("only the latest pieces carried are followed", function()
    Memory.reset() local limit = Memory.CARRIED
    Memory.CARRIED = 2
    local tokens = { {}, {}, {} }
    for i, t in ipairs(tokens) do
        local r = Memory.observe(seen({}, i, { key = i .. ",1,0:crate:0", x = i, y = 1 }), true)
        Memory.lift(t, { { type = "crate", record = r } })
    end
    Memory.CARRIED = limit
    eq(#Memory.carriedOrder, 2) eq(Memory.carried[tokens[1]], nil)
    eq(Memory.lower(tokens[1], { seen({}, 9, { key = "world:9:9:0:#0:furn_crate:0:crate", x = 9, y = 9 }) })[1].first, 9, "forgotten: new")
    eq(Memory.lower(tokens[3], { seen({}, 9, { key = "world:8:8:0:#0:furn_crate:0:crate", x = 8, y = 8 }) })[1].first, 3, "still carried: followed")
end)
test("what a saved record says about who made it is checked field by field", function()
    wipe()
    putLines("cells", { '{"cell":"0_0"}' })
    putLines("seen-0_0", { '{"at":12,"count":0,"key":"world:10:10:0:#0:furn_crate:0:crate","items":{},"type":"crate","x":10,"y":10,"z":0,"playerMade":"yes","note":"kept"}',
        '{"at":12,"count":0,"key":"world:11:10:0:#0:furn_crate:0:crate","items":{},"type":"crate","x":11,"y":10,"z":0,"playerMade":true}' })
    Memory.load()
    eq(Memory.total, 2) eq(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10).playerMade, nil) eq(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10).note, "kept", "the rest of the row stays")
    eq(Memory.find("world:11:10:0:#0:furn_crate:0:crate", 11, 10).playerMade, true)
    -- Once known, it stays known on the next look.
    local r = Memory.observe(seen({}, 20, { key = "world:11:10:0:#0:furn_crate:0:crate", x = 11, y = 10 }), true) eq(r.playerMade, true)
end)
-- Watch: the hooks on the game's own functions, with stand-ins for the game's objects. These check that the wiring does what
-- it was written to (follows the same Moveable, passes results through, waits for arrival); that the game behaves as the
-- stand-ins do was read from the game's code, not run.
do
    local Watch = require "SecondNature/Map/Watch"
    local log = Log.module("map")
    local now, client = 1000, false
    local saved = { getTimestampMs = getTimestampMs, isClient = isClient, getGameTime = getGameTime, instanceof = instanceof,
        ISMoveableSpriteProps = ISMoveableSpriteProps, ISInventoryPane = ISInventoryPane }
    local function java(list, size) return { size = function() return #list end, get = function(_, i) return list[i + 1] end, isEmpty = function() return #list == 0 end } end
    local function square(x, y) local sq = { objects = {} }
        sq.getX, sq.getY, sq.getZ = function() return x end, function() return y end, function() return 0 end
        sq.getObjects = function() return java(sq.objects) end
        sq.getRoom, sq.getBuilding = function() return nil end, function() return nil end
        return sq end
    local function item(kind) return { getFullType = function() return kind end } end
    -- A piece of furniture with containers of the given types on a square.
    local function piece(sq, types, held)
        local o = { classes = { IsoObject = true }, containers = {} }
        o.getContainerCount = function() return #o.containers end
        o.getContainerByIndex = function(_, i) return o.containers[i + 1] end
        o.getSquare = function() return sq end
        o.getSpriteName = function() return "furn_" .. types[1] end
        o.getContainerIndex = function(_, c2) for i, x in ipairs(o.containers) do if x == c2 then return i - 1 end end return -1 end
        o.getObjectIndex = function() for i, x in ipairs(sq.objects) do if x == o then return i - 1 end end return -1 end
        for i, kind in ipairs(types) do
            local c = { list = {}, kind = kind }
            for _, it in ipairs(held and held[i] or {}) do c.list[#c.list + 1] = it end
            c.getType = function() return kind end
            c.getParent = function() return o end
            c.getContainingItem, c.getVehiclePart = function() return nil end, function() return nil end
            c.getItems = function() return java(c.list) end
            c.contains = function(_, it) for _, x in ipairs(c.list) do if x == it then return true end end return false end
            c.isExplored, c.isHasBeenLooted, c.getCustomName = function() return true end, function() return false end, function() return nil end
            c.getContentsWeight, c.getCapacity, c.getSourceGrid = function() return 0 end, function() return 50 end, function() return nil end
            o.containers[i] = c
        end
        table.insert(sq.objects, o)
        return o
    end
    local function leave(o) for i, x in ipairs(o.getSquare().objects) do if x == o then table.remove(o.getSquare().objects, i) break end end end
    getTimestampMs, isClient = function() return now end, function() return client end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
    local player = { classes = { IsoPlayer = true }, isLocalPlayer = function() return true end, getPlayerNum = function() return 0 end }
    local other = { classes = { IsoPlayer = true }, isLocalPlayer = function() return false end, getPlayerNum = function() return -1 end }

    test("a piece picked up and put down by the player is followed, results passed through", function()
        Memory.reset() Watch.reset() 
        local made, placed = item("Moveables.Wardrobe"), nil
        local calls = {}
        -- Stand-ins for what ISMoveableSpriteProps does: the object leaves (event first), an item is made; put down: an object is made.
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object, sprInstance, spriteName, createItem, rotating)
                calls[#calls + 1] = { createItem, rotating }
                Watch.removed(object) leave(object) return made
            end,
            placeMoveableInternal = function(self, character, sq, it, spriteName) return placed end,
        }
        Watch.installMoves()
        local sq1, sq2 = square(10, 10), square(50, 50)
        local old = piece(sq1, { "wardrobe" })
        local r = Memory.observe({ key = "world:10:10:0:#0:furn_wardrobe:0:wardrobe", x = 10, y = 10, z = 0, type = "wardrobe", items = {}, count = 0, at = 1 }, true)
        Memory.setFlag(r, "note", "mine")
        local got = ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sq1, old, nil, "sprite", true, false)
        assert(got == made, "the game's result is passed on") eq(calls[1][1], true) eq(calls[1][2], false)
        eq(r.gone, true) assert(Memory.carried[made])
        placed = piece(sq2, { "wardrobe" })
        assert(ISMoveableSpriteProps.placeMoveableInternal({}, player, sq2, made, "sprite") == placed, "the placed object is passed on")
        local n = Memory.find("world:50:50:0:#0:furn_wardrobe:0:wardrobe", 50, 50)
        assert(n, "a record at the new place") eq(n.first, 1) eq(n.note, "mine") eq(n.playerMade, true) eq(n.count, 0) eq(n.at, 100)
        eq(Memory.find("world:10:10:0:#0:furn_wardrobe:0:wardrobe", 10, 10), nil) eq(Memory.carried[made], nil)
        -- Hooking twice does not stack.
        local again = ISMoveableSpriteProps.pickUpMoveableInternal Watch.installMoves() assert(again == ISMoveableSpriteProps.pickUpMoveableInternal)
    end)
    test("a piece not lifted by the player, or lifted as a child sprite, is not followed", function()
        Memory.reset() Watch.reset() 
        local made, placed = item("Moveables.Wardrobe"), nil
        ISMoveableSpriteProps = { pickUpMoveableInternal = function() return made end, placeMoveableInternal = function() return placed end }
        Watch.installMoves()
        local sq1 = square(10, 10)
        local old = piece(sq1, { "wardrobe" })
        Memory.observe({ key = "world:10:10:0:#0:furn_wardrobe:0:wardrobe", x = 10, y = 10, z = 0, type = "wardrobe", items = {}, count = 0, at = 1 }, true)
        ISMoveableSpriteProps.pickUpMoveableInternal({}, other, sq1, old, nil, "s", true, false)
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sq1, old, {}, "s", true, false)
        eq(Memory.carried[made], nil) eq(Memory.find("world:10:10:0:#0:furn_wardrobe:0:wardrobe", 10, 10).gone, nil, "a poster taken off does not move the furniture")
        -- Put down by someone else: nothing is made of it here.
        placed = piece(square(5, 5), { "wardrobe" })
        ISMoveableSpriteProps.placeMoveableInternal({}, other, placed:getSquare(), made, "s")
        eq(Memory.find("world:5:5:0:#0:furn_wardrobe:0:wardrobe", 5, 5), nil)
    end)
    test("switched off, the module's wraps of the game's functions pass straight through; switched on they follow again", function()
        Memory.reset() Watch.reset()
        local made = item("Moveables.Wardrobe")
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object) leave(object) return made end,
            placeMoveableInternal = function() return nil end,
        }
        Watch.installMoves()
        local sq1 = square(10, 10)
        local old = piece(sq1, { "wardrobe" })
        Memory.observe({ key = "world:10:10:0:#0:furn_wardrobe:0:wardrobe", x = 10, y = 10, z = 0, type = "wardrobe", items = {}, count = 0, at = 1 }, true)
        Hooks.off("map")
        local ok, why = pcall(function()
            eq(ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sq1, old, nil, "s", true, false), made, "the game's own result")
            eq(Memory.carried[made], nil, "nothing followed while the module is off")
            Hooks.enable("map")
            local again = piece(sq1, { "wardrobe" })
            Memory.observe({ key = "world:10:10:0:#0:furn_wardrobe:1:wardrobe", x = 10, y = 10, z = 0, type = "wardrobe", items = {}, count = 0, at = 1 }, true)
            ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sq1, again, nil, "s", true, false)
            assert(Memory.carried[made], "followed again once the module is on")
        end)
        Hooks.enable("map")
        if not ok then error(why, 0) end
    end)
    test("a piece rotated where the game puts down another like it carried: each keeps its own history", function()
        Memory.reset() Watch.reset() 
        local itemA, itemB, made, placed = item("Moveables.Crate"), item("Moveables.Crate"), nil, nil
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object) Watch.removed(object) leave(object) return made end,
            placeMoveableInternal = function() return placed end,
        }
        Watch.installMoves()
        -- B is carried, with its note.
        local sqB, sqA, sq3 = square(20, 20), square(10, 10), square(30, 30)
        local b = piece(sqB, { "crate" })
        Memory.setFlag(Memory.observe({ key = "world:20:20:0:#0:furn_crate:0:crate", x = 20, y = 20, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true), "note", "B")
        made = itemB
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqB, b, nil, "s", true, false)
        -- A is rotated: picked up (rotating), and the game puts down the first crate it finds: B's item.
        local a = piece(sqA, { "crate" })
        Memory.setFlag(Memory.observe({ key = "world:10:10:0:#0:furn_crate:0:crate", x = 10, y = 10, z = 0, type = "crate", items = {}, count = 0, at = 2 }, true), "note", "A")
        made = itemA
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqA, a, nil, "s", true, true)
        placed = piece(sqA, { "crate" })
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sqA, itemB, "s")
        local here = Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10)
        assert(here, "the rotated crate is remembered") eq(here.note, "A", "the rotated crate keeps its own note") eq(here.first, 2)
        -- The crate still carried (the game's item A now) is B, and goes down with B's history.
        placed = piece(sq3, { "crate" })
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sq3, itemA, "s")
        local there = Memory.find("world:30:30:0:#0:furn_crate:0:crate", 30, 30)
        assert(there) eq(there.note, "B") eq(there.first, 1)
    end)
    test("split screen: each player's loot window is followed apart, each look its own visit", function()
        Memory.reset() Watch.reset()
        local savedLoot = getPlayerLoot
        local a, b = piece(square(60, 60), { "crate" }), piece(square(70, 70), { "fridge" })
        local shown = { [0] = a.containers[1], [1] = b.containers[1] }
        getPlayerLoot = function(n) return { isReallyVisible = function() return true end, isCollapsed = false, inventoryPane = { inventory = shown[n] } } end
        local function local_(n) return { classes = { IsoPlayer = true }, isLocalPlayer = function() return true end, getPlayerNum = function() return n end,
            isDead = function() return false end, isAsleep = function() return false end } end
        local p0, p1 = local_(0), local_(1)
        Watch.tick(p0) Watch.tick(p1)
        eq(Watch.visits[0].key, "world:60:60:0:#0:furn_crate:0:crate") eq(Watch.visits[1].key, "world:70:70:0:#0:furn_fridge:0:fridge", "player 2's look is a visit of its own")
        eq(Watch.visit.key, "world:60:60:0:#0:furn_crate:0:crate", "Watch.visit stays player 1's")
        -- Player 2 closes their window: only their visit ends.
        shown[1] = nil
        Watch.tick(p1)
        eq(Watch.visits[1], nil) eq(Watch.visits[0].key, "world:60:60:0:#0:furn_crate:0:crate")
        getPlayerLoot = savedLoot
    end)
    -- Lab batch 9b: on a server the game asks for a container's contents and marks it explored on this client before the
    -- reply (javap -c of RequestItemsForContainerPacket.processServer and AddInventoryItemToContainerPacket.processClient,
    -- 42.22.2: the server sends every item in one packet, added in one loop, no event), and the mod recorded the freezer
    -- with 0 items 1.4 s after the click, 4 when they came. The waits are the request's: SETTLE_MP 1,200 ms, UNSYNC_MS 6,000.
    local function looking(c)
        local saved = { loot = getPlayerLoot, metas = __classmetatables, IC = ItemContainer }
        getPlayerLoot = function(n) return { isReallyVisible = function() return true end, isCollapsed = false, inventoryPane = { inventory = n == 0 and c or nil } } end
        local p = { classes = { IsoPlayer = true }, isLocalPlayer = function() return true end, getPlayerNum = function() return 0 end,
            isDead = function() return false end, isAsleep = function() return false end }
        return p, function() getPlayerLoot, __classmetatables, ItemContainer = saved.loot, saved.metas, saved.IC end
    end
    -- The engine's class metatable, as Kahlua keeps it: __classmetatables[Class.class].__index holds the methods.
    local function engine()
        local sent = {}
        local index = { requestServerItemsForContainer = function(self) sent[#sent + 1] = self return "sent" end }
        ItemContainer = { class = "zombie.inventory.ItemContainer" }
        __classmetatables = { [ItemContainer.class] = { __index = index } }
        return index, sent
    end
    test("on a server, a container asked for is not taken as empty before its contents come", function()
        Memory.reset() Watch.reset() 
        client, now = true, 1000
        local sq = square(80, 80)
        local c = piece(sq, { "freezer" }).containers[1]
        local p, restore = looking(c)
        local index, sent = engine()
        Watch.installAsking()
        -- The game's request (ISInventoryPage:checkExplored on a client) goes through the wrapper to the engine.
        eq(index.requestServerItemsForContainer(c), "sent", "the engine's result is passed on")
        eq(#sent, 1) assert(sent[1] == c, "the engine is asked for the same container") eq(Watch.askedAt(c), 1000)
        Watch.tick(p)                      -- the look starts
        now = 2400 Watch.tick(p)           -- 1.4 s: past the settle wait, nothing has come
        eq(Memory.find("world:80:80:0:#0:furn_freezer:0:freezer", 80, 80), nil, "not recorded while the reply is on its way")
        -- The reply: four items at once.
        for i = 1, 4 do c.list[i] = item("Base.Peas") end
        now = 2600 Watch.tick(p)
        local r = Memory.find("world:80:80:0:#0:furn_freezer:0:freezer", 80, 80)
        assert(r, "recorded once the contents are there") eq(r.count, 4)
        eq(Watch.askedAt(c), nil, "the request is let go once the contents are seen")
        restore() client = false
    end)
    test("on a server, a container asked for that stays empty past the wait is taken as empty, and said", function()
        Memory.reset() Watch.reset() 
        client, now = true, 1000
        local sq = square(81, 80)
        local c = piece(sq, { "crate" }).containers[1]
        local p, restore = looking(c)
        local index = engine()
        Watch.installAsking()
        index.requestServerItemsForContainer(c)
        Watch.tick(p)
        now = 6999 Watch.tick(p)
        eq(Memory.find("world:81:80:0:#0:furn_crate:0:crate", 81, 80), nil, "5,999 ms after asking: still waiting")
        now = 7000 Watch.tick(p)
        local r = Memory.find("world:81:80:0:#0:furn_crate:0:crate", 81, 80)
        assert(r, "6,000 ms after asking: recorded") eq(r.count, 0)
        restore() client = false
    end)
    test("on a server, a container first looked at long after it was asked for, still empty, is recorded after the settle wait", function()
        -- Lab batch 10: the game asks for every container in reach as the player arrives; the look may come much later.
        Memory.reset() Watch.reset() 
        client, now = true, 1000
        local sq = square(83, 80)
        local c = piece(sq, { "freezer" }).containers[1]
        local p, restore = looking(c)
        local index = engine()
        Watch.installAsking()
        index.requestServerItemsForContainer(c)
        now = 26000 Watch.tick(p)
        now = 27199 Watch.tick(p) eq(Memory.find("world:83:80:0:#0:furn_freezer:0:freezer", 83, 80), nil, "inside the settle wait")
        now = 27200 Watch.tick(p) eq(Memory.find("world:83:80:0:#0:furn_freezer:0:freezer", 83, 80).count, 0, "26 s after asking: an ordinary look")
        eq(Watch.askedAt(c), nil, "the request is let go")
        restore() client = false
    end)
    test("on a server, a container not asked for (its contents came with the world) is recorded after the settle wait", function()
        Memory.reset() Watch.reset() 
        client, now = true, 1000
        local sq = square(82, 80)
        local c = piece(sq, { "crate" }).containers[1]
        local p, restore = looking(c)
        engine() Watch.installAsking()
        Watch.tick(p)
        now = 2199 Watch.tick(p) eq(Memory.find("world:82:80:0:#0:furn_crate:0:crate", 82, 80), nil, "inside the settle wait")
        now = 2200 Watch.tick(p) eq(Memory.find("world:82:80:0:#0:furn_crate:0:crate", 82, 80).count, 0, "1,200 ms: recorded empty")
        restore() client = false
    end)
    test("the requests held are bounded: expired ones go, and at the limit the oldest goes so the newest is held", function()
        -- The review of lab batch 10's fix: refusing the newest at the limit (a car park's parts) brought the defect back.
        Memory.reset() Watch.reset()
        local function bag() return { getType = function() return "crate" end, getItems = function() return java({}) end } end
        local cs = {}
        for i = 1, 64 do now = 1000 + i cs[i] = bag() Watch.noteAsked(cs[i]) end
        eq(Watch.askedCount, 64)
        now = 1100 Watch.noteAsked(cs[2]) eq(Watch.askedCount, 64, "asking again for one does not count it twice") eq(Watch.askedAt(cs[2]), 1100)
        local newest = bag()
        now = 1200 Watch.noteAsked(newest)
        eq(Watch.askedAt(newest), 1200, "the 65th is held") eq(Watch.askedCount, 64)
        eq(Watch.askedAt(cs[1]), nil, "the oldest (asked at 1,001 ms) went") eq(Watch.askedAt(cs[3]), 1003, "the next oldest stays")
        -- 6,000 ms after a request it changes nothing: let go at the next request.
        now = 1003 + 6000
        Watch.noteAsked(bag())
        eq(Watch.askedAt(cs[3]), nil, "6,000 ms after it: let go") eq(Watch.askedAt(cs[4]), 1004, "5,999 ms after it: held")
        eq(Watch.askedCount, 64, "cs[3] went, the new one came")
    end)
    test("the game's own call reaches the wrapper through the metatable, and the engine's result survives a failing note", function()
        Memory.reset() Watch.reset() 
        now = 5000
        local index, sent = engine()
        Watch.installAsking()
        -- A container as Kahlua gives it: its methods are found through the class's __index.
        local c = setmetatable({ getType = function() return "crate" end, getItems = function() return java({}) end }, { __index = index })
        eq(c:requestServerItemsForContainer(), "sent") eq(#sent, 1) eq(Watch.askedAt(c), 5000)
        local broken = setmetatable({}, { __index = index })   -- no getType: noting it fails
        eq(broken:requestServerItemsForContainer(), "sent", "the engine's result is returned though the note failed") eq(#sent, 2)
        __classmetatables, ItemContainer = nil, nil
    end)
    test("a look that ends while it waits for the reply records nothing and says so", function()
        Memory.reset() Watch.reset() 
        client, now = true, 1000
        local c = piece(square(84, 80), { "crate" }).containers[1]
        local p, restore = looking(c)
        local index = engine() Watch.installAsking()
        index.requestServerItemsForContainer(c)
        Watch.tick(p) now = 2500 Watch.tick(p)
        eq(Watch.visits[0].waiting, true)
        log:setLevel("normal")
        getPlayerLoot = function() return nil end
        now = 3000 Watch.tick(p)
        log:setLevel("off")
        eq(Memory.find("world:84:80:0:#0:furn_crate:0:crate", 84, 80), nil, "nothing recorded")
        local said = nil
        for _, l in ipairs(log:recent(50, " I seen ")) do if l:find("key=world:84:80:0:#0:furn_crate:0:crate", 1, true) then said = l end end
        assert(said, "an event line")
        assert(said:find(" askedMs=2000 ", 1, true) and said:find(" ms=2000 ", 1, true), said)
        restore() client = false
    end)
    test("without the engine's class metatable nothing is wrapped, and that is said", function()
        Watch.reset()
        local saved = { metas = __classmetatables, IC = ItemContainer }
        __classmetatables, ItemContainer = nil, { class = "x" }
        log:setLevel("normal")
        Watch.installAsking()
        log:setLevel("off")
        assert(#log:recent(100, "hook.skipped") > 0, "said that the class is not there")
        local index = engine()
        local original = index.requestServerItemsForContainer
        Watch.installAsking() Watch.installAsking()
        assert(index.requestServerItemsForContainer ~= original, "wrapped once the metatable is there")
        local once = index.requestServerItemsForContainer
        Watch.installAsking() assert(index.requestServerItemsForContainer == once, "hooking twice does not stack")
        __classmetatables, ItemContainer = saved.metas, saved.IC
    end)
    test("a rotation whose put down did not happen is not taken for part of a later put down", function()
        Memory.reset() Watch.reset()  Watch.rotating = {}
        local itemA, itemB, made, placed = item("Moveables.Crate"), item("Moveables.Crate"), nil, nil
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object) Watch.removed(object) leave(object) return made end,
            placeMoveableInternal = function() return placed end,
        }
        Watch.installMoves()
        local sqA, sqB, sq3 = square(10, 10), square(20, 20), square(30, 30)
        local b = piece(sqB, { "crate" })
        Memory.setFlag(Memory.observe({ key = "world:20:20:0:#0:furn_crate:0:crate", x = 20, y = 20, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true), "note", "B")
        made = itemB
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqB, b, nil, "s", true, false)
        local a = piece(sqA, { "crate" })
        Memory.setFlag(Memory.observe({ key = "world:10:10:0:#0:furn_crate:0:crate", x = 10, y = 10, z = 0, type = "crate", items = {}, count = 0, at = 2 }, true), "note", "A")
        made = itemA
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqA, a, nil, "s", true, true)
        -- The game could not put it down (nothing placed).
        placed = nil
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sqA, itemA, "s")
        -- Later, B is put down somewhere else: it is B, with B's history.
        placed = piece(sq3, { "crate" })
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sq3, itemB, "s")
        local there = Memory.find("world:30:30:0:#0:furn_crate:0:crate", 30, 30)
        assert(there) eq(there.note, "B") eq(there.first, 1)
    end)
    test("an object leaving its square sets what is remembered of its containers gone", function()
        Memory.reset() Watch.reset()
        local sq = square(3, 4)
        local o = piece(sq, { "crate", "crate" })
        Memory.observe({ key = "world:3:4:0:#0:furn_crate:0:crate", x = 3, y = 4, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 1 }, true)
        Memory.observe({ key = "world:3:4:0:#0:furn_crate:1:crate", x = 3, y = 4, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
        Watch.removed(o) Watch.removed(o)
        eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).gone, true) eq(Memory.find("world:3:4:0:#0:furn_crate:1:crate", 3, 4).gone, true)
        Watch.removed({ classes = {} }) Watch.removed(piece(square(9, 9), { "crate" }))
        -- A new one on the same square is a new container.
        local r = Memory.observe({ key = "world:3:4:0:#0:furn_crate:0:crate", x = 3, y = 4, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 50 }, true)
        eq(r.first, 50)
    end)
    test("a transfer is looked at again only once its items have arrived", function()
        Memory.reset() Watch.reset()
        local sq = square(3, 4)
        local o = piece(sq, { "crate" }, { { item("Base.Axe") } })
        local crate = o.containers[1]
        local axe = crate.list[1]
        local mine = { list = {}, contains = function(self, it) for _, x in ipairs(self.list) do if x == it then return true end end return false end }
        Memory.observe({ key = "world:3:4:0:#0:furn_crate:0:crate", x = 3, y = 4, z = 0, type = "crate", items = { ["Base.Axe"] = 1 }, count = 1, at = 1 }, true)
        client = true
        -- The player's items are not on the way yet: the crate still shows the axe.
        Watch.expect(crate, "transfer", function() return Watch.arrival(mine, { axe }) end, 1000, 5000)
        now = now + 1100 Watch.rechecks()
        eq(Memory.countOf(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4), "Base.Axe"), 1, "not confirmed: the old baseline stands")
        -- It arrives: the crate is empty and the baseline is what the player left.
        table.remove(crate.list, 1) table.insert(mine.list, axe)
        now = now + 250 Watch.rechecks()
        local r = Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4)
        eq(Memory.countOf(r, "Base.Axe"), 0) eq(r.count, 0) eq(r.change, nil, "the player's own: not a change") eq(Watch.recheck, nil)
        -- Never arrives: nothing is taken, and it stops waiting.
        table.insert(crate.list, item("Base.Nails"))
        Watch.expect(crate, "transfer", function() return "none" end, 1000, 5000)
        now = now + 1100 Watch.rechecks() assert(Watch.recheck, "still waiting")
        now = now + 5000 Watch.rechecks() eq(Watch.recheck, nil)
        eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).count, 0, "nothing taken from an unconfirmed one")
        -- Some arrived and the rest never will (the destination was full): after the wait it is taken as it stands.
        Watch.expect(crate, "transfer", function() return "some" end, 1000, 5000)
        now = now + 1100 Watch.rechecks() eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).count, 0, "waits first")
        now = now + 5000 Watch.rechecks() eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).count, 1) eq(Watch.recheck, nil)
        -- In single player nothing is waited for.
        client = false
        table.insert(crate.list, item("Base.Hammer"))
        Watch.expect(crate, "transfer", function() return "some" end, 300, 0)
        now = now + 300 Watch.rechecks() eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).count, 2)
        -- A container that is not at a fixed place is not waited for at all.
        Watch.expect({ getParent = function() return nil end, getType = function() return "floor" end, getVehiclePart = function() return nil end }, "transfer", function() return "all" end, 1, 1)
        eq(Watch.recheck, nil)
    end)
    test("Remove all on a container is taken as the player's own once it is empty", function()
        Memory.reset() Watch.reset()
        local sq = square(3, 4)
        local o = piece(sq, { "garbage" }, { { item("Base.Rag"), item("Base.Rag") } })
        local bin = o.containers[1]
        Memory.observe({ key = "world:3:4:0:#0:furn_garbage:0:garbage", x = 3, y = 4, z = 0, type = "garbage", items = { ["Base.Rag"] = 2 }, count = 2, at = 1 }, true)
        local asked = 0
        ISInventoryPane = { onConfirmDelete = function(self, button) asked = asked + 1 return "done" end }
        Watch.installEmptying()
        local pane = { inventory = bin }
        -- No: nothing happens.
        eq(ISInventoryPane.onConfirmDelete(pane, { internal = "NO" }), "done") eq(Watch.recheck, nil)
        -- Yes: the server empties it a moment later (here, at once, after the call).
        eq(ISInventoryPane.onConfirmDelete(pane, { internal = "YES" }), "done") eq(asked, 2)
        assert(Watch.recheck and Watch.recheck[bin], "waiting for it to be emptied")
        now = now + 400 Watch.rechecks() eq(Memory.find("world:3:4:0:#0:furn_garbage:0:garbage", 3, 4).count, 2, "still full: not confirmed")
        bin.list = {}
        now = now + 250 Watch.rechecks()
        local r = Memory.find("world:3:4:0:#0:furn_garbage:0:garbage", 3, 4) eq(r.count, 0) eq(r.change, nil) eq(Watch.recheck, nil)
    end)
    test("split screen: a transfer by any of this machine's players moves the baseline, one by a player elsewhere does not", function()
        Memory.reset() Watch.reset()
        -- IsoPlayer.isLocalPlayer, from javap -c (42.22.2): false on a server, else whether the player is one of
        -- IsoPlayer.players[0 .. numPlayers - 1], the split screen slots (getSpecificPlayer(0..3)).
        local players, numPlayers = {}, 2
        local function character(slot)
            local p = { classes = { IsoPlayer = true } }
            p.isLocalPlayer = function(self) for i = 1, numPlayers do if players[i] == self then return true end end return false end
            p.getPlayerNum = function() return slot end
            return p
        end
        players[1], players[2] = character(0), character(1)
        local elsewhere = character(-1)
        ISInventoryTransferAction = { start = function() end, stop = function() end, checkQueueList = function() end,
            perform = function(self)
                for i, x in ipairs(self.srcContainer.list) do if x == self.item then table.remove(self.srcContainer.list, i) break end end
                table.insert(self.destContainer.list, self.item)
            end }
        local ok, why = pcall(function()
            Watch.installTransfers()
            local crate = piece(square(3, 4), { "crate" }, { { item("Base.Axe"), item("Base.Saw"), item("Base.Nails") } }).containers[1]
            Memory.observe({ key = "world:3:4:0:#0:furn_crate:0:crate", x = 3, y = 4, z = 0, type = "crate", items = { ["Base.Axe"] = 1, ["Base.Saw"] = 1, ["Base.Nails"] = 1 }, count = 3, at = 1 }, true)
            local function bag()
                local b = { list = {} }
                b.getType, b.getParent, b.getVehiclePart = function() return "none" end, function() return nil end, function() return nil end
                b.getItems = function() return java(b.list) end
                b.contains = function(_, it) for _, x in ipairs(b.list) do if x == it then return true end end return false end
                return b
            end
            local function take(who, it) ISInventoryTransferAction.perform({ character = who, item = it, srcContainer = crate, destContainer = bag() }) end
            -- The second player (slot 1) takes the axe: the player's own, so the baseline moves and it is no change.
            take(players[2], crate.list[1])
            now = now + 300 Watch.rechecks()
            local r = Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4)
            eq(Memory.countOf(r, "Base.Axe"), 0, "slot 1's own transfer moved the baseline") eq(r.count, 2) eq(r.change, nil)
            -- The first player the saw: the same.
            take(players[1], crate.list[1])
            now = now + 300 Watch.rechecks()
            eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).count, 1)
            -- A player who is not one of this machine's: nothing is looked at again, the baseline stands.
            take(elsewhere, crate.list[1])
            now = now + 300 Watch.rechecks()
            eq(Memory.find("world:3:4:0:#0:furn_crate:0:crate", 3, 4).count, 1, "not this machine's player: not the player's own")
        end)
        ISInventoryTransferAction = nil
        if not ok then error(why, 0) end
    end)
    test("a look at the ways in asks the game about a bounded number of squares a step, however many ways a building has", function()
        local Access = require "SecondNature/Map/Access"
        local savedCell, savedB, savedC = getCell, World.buildings, World.cells
        Access.reset()
        -- A building of 35 by 35 tiles at (85, 85) with all 64 ways it may keep: doors seen closed
        -- on its north wall (y = 85) and west wall (x = 85), within reach of a player at (100, 100).
        local id = "85,85,120,120"
        local ways = {}
        for i = 0, 31 do
            ways[#ways + 1] = { x = 85 + i, y = 85, z = 0, edge = "N", code = "C" }
            ways[#ways + 1] = { x = 85, y = 86 + i, z = 0, edge = "W", code = "C" }
        end
        eq((Access.see(id, ways, 10)), 64)
        World.buildings = { { index = 1, id = id, x = 85, y = 85, x2 = 120, y2 = 120, title = "Shop", rooms = {} } }
        World.cells = { ["0,0"] = { 1 }, ["1,0"] = { 1 }, ["0,1"] = { 1 }, ["1,1"] = { 1 } }
        -- Every square is loaded and in sight, and holds no door or window now.
        local calls = 0
        local cell = { getGridSquare = function(_, x, y, z)
            calls = calls + 1
            local sq = { getX = function() return x end, getY = function() return y end, getZ = function() return z end }
            sq.isCanSee = function() calls = calls + 1 return true end
            sq.getSpecialObjects = function() calls = calls + 1 return java({}) end
            sq.hasWindowFrame = function() return false end -- no empty window frames here
            return sq
        end }
        getCell = function() return cell end
        local who = { getPlayerNum = function() return 0 end, getX = function() return 100.5 end, getY = function() return 100.5 end }
        local step = Watch.waysJob(who)
        local most, steps = 0, 0
        repeat
            calls = 0
            local done = step()
            steps = steps + 1
            if calls > most then most = calls end
        until done
        -- A scan step asks about STEP (48) squares, two calls each: no step of the look asks more. A
        -- probe asks about two squares, one in sight, and what is on one (four calls): all 64 at once was 256.
        assert(most <= 2 * Watch.STEP, "a step made " .. most .. " calls")
        -- Loaded, in sight, nothing on the edge: every way seen removed, so the building has ways through.
        local s = Access.summary(id)
        eq(s.n, 64) eq(s.codes.X, 64) eq(Access.value(id), "open")
        getCell, World.buildings, World.cells = savedCell, savedB, savedC
        Access.reset()
    end)
    for k, v in pairs(saved) do _G[k] = v end
    getTimestampMs, isClient, getGameTime, instanceof = saved.getTimestampMs, saved.isClient, saved.getGameTime, saved.instanceof
    ISMoveableSpriteProps, ISInventoryPane = nil, nil
end
test("making room does not undo a searched building, nor finish one early", function()
    Memory.reset() local limit, b = Memory.LIMIT, { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    Memory.markBuilding("b1", "known", 4) Memory.markBuilding("b1", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, i * 24, { key = "k" .. i }), true) end
    Memory.LIMIT = 1
    local step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 1) eq(Memory.looked(Memory.buildings.b1), 3) eq(Memory.progress(b), "partial")
    Memory.observe(seen({ Axe = 1 }, 99, { key = "world:1:1:0:#0:furn_c:0:crate" }), true) eq(Memory.progress(b), "partial", "the same one again")
    Memory.observe(seen({ Axe = 1 }, 99, { key = "world:2:2:0:#0:furn_c:0:crate" }), true) Memory.observe(seen({ Axe = 1 }, 99, { key = "world:4:4:0:#0:furn_c:0:crate" }), true) eq(Memory.progress(b), "done")
end)
test("vehicles that are not the player's are let go of, oldest first", function()
    Memory.reset() local others = Memory.OTHERS
    Memory.OTHERS = 2
    for i = 1, 5 do Memory.rememberVehicle({ key = tostring(i), script = "Van", x = i, y = i, at = i, own = i == 1 or nil }) end
    local step = Memory.tidyJob() while not step() do end
    Memory.OTHERS = others
    eq(Memory.vehicles["1"].own, true) eq(Memory.vehicles["2"], nil) eq(Memory.vehicles["3"], nil) assert(Memory.vehicles["5"])
end)
test("rows that make no sense are kept aside and do not stop the rest", function()
    wipe()
    putLines("buildings", { "5", '{"id":"b1","entered":1}' })
    putLines("cells", { "true", '{"cell":"0_0"}' })
    putLines("vehicles", { '{"key":"k","cargo":7}', '{"key":"8","x":1,"y":1}' })
    putLines("seen-0_0", { '{"key":"a","items":{"Axe":1}}', '{"at":1,"key":"world:1:1:0:#0:furn_c:0:crate","x":1,"y":1,"z":0,"type":"crate","items":{"Axe":1},"count":1}' })
    putLines("places", { "7", '{"name":"one","x":1,"y":1}', '{"name":"no x"}' })
    putLines("routes", { '{"name":"bad","stops":[{"name":"s"}]}', '{"name":"good","stops":[{"id":1,"name":"s","x":1,"y":1}]}' })
    -- A load, then what the next save does with the rows it set aside (the store keeps them before it writes over them), three times over.
    for _ = 1, 3 do
        Memory.load() Places.load()
        eq(Memory.total, 1) assert(Memory.buildings.b1 and Memory.vehicles["8"]) eq(#Places.list, 1) eq(#Places.routes, 1)
        Memory.setFlag(Memory.find("world:1:1:0:#0:furn_c:0:crate", 1, 1), "note", "n") Memory.save()
        Places.save()
    end
    local function aside(name, n) return game.files[Store.root .. Files.path(name) .. ".damaged" .. (n or "") .. ".txt"] end
    assert(aside("seen-0_0") and aside("seen-0_0"):find('"a"', 1, true), "the container row that makes no sense is kept")
    assert(aside("places") and aside("places"):find("no x", 1, true), "and the place")
    eq(aside("places", 2), nil, "kept once, not once a session")
end)
test("past the limit the containers looked into longest ago go, never the player's own", function()
    Memory.reset() local limit = Memory.LIMIT
    Memory.LIMIT = 3
    for i = 1, 6 do Memory.observe(seen({ Axe = i }, i * 24, { key = "k" .. i, x = i * 400 }), true) end
    Memory.setFlag(Memory.find("k1", 400, 10), "mine", true)
    local step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 3) assert(Memory.find("k1", 400, 10), "the player's own stays")
    eq(Memory.find("k2", 800, 10), nil) eq(Memory.find("k4", 1600, 10), nil) assert(Memory.find("k6", 2400, 10)) assert(Memory.find("k5", 2000, 10))
    -- Within one day any may go, but never one from a later day.
    Memory.reset() Memory.LIMIT = 2
    for i, at in ipairs({ 100, 101, 10, 11 }) do Memory.observe(seen({ Axe = i }, at, { key = "d" .. i, x = i * 400 }), true) end
    step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 2) assert(Memory.find("d1", 400, 10)) assert(Memory.find("d2", 800, 10))
end)
test("a save spread over frames that is stopped halfway loses nothing", function()
    wipe() Memory.reset()
    for i = 1, 4 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i, x = i * 400 }), true) end
    for stop = 1, 40 do
        wipe()
        for i = 1, 4 do Memory.setFlag(Memory.find("k" .. i, i * 400, 10), "note", "n" .. stop) end
        Memory.dirty = true
        local step, result = Memory.saveJob()
        local finished = false
        for _ = 1, stop do if step() then finished = true break end end
        if not finished then result.abandon() end
        Memory.save()
        local total = 0
        for i = 1, 4 do for _, row in ipairs(Files.load("seen-" .. math.floor(i * 400 / 300) .. "_0") or {}) do if row.note == "n" .. stop then total = total + 1 end end end
        eq(total, 4, "stopped after " .. stop) eq(#(Files.load("cells") or {}), 4)
        for i = 1, 4 do Memory.find("k" .. i, i * 400, 10).note = nil end
    end
end)
test("a row that lists its items by ID is read, and kept as the memory keeps them", function()
    wipe()
    putLines("cells", { '{"cell":"0_0"}' })
    putLines("seen-0_0", { '{"at":12,"building":"b1","count":3,"key":"world:10:10:0:#0:furn_crate:0:crate","items":{"Base.Axe":1,"Base.Nails":2},"type":"crate","x":10,"y":10,"z":0}' })
    Memory.load() eq(Memory.total, 1) eq(Memory.holding({ "Base.Nails" }, 0, 0)[1].count, 2)
    Memory.setFlag(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10), "mine", true) Memory.save() Memory.load()
    local r = Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10) eq(Memory.countOf(r, "Base.Axe"), 1) eq(r.mine, true) eq(r.count, 3)
end)
test("unreadable rows are kept aside and what can be read is used; a list of cells lost altogether is found again", function()
    wipe()
    putLines("places", { '{"id":1,"name":"one","x":1,"y":1}', '{"id":2,"name":"two","x":2,"y":2}', '{"id":3,"na' })
    Places.load() eq(#Places.list, 2) eq(Places.list[2].name, "two")
    Places.add("three", 5, 5) Places.load() eq(#Places.list, 3)
    local aside = game.files[Store.root .. Files.path("places") .. ".damaged.txt"]
    assert(aside and aside:find('"na', 1, true), "the cut line is still there")
    -- The list of cells lost altogether (the newest copy of it is no list): the cells are found again.
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1, { x = 650, y = 1300 }), true) Memory.save()
    putLines("cells", { "{bro" })
    Memory.load() eq(Memory.total, 1) eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)
test("memory is the same after saving and loading", function()
    wipe() Memory.reset()
    Memory.observe(seen({ Axe = 2 }, 1), true) Memory.observe(seen({ Saw = 1 }, 2, { key = "world:5000:10:0:#0:furn_c:0:crate", x = 5000, y = 10 }), true)
    Memory.markBuilding("b1", "known", 1)
    local v = Memory.rememberVehicle({ key = "77", script = "Van", x = 5, y = 5, own = true })
    Memory.observeCargo(v, "TruckBed", { key = "vehicle:77:Van:TruckBed", type = "TruckBed", x = 5, y = 5, vehicle = "77", items = { Axe = 4 }, count = 4, at = 3 })
    Memory.save() Memory.load()
    eq(Memory.total, 2) eq(#Memory.holding({ "Saw" }, 0, 0), 1) eq(Memory.buildings.b1.seen, 2, "recounted")
    eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 4, "trunk") 
    Memory.rememberVehicle({ key = "77", script = "Van", x = 800, y = 800 })
    eq(Memory.vehicles["77"].own, true) eq(Memory.holding({ "Axe" }, 800, 800)[1].record.x, 800, "cargo moved with the van")
    Memory.forgetVehicle("77") eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)

test("a save job that fails leaves what it had taken on still to be saved", function()
    wipe() Memory.reset()
    Memory.observe(seen({ Axe = 1 }, 1), true)
    local real = getFileReader
    local step, result = Memory.saveJob()
    getFileReader = function() error("disk gone") end
    -- (The core's store does not let a read that fails stop the step: the job ends, having written nothing and said it is not whole.)
    pcall(function() while not step() do end end)
    getFileReader = real
    eq(result.written, 0, "nothing reached the disk") eq(result.whole, false, "and the save is not said to be whole")
    result.abandon() Memory.save() Memory.load() eq(Memory.total, 1, "what it had taken on is still to be saved, and is")
end)
test("a catalogue with a bad row, or an empty file, does not hide what it listed", function()
    for _, what in ipairs({ "empty", '{"cell":5x}' }) do
        wipe() Memory.reset()
        Memory.observe(seen({ Axe = 1 }, 1, { x = 650, y = 1300 }), true) Memory.save()
        if what == "empty" then
            -- A file with nothing in it (a torn write): no copy of the catalogue is whole.
            for _, copy in ipairs({ "a", "b" }) do
                local path = Store.root .. Files.path("cells") .. "." .. copy .. ".txt"
                if game.files[path] then game.files[path] = "" end
            end
        else
            putLines("cells", { what })
        end
        Memory.load() eq(Memory.total, 1, what)
    end
end)

-- Basements: BuildingDef.isBasement() is "the first room is below ground" and a basement is a building of its
-- own placed under another (javap -c zombie.basements.Basements.createBasementBuildingDefs) ----------------------
local function defAt(x, y, z, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = { getName = function() return n end, getZ = function() return z end } end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
test("a building's totals stay 'at least' until the basement under it was counted too", function()
    Memory.reset()
    Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 3) Memory.markBuilding("b1", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    local b = { id = "b1" }
    local total = Memory.totals("b1")
    eq(total.complete, false, "the whole building was counted, its basement never")
    eq(total.missing, 1) eq(total.known, 3) eq(total.looked, 3)
    eq(Memory.progress(b), "partial", "all three looked into is not done while a basement is unknown")
    eq(Memory.isSearched("b1"), false)
    -- The basement is entered and counted with part of it not loaded: still not whole.
    Memory.markBuilding("b1x", "entered", 2) Memory.markBuilding("b1x", "known", 2)
    eq(Memory.totals("b1").missing, 1, "a basement counted part-loaded is still not counted") eq(Memory.totals("b1").known, 5, "but what was counted adds up, as at least")
    Memory.markBuilding("b1x", "whole", true)
    total = Memory.totals("b1")
    eq(total.complete, true) eq(total.known, 5) eq(total.looked, 3, "none of the two in the basement looked into")
    eq(Memory.progress(b), "partial")
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u1", building = "b1x" }), true) Memory.observe(seen({ Axe = 1 }, 1, { key = "u2", building = "b1x" }), true)
    eq(Memory.progress(b), "done") eq(Memory.isSearched("b1"), true) eq(Memory.totals("b1").looked, 5)
    Memory.markBuilding("b1", "below", 1)
    eq(Memory.totals("b1").complete, false, "rooms below ground in its own definition that were not loaded") eq(Memory.progress(b), "partial")
    Memory.markBuilding("b1", "below", nil)
    eq(Memory.progress(b), "done")
    Memory.markBuilding("b1", "done", true) eq(Memory.progress(b), "marked", "the player's word needs no count")
    Memory.under = {}
    Memory.reset()
end)
test("basements are found as buildings with their first room below ground and linked to the building above them", function()
    -- Listed as the game lists them: a basement may come before the house it is under, and a neighbour's box
    -- may hold one of its corners. The house is at 0 to 10, its basement at 2 to 12, the neighbour at 11 to 21.
    local defs = { defAt(2, 2, -1, "basement"), defAt(0, 0, 0, "bedroom", "kitchen"), defAt(11, 0, 0, "grocery"), defAt(500, 500, -1, "basement"), defAt(100, 0, 0, "bedroom") }
    local step = World.builder(list(defs))
    while not step() do end
    eq(World.basements, 2)
    local house = World.fromDef(defs[2])
    -- IsoMetaGrid.getBuildingAt(x, y, 0) in 42.22.2: the building with a room on that level at the tile; rooms are
    -- the whole box here (all rooms of a def are on one level in this fixture).
    local asked = 0
    local function at(x, y)
        asked = asked + 1
        for _, d in ipairs(defs) do
            if d:getRooms():get(0):getZ() == 0 and x >= d:getX() and x < d:getX2() and y >= d:getY() and y < d:getY2() then return d end
        end
        return nil
    end
    local link = World.linker(at)
    while not link() do end
    eq(#World.under[house.id], 1) eq(World.under[house.id][1], World.fromDef(defs[1]).id) eq(World.fromDef(defs[1]).over, house.id)
    eq(World.fromDef(defs[4]).over, nil, "a basement with nothing above any of its points stays unlinked: no building is qualified by it")
    eq(World.under[World.fromDef(defs[3]).id], nil, "the neighbour holding one corner is not given it: the middle and two corners are the house's")
    eq(World.under[World.fromDef(defs[5]).id], nil, "a building with no basement has none listed")
    eq(asked, 10, "five points for each of the two basements, and nothing is asked about a building above ground")
end)
test("a basement counted whole with nothing in it is counted; one part's extra looks do not stand in for another's", function()
    Memory.reset()
    Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 2) Memory.markBuilding("b1", "whole", true)
    Memory.markBuilding("b1x", "known", 0) Memory.markBuilding("b1x", "whole", true)
    local b = { id = "b1" }
    -- Two containers above and an empty basement: when both are looked into, that is everything there is.
    for i = 1, 2 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    eq(Memory.totals("b1").missing, 0) eq(Memory.progress(b), "done")
    -- The main floor was counted at 2 and has 3 looks (a container was added meanwhile); its basement has 2 containers, one looked into:
    -- 4 of 4 added up is not "done".
    Memory.reset() Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 2) Memory.markBuilding("b1", "whole", true)
    Memory.markBuilding("b1x", "known", 2) Memory.markBuilding("b1x", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u1", building = "b1x" }), true)
    eq(Memory.totals("b1").known, 4) eq(Memory.totals("b1").looked, 4)
    eq(Memory.progress(b), "partial", "4 looks of 4 counted, but the basement's own are 1 of 2")
    eq(Memory.isSearched("b1"), false)
    -- Until the basements have been linked to their buildings nothing is complete, and it says 'at least'.
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u2", building = "b1x" }), true)
    eq(Memory.progress(b), "done", "with the basement counted and looked into, 5 of 5")
    Memory.under, Memory.underKnown = {}, false
    eq(Memory.totals("b1").complete, false) eq(Memory.progress(b), "partial")
    Memory.underKnown = true
    Memory.under = {}
    Memory.reset()
end)


-- Journal ---------------------------------------------------------------------------------
local Journal = require "SecondNature/Map/Journal"
test("the journal keeps changes between visits as intervals, lets old ones go, and reads back", function()
    Journal.reset()
    local rec = { key = "c1", x = 5, y = 6, z = 0, name = "Crate" }
    Journal.add(rec, { at = 100, since = 40, added = { ["Base.Axe"] = 1 }, removed = { ["Base.Nails"] = 3, ["Base.Saw"] = 1 } }, 100, 28)
    local e = Journal.recent(1)[1]
    eq(e.since, 40) eq(e.at, 100, "between the visit before and the one that found it") eq(e.gained, 1) eq(e.lost, 4)
    Journal.add(rec, { at = 900, since = 100, added = {}, removed = { ["Base.Axe"] = 1 } }, 900, 28)
    eq(#Journal.entries, 1, "28 days is 672 hours: the change at hour 100 is let go at hour 900") eq(Journal.entries[1].at, 900)
    Journal.reset()
    for i = 1, Journal.MOST + 5 do Journal.add(rec, { at = i, since = i - 1, added = {}, removed = {} }, i, nil) end
    eq(#Journal.entries, Journal.MOST, "never more than the most kept") eq(Journal.entries[1].at, 6, "the oldest go first")
    local rows = Journal.rows()
    rows[#rows + 1] = { t = "change", at = "soon", since = 1, key = "x", x = 1, y = 1, added = {}, removed = {} }
    Journal.load(rows)
    eq(#Journal.entries, Journal.MOST, "a row that makes no sense is not read") eq(Journal.recent(1)[1].at, Journal.MOST + 5)
    Journal.reset()
end)
test("a reminder is told once when it comes due, and can be dismissed", function()
    Journal.reset()
    local r = Journal.remind("Shed", 10.6, 20.2, 48)
    eq(r.x, 10) eq(#Journal.due(47), 0, "not yet")
    eq(#Journal.due(48), 1) eq(#Journal.due(60), 0, "told once")
    Journal.load(Journal.rows())
    eq(Journal.reminders[1].told, true, "kept as told") eq(Journal.remind("Hut", 1, 1, 5).id, 2, "ids are not given twice")
    eq(Journal.dismiss(Journal.reminders[1]), true) eq(#Journal.reminders, 1)
    Journal.reset()
end)

-- Transformations and gaps, apart from net changes (PRD 9: "Observable changes") ---------------------------------
test("what the game turns into something else by itself is not counted as one thing removed and another added", function()
    -- Three ice creams before; two melted ones, nails and the axe now. Food.updateRotting swaps a rotten item for its
    -- ReplaceOnRotten type, so two of the three are the melted ones; the third was taken.
    local added, removed, became = Memory.settle({ Ice = 3, Axe = 1 }, { Melted = 2, Axe = 1, Nail = 4 }, { Ice = "Melted" })
    eq(became["Ice>Melted"], 2) eq(removed.Ice, 1) eq(added.Melted, nil) eq(added.Nail, 4) eq(Tables.count(became), 1)
    -- The target must really have arrived: a removal alone is only a removal.
    added, removed, became = Memory.settle({ Ice = 3 }, {}, { Ice = "Melted" })
    eq(removed.Ice, 3) eq(Tables.isEmpty(became), true)
    -- More melted ones than ice creams that went: only as many as went are transformations.
    added, removed, became = Memory.settle({ Ice = 1, Melted = 1 }, { Melted = 4 }, { Ice = "Melted" })
    eq(became["Ice>Melted"], 1) eq(added.Melted, 2) eq(removed.Ice, nil)
    -- Nothing declared, nothing claimed.
    added, removed, became = Memory.settle({ Ice = 1 }, { Melted = 1 }, nil)
    eq(removed.Ice, 1) eq(added.Melted, 1) eq(Tables.isEmpty(became), true)
end)
test("a visit that finds only melted food is a transformation, with no new contents for the revisit model", function()
    Memory.reset() Journal.reset()
    Memory.observe(seen({ Ice = 2 }, 10, { becomes = { Ice = "Melted" } }), true)
    local r, change = Memory.observe(seen({ Melted = 2 }, 50), true)
    eq(Tables.isEmpty(change.added), true) eq(Tables.isEmpty(change.removed), true) eq(change.became["Ice>Melted"], 2)
    local e = Journal.add(r, change, 50, nil)
    eq(#Journal.entries, 1, "no change entry beside it: nothing was added or removed") eq(e.kind, "transform") eq(e.turned, 2) eq(e.since, 10) eq(e.at, 50)
    -- A change that is both: two entries, each of its own kind.
    Memory.observe(seen({ Ice = 1, Melted = 2 }, 60, { becomes = { Ice = "Melted" } }), true)
    r, change = Memory.observe(seen({ Melted = 3, Nail = 1 }, 90), true)
    Journal.add(r, change, 90, nil)
    eq(#Journal.entries, 3) eq(Journal.entries[2].kind, "change") eq(Journal.entries[2].gained, 1) eq(Journal.entries[3].kind, "transform")
    Journal.load(Journal.rows())
    eq(#Journal.entries, 3, "all kinds are read back") eq(Journal.entries[3].became["Ice>Melted"], 1)
    Memory.reset() Journal.reset()
end)
test("what the game declared a container's food becomes is kept with it and read back checked", function()
    wipe() Memory.reset()
    Memory.observe(seen({ Ice = 2 }, 1, { becomes = { Ice = "Melted" } }), true)
    Memory.save() Memory.load()
    eq(Memory.becomesOf(Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10)).Ice, "Melted")
    local row = { key = "world:1:1:0:#0:furn_c:0:crate", x = 1, y = 1, type = "crate", items = { Ice = 1 }, becomes = { Ice = 5 }, at = 1 }
    putLines("cells", { '{"cell":"0_0"}' })
    putLines("seen-0_0", { Json.encode(row) })
    Memory.load()
    eq(Memory.find("world:1:1:0:#0:furn_c:0:crate", 1, 1).becomes, nil, "a declaration that is not type to type is not kept")
end)
test("a span nobody saw is a gap of its own, once, and only when it is long enough to matter", function()
    Journal.reset()
    eq(Journal.session(100, 100.5, true), nil, "half an hour is not a gap") eq(Journal.session(nil, 50, true), nil, "nothing stamped before: nothing known")
    local g = Journal.session(100, 172, true)
    eq(g.kind, "gap") eq(g.why, "away") eq(g.since, 100) eq(g.at, 172)
    eq(Journal.session(100, 172, true), g, "the same span is not told twice")
    eq(Journal.session(200, 400, false).why, "unrecorded", "in single player the world did not go on without you: the game ended without a save")
    eq(Journal.gap({ why = "because", since = 1, at = 2 }, 2, nil), nil, "only the reasons the journal knows")
    eq(Journal.gap({ why = "away", since = 5, at = 2 }, 2, nil), nil)
    local u = Journal.gap({ why = "unsynced", since = 300, at = 305, key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1, z = 0, name = "crate" }, 305, nil)
    eq(u.key, "world:1:1:0:#0:furn_crate:0:crate")
    eq(Journal.gap({ why = "unsynced", since = 300, at = 310, key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1, z = 0 }, 310, nil), u, "the same container from the same last sight is one gap")
    -- A change whose interval spans 90 to 180 holds the first gap (100 to 172) but not the one of one container.
    eq(#Journal.gapsWithin(90, 180), 1) eq(Journal.gapsWithin(90, 180)[1].since, 100) eq(#Journal.gapsWithin(172, 180), 0, "a gap that ended when the interval began does not touch it")
    Journal.load(Journal.rows())
    eq(#Journal.entries, 3, "kept") eq(Journal.entries[1].why, "away") eq(Journal.entries[2].key, "world:1:1:0:#0:furn_crate:0:crate")
    local rows = Journal.rows()
    rows[#rows + 1] = { t = "gap", at = 5, since = 1, why = "nonsense" }
    rows[#rows + 1] = { t = "transform", at = 5, since = 1, key = "k", x = 1, y = 1, became = { a = "text" } }
    eq(Journal.accept(rows[#rows]), nil, "a transformation whose count is not a number is set aside") eq(Journal.accept(rows[#rows - 1]), nil)
    Journal.reset()
end)


-- The manifest of the mods, and the module's own random numbers --------------------------------------------------------
test("the manifest names each mod's folder without the home folder, and says what changed since the last session", function()
    local Game = require "SecondNature/Map/Game"
    -- Worked out by hand from the folders the game gives (getVersionDir is absolute).
    eq(Game.modFolder("/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/SecondNature/42"), "workshop/3839405735/mods/SecondNature/42")
    eq(Game.modFolder("C:\\Users\\Bob Smith\\Zomboid\\mods\\Foo\\common"), "Zomboid/mods/Foo/common")
    eq(Game.modFolder("/mnt/games/bob/SteamLibrary/steamapps/common/ProjectZomboid/projectzomboid/mods/Bar/42"), "mods/Bar/42")
    eq(Game.modFolder("D:\\SteamLibrary\\steamapps\\workshop\\content\\108600\\123\\mods\\Baz\\42"), "workshop/123/mods/Baz/42")
    eq(Game.modFolder("workshop/3839405735/mods/SecondNature/42"), "workshop/3839405735/mods/SecondNature/42", "a folder already without its root stays as it is")
    eq(Game.modFolder("Zomboid/mods/Foo/common"), "Zomboid/mods/Foo/common") eq(Game.modFolder("mods/Bar/42"), "mods/Bar/42")
    eq(Game.modFolder("/home/bob/odd/42"), "odd/42", "no mods folder: its last two parts")
    eq(Game.modFolder("/home/bob"), "home/~", "never the name") eq(Game.modFolder(nil), "?")
    local saved = { info = getModInfoByID, core = getCore, mods = getActivatedMods, tell = Game.tell }
    local dirs = { SecondNature = "/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/SecondNature/42", Foo = "C:\\Users\\Bob\\Zomboid\\mods\\Foo\\42" }
    getActivatedMods = function() return list({ "SecondNature", "Foo" }) end
    getModInfoByID = function(id) return { getVersionDir = function() return dirs[id] end, getModVersion = function() return "1.0" end } end
    getCore = function() return { getVersion = function() return "42.22.2 x" end } end
    local told = {}
    Game.tell = function(key) told[#told + 1] = key end
    local ok, why = pcall(function()
        local now = Game.manifest()
        eq(now.layout, "SecondNature:workshop/3839405735/mods/SecondNature/42:1.0;Foo:Zomboid/mods/Foo/42:1.0")
        eq(string.find(now.layout, "rashino", 1, true), nil, "no home folder") eq(string.find(now.layout, "Users", 1, true), nil)
        -- The first session: nothing before it, so nothing changed; written for the next one, without the home folders.
        wipe()
        eq(#Game.checkManifest(), 0) eq(#told, 0)
        for _ = 1, 50 do Work.tick(5, 5) end
        local kept = (Files.load("manifest") or {})[1]
        assert(kept and kept.layout == now.layout, "the manifest is kept")
        eq(#Game.checkManifest(), 0) eq(#told, 0, "the same mods in the same folders say nothing")
        -- This mod's own version only: logged, not told (the last session's manifest says 0.9).
        eq(table.concat(Game.manifestChanges({ game = now.game, mod = "0.9", mods = now.mods, layout = now.layout }, now), ","), "mod")
        Files.save("manifest", { { game = now.game, mod = "0.9", mods = now.mods, layout = now.layout } })
        eq(table.concat(Game.checkManifest(), ","), "mod") eq(#told, 0, "its own version is not news to the player")
        for _ = 1, 50 do Work.tick(5, 5) end
        -- A real change still is one: Foo now from the Workshop instead of the local copy.
        dirs.Foo = "/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/555/mods/Foo/42"
        eq(table.concat(Game.checkManifest(), ","), "layout") eq(told[1], "indexChanged")
        -- A layout with a version holding ":" compares as it was.
        local odd = { game = now.game, mod = "1.0", mods = now.mods, layout = "SecondNature:Zomboid/mods/SecondNature/42:1:2" }
        eq(#Game.manifestChanges(odd, { game = now.game, mod = "1.0", mods = now.mods, layout = "SecondNature:Zomboid/mods/SecondNature/42:1:2" }), 0)
    end)
    getModInfoByID, getCore, getActivatedMods, Game.tell = saved.info, saved.core, saved.mods, saved.tell
    if not ok then error(why, 0) end
end)

test("the module's own random numbers leave the game's random stream alone", function()
    local Random = require "SecondNature/Map/Random"
    local saved = ZombRand
    local calls = 0
    ZombRand = function(n) calls = calls + 1 return 0 end
    local ok, why = pcall(function()
        local a, b = Random.uid(), Random.uid()
        assert(a ~= b, "two ids differ")
        local seen = {}
        for _ = 1, 2000 do
            local r = Random.below(10)
            assert(r >= 0 and r < 10 and r == math.floor(r), r)
            seen[r] = (seen[r] or 0) + 1
        end
        eq(calls, 0, "ZombRand advances the game's own stream")
        for r = 0, 9 do assert((seen[r] or 0) > 100, "each of 0..9 comes up: " .. r .. " " .. tostring(seen[r])) end
    end)
    ZombRand = saved
    if not ok then error(why, 0) end
end)

test("journal: a change found again from the same baseline after a crash is not entered twice", function()
    Journal.reset()
    local rec = { key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1, z = 0, type = "crate" }
    local since = 5.123456789123
    Journal.add(rec, { at = 10, since = since, added = { ["Base.Axe"] = 1 }, removed = {} }, 10, nil)
    -- Saved, and read back after a crash that kept the journal but not the container's new baseline.
    Journal.load(Json.decode(Json.encode(Journal.rows())))
    local disk = Json.decode(Json.encode({ since }))[1]
    Journal.add(rec, { at = 12, since = disk, added = { ["Base.Axe"] = 1 }, removed = {} }, 12, nil)
    eq(#Journal.entries, 1, "the same change") eq(Journal.entries[1].at, 10, "first found at 10: the narrower interval stays")
    -- Found again with more since: one entry, the net change from that baseline to now.
    Journal.add(rec, { at = 14, since = disk, added = { ["Base.Axe"] = 1, ["Base.Nails"] = 2 }, removed = {} }, 14, nil)
    eq(#Journal.entries, 1) eq(Journal.entries[1].at, 14) eq(Journal.entries[1].gained, 3) eq(Journal.entries[1].since, disk)
    -- A change from the next baseline is an entry of its own, as is one of another container from the same hour.
    Journal.add(rec, { at = 20, since = 14, added = {}, removed = { ["Base.Axe"] = 1 } }, 20, nil)
    Journal.add({ key = "world:2:2:0:#0:furn_crate:0:crate", x = 2, y = 2, z = 0, type = "crate" }, { at = 20, since = 14, added = {}, removed = { ["Base.Axe"] = 1 } }, 20, nil)
    eq(#Journal.entries, 3)
    Journal.reset()
end)

test("revisits: a revisit counted from a baseline is not counted again when the same baseline comes back after a crash", function()
    Revisit.reset()
    local key = Revisit.groupKey("168/5/0", false, "kitchen", 30)
    local since = 70.123456789
    eq(Revisit.observe(key, "b1", 100, true, "world:1:1:0:#0:furn_crate:0:crate", since), "counted")
    -- The container memory on disk still holds the baseline from 70: the same revisit is found again, a day later.
    Revisit.load(Json.decode(Json.encode(Revisit.rows())))
    local disk = Json.decode(Json.encode({ since }))[1]
    eq(Revisit.observe(key, "b1", 130, true, "world:1:1:0:#0:furn_crate:0:crate", disk), "again")
    eq(Revisit.groups[key].s, 1, "counted once") eq(Revisit.scores[Revisit.scopeOf(key)].n, 1, "and scored once")
    -- From the next baseline it counts.
    eq(Revisit.observe(key, "b1", 160, false, "world:1:1:0:#0:furn_crate:0:crate", 100), "counted") eq(Revisit.groups[key].f, 1)
    -- The rows in steps are the rows in one go; a revisit counted after the first step is left out whole.
    for b = 2, 900 do Revisit.observe(key, "b" .. b, 100, b % 2 == 0, "c" .. b, 50) end
    local function text(rows) local t = {} for i, r in ipairs(rows) do t[i] = Json.encode(r) end table.sort(t) return table.concat(t, "\n") end
    local whole = text(Revisit.rows())
    local step, out = Revisit.rowsJob()
    local steps = 1
    while not step() do steps = steps + 1 end
    eq(text(out.rows), whole) assert(steps >= 5, "in steps: " .. steps)
    step, out = Revisit.rowsJob()
    step()
    eq(Revisit.observe(key, "late", 100, true, "late:crate", 50), "counted")
    while not step() do end
    eq(text(out.rows), whole, "neither the late count nor its pairs")
    Revisit.reset()
end)

test("memory: a round writes a cell as it was when its rows were taken, whatever is looked at after, and the look waits for the next round", function()
    local saved = { saveJob = Files.saveJob }
    local written, counts = {}, {}
    Files.saveJob = function(name, rows)
        local out = { ok = false, stop = function() end }
        return function()
            if string.find(name, "seen-", 1, true) then written[name], counts[name] = rows[1] and Json.decode(rows[1]).at, #rows end
            out.ok = true
            return true
        end, out
    end
    local ok, why = pcall(function()
        Memory.reset()
        Memory.observe({ key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
        Memory.observe({ key = "world:900:900:0:#0:furn_crate:0:crate", x = 900, y = 900, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
        local frozen = Memory.cutBegin()
        -- Looked at after the cut: a look at each, and a third container first seen.
        Memory.observe({ key = "world:1:1:0:#0:furn_crate:0:crate", x = 1, y = 1, z = 0, type = "crate", items = { A = 1 }, count = 1, at = 2 }, true)
        Memory.observe({ key = "world:900:900:0:#0:furn_crate:0:crate", x = 900, y = 900, z = 0, type = "crate", items = { A = 1 }, count = 1, at = 2 }, true)
        Memory.observe({ key = "world:902:900:0:#0:furn_crate:0:crate", x = 902, y = 900, z = 0, type = "crate", items = {}, count = 0, at = 2 }, true)
        local step = Memory.saveJob(frozen)
        while not step() do end
        eq(counts["seen-0_0"], 1) eq(counts["seen-3_3"], 1, "the cell as it was: the container first seen since is not in it")
        eq(written["seen-0_0"], 1, "as it was at the cut, not at 2") eq(written["seen-3_3"], 1)
        eq(Memory.dirtyCells["0_0"], true, "the look waits for the next round") eq(Memory.dirtyCells["3_3"], true)
        -- The next round writes them as they are.
        written = {}
        step = Memory.saveJob()
        while not step() do end
        eq(written["seen-0_0"], 2) eq(written["seen-3_3"], 2)
        eq(Memory.dirtyCells["3_3"], nil)
    end)
    Files.saveJob = saved.saveJob
    Memory.FREEZE_STEP = 60
    Memory.reset()
    if not ok then error(why, 0) end
end)

test("saving: the journal and the revisits reach the disk every couple of minutes, after the sightings and before the ledger and the container memory", function()
    resetIndexState()
    local Game = require "SecondNature/Map/Game"
    local saved = { saveJob = Files.saveJob, save = Files.save, memJob = Memory.saveJob, memSave = Memory.save, loaded = Game.loaded, gt = getGameTime, ms = getTimestampMs }
    local order, fail, frozens = {}, {}, {}
    -- The files this test follows, in the order they are written (the others of a round are not its subject).
    local followed = { others = true, journal = true, revisit = true, rounds = true }
    Files.saveJob = function(name, rows)
        if followed[name] then order[#order + 1] = name end
        local out = { ok = false, stop = function() end }
        return function()
            out.ok = not fail[name] return true
        end, out
    end
    Files.save = function(name) if followed[name] then order[#order + 1] = name end return true end
    Memory.saveJob = function(frozen) order[#order + 1] = "memory" frozens[#frozens + 1] = frozen return function() return true end, { written = 0, abandon = function() end } end
    Memory.save = function() order[#order + 1] = "memory" return 0 end
    Game.loaded = true
    getGameTime = function() return { getWorldAgeHours = function() return 5 end } end
    local clock = 0
    getTimestampMs = function() clock = clock + 1 return clock end
    local function run() for _ = 1, 30 do Work.tick(5, 5) end end
    local ok, why = pcall(function()
        Others.reset() Journal.reset() Revisit.reset()
        Others.dirty, Journal.dirty, Revisit.dirty = true, true, true
        Game.saveSoon() run()
        eq(table.concat(order, ","), "others,journal,revisit,rounds,memory")
        assert(frozens[1] and frozens[1].names, "the memory is written as it was when the rows of the files were taken")
        eq(Journal.dirty, false) eq(Revisit.dirty, false)
        -- The journal could not be written: the journal is kept to write, the revisits are still written, and the
        -- memory is written all the same (the ledger leaves the journal older than it).
        order, fail = {}, { journal = true }
        Journal.dirty, Revisit.dirty = true, true
        Game.saveSoon() run()
        eq(table.concat(order, ","), "journal,revisit,rounds,memory", "the memory is not held back by a journal that was lost") eq(Journal.dirty, true) eq(Revisit.dirty, false)
        -- Nothing of them to write: straight to the memory.
        order, fail = {}, {}
        Journal.dirty = false
        Game.saveSoon() run()
        eq(table.concat(order, ","), "memory")
        -- The full save in the same order.
        order = {}
        Others.dirty, Journal.dirty, Revisit.dirty = true, true, true
        T.fullSave(Game, "test")
        eq(order[1], "others") eq(order[2], "journal") eq(order[3], "revisit") eq(order[4], "rounds") eq(order[5], "memory")
    end)
    Files.saveJob, Files.save, Memory.saveJob, Memory.save, Game.loaded = saved.saveJob, saved.save, saved.memJob, saved.memSave, saved.loaded
    getGameTime, getTimestampMs = saved.gt, saved.ms
    Others.reset() Journal.reset() Revisit.reset() Rounds.reset()
    if not ok then error(why, 0) end
end)

test("what the module keeps is the world's: no file is named after a character and none holds one's name", function()
    local Game = require "SecondNature/Map/Game"
    local saved = { loaded = Game.loaded, gt = getGameTime, player = getSpecificPlayer }
    -- A survivor with a name, an account and a player number, in the world while everything is saved.
    local survivor = { getUsername = function() return "xavierbob" end, getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end,
        getDescriptor = function() return { getForename = function() return "Jolenezz" end, getSurname = function() return "Quillfeather" end } end }
    getSpecificPlayer = function(n) return n == 0 and survivor or nil end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    Game.loaded = true
    local ok, why = pcall(function()
        wipe() Memory.reset() Journal.reset() Revisit.reset()
        Body.of(survivor)
        local record, change = Memory.observe(seen({ Axe = 1 }, 10), true)
        record, change = Memory.observe(seen({ Axe = 2, Nail = 5 }, 30), true)
        Journal.add(record, change, 30, nil)
        Journal.remind("Shed", 10, 20, 48)
        Places.add("Home", 5, 5)
        Memory.setFlag(record, "note", "good stuff")
        T.fullSave(Game, "test")
        local count = 0
        for path, text in pairs(game.files) do
            count = count + 1
            for _, name in ipairs({ "xavierbob", "Jolenezz", "Quillfeather" }) do
                eq(string.find(path, name, 1, true), nil, name .. " is in the name of " .. path)
                eq(string.find(text, name, 1, true), nil, name .. " is in " .. path)
            end
        end
        assert(count >= 6, "the save wrote its files: " .. count)
        -- Every file of the module is in the module's folder of the world's key.
        local folder = Store.root .. (Files.path("x"):gsub("x$", ""))
        for path in pairs(game.files) do
            if string.find(path, "/map/", 1, true) then assert(string.sub(path, 1, #folder) == folder, path) end
        end
    end)
    Game.loaded, getGameTime, getSpecificPlayer = saved.loaded, saved.gt, saved.player
    Memory.reset() Journal.reset() Revisit.reset()
    if not ok then error(why, 0) end
end)

-- A car is told by its key id and its model, as every module tells one -------------------------------------------------
test("two models that share a key id are two cars, and a car with no identity is not remembered", function()
    local Cars = require "SecondNature/Map/Vehicles"
    local function car(keyId, script)
        return { getKeyId = function() return keyId end, getScriptName = function() return script end, getScript = function() return nil end,
            getPartById = function() return nil end, getX = function() return 10.5 end, getY = function() return 20.5 end }
    end
    local saved = getTextOrNull
    getTextOrNull = function() return nil end
    Memory.reset()
    local sedan, van, keyless = car(7, "Base.Sedan"), car(7, "Base.Van"), car(-1, "Base.Sedan")
    eq(Cars.describe(sedan).key, "7:Base.Sedan") eq(Cars.describe(van).key, "7:Base.Van")
    eq(Cars.describe(keyless), nil, "no key id, no identity") eq(Cars.remember(keyless, "test"), nil)
    Memory.rememberVehicle(Cars.describe(sedan)) Memory.rememberVehicle(Cars.describe(van))
    eq(Memory.total, 0) eq(Tables.count(Memory.vehicles), 2, "two cars under one key id")
    assert(Cars.find(sedan) ~= Cars.find(van), "each finds its own record")
    getTextOrNull = saved
end)

T.finish()
