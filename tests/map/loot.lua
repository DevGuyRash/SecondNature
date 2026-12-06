-- Loot rolls and diminishing loot square by square. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/loot.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Tables = require "SecondNature/Core/Lang/Tables"
local Loot = require "SecondNature/Map/Loot"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Places = require "SecondNature/Map/Places"
local Work = require "SecondNature/Core/Runtime/Work"
local Picked = require "SecondNature/Map/Picked"
local Index = require "SecondNature/Map/Index"
T.quietLog()

-- The stand-ins for the game that the core's Store and the modules over it need.
T.installGame()

local list, item, building, build = T.list, T.item, T.building, T.build

local function names(t) return table.concat(t, ",") end
local function resetIndexState()
    Index.seen, Index.building, Index.failed, Index.rebuilt, Index.starters, Index.ready = {}, {}, {}, {}, {}, true
    Index.stale, Index.fresh = {}, {}
    Work.queue, Work.front = {}, {}
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installUI()
T.loadKeepingEnv("SecondNature/Map/Game")

-- Loot: zombie.inventory.ItemPickerJava.doRollItemInternal -------------------------
test("a roll succeeds weight in 100, each roll independently", function()
    build({ suburbs = { kitchen = { counter = { rolls = 2, items = { "Pan", 10 } } } } })
    near(Loot.sources({ "Base.Pan" }).rooms.kitchen.containers.counter, 1 - 0.9 * 0.9)
end)
test("sandbox loot modifier scales items and 0 removes them", function()
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = { "Pan", 10, "Knife", 10 } } } }, modifier = function(i) return i == "Base.Pan" and 0.5 or 0 end })
    near(Loot.sources({ "Base.Pan" }).rooms.kitchen.chance, 0.05)
    eq(Loot.byItem["Base.Knife"], nil)
end)
test("junk ignores the modifier and uses 1.4 times the weight", function()
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = {}, junk = { rolls = 1, items = { "Cork", 10 } } } } }, modifier = function() return 0.2 end })
    near(Loot.sources({ "Base.Cork" }).rooms.kitchen.chance, 0.14)
end)
test("procedural lists share a container by weight; forced ones stand alone", function()
    build({ procedural = { A = { rolls = 1, items = { "Axe", 50 } }, B = { rolls = 1, items = { "Saw", 50 } }, C = { rolls = 1, items = { "Gun", 50 } } },
        suburbs = { garage = { crate = { procedural = true, procList = { { name = "A", min = 0, max = 99, weightChance = 30 }, { name = "B", min = 0, max = 99, weightChance = 10 }, { name = "C", min = 0, max = 99, forceForRooms = "armory" } } } } } })
    near(Loot.sources({ "Base.Axe" }).rooms.garage.chance, 0.5 * 0.75)
    near(Loot.sources({ "Base.Saw" }).rooms.garage.chance, 0.5 * 0.25)
    local gun = Loot.sources({ "Base.Gun" }).rooms.garage
    eq(gun.chance, 0, "not in an ordinary garage") near(gun.needs[1].chance, 0.5) eq(gun.needs[1].rooms[1], "armory")
end)
test("loot forced by another room is only offered where that room exists", function()
    local step = World.builder((function(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end)({
        (function() local rooms = { "garage" } return { getRooms = function() return { size = function() return 1 end, get = function() return { getName = function() return rooms[1] end, getZ = function() return 0 end } end } end, getX = function() return 0 end, getY = function() return 0 end, getX2 = function() return 9 end, getY2 = function() return 9 end } end)(),
        (function() local rooms = { "garage", "armory" } return { getRooms = function() return { size = function() return 2 end, get = function(_, i) return { getName = function() return rooms[i + 1] end, getZ = function() return 0 end } end } end, getX = function() return 50 end, getY = function() return 0 end, getX2 = function() return 59 end, getY2 = function() return 9 end } end)() }))
    while not step() do end
    Memory.reset()
    local w = Search.where({ name = "Gun", types = { "Base.Gun" } }, 0, 0, nil, 5)
    eq(w.total, 1) eq(w.likely[1].building.x, 50)
    -- There it replaces the ordinary draw, so ordinary loot is only in the other one.
    w = Search.where({ name = "Axe", types = { "Base.Axe" } }, 0, 0, nil, 5)
    eq(w.total, 1) eq(w.likely[1].building.x, 0)
end)
test("what could be here says when only some fixtures hold it", function()
    build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } }, P = { rolls = 1, items = { "Comb", 60 } } },
        suburbs = { garage = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1" }, { name = "P", weightChance = 10 } } } } } })
    local by = {}
    for _, row in ipairs(Loot.inRoom("garage", 10)) do by[row.item] = row end
    eq(by["Base.Mag"].special, true) eq(by["Base.Comb"].special, nil) near(by["Base.Comb"].chance, 0.6)
end)
test("loot tied to a particular fixture is offered as such", function()
    build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } }, P = { rolls = 1, items = { "Comb", 80 } } },
        suburbs = { garage = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1;salon_2" }, { name = "P", weightChance = 10 } } } } } })
    local w = Search.where({ name = "Mag", types = { "Base.Mag" } }, 0, 0, nil, 5)
    eq(w.likely[1].special, true) near(w.likely[1].top, 0.8 * 0.25)
    eq(Search.where({ name = "Comb", types = { "Base.Comb" } }, 0, 0, nil, 5).likely[1].special, false)
end)
test("zombies, bags, vehicles and any-room containers are told apart", function()
    build({ suburbs = { all = { crate = { rolls = 1, items = { "Nail", 20 } }, inventorymale = { rolls = 1, items = { "Nail", 20 } }, Outfit_Police = { rolls = 1, items = { "Nail", 20 } } }, Bag_School = { rolls = 1, items = { "Nail", 20 } } },
        vehicles = { { Van = { Normal = { TruckBed = { rolls = 1, items = { "Nail", 20 } } } } } } })
    local s = Loot.sources({ "Base.Nail" })
    near(s.anywhere.crate, 0.2) near(s.zombies.any, 0.2) near(s.zombies.Police, 0.2) near(s.bags.Bag_School, 0.2) near(s.vehicles.Van, 0.2)
    eq(Tables.isEmpty(s.rooms), true)
end)


-- Diminishing loot square by square ----------------------------------------------------------
-- 42.22.2, javap -c: SandboxOptions.getCurrentDiminishedLootPercentage(square) is the percentage
-- with no square, times (int) RuralLooted where ItemPickerJava.getSquareRegion(square) is null,
-- kept to 0..100 (max <= 0: 0; DaysUntil <= 0: max, before the rest). getSquareRegion is
-- IsoGridSquare.getSquareRegion: the name of the first Region zone at (x, y, 0), or "General"
-- where there is none. getCurrentLootMultiplier(square) = 1 - that / 100, and
-- ItemPickerJava.getActualSpawnChance multiplies every roll's chance by it.
do
    local Why = require "SecondNature/Map/Why"
    local function zone(kind, name, x, y, w, h, rect, z)
        return { getType = function() return kind end, getName = function() return name end, getX = function() return x end, getY = function() return y end,
            getZ = function() return z or 0 end, getWidth = function() return w end, getHeight = function() return h end, isRectangle = function() return rect ~= false end }
    end
    local function readZones(zones)
        local step = World.regionsBuilder(list(zones))
        local steps = 1
        while not step() do steps = steps + 1 end
        return steps
    end
    -- A hardware store at 50 (box 50..59) wholly in a Region zone with no name (40..79); one at
    -- 1000 that such a zone (1005..) reaches only in part; a house at 0 in West Point.
    local ZONES = { zone("TownZone", "", 0, 0, 2000, 2000), zone("Region", nil, 40, -10, 40, 30), zone("Region", nil, 1005, 0, 100, 100), zone("Region", "WestPoint", 0, 0, 30, 30) }
    local function lootIndex()
        local step = Items.builder(list({ item("Nails", "Base.Nails", "Material"), item("Hammer", "Base.HammerX", "Tool") }))
        while not step() do end
        step = World.builder(list({ building(0, 0, "bedroom", "kitchen"), building(1000, 0, "toolstore"), building(50, 0, "toolstore") }))
        while not step() do end
        -- Read at the game's multiplier 0.8 (20% diminished): nails 40 * 0.8 = 0.32 a shelf, the
        -- hammer 20 * 0.8 = 0.16, the kitchen's nails 1 * 0.8 = 0.008.
        build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } }, multiplier = 0.8 })
        Memory.reset() Places.list, Places.routes = {}, {}
    end
    local function at(rows, x, kind)
        for _, r in ipairs(rows) do
            local b = r.building
            if b and b.x == x and (not kind or r.kind == kind) then return r end
        end
        return nil
    end
    local function say(key, ...) if select("#", ...) == 0 then return key end return key .. ":" .. table.concat({ ... }, "|") end
    local function whyOf(result)
        return table.concat(Why.lines(result, { say = say, ago = function(h) return tostring(h) end, chance = Loot.word, source = function(id) return id end }), ";")
    end
    local function withSandbox(value, fn)
        local saved = getSandboxOptions
        getSandboxOptions = function()
            return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end,
                getCurrentLootMultiplier = function() return value.multiplier or 0.8 end, getCurrentDiminishedLootPercentage = function() return value.pct end }
        end
        local ok, why = pcall(fn)
        getSandboxOptions = saved
        if not ok then error(why, 0) end
    end
    local Game = require "SecondNature/Map/Game"

    test("diminishing loot: under a Region zone with no name the game takes RuralLooted in, and the chances there are scaled and say so; elsewhere nothing changes", function()
        lootIndex()
        -- 20% diminished, RuralLooted 2.0: (int) 2, so 40% under a Region zone with no name,
        -- a multiplier of 0.6 there against the tables' 0.8: a factor of 0.75.
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
            Game.readLootRule()
            eq(Loot.rule.pct, 20) eq(Loot.rule.nameless, 40) eq(Loot.rule.rural, 2.0)
            readZones(ZONES)
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            local inside, part, house = at(w.likely, 50), at(w.likely, 1000), at(w.likely, 0)
            -- 1 - (1 - 0.32)^0.75 = 0.2511726734 (the engine's own figure for this one roll
            -- is 0.4 * 0.6 = 0.24; the estimate is above it, below 0.32).
            near(inside.chance, 0.2511726734, 1e-9, "scaled in the zone with no name") near(inside.top, 0.2511726734, 1e-9, "and the room's own chance with it")
            eq(inside.loot.zone, "nameless") eq(inside.loot.here, 60) eq(inside.loot.elsewhere, 80) eq(inside.loot.rural, 2.0)
            near(part.chance, 0.32, 1e-9, "partly in it: not scaled") eq(part.loot.zone, "partly")
            near(house.chance, 0.008, 1e-9, "in West Point: as the tables say") eq(house.loot, nil, "and nothing to say")
            -- Together in one building: each part scaled, then together.
            -- (1 - 0.68^0.75) * (1 - 0.84^0.75) = 0.2511726734 * 0.1225760906 = 0.0307877644
            local rows = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 20)
            local b = at(rows, 50, "building")
            near(b.chance, 0.0307877644, 1e-9) eq(b.loot.zone, "nameless")
            -- With the access facet: a building with no way in seen says so (why_accessNone).
            eq(whyOf(b), "why_kind:kind_building;couldTogether:chancePossible: Nails, Hammer;why_loot_nameless:60|80|80|why_ruralAs:2|2;why_accessNone:Hardware store;why_evidence:ev_likely",
                "the explanation says what the game does there, with the figures")
            local other = at(rows, 1000, "building")
            near(other.chance, 0.32 * 0.16, 1e-9) eq(other.loot.zone, "partly")
            eq(whyOf(other), "why_kind:kind_building;couldTogether:chancePossible: Nails, Hammer;why_loot_partly:60|80|80|why_ruralAs:2|2;why_accessNone:Hardware store;why_evidence:ev_likely")
            -- In one room: the same, the hardware store being the only room that has both.
            local r = at(Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20), 50, "room")
            near(r.chance, 0.0307877644, 1e-9) eq(r.loot.zone, "nameless")
            -- An area is looked at from each building that could hold the rarer part (the hammer):
            -- the store at 50 supplies both itself; the one at 1000 is the only one within 100 of it.
            local area = Search.run("ALL_OF(nails, hammer) WITHIN area", 0, 0, 20)
            near(at(area, 50, "building").chance, 0.0307877644, 1e-9) eq(at(area, 50, "building").loot.zone, "nameless")
            eq(Why.loot(at(area, 50, "building").loot, say), "why_lootNear:why_loot_nameless:60|80|80|why_ruralAs:2|2", "said of the buildings it counts")
            near(at(area, 1000, "building").chance, 0.32 * 0.16, 1e-9) eq(at(area, 1000, "building").loot.zone, "partly")
            -- A kind of fixture is no one building: at the tables' multiplier, and said so.
            local f
            for _, row in ipairs(Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 20)) do if row.kind == "fixture" then f = row end end
            near(f.chance, 0.32 * 0.16, 1e-9) eq(f.loot.zone, "kind")
            eq(Why.loot(f.loot, say), "why_loot_kind:60|80|80|why_ruralAs:2|2")
            -- A list only some shelves of the kind draw (a fixture of its own): 80 * 0.8 = 0.64,
            -- worth a quarter, 0.16; at the factor 0.75, 1 - 0.84^0.75 = 0.1225760906.
            build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } } },
                suburbs = { toolstore = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1" } } } } }, multiplier = 0.8 })
            local mag = Search.where({ name = "Mag", types = { "Base.Mag" } }, 0, 0, nil, 5)
            eq(at(mag.likely, 50).special, true) near(at(mag.likely, 50).top, 0.1225760906, 1e-9) eq(at(mag.likely, 50).loot.zone, "nameless")
            near(at(mag.likely, 1000).top, 0.16, 1e-9, "the other store is not scaled")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: where the rule changes nothing, nothing is scaled or said; where the zones are not read, not known is said", function()
        lootIndex()
        readZones(ZONES)
        -- RuralLooted 1.0: (int) 1, the same 20% everywhere.
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 1.0 }, function()
            Game.readLootRule()
            local inside = at(Search.where(Items.byName["Nails"], 0, 0, nil, 10).likely, 50)
            near(inside.chance, 0.32, 1e-9) eq(inside.loot, nil)
        end)
        -- RuralLooted 0.5 (the presets'): (int) 0, so none diminished under a zone with no name:
        -- a factor of 1 / 0.8 = 1.25, 1 - 0.68^1.25 = 0.3825011674 (the engine's figure 0.4).
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 0.5 }, function()
            Game.readLootRule()
            eq(Loot.rule.nameless, 0)
            local inside = at(Search.where(Items.byName["Nails"], 0, 0, nil, 10).likely, 50)
            near(inside.chance, 0.3825011674, 1e-9) eq(inside.loot.here, 100) eq(inside.loot.elsewhere, 80)
            -- The zones not read (not yet, or not on this client): the figure is the tables', and
            -- every building says it is not known which applies, not that none does.
            World.regions = nil
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            near(at(w.likely, 50).chance, 0.32, 1e-9) eq(at(w.likely, 50).loot.zone, "unknown") eq(at(w.likely, 0).loot.zone, "unknown")
            eq(Why.loot(at(w.likely, 0).loot, say), "why_loot_unknown:100|80|80|why_ruralAs:0.5|0", "RuralLooted 0.5, which the game takes as 0")
            eq(Why.lootTag(at(w.likely, 0).loot, say), "lootTag_unknown")
            local f
            for _, row in ipairs(Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 20)) do if row.kind == "fixture" then f = row end end
            eq(f.loot.zone, "kind", "a kind of fixture says it too")
            -- Zones read and none of them a Region zone with no name: nothing to say anywhere.
            readZones({ ZONES[1], ZONES[4] })
            w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            near(at(w.likely, 50).chance, 0.32, 1e-9) eq(at(w.likely, 50).loot, nil)
            for _, row in ipairs(Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 20)) do if row.kind == "fixture" then eq(row.loot, nil) end end
        end)
        -- A build without the percentage method: the rule is not known, so neither is the loot
        -- of a building in a zone with no name; one outside every such zone is as the tables say.
        withSandbox({ MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
            readZones(ZONES)
            local saved = getSandboxOptions
            getSandboxOptions = function() local o = saved() o.getCurrentDiminishedLootPercentage = nil return o end
            Game.readLootRule()
            getSandboxOptions = saved
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            eq(at(w.likely, 50).loot.zone, "rule", "the zones are read: it is the rule that is not") near(at(w.likely, 50).chance, 0.32, 1e-9) eq(at(w.likely, 0).loot, nil)
            eq(Why.loot(at(w.likely, 50).loot, say), "why_loot_rule:?|?|80|why_ruralAs:2|2")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: a building's view lists what could be there at the game's multiplier in it, and says why", function()
        lootIndex()
        readZones(ZONES)
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
            Game.readLootRule()
            UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
            getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
            getText = getText or function(k) return k end
            local Select = require "SecondNature/Map/UI/Select"
            local Targets = require "SecondNature/Map/UI/Targets"
            -- The game as the selection asks it: no player (so at 0, 0), the whole map known.
            local clock, player, visited = getTimestampMs, getSpecificPlayer, WorldMapVisited
            local t = 0
            getSpecificPlayer = function() return nil end
            WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
            getTimestampMs = function() t = t + 1 return t end
            local ok, why = pcall(function()
                for _, b in ipairs(World.buildings) do
                    if b.x == 50 then Select.target(Targets.building(b)) end
                end
                for _ = 1, 200 do Work.tick(3, 3) end
                local contents = Select.current.contents
                local by = {}
                for _, row in ipairs(contents) do by[row.item] = row.chance end
                near(by["Base.Nails"], 0.2511726734, 1e-9) near(by["Base.HammerX"], 0.1225760906, 1e-9, "1 - 0.84^0.75")
                eq(contents.loot.zone, "nameless")
                eq(Loot.inRoom("toolstore", 10)[1].chance, 0.32, "the tables' own rows are left as they are")
                -- 60% diminished and RuralLooted 2: 120, kept to 100, so no loot at all there. Nothing
                -- is listed, and the view still has the reason.
                Loot.rule = { pct = 60, nameless = Loot.namelessPercent(60, 100, 60, 2.0), rural = 2.0 }
                eq(Loot.rule.nameless, 100)
                for _, b in ipairs(World.buildings) do
                    if b.x == 50 then Select.target(Targets.building(b)) end
                end
                for _ = 1, 200 do Work.tick(3, 3) end
                contents = Select.current.contents
                eq(#contents, 0) eq(contents.loot.zone, "nameless") eq(contents.loot.here, 0)
                eq(at(Search.where(Items.byName["Nails"], 0, 0, nil, 10).likely, 50), nil, "nor is it a likely place")
                -- Tables read at no loot (100% diminished) and RuralLooted 0.5: none diminished under a
                -- zone with no name, so loot there the tables hold nothing of; said, not left empty.
                build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40 } } } }, multiplier = 0 })
                Loot.rule = { pct = 100, nameless = Loot.namelessPercent(100, 100, 100, 0.5), rural = 0.5 }
                eq(Loot.rule.nameless, 0)
                for _, b in ipairs(World.buildings) do
                    if b.x == 50 then Select.target(Targets.building(b)) end
                end
                for _ = 1, 200 do Work.tick(3, 3) end
                contents = Select.current.contents
                eq(#contents, 0) eq(contents.loot.zone, "empty")
                eq(Why.loot(contents.loot, say), "why_loot_empty:100|0|0|why_ruralAs:0.5|0")
                Select.clear()
            end)
            getTimestampMs, getSpecificPlayer, WorldMapVisited = clock, player, visited
            if not ok then error(why, 0) end
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: with no loot tables read, the loot in a zone with no name is not known", function()
        local multiplier = Loot.multiplier
        Loot.multiplier = nil
        Loot.rule = { pct = 20, nameless = 40, rural = 2.0 }
        readZones(ZONES)
        local factor, zone = Search.lootAt({ x = 50, y = 0, x2 = 60, y2 = 10 })
        eq(factor, 1) eq(zone, "unknown")
        Loot.multiplier, Loot.rule, World.regions = multiplier, nil, nil
    end)
    test("diminishing loot: a change of RuralLooted reads no table again, but stops and asks again what is on show", function()
        resetIndexState()
        Game.registerPartitions()
        local value = { pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 0.5 }
        withSandbox(value, function()
            local started, stale, fresh, s2, s3, s4, s5 = 0, {}, {}, getSpecificPlayer, HaloTextHelper, getText, getTimestampMs
            local clock = 0
            getTimestampMs = function() clock = clock + 1 return clock end
            getSpecificPlayer = function() return {} end
            HaloTextHelper = { addBadText = function() end }
            getText = function(k) return k end
            Index.starters.loot = function(done) started = started + 1 done() end
            Index.stale[1] = function(n, epoch, interrupted) stale[#stale + 1] = names(n) .. "/" .. names(interrupted or {}) end
            Index.fresh[1] = function(n) fresh[#fresh + 1] = names(n) end
            eq(string.find(Game.lootFingerprint(), "RuralLooted", 1, true), nil, "not an option the tables are read under")
            Index.remember(Game.fingerprints(false))
            Game.readLootRule()
            eq(Loot.rule.nameless, 0, "(int) 0.5 is 0")
            -- A search under way when it changes, as the search field runs one.
            Work.add("search", function() return false end)
            value.RuralLooted = 2.0
            local changed = Game.checkIndex("test", false)
            eq(names(changed), "lootRule") eq(started, 0, "no loot table read again")
            eq(stale[1], "lootRule/search", "what reads the index is stopped, and the search said to be") eq(Work.busy("search"), false)
            eq(Index.ready, false, "not ready until the rule is read again")
            for _ = 1, 5 do Work.tick(3, 3) end
            eq(fresh[1], "lootRule", "then ready again, so what was stopped asks again") eq(Index.ready, true)
            eq(Loot.rule.nameless, 40, "the rule as it is now: 20% times (int) 2")
            -- An option the tables are read under still reads them again, and not the rule.
            value.FoodLootNew = 2
            eq(names(Game.checkIndex("test", false)), "loot") eq(started, 1)
            getSpecificPlayer, HaloTextHelper, getText, getTimestampMs = s2, s3, s4, s5
        end)
        Loot.rule = nil
    end)
    -- The engine's multiplier is a Java float: 1 - pct / 100f (SandboxOptions, javap -c), here
    -- worked out as Java does, each step rounded to a float (24 bits).
    -- (Kahlua has no math.frexp or math.ldexp: the exponent is found by halving and doubling, which is exact.)
    local function f32(x)
        if x == 0 then return 0 end
        local m, e = math.abs(x), 0
        while m >= 1 do m, e = m / 2, e + 1 end
        while m < 0.5 do m, e = m * 2, e - 1 end
        local scaled = math.floor(m * 2 ^ 24 + 0.5) / 2 ^ 24
        for _ = 1, math.abs(e) do scaled = e > 0 and scaled * 2 or scaled / 2 end
        return x < 0 and -scaled or scaled
    end
    local function gameMultiplier(pct) return f32(1 - f32(pct / 100)) end
    test("diminishing loot: the multiplier the tables are read at is never 0 while the game's is not, and at most 0.025 and 5% off", function()
        -- Worked out by hand: 98% is 1 - 0.98f = 0.019999980926513671875, 99% 0.0099999904632568359375.
        eq(gameMultiplier(98), 0.019999980926513671875) eq(gameMultiplier(99), 0.0099999904632568359375)
        eq(Game.lootScaleOf(gameMultiplier(98)), "0.02", "98% diminished: the game still spawns at 0.02") eq(Game.lootScaleOf(gameMultiplier(99)), "0.01")
        eq(Game.lootScaleOf(0), "0", "exactly 0 is loot off") eq(Game.lootScaleOf(1), "1") eq(Game.lootScaleOf(nil), nil, "not read: not known")
        -- 0.98000002 is within 0.025 of 1.00; 0.95 stays 0.95; 47% (0.47000003) to the nearest 0.02 is 0.48.
        eq(Game.lootScaleOf(gameMultiplier(2)), "1") eq(Game.lootScaleOf(gameMultiplier(5)), "0.95") eq(Game.lootScaleOf(gameMultiplier(53)), "0.48")
        -- 79% is 0.20999998, 0.20 to the nearest 0.02; 80% is 0.19999999, below 0.2 and taken as it is: the same text,
        -- so no rebuild between them; 81% is 0.19.
        eq(Game.lootScaleOf(gameMultiplier(79)), "0.2") eq(Game.lootScaleOf(gameMultiplier(80)), "0.2") eq(Game.lootScaleOf(gameMultiplier(81)), "0.19")
        -- Every whole percent the game can give: within the stated bounds, never 0 above 0, and
        -- the rebuilds over a whole run 0 .. 99%: 1.00 .. 0.50 by 0.05 (11 texts), 0.48 .. 0.22 by
        -- 0.02 (14 more; 0.50 and 0.20 are had already), 0.20 .. 0.01 by 0.01 (20): 45 texts, 44 changes.
        local texts, n, last = {}, 0, nil
        for pct = 0, 100 do
            local m = gameMultiplier(pct)
            local text = Game.lootScaleOf(m)
            local q = tonumber(text)
            if m > 0 then
                assert(q > 0, "nonzero at " .. pct)
                assert(math.abs(q - m) <= 0.025 + 1e-9, "at most 0.025 off at " .. pct)
                assert(math.abs(q - m) <= 0.05 * m + 1e-9, "at most 5% off at " .. pct)
                if text ~= last then n = n + 1 end
                last = text
                texts[text] = true
            else eq(q, 0, "100% diminished: loot off") end
        end
        eq(n, 45) eq(Tables.count(texts), 45, "and none comes back")
    end)
    test("diminishing loot: at 98% diminished the tables hold the game's 2%, and every view of them says what is there", function()
        lootIndex()
        readZones(ZONES)
        -- 98% diminished, RuralLooted 0.5: (int) 0, so none diminished under a Region zone with no name.
        withSandbox({ pct = 98, MaximumDiminishedLoot = 98, DaysUntilMaximumDiminishedLoot = 1, RuralLooted = 0.5, multiplier = gameMultiplier(98) }, function()
            eq(Game.lootScale(), "0.02", "the fingerprint the tables are read at")
            eq(Game.tablesMultiplier(), 0.02)
            build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } }, multiplier = Game.tablesMultiplier() })
            Game.readLootRule()
            eq(Loot.rule.nameless, 0)
            -- Partly in the zone: as the tables say, one roll of 40 in 100 at 0.02, 0.008 (Rare).
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            near(at(w.likely, 1000).top, 0.008, 1e-12, "as the game rolls it outside the zone") eq(Loot.word(at(w.likely, 1000).top), "Rare")
            -- Under the zone the game has 100%, a factor of 1 / 0.02 = 50: 1 - 0.992^50 = 0.3307573539 (the engine's 0.4).
            near(at(w.likely, 50).top, 0.3307573539, 1e-9) eq(at(w.likely, 50).loot.zone, "nameless")
            eq(Why.loot(at(w.likely, 50).loot, say), "why_loot_nameless:100|2|2|why_ruralAs:0.5|0", "the tables' 2%, not 0%")
            eq(Search.lootOff(), nil, "loot is not off")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: at 100% diminished loot is off, and is said so rather than not found", function()
        lootIndex()
        withSandbox({ pct = 100, MaximumDiminishedLoot = 100, DaysUntilMaximumDiminishedLoot = 1, RuralLooted = 2.0, multiplier = gameMultiplier(100) }, function()
            eq(gameMultiplier(100), 0) eq(Game.tablesMultiplier(), 0)
            build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40 } } } }, multiplier = Game.tablesMultiplier() })
            eq(Loot.byItem["Base.Nails"], nil, "every roll's chance is 0: the tables hold nothing")
            Game.readLootRule()
            -- 100% times (int) 2, kept to 100: off everywhere.
            eq(Loot.rule.nameless, 100) eq(Search.lootOff(), "off") eq(Why.lootOff("off", say), "lootOff")
            -- RuralLooted 0.5: under a Region zone with no name nothing is diminished. With the zones not
            -- read, or one such zone among them, loot may be there; with none such, it is off everywhere.
            Loot.rule = { pct = 100, nameless = Loot.namelessPercent(100, 1, 100, 0.5), rural = 0.5 }
            World.regions = nil
            eq(Search.lootOff(), "nameless") eq(Why.lootOff("nameless", say), "lootOffNameless")
            readZones(ZONES)
            eq(Search.lootOff(), "nameless")
            readZones({ ZONES[1], ZONES[4] })
            eq(Search.lootOff(), "off")
            eq(Why.lootOff(nil, say), nil)
            eq(Why.lootOffShort("off", say), "lootOffShort") eq(Why.lootOffShort("nameless", say), "lootOffShortNameless") eq(Why.lootOffShort(nil, say), nil)
            -- Said with a search's results only where they can rest on the loot tables: items (their
            -- likely places) and together-searches; not saved places.
            eq(Search.job("kind:item nails", 0, 0, 10, {}).lootAsked, true) eq(Search.job("ALL_OF(nails, hammer) WITHIN building", 0, 0, 10, {}).lootAsked, true)
            eq(Search.job("evidence:likely", 0, 0, 10, {}).lootAsked, true)
            eq(Search.job("kind:saved", 0, 0, 10, {}).lootAsked, false)
            -- A plain name asks nothing of loot by itself; it does once it finds items (the kind facet).
            eq(Search.job("main street", 0, 0, 10, {}).lootAsked, false)
            local job = Search.job("nails", 0, 0, 10, {})
            while not job.step() do end
            eq(job.lootAsked, false) eq(job.facets.kind.item, 1, "one item group called Nails found")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: the compare view's chance is the tables' for a kind of room, and tagged where the game's differs somewhere", function()
        lootIndex()
        readZones(ZONES)
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local Select = require "SecondNature/Map/UI/Select"
        local Picked = require "SecondNature/Map/Picked"
        local clock, player, visited = getTimestampMs, getSpecificPlayer, WorldMapVisited
        local t = 0
        getSpecificPlayer = function() return nil end
        WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
        getTimestampMs = function() t = t + 1 return t end
        local function compare()
            Picked.clear()
            Picked.toggle(Picked.entry({ kind = "item", title = "Nails", group = Items.byName["Nails"] }))
            Select.compare()
            for _ = 1, 200 do Work.tick(3, 3) end
            return Select.current.compare[1]
        end
        local ok, why = pcall(function()
            -- 20% diminished, RuralLooted 2.0: 40% under a Region zone with no name, so the figure differs there.
            withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
                Game.readLootRule()
                local c = compare()
                -- The hardware store's shelf: 40 in 100 at the tables' 0.8, 0.32 (Common).
                eq(c.room, "toolstore") near(c.chance, 0.32, 1e-12) eq(c.loot.zone, "kind")
                eq(Why.tagged("chance" .. Loot.word(c.chance), c.loot, say), "chanceCommon (lootTag_kind)", "a tag as the likely rows have, saying the figure is a kind of room's from the tables")
                eq(Why.loot(c.loot, say), "why_loot_kind:60|80|80|why_ruralAs:2|2")
                -- RuralLooted 1.0: the same 20% everywhere, nothing to say.
                Loot.rule = { pct = 20, nameless = Loot.namelessPercent(20, 100, 20, 1.0), rural = 1.0 }
                c = compare()
                eq(c.loot, nil) eq(Why.tagged("chanceCommon", c.loot, say), "chanceCommon")
            end)
            Select.clear() Picked.clear()
        end)
        getTimestampMs, getSpecificPlayer, WorldMapVisited = clock, player, visited
        Loot.rule, World.regions = nil, nil
        if not ok then error(why, 0) end
    end)

    test("diminishing loot: the percentage under a Region zone with no name, as the engine's integer arithmetic gives it", function()
        -- (max, days until, the percentage with no square, RuralLooted) -> the percentage there
        eq(Loot.namelessPercent(0, 3650, 0, 0.5), 0, "no diminishing at all")
        eq(Loot.namelessPercent(20, 3650, 1, 0.5), 0, "(int) 0.5 is 0")
        eq(Loot.namelessPercent(20, 100, 20, 1.99), 20, "(int) 1.99 is 1")
        eq(Loot.namelessPercent(20, 100, 20, 2.0), 40)
        eq(Loot.namelessPercent(60, 100, 60, 2.0), 100, "120 is kept to 100")
        eq(Loot.namelessPercent(20, 0, 20, 2.0), 20, "days until 0: the maximum, before RuralLooted is looked at")
        eq(Loot.namelessPercent(20, 100, 0, 2.0), 0, "not diminished yet")
        eq(Loot.namelessPercent(20, 100, 5, nil), nil, "RuralLooted not read: not known")
        eq(Loot.namelessPercent(nil, 100, 0, nil), 0, "nothing diminished is the same everywhere, known or not")
    end)
    test("diminishing loot: a chance at another multiplier is an estimate, 1 - (1 - c)^factor", function()
        eq(Loot.rescale(0.32, 1), 0.32) eq(Loot.rescale(0, 1.25), 0) eq(Loot.rescale(0.5, 0), 0, "no loot at all there") eq(Loot.rescale(1, 0.75), 1)
        -- One roll of 0.4 * 0.8 = 0.32 in the tables: 1 - 0.68^0.75 = 0.2511726734 at 0.6, where the
        -- engine's is 0.4 * 0.6 = 0.24; 1 - 0.68^1.25 = 0.3825011674 at 1.0, where it is 0.4.
        near(Loot.rescale(0.32, 0.75), 0.2511726734, 1e-9) near(Loot.rescale(0.32, 1.25), 0.3825011674, 1e-9)
        -- A list drawn half the time, 20 rolls of 0.1: 0.5 * (1 - 0.9^20) = 0.4392116727 in the tables;
        -- at half the multiplier the engine's is 0.5 * (1 - 0.95^20) = 0.3207570388, and the
        -- estimate 1 - (1 - 0.4392116727)^0.5 = 0.2511419846 is well under it: an estimate, said so.
        near(Loot.rescale(0.5 * (1 - 0.9 ^ 20), 0.5), 0.2511419846, 1e-9)
        -- Scaling a container's chance and then taking three rooms of it is scaling the three.
        near(1 - (1 - Loot.rescale(0.1, 0.75)) ^ 3, Loot.rescale(1 - 0.9 ^ 3, 0.75), 1e-12)
    end)
    test("diminishing loot: which buildings a Region zone with no name reaches", function()
        local function box(x, y, x2, y2) return { x = x, y = y, x2 = x2, y2 = y2 } end
        readZones(ZONES)
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "nameless") eq(World.lootZoneOf(box(1000, 0, 1010, 10)), "partly") eq(World.lootZoneOf(box(0, 0, 10, 10)), "regional")
        -- The zone covers 40 .. 79 (Zone.contains: x < 40 + 40); a box 70 .. 79 is inside, 75 .. 84 is not.
        eq(World.lootZoneOf(box(70, 0, 80, 10)), "nameless") eq(World.lootZoneOf(box(75, 0, 85, 10)), "partly") eq(World.lootZoneOf(box(80, 0, 90, 10)), "regional", "next to it")
        -- A named Region zone over part of it: which one the game takes first is not known.
        readZones({ zone("Region", nil, 40, -10, 40, 30), zone("Region", "Muldraugh", 55, 0, 100, 100) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "partly")
        -- Only the box of a polygon is kept: inside the box is not inside the polygon.
        readZones({ zone("Region", nil, 40, -10, 40, 30, false) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "partly")
        -- An empty name is not a null one: the game does not take RuralLooted in there.
        readZones({ zone("Region", "", 40, -10, 40, 30) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "regional")
        -- A Region zone on another floor: the game asks for the region at z 0, so it is not one.
        readZones({ zone("Region", "WestPoint", 0, 0, 30, 30), zone("Region", nil, 40, -10, 40, 30, true, 1) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "regional") eq(World.regions.n, 1)
        -- No zones at all on this client, or zones but no Region zone: not known, not "regional".
        readZones({})
        eq(World.regions, nil) eq(World.lootZoneOf(box(50, 0, 60, 10)), nil)
        readZones({ zone("TownZone", "", 0, 0, 2000, 2000) })
        eq(World.regions, nil) eq(World.lootZoneOf(box(50, 0, 60, 10)), nil)
        -- Worked out once a building for each read of the zones, and again after the next read.
        local b = box(50, 0, 60, 10)
        readZones(ZONES)
        eq(World.lootZoneOf(b), "nameless")
        World.regions.x[2] = 5000
        eq(World.lootZoneOf(b), "nameless", "the same read: the answer kept")
        readZones({ ZONES[1], ZONES[3], ZONES[4] })
        eq(World.lootZoneOf(b), "regional", "a new read: asked again")
        eq(type(b.lootIn), "number", "the read is kept by its number, not the read itself")
        -- A named zone that meets the zone the building lies in, but not the building: all of it
        -- is still under the zone with no name.
        readZones({ zone("Region", nil, 40, -10, 40, 30), zone("Region", "Muldraugh", 70, 15, 100, 100) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "nameless")
        -- A zone across several cells of 256: found from a building in the far one.
        readZones({ zone("Region", nil, 0, 0, 1000, 1000) })
        eq(World.lootZoneOf(box(900, 900, 910, 910)), "nameless") eq(World.lootZoneOf(box(1000, 0, 1010, 10)), "regional", "just past it")
        World.regions = nil
    end)
    test("diminishing loot: the Region zones are read from every zone a few hundred a step, put in place whole", function()
        local zones = {}
        for i = 1, 450 do zones[i] = zone(i == 300 and "Region" or "Nav", nil, i, 0, 1, 1) end
        World.regions = "before"
        local step = World.regionsBuilder(list(zones))
        eq(step(), false) eq(World.regions, "before", "the old ones are kept until the last step")
        eq(step(), false) eq(step(), false, "200 a step: three steps for 450") eq(World.regions, "before")
        eq(step(), true, "then the one with no name paired and put in its cell, in one step")
        eq(World.regions.n, 1) eq(World.regions.x[1], 300) eq(#World.regions.nameless, 1)
        -- The game's list changing while it is read: read again from the start, not half of each.
        local rows, restarts = { zone("Region", "A", 0, 0, 10, 10) }, World.regionRestarts
        step = World.regionsBuilder(list(rows))
        eq(step(), false)
        rows[2] = zone("Region", nil, 0, 0, 10, 10)
        while not step() do end
        eq(World.regionRestarts, restarts + 1) eq(World.regions.n, 2) eq(#World.regions.nameless, 1)
        eq(#World.regions.near[World.regions.nameless[1]], 1, "the named zone added meanwhile is paired with it")
        World.regions = nil
    end)
    test("diminishing loot: a list of zones that keeps changing is read a few times, then finished as possibly incomplete", function()
        -- 450 zones, one a Region zone with a name, and the game adds one every step for ever.
        local rows = {}
        for i = 1, 450 do rows[i] = zone(i == 300 and "Region" or "Nav", i == 300 and "A" or nil, i, 0, 1, 1) end
        local restarts = World.regionRestarts
        local step = World.regionsBuilder(list(rows))
        local steps, done = 0, false
        while not done and steps < 1000 do
            done = step()
            steps = steps + 1
            rows[#rows + 1] = zone("Nav", nil, 0, 0, 1, 1)
        end
        eq(done, true, "finished, in " .. steps .. " steps")
        eq(World.regionRestarts - restarts, World.REGION_RESTARTS, "started again only so often")
        eq(World.regions.partial, true, "and says it may have missed a zone") eq(World.regions.n, 1)
        -- No Region zone with no name was read, but one may have been missed: never "not under one".
        eq(World.lootZoneOf({ x = 0, y = 0, x2 = 5, y2 = 5 }), "partly")
        -- A read of a list that holds still is whole, and says so.
        step = World.regionsBuilder(list({ zone("Region", "A", 0, 0, 10, 10) }))
        while not step() do end
        eq(World.regions.partial, nil) eq(World.lootZoneOf({ x = 0, y = 0, x2 = 5, y2 = 5 }), "regional")
        World.regions = nil
    end)
    test("diminishing loot: a square's region is the first Region zone at it, as the game reads it", function()
        local function z(kind, name) return { getType = function() return kind end, getName = function() return name end } end
        local saved = World.zonesAt
        World.zonesAt = function() return list({ z("TownZone", ""), z("Region", nil), z("Region", "WestPoint") }) end
        eq(World.regionAt(5, 5), nil, "a Region zone with no name first: a region with no name, not the next one's")
        World.zonesAt = function() return list({ z("Region", "WestPoint"), z("Region", nil) }) end
        eq(World.regionAt(5, 5), "westpoint")
        World.zonesAt = saved
    end)
end

T.finish()
