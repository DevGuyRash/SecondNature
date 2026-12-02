-- A defect found by game test batch 5 (tools/oracle, lab/oracle.lua): World.at over a building whose box a basement shares.
-- Expected values are worked out by hand from the game's facts (read in the lab): over 10863,10164 the meta grid's
-- getBuildingAt gave the basement (z -1), the square's own building was the house (z 0), and the map's right-click
-- built its card from World.at.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b5_fixes
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local World = require "KnoxAtlas/World"
T.quietLog()
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local function rows(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end
local function def(x, z, ...)
    local rs = {}
    for _, n in ipairs({ ... }) do rs[#rs + 1] = { getName = function() return n end, getZ = function() return z end } end
    return { getRooms = function() return rows(rs) end, getX = function() return x end, getY = function() return 0 end, getX2 = function() return x + 10 end, getY2 = function() return 10 end }
end

test("World.at over a building whose box a basement shares gives the building above; a basement of its own box is itself", function()
    -- The house at x 0, a basement under the very same box, and a basement alone at x 500.
    local house, basement, alone = def(0, 0, "kitchen"), def(0, -1, "storageunit"), def(500, -1, "storageunit")
    local step = World.builder(rows({ house, basement, alone }))
    while not step() do end
    -- What the meta grid answers for a point: the basement for x 0..10 (as seen in the game), the lone basement for x 500..510.
    local grid = { getBuildingAt = function(_, x, y)
        if x >= 0 and x < 10 and y >= 0 and y < 10 then return basement end
        if x >= 500 and x < 510 and y >= 0 and y < 10 then return alone end
        return nil
    end }
    local env = World.env
    World.env = { buildingAt = function(x, y) return grid:getBuildingAt(x, y) end }
    eq(World.at(5, 5).id, "0,0,10,10", "the house, not its basement (0,0,10,10:b-1)")
    eq(World.at(5.7, 5.2).id, "0,0,10,10", "a point with a fraction is the same square")
    eq(World.at(505, 5).id, "500,0,510,10", "a basement with nothing above it is what the point is in")
    eq(World.at(50, 50), nil, "no building")
    World.env = env
    -- The basement is still a building of its own by its def.
    eq(World.fromDef(basement).id, "0,0,10,10:b-1")
end)

-- A container looked into before the index has read the buildings (lab batch 5: containers looked into in the first minute after
-- a world loaded were recorded with no building, that is, as outdoors). Worked out by hand: a house at box 0,0,10,10 above ground
-- is "0,0,10,10" whatever the index knows; a basement's id depends on what shares its box, which only the index knows: unknown.
local Memory = require "KnoxAtlas/Memory"
local Journal = require "KnoxAtlas/Journal"
local Revisit = require "KnoxAtlas/Revisit"
local Others = require "KnoxAtlas/Others"
T.installFonts()
T.loadKeepingEnv("KnoxAtlas/Game")
local Watch = require "KnoxAtlas/Watch"

local function java(list) return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
local function lookInto(buildingDef)
    local sq = { objects = {} }
    sq.getX, sq.getY, sq.getZ = function() return 5 end, function() return 5 end, function() return 0 end
    sq.getObjects = function() return java(sq.objects) end
    sq.getRoom = function() return nil end
    sq.getBuilding = function() return { getDef = function() return buildingDef end } end
    local o = { classes = { IsoObject = true } }
    local c = { list = {} }
    c.getType = function() return "crate" end
    c.getParent = function() return o end
    c.getContainingItem, c.getVehiclePart = function() return nil end, function() return nil end
    c.getItems = function() return java(c.list) end
    c.isExplored, c.isHasBeenLooted, c.getCustomName = function() return true end, function() return false end, function() return nil end
    c.getContentsWeight, c.getCapacity, c.getSourceGrid = function() return 0 end, function() return 50 end, function() return nil end
    o.getContainerCount = function() return 1 end
    o.getContainerByIndex = function() return c end
    o.getSquare = function() return sq end
    sq.objects[1] = o
    return c
end

test("a container looked into before the index has read the buildings is in its building by its box, a basement's stays unknown", function()
    local saved = { isClient = isClient, getGameTime = getGameTime, instanceof = instanceof, getText = getText }
    isClient = function() return false end
    getGameTime = function() return { getWorldAgeHours = function() return 10 end } end
    instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
    Memory.reset() Watch.reset() Journal.reset() Revisit.reset() Others.reset() World.reset()
    local ok, why = pcall(function()
        local house, basement = def(0, 0, "kitchen"), def(0, -1, "storageunit")
        eq(World.ready, false, "the index has read nothing")
        local record = Watch.see(lookInto(house), "test", true)
        eq(record.building, "0,0,10,10", "a house above ground, by its box")
        Memory.reset()
        record = Watch.see(lookInto(basement), "test", true)
        eq(record.building, nil, "a basement: not known until the index says what shares its box")
        -- Once the index has read the buildings it is the index that says (a basement under the house is its own building).
        Memory.reset()
        local step = World.builder(rows({ house, basement }))
        while not step() do end
        record = Watch.see(lookInto(house), "test", true)
        eq(record.building, "0,0,10,10")
        Memory.reset()
        record = Watch.see(lookInto(basement), "test", true)
        eq(record.building, "0,0,10,10:b-1", "the index has it: the level tells it from the house above")
    end)
    isClient, getGameTime, instanceof, getText = saved.isClient, saved.getGameTime, saved.instanceof, saved.getText
    Memory.reset() Watch.reset() World.reset()
    if not ok then error(why, 0) end
end)

T.finish()
