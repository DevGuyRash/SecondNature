package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
-- What Autopilot's scan returns, pinned before the scan moved into the core (Items/Find). Each expected value is worked out by hand
-- from the fixture (tests/autopilot/place_world.lua: the house, its yard and its floors) and the rules of the walk: the origin's own floor
-- first, the rooms nearest first with 12 tiles to a floor, a room's tiles from its top left row by row, a budget of 8000 tiles for
-- the origin's floor and 16000 for the others, the open ground around the building before its rooms, and what the safehouse rules
-- (interact for a square, loot for what lies on it) leave out. They are the same after the rewrite.
package.loaded["SecondNature/Autopilot/Consumables"] = {inspect = function(_, item)
    return {food = item.food == true, water = item.water == true}
end}
package.loaded["SecondNature/Autopilot/Supplies"] = {scoutProbe = function()
    return function(entry) return entry.item ~= nil end
end, literatureInfo = function(_, item)
    if not item.book then return false end
    return "unread"
end}
package.loaded["SecondNature/Autopilot/Fluids"] = {inspect = function() return {} end}
local now, client = 1000, false
function isClient() return client end
function getTimestampMs() return now end
function instanceof(object, kind) return object and object.kind == kind end
local denied = {}
SafeHouse = {isSafehouseAllowInteract = function(s) return not denied[s.x .. ":" .. s.y .. ":" .. s.z] end,
    isSafehouseAllowLoot = function(s) return not denied[s.x .. ":" .. s.y .. ":" .. s.z .. "L"] end}
Fluid = {Water = "water"}
local function forbidden() error("Discovery must not request, explore or generate contents") end
requestItemsForContainer = forbidden
sendClientCommand = forbidden
ItemPicker = {fillContainer = forbidden}

local World = loadTest and loadTest("autopilot/place_world.lua") or assert(loadfile("tests/autopilot/place_world.lua"))()
local square, record, room, edge, yard, item, furniture = World.square, World.record, World.room, World.edge, World.yard, World.item, World.furniture
local player = World.player
local Nearby = require "SecondNature/Autopilot/Nearby"
local function scan(p, radius)
    Nearby.invalidate(p)
    return Nearby.scan(p, p:getSquare(), radius or 10, true)
end
local function keys(entries)
    local out = {}
    for _, entry in ipairs(entries) do out[#out + 1] = entry.key end
    return table.concat(out, " ")
end

-- ---------------------------------------------------------------- 1. the order the walk reads in
-- The survivor is at (1,1,0) in the kitchen. The house: kitchen (0,0 5x10), pantry (5,0 5x5), hall (5,5 5x5) on floor 0, bedroom
-- (0,0 5x10), bathroom (5,0 5x5), landing (5,5 5x5) on floor 1, a cellar (0,0 10x10) on floor -1, a yard (10..14, 0..9) on floor 0.
-- Floor 0 first: the yard (the open ground of the circle is read before the rooms), then the rooms by their distance from (1,1):
-- kitchen 0, pantry 4 (its nearest tile is (5,1)), hall 5.66 ((5,5)). Then the other floors, 12 tiles a floor on top: bedroom 12,
-- cellar 12 (the tie goes to the smaller id, "bedroom@1" < "cellar@-1"), bathroom 16, landing 17.66.
do
    World.house()
    local H = World.houseData()
    H.pantryShelf.items = {}
    local barrel = furniture(10, 2, 0, {item({food = true})})
    furniture(1, 5, 0, {item({food = true})})        -- kitchen
    furniture(6, 3, 0, {item({food = true})})        -- pantry
    furniture(8, 8, 0, {item({food = true})})        -- hall
    furniture(2, 2, 1, {item({food = true})})        -- bedroom
    furniture(3, 3, -1, {item({food = true})})       -- cellar
    furniture(7, 2, 1, {item({food = true})})        -- bathroom
    furniture(9, 9, 1, {item({food = true})})        -- landing
    furniture(1, 1, 2, {item({food = true})})        -- the attic: a ladder only, never in the place
    local p = player(1, 1, 0)
    local result = scan(p)
    assert(keys(result.food) == "10:2:0 1:5:0 6:3:0 8:8:0 2:2:1 3:3:-1 7:2:1 9:9:1",
        "the yard, then the rooms of the floor nearest first, then the other floors: " .. keys(result.food))
    -- (The kitchen shelf, the bathroom cabinet and the attic hold nothing or are not in the place.)
    assert(result.containerCount == 11, "ten shelves with something or nothing in them and the barrel, the attic's not: " .. result.containerCount)
    assert(#result.emptyTargets == 3 and #result.unknownTargets == 0, "three explored shelves with nothing in them (kitchen, bathroom, pantry)")
    -- The tiles read: 100 of the origin's floor (50 + 25 + 25) and 200 of the other two floors (100 + 100), nothing cut short.
    assert(result.tiles == 300 and not result.truncated, "tiles: " .. tostring(result.tiles))
    local rooms = {}
    for id in pairs(result.scannedRooms) do rooms[#rooms + 1] = id end
    table.sort(rooms)
    assert(table.concat(rooms, ",") == "bathroom@1,bedroom@1,cellar@-1,hall@0,kitchen@0,landing@1,pantry@0",
        "every room of the place was read in full: " .. table.concat(rooms, ","))
    -- The disc of radius 10 round (1,1) on floor 0 holds the squares whose offset has dx*dx+dy*dy <= 100: those that are not a
    -- loaded square count unloaded; the house and yard cover x 0..14, y 0..9.
    local unloaded = 0
    for x = 1 - 10, 1 + 10 do for y = 1 - 10, 1 + 10 do
        if (x - 1) ^ 2 + (y - 1) ^ 2 <= 100 and not World.world().cells[x .. ":" .. y .. ":0"] then unloaded = unloaded + 1 end
    end end
    assert(result.unloadedSquares == unloaded, "unloaded: " .. result.unloadedSquares .. " of " .. unloaded)
    -- Which one the survivor goes to: the nearest by tiles squared, a floor 12 tiles on: the kitchen shelf (0,4 away: 16) is
    -- nearer than the pantry (5,2: 29) and the cellar (2,2 and a floor: (2.83+12)^2 = 220).
    local target = Nearby.find(p, "food", p:getSquare(), 10)
    assert(target.key == "food:1:5:0", "nearest known food: " .. tostring(target and target.key))
    -- A scan is kept three seconds and read again after.
    local before = World.world().reads
    assert(Nearby.scan(p, p:getSquare(), 10) == result and World.world().reads == before, "kept")
    now = now + 3000
    assert(Nearby.scan(p, p:getSquare(), 10) ~= result, "read again once it has expired")
    now = 1000
end
print("PASS Autopilot's scan reads the yard, then the rooms nearest first, then the other floors")

-- ---------------------------------------------------------------- 2. the budget of the origin's floor
-- A room of 100 x 81 tiles beside a room of 10 x 10: the budget is 8000 tiles. The small room first (100), then the big one row by
-- row from its top left: 7900 tiles are 79 rows of 100, so rows 0..78 are read and row 79 is not. The big room is not a room read
-- in full; the small one is.
do
    World.newWorld()
    local rec = record(0, 0, 120, 90)
    local small = room(rec, "small", 0, 0, 10, 10, 0)
    local big = room(rec, "big", 10, 0, 100, 81, 0)
    for y = 0, 9 do edge("open", 9, y, 10, y, 0) end
    local seen = furniture(50, 10, 0, {item({food = true})})
    local rowEnd = furniture(109, 78, 0, {item({food = true})})   -- the last tile of row 78
    local cut = furniture(10, 79, 0, {item({food = true})})       -- the first tile of row 79
    local last = furniture(60, 80, 0, {item({food = true})})
    local p = player(5, 5, 0)
    local result = scan(p)
    assert(result.tiles == 8000 and result.truncated, "the budget is spent: " .. tostring(result.tiles) .. " " .. tostring(result.truncated))
    assert(result.scannedRooms["small@0"] and not result.scannedRooms["big@0"], "the small room was read in full, the big one not")
    local found = {}
    for _, entry in ipairs(result.food) do found[entry.container] = true end
    assert(found[seen] and found[rowEnd], "rows 0 to 78 of the big room were read")
    assert(not found[cut] and not found[last], "row 79 and after were not")
end
print("PASS Autopilot's scan stops at 8000 tiles, nearest room first, a room by rows")

-- ---------------------------------------------------------------- 3. what the safehouse rules leave out
-- The loot rule for what lies on a square, the interact rule for the square itself; on a client only.
do
    World.house()
    local H = World.houseData()
    H.pantryShelf.items = {item({food = true})}
    local kitchenFood = furniture(1, 5, 0, {item({food = true})})
    local p = player(1, 1, 0)
    client = true
    denied["6:1:0L"] = true        -- the pantry shelf's square: looting refused
    local result = scan(p)
    assert(keys(result.food) == "1:5:0", "no loot there: the shelf is not read: " .. keys(result.food))
    denied["6:1:0L"] = nil
    denied["1:5:0"] = true         -- interact refused: the square is skipped whole
    result = scan(p)
    assert(keys(result.food) == "6:1:0", "no interact there: nothing of the square: " .. keys(result.food))
    denied["1:5:0"] = nil
    client = false
    denied["1:5:0"] = true
    assert(keys(scan(p).food) == "1:5:0 6:1:0", "single player has no safehouses")
    denied = {}
end
print("PASS Autopilot's scan follows the safehouse rules on a client only")

-- ---------------------------------------------------------------- 4. the bodies and bags on the ground
-- A body is a container unless it is an animal, is playing dead or is about to get up; a bag lying on the floor is read one level
-- (what is in it, not the bags in that); an item lying on the floor is itself a find.
do
    World.house()
    local H = World.houseData()
    H.pantryShelf.items = {}
    local sq = World.world().cells["2:2:0"]
    local function body(fields)
        local b = {kind = "IsoDeadBody"}
        function b:isAnimal() return fields.animal == true end
        function b:isFakeDead() return fields.fake == true end
        function b:getReanimateTime() return fields.rising or -1 end
        local c = World.container({item({food = true})})
        function b:getContainer() return c end
        return b
    end
    local bodies = {body({}), body({animal = true}), body({fake = true}), body({rising = 5})}
    sq.corpses = bodies
    function sq:getStaticMovingObjects() return World.list(self.corpses) end
    local inner = item({kind = "InventoryContainer"})
    inner.inventory = World.container({item({water = true})})
    function inner:getInventory() return self.inventory end
    local bag = item({kind = "InventoryContainer", food = true})
    bag.inventory = World.container({item({food = true}), inner})
    function bag:getInventory() return self.inventory end
    local loose = item({food = true})
    local function lying(held)
        local o = {kind = "IsoWorldInventoryObject"}
        function o:getItem() return held end
        function o:getSquare() return sq end
        function o:getMasterObject() return self end
        function o:hasWater() return false end
        function o:isLockedToCharacter() return false end
        return o
    end
    sq.world = {lying(bag), lying(loose)}
    local p = player(1, 1, 0)
    local result = scan(p)
    -- The floor: the bag itself, what is in it, the loose item; the human body's pockets once; nothing of the others.
    assert(#result.food == 4, "the bag, its one food, the loose item and the one body's: " .. #result.food)
    assert(#result.water == 0, "the bag in the bag is not opened")
    assert(result.containerCount >= 2 + 1, "the bag and the body count as containers: " .. result.containerCount)
end
print("PASS Autopilot's scan reads a body that is safe, a bag on the floor one level, and what lies on the floor")

-- ---------------------------------------------------------------- 5. outdoors: the circle of the radius
-- With nobody inside, the open ground of the circle is read whole, from its top row of columns (x then y).
do
    World.newWorld()
    local cells = World.world().cells
    yard(0, 0, 9, 9, 0)
    furniture(3, 3, 0, {item({food = true})})
    furniture(8, 1, 0, {item({food = true})})
    furniture(1, 8, 0, {item({food = true})})
    furniture(9, 9, 0, {item({food = true})})       -- beyond a radius of 6 from (2,2): (7,7) -> 98 > 36
    local p = player(2, 2, 0)
    local result = scan(p, 6)
    -- Columns first: x from -4 to 8, y from -4 to 8. In the circle: (3,3), (1,8) (1+36 = 37 > 36: out), (8,1) (36+1 = 37: out).
    assert(keys(result.food) == "3:3:0", "x then y, inside the circle only: " .. keys(result.food))
    local unloaded = 0
    for x = 2 - 6, 2 + 6 do for y = 2 - 6, 2 + 6 do
        if (x - 2) ^ 2 + (y - 2) ^ 2 <= 36 and not cells[x .. ":" .. y .. ":0"] then unloaded = unloaded + 1 end
    end end
    assert(result.unloadedSquares == unloaded and result.unloadedOutside == 0, "unloaded " .. result.unloadedSquares .. " of " .. unloaded)
    assert(result.scope == nil and not result.tiles, "no place: no rooms read")
end
print("PASS Autopilot's scan reads the circle of its radius outdoors")

-- ---------------------------------------------------------------- 6. the squares round the survivor, and what lies on one
-- Find.around (Grid.around before it moved into the core): each loaded, permitted square of the circle on the survivor's floor, columns first, in the survivor's own building
-- (open air counts with `openAir`, and from outdoors any building).
-- Find.lying (Fetch.floor): the dead lying on the square first (their pockets), then each world object, a bag's items after the bag.
do
    World.house()
    local Find = require "SecondNature/Core/Items/Find"
    local cells = World.world().cells
    local building = {}
    for key, sq in pairs(cells) do
        if sq.def then sq.getBuilding = function() return building end else sq.getBuilding = function() return nil end end
    end
    local p = player(1, 1, 0)
    local function around(radius, openAir)
        local seen = {}
        Find.around(p, radius, function(sq, dx, dy) seen[#seen + 1] = sq:getX() .. ":" .. sq:getY() .. "(" .. dx .. "," .. dy .. ")" end, openAir)
        return table.concat(seen, " ")
    end
    -- Radius 1 round (1,1): offsets (dx, dy) with dx*dx+dy*dy <= 1, columns first: (-1,0) (0,-1) (0,0) (0,1) (1,0).
    assert(around(1) == "0:1(-1,0) 1:0(0,-1) 1:1(0,0) 1:2(0,1) 2:1(1,0)", around(1))
    -- Radius 9 reaches the yard at x = 10 (dx = 9, dy = 0 only): building squares only, then with the open air too.
    assert(not around(9):find("10:1(", 1, true), "the yard is not the building: " .. around(9))
    assert(around(9, true):find("10:1(9,0)", 1, true), "open air counts with openAir: " .. around(9, true))
    denied["2:1:0"] = true
    client = true
    assert(not around(1):find("2:1", 1, true), "a square the safehouse rules refuse is not given")
    client = false
    denied = {}
    local sq = cells["3:3:0"]
    local function body(held)
        local b = {kind = "IsoDeadBody"}
        function b:isAnimal() return false end
        function b:isFakeDead() return false end
        function b:getReanimateTime() return -1 end
        local c = World.container({held})
        function b:getContainer() return c end
        return b
    end
    local pocket, packed, loose = item({name = "pocket"}), item({name = "packed"}), item({name = "loose"})
    local bagItem = item({kind = "InventoryContainer", name = "bag"})
    bagItem.inventory = World.container({packed})
    function bagItem:getInventory() return self.inventory end
    local function lying(held)
        local o = {kind = "IsoWorldInventoryObject"}
        function o:getItem() return held end
        return o
    end
    sq.corpses = {body(pocket)}
    function sq:getStaticMovingObjects() return World.list(self.corpses) end
    sq.world = {lying(bagItem), lying(loose)}
    local order = {}
    Find.lying(p, sq, function(it, container, world, holder, dead)
        order[#order + 1] = it.name .. (container and "/c" or "") .. (world and "/w" or "") .. (holder and "/h" or "") .. (dead and "/b" or "")
    end)
    assert(table.concat(order, " ") == "pocket/c/b bag/w packed/c/h loose/w", table.concat(order, " "))
end
print("PASS Autopilot's squares round the survivor and what lies on one")

-- ---------------------------------------------------------------- 7. food on the floor beside the same food on a body
-- Equal distance, equal key: taking from the dead adds unhappiness (ISInventoryTransferAction), so the loose food is chosen.
do
    World.house()
    local H = World.houseData()
    H.pantryShelf.items = {}
    local sq = World.world().cells["3:3:0"]
    local b = {kind = "IsoDeadBody"}
    function b:isAnimal() return false end
    function b:isFakeDead() return false end
    function b:getReanimateTime() return -1 end
    local pockets = World.container({item({food = true})})
    function b:getContainer() return pockets end
    function pockets:getParent() return b end
    function pockets:getOutermostContainer() return self end
    sq.corpses = {b}
    function sq:getStaticMovingObjects() return World.list(self.corpses) end
    local loose = item({food = true})
    local o = {kind = "IsoWorldInventoryObject"}
    function o:getItem() return loose end
    function o:getSquare() return sq end
    function o:getMasterObject() return self end
    function o:hasWater() return false end
    function o:isLockedToCharacter() return false end
    sq.world = {o}
    local p = player(1, 1, 0)
    Nearby.invalidate(p)
    local target = Nearby.find(p, "food", p:getSquare(), 10)
    assert(target and target.item == loose and not target.container, "the loose food, not the body's pockets")
end
print("PASS Autopilot prefers food on the floor to the same food on a body")
