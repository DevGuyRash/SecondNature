-- World/Places: the one place graph both modules read. The cases here are the ones the two modules' own suites do not
-- say between them: one graph read for two views (what a player calls a building, what a survivor can walk through), a
-- missing basement tile under loaded ground, the shared exploration helpers and the room reader. Expected values are worked
-- out by hand from the rules in the service's header (a locked door is no way through; a missing tile is out of sight only
-- where the ground under it is too) and from tile arithmetic, over the multi-floor building double of tests/autopilot/place_world.lua.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local now = 1000
function getTimestampMs() return now end
getTextOrNull = nil
local World = S.load("autopilot/place_world.lua")
local Places = require "SecondNature/Core/World/Places"
local list, square, record, room, edge, yard = World.list, World.square, World.record, World.room, World.edge, World.yard

local function ids(place)
    local found = {}
    for _, member in ipairs(place.rooms) do found[#found + 1] = member.id end
    table.sort(found)
    return table.concat(found, ",")
end
local function walker(x, y, z)
    local at = square(x, y, z)
    return {getCurrentSquare = function() return at end}
end

-- 1. One graph, two views. With every door of the pantry locked, a survivor cannot walk into it (breaking in is never the
-- mod's call) and the walking place says why; a player still calls it part of the building.
World.newWorld()
local house = World.house()
edge("locked", 4, 2, 5, 2, 0)
edge("locked", 7, 4, 7, 5, 0)
local inKitchen = walker(1, 1, 0)
local walking = Places.at(inKitchen:getCurrentSquare())
S.check(walking and not walking.byId["pantry@0"], "no walk into a pantry whose every door is locked")
S.eq(#walking.walled, 1, "one room is kept out")
S.eq(walking.walled[1].id, "pantry@0", "and it is the pantry")
S.eq(walking.walled[1].reason, "behind a locked, barricaded or sealed door", "with why")
local named = Places.around(inKitchen)
S.check(named, "the character is in a building")
local inBuilding = {}
for _, def in ipairs(named.building.rooms) do inBuilding[def] = true end
S.check(inBuilding[house.pantry] and inBuilding[house.kitchen], "the locked pantry is still part of the building a player names")
S.eq(named.where, "inside", "inside")
S.check(#named.building.records == #named.building.rooms and named.building.records[1].rects ~= nil, "a named place also carries its room records")

-- The two views come from one reading: asking for both reads the building's rooms once.
World.newWorld()
local single = World.house()
local readRooms = 0
local original = single.rec.getRooms
function single.rec:getRooms() readRooms = readRooms + 1; return original(self) end
Places.at(walker(1, 1, 0):getCurrentSquare())
S.eq(readRooms, 1, "the walking view read the building's rooms")
Places.around(walker(1, 1, 0))
S.eq(readRooms, 1, "the named view read none again")

-- 2. A missing basement tile is out of sight only where the ground over it is too. Two basement rooms of one record share a
-- wall; neither has any tile loaded. With the ground floor over them loaded (the chunk is in: IsoChunk.getGridSquare answers
-- null for an unbuilt tile as well), the missing tiles are earth and the rooms are two places.
World.newWorld()
local rec = record(0, 0, 10, 5)
room(rec, "hall", 0, 0, 10, 5, 0)
room(rec, "cellarA", 0, 0, 5, 5, -1, true)
room(rec, "cellarB", 5, 0, 5, 5, -1, true)
local hallPlace = Places.at(square(1, 1, 0))
S.eq(ids(hallPlace), "hall@0", "a basement under loaded ground is not guessed into the hall's place")
-- With the ground floor over them missing too nothing can be said, and one record's rooms count as joined, as the game groups
-- them: a survivor in an annex of the record reaches the unloaded hall and the basement under it.
World.newWorld()
rec = record(0, 0, 30, 5)
room(rec, "hall", 0, 0, 10, 5, 0, true)
room(rec, "cellarA", 0, 0, 5, 5, -1, true)
room(rec, "cellarB", 5, 0, 5, 5, -1, true)
room(rec, "annex", 10, 0, 5, 5, 0)
S.eq(ids(Places.at(square(11, 1, 0))), "annex@0,cellarA@-1,cellarB@-1,hall@0", "out of sight, one record's rooms are one place")
-- The graph says so, and for a moment only: where it guessed, the answer is read again within 1.5 s, not kept for 30.
local before = World.world().reads
Places.at(square(11, 1, 0))
S.eq(World.world().reads, before, "a guess is kept for the moment")
now = now + 1600
Places.at(square(11, 1, 0))
S.check(World.world().reads > before, "and read again once its moment is over")
now = now + 40000

-- 3. frontier: every third tile of the rooms' rectangle, from its second, outward from the point nearest the target.
-- A room along y = 0 from x = 0 to 9 with every tile loaded, the walker at its west end, the target far to the east:
-- the columns looked at are x = 7, 4 and 1 (the grid from x = 1, outward from 7), best by distance to the target
-- ((100 - x)^2 plus 0.05 of the walk), so 7, 4, 1.
World.newWorld()
local strip = record(0, 0, 10, 1)
for x = 0, 9 do square(x, 0, 0) end
local rooms = {{z = 0, rects = {{x = 0, y = 0, x2 = 10, y2 = 1}}}}
local here, target = {x = 0, y = 0, z = 0}, {x = 100, y = 0, z = 0}
local tiles = Places.frontier(rooms, target, here)
S.eq(#tiles, 3, "three tiles are looked at")
S.eq(tiles[1].x .. "," .. tiles[2].x .. "," .. tiles[3].x, "7,4,1", "nearest the target first")
S.eq(tiles[1].y .. ":" .. tiles[1].z, "0:0", "on the room's floor")
tiles = Places.frontier(rooms, target, here, {visited = {["7:0:0"] = true}})
S.eq(tiles[1].x .. "," .. tiles[2].x, "4,1", "a tile already walked to is not offered again")
tiles = Places.frontier(rooms, target, here, {accept = function(sq) return sq:getX() ~= 7 end})
S.eq(tiles[1].x .. "," .. tiles[2].x, "4,1", "a tile the caller refuses is not offered")
tiles = Places.frontier(rooms, target, here, {limit = 1})
S.eq(#tiles, 1, "only the limit is given")
S.eq(tiles[1].x, 7, "the best of them")
tiles = Places.frontier(rooms, {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0})
S.eq(#tiles, 0, "no tile is a step toward a target the walker stands on (a tile must be 3 tiles nearer on the walker's own floor)")
S.eq(#Places.frontier({}, target, here), 0, "no rooms and no ring: nowhere to go")
tiles = Places.frontier({}, target, here, {ring = true})
S.eq(#tiles, 3, "with no rooms a ring is tried: every third tile within 24 of the walker, here x = 3, 6 and 9 of the strip")
S.eq(tiles[1].x, 9, "the one nearest the target first")
-- Floors: a target two floors up is approached one floor at a time, on the floor between or the walker's own.
World.newWorld()
for x = 0, 9 do square(x, 0, 0); square(x, 0, 1) end
tiles = Places.frontier({{z = 1, rects = {{x = 0, y = 0, x2 = 10, y2 = 1}}}}, {x = 100, y = 0, z = 2}, {x = 0, y = 0, z = 0})
S.eq(tiles[1].z, 1, "toward floor 2 from floor 0, a tile on floor 1")


-- 3b. Autopilot's sampling (opts.exact): every third tile from the rectangle's first tile, and a bound of 1500 samples a level
-- whatever is loaded. A hallway whose only loaded tile is x = 3 is found that way (the grid 0, 3, 6, 9) and is not by the
-- default grid (from the second tile: 1, 4, 7).
World.newWorld()
local hall = record(0, 0, 10, 1)
square(3, 0, 0)
local hallRooms = {{z = 0, rects = {{x = 0, y = 0, x2 = 10, y2 = 1}}}}
S.eq(#Places.frontier(hallRooms, target, here), 0, "from the second tile the stepping tile at x = 3 is missed")
tiles = Places.frontier(hallRooms, target, here, {exact = true})
S.eq(#tiles, 1, "from the first tile it is found"); S.eq(tiles[1].x, 3, "at x = 3")
-- The bound: a 300 by 300 room (10000 samples) is looked at 1500 times, not 20000.
World.newWorld()
local calls = 0
local realGetCell = getCell
function getCell() return {getGridSquare = function(_, x, y, z) calls = calls + 1; return nil end} end
Places.frontier({{z = 0, rects = {{x = 0, y = 0, x2 = 300, y2 = 300}}}}, {x = 1000, y = 1000, z = 0}, {x = 0, y = 0, z = 0}, {exact = true})
S.check(calls <= 1500, "an exact sample is bounded by 1500, took " .. calls)
calls = 0
Places.frontier({{z = 0, rects = {{x = 0, y = 0, x2 = 300, y2 = 300}}}}, {x = 1000, y = 1000, z = 0}, {x = 0, y = 0, z = 0})
S.check(calls > 1500, "the default reach is wider (Logistics'), took " .. calls)
getCell = realGetCell

-- 4. slice and apart: an 8x8 grid from the top left, the last pieces cut short; a floor counts as 12 tiles.
local pieces = {}
Places.slice(0, 0, 20, 9, function(x1, y1, x2, y2) pieces[#pieces + 1] = x1 .. "," .. y1 .. "," .. x2 .. "," .. y2 end)
S.eq(table.concat(pieces, " "), "0,0,8,8 8,0,16,8 16,0,20,8 0,8,8,9 8,8,16,9 16,8,20,9", "a 20 by 9 area in six pieces")
S.eq(Places.apart({x1 = 0, y1 = 0, x2 = 8, y2 = 8, z = 0}, 20, 4, 1), 13 + 12, "13 tiles east and one floor")
S.eq(Places.apart({x1 = 0, y1 = 0, x2 = 8, y2 = 8, z = 0}, 3, 3, 0), 0, "inside it, no distance")

-- 5. read: RoomDefs one by one become room records, each with its own building.
World.newWorld()
local home = record(0, 0, 10, 10)
local def = room(home, "den", 2, 3, 4, 2, 1)
local records = Places.read({def, {}})
S.eq(#records, 1, "a RoomDef without a floor is no room")
S.eq(records[1].z, 1, "its floor")
S.eq(records[1].building, home, "its building record")
S.eq(records[1].rects[1].x2 .. "," .. records[1].rects[1].y2, "6,5", "its rectangle, as corners")
S.eq(records[1].area, 8, "its area")
S.eq(records[1].id, "den@1", "its own id")
-- The room definition of a square and the square a character stands on.
do
    local def = {}
    S.eq(Places.roomDef({getRoom = function() return {getRoomDef = function() return def end} end}), def, "a square in a room gives its definition")
    S.eq(Places.roomDef({getRoom = function() return nil end}), nil, "a square out of doors has none")
    S.eq(Places.roomDef(nil), nil, "no square has none")
    local current, plain = {}, {}
    S.eq(Places.standing({getCurrentSquare = function() return current end, getSquare = function() return plain end}), current, "the current square first")
    S.eq(Places.standing({getSquare = function() return plain end}), plain, "else the square")
end
S.pass("world/places")
