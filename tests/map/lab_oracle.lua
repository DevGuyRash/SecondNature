-- What the lab's ground-truth oracle reads of the module (a dev tool, not part of the mod: its pure comparisons are tested with it
-- in the lab) is the module's read-only surface: a remembered container holds no items table but gives its items through
-- Memory.itemsOf and Memory.countOf, a building holds its rooms as one string and gives them through World.roomsOf and World.roomTotal.
-- Expected values are worked out by hand from the buildings and containers made below.
--   lua5.1 tests/map/lab_oracle.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
T.quietLog()

test("records and buildings the real modules made are read through their accessors (a record keeps its items, a building its rooms, as one string)", function()
    local Memory, World = require "SecondNature/Core/World/Memory", require "SecondNature/Core/World/Buildings"
    local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
    local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
    local def = { getRooms = function() return list({ room("kitchen"), room("bedroom"), room("kitchen") }) end,
        getX = function() return 0 end, getY = function() return 0 end, getX2 = function() return 10 end, getY2 = function() return 10 end }
    local step = World.builder(list({ def }))
    while not step() do end
    Memory.reset()
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "counter", building = World.buildings[1].id, room = "kitchen", rid = "0,0,5,5,0",
        items = { ["Base.Nails"] = 2, ["Base.Hammer"] = 1 }, count = 3, at = 8 }, true)
    local record, b = Memory.find("c1", 3, 3), World.buildings[1]
    eq(record.items, nil, "the record holds no items table")
    eq(type(b.rooms), "string", "the building holds its rooms as a string")
    -- Two nails and a hammer.
    local items = Memory.itemsOf(record)
    eq(items["Base.Nails"], 2) eq(items["Base.Hammer"], 1) eq(items["Base.Saw"], nil)
    eq(Memory.countOf(record, "Base.Nails"), 2) eq(Memory.countOf(record, "Base.Hammer"), 1) eq(Memory.countOf(record, "Base.Saw"), 0)
    eq(record.building, b.id) eq(record.type, "counter")
    -- Two kitchens and a bedroom make three rooms.
    local rooms = World.roomsOf(b)
    eq(rooms.kitchen, 2) eq(rooms.bedroom, 1) eq(rooms.bar, nil)
    eq(World.roomTotal(b), 3)
    Memory.reset() World.reset()
end)

T.finish()
