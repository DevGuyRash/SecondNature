-- World/Buildings: the index of every building and room in the map's metadata, and the map's regions. Expected values are worked
-- out by hand from the game's definitions: a box is x, y to x2, y2 (one past the last tile), a basement's first room is below
-- ground, and a basement that shares a house's box is told apart by its level (the house keeps the plain id).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Work", "World/Buildings" }) do S.fresh("SecondNature/Core/" .. name) end
local World = require "SecondNature/Core/World/Buildings"

local function rows(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end
local function def(x, y, z, ...)
    local rs = {}
    for _, n in ipairs({ ... }) do rs[#rs + 1] = { getName = function() return n end, getZ = function() return z end } end
    return { getRooms = function() return rows(rs) end, getX = function() return x end, getY = function() return y end,
        getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
local function build(defs)
    World.reset()
    local step = World.builder(rows(defs))
    while not step() do end
end

-- A house at the origin, a basement under it with the same box, a shop 150 tiles east and a basement of its own far away.
local defs = { def(0, 0, 0, "kitchen", "bedroom", "bedroom"), def(0, 0, -1, "storageunit"), def(150, 0, 0, "shop"), def(500, 0, -1, "storageunit") }
build(defs)
eq(World.count, 4, "four buildings indexed")
eq(World.fromDef(defs[1]).id, "0,0,10,10", "the house keeps the plain box as its id")
eq(World.fromDef(defs[2]).id, "0,0,10,10:b-1", "a basement that shares its box is told apart by its level")
eq(World.fromDef(defs[4]).id, "500,0,510,10", "a basement whose box nothing shares keeps the plain box")
eq(World.basements, 2, "two basements")
local house = World.fromDef(defs[1])
eq(World.roomCount(house, "bedroom"), 2, "two bedrooms, counted from the packed rooms")
eq(World.roomCount(house, "garage"), 0, "no garage")
eq(World.roomTotal(house), 3, "three rooms in all")
eq(World.roomsOf(house).kitchen, 1, "the rooms as a table")
eq(house.cx, 5, "the middle is worked out from the box")
eq(World.frequency.bedroom, 1, "one building has bedrooms")
eq(World.frequency.storageunit, 2, "two have a storage unit")

-- The basement is linked to the building over it by what the game says is on the ground floor above its middle.
local link = World.linker(function(x, y)
    for _, d in ipairs(defs) do
        if d:getRooms():get(0):getZ() == 0 and x >= d:getX() and x < d:getX2() and y >= d:getY() and y < d:getY2() then return d end
    end
end)
while not link() do end
eq(World.fromDef(defs[2]).over, house.id, "the basement lies under the house")
eq(World.under[house.id][1], "0,0,10,10:b-1", "and the house lists it")
eq(World.fromDef(defs[4]).over, nil, "a basement with nothing above it stays unlinked")

-- Where things are: the metagrid hands back the basement for a point over a shared box, a point on the map is on the ground floor.
World.env = { buildingAt = function(x, y) for _, d in ipairs({ defs[2], defs[1], defs[3] }) do
    if x >= d:getX() and x < d:getX2() and y >= d:getY() and y < d:getY2() then return d end end end }
eq(World.at(5, 5), house, "a point over the shared box is the house, not its basement")
eq(World.at(155.5, 5.5).id, "150,0,160,10", "the shop")
eq(World.at(80, 5), nil, "nothing there")
eq(World.containing(5, 5) ~= nil, true, "the grid knows what contains a point")
local near = {}
local job = World.nearJob(0, 5, 20, 100, function(b, d) near[#near + 1] = b.id end)
while not job() do end
eq(#near, 2, "within 20 tiles of the west edge: the house and its basement")
local best, d = World.nearest({ "shop", "kitchen" }, 100, 5)
eq(best.id, "150,0,160,10", "the nearest with either room: the shop, whose middle (155, 5) is 55 from (100, 5)")
eq(d, 55, "and that is the distance")

-- The region at a point is the first zone of type Region there, by the name the map shows; none is "unknown".
local function zones(list) return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
local function zone(kind, name) return { getType = function() return kind end, getName = function() return name end } end
World.zonesAt = function(x) if x == 1 then return zones({ zone("Vegetation", "Forest"), zone("Region", "Muldraugh") }) end
    if x == 2 then return zones({ zone("Region", "") }) end end
getTextOrNull = nil
eq(World.regionAt(1, 0), "muldraugh", "the first Region zone, in lower case")
eq(World.regionAt(2, 0), nil, "a Region zone with no name is a region with no name")
eq(World.regionAt(3, 0), nil, "no zone at all is no region")

-- A module with no index of its own asks for one: it is made from the game's metagrid in the background, once, and every asker
-- is told when it is there.
local Work = require "SecondNature/Core/Runtime/Work"
World.reset()
local gridDefs = { def(0, 0, 0, "kitchen"), def(0, 0, -1, "storageunit") }
function getWorld() return { getMetaGrid = function() return {
    getBuildings = function() return rows(gridDefs) end,
    getBuildingAt = function(_, x, y, z) return x >= 0 and x < 10 and y >= 0 and y < 10 and z == 0 and gridDefs[1] or nil end } end } end
local told = 0
eq(World.ensure(function() told = told + 1 end), false, "not ready the first time it is asked")
eq(World.ensure(function() told = told + 1 end), false, "nor while it is being made")
local guard = 0
while told == 0 and guard < 1000 do Work.tick(8, 8) guard = guard + 1 end
eq(told, 2, "both askers are told when it is ready")
eq(World.count, 2, "two buildings")
eq(World.fromDef(gridDefs[2]).over, "0,0,10,10", "and the basement is linked under the house")
eq(World.ensure(), true, "ready now")
S.pass("core/world/buildings")
