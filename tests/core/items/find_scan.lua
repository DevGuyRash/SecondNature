-- Items/Find, the walk and the reach: the tiles of a scope under a budget (a circle, a rectangle, a list, the rooms of a place nearest
-- first), a walk that can be resumed a few tiles at a time, what it does with a tile that is not loaded, one the rules refuse and one
-- the feature leaves out, and the one rule for "can this character act on this square or container from here". Expected values are
-- worked out by hand from the fixtures and from the game's own rules (ISInventoryPage.refreshBackpacks for the squares round the
-- character, luautils.walkAdj for the walk-to distance of 1.6, ISGrabItemAction.isValid for the wall between).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Find = S.fresh "SecondNature/Core/Items/Find"
local Places = S.fresh "SecondNature/Core/World/Places"

local client = false
function isClient() return client end
function instanceof(object, kind) return type(object) == "table" and object.kind == kind end

-- A grid of squares by "x:y:z"; a square knows its place and what is between it and the next (walls).
local cells, reads = {}, 0
local walls, blocked = {}, {}
local function square(x, y, z)
    local s = {x = x, y = y, z = z or 0}
    function s:getX() return self.x end
    function s:getY() return self.y end
    function s:getZ() return self.z end
    -- (IsoGridSquare.canReachTo is the native one-tile reach: never two tiles away, and not through a wall.)
    function s:canReachTo(other)
        return math.abs(self.x - other.x) <= 1 and math.abs(self.y - other.y) <= 1 and not walls[self.x .. "," .. self.y .. ">" .. other.x .. "," .. other.y]
    end
    function s:isBlockedTo(other) return blocked[self.x .. "," .. self.y .. ">" .. other.x .. "," .. other.y] == true end
    cells[s.x .. ":" .. s.y .. ":" .. s.z] = s
    return s
end
function getCell()
    return {getGridSquare = function(_, x, y, z) reads = reads + 1; return cells[x .. ":" .. y .. ":" .. z] end}
end
local function points(...)
    local out = {}
    for _, p in ipairs({...}) do out[#out + 1] = p end
    return table.concat(out, " ")
end
local function tiles(next)
    local out = {}
    while true do
        local x, y, z = next()
        if x == nil then return table.concat(out, " ") end
        out[#out + 1] = x .. "," .. y .. "," .. z
    end
end
local me = {}

-- ------------------------------------------------------------------ the tiles of a scope
-- A circle of radius 2 round (5,5): the offsets with dx*dx + dy*dy <= 4, x then y: the 13 of the 5x5 square but its four corners
-- (|2|,|2|: 8) and the eight of knight's distance (|1|,|2|: 5 <= 4 fails) ... by hand:
--   dx=-2: dy -0 only (4); dx=-1: dy -1..1 (1+1, 1+0, 1+1: 2, 1, 2 <= 4; dy=+-2 gives 5: no) ... and so on.
S.eq(tiles(Find.disc(5, 5, 0, 2)), "3,5,0 4,4,0 4,5,0 4,6,0 5,3,0 5,4,0 5,5,0 5,6,0 5,7,0 6,4,0 6,5,0 6,6,0 7,5,0",
    "a circle of 13 tiles, column by column")
S.eq(tiles(Find.disc(0, 0, 3, 0)), "0,0,3", "a radius of nothing is its own tile")
S.eq(tiles(Find.rect(2, 3, 5, 5, 1)), "2,3,1 3,3,1 4,3,1 2,4,1 3,4,1 4,4,1", "a rectangle [2,5) x [3,5) row by row")
S.eq(tiles(Find.rect(0, 0, 3, 2, 0, function(x, y) return (x + y) % 2 == 0 end)), "0,0,0 2,0,0 1,1,0", "tiles it keeps")
S.eq(tiles(Find.points({{x = 1, y = 2, z = 3}, {x = 4, y = 5, z = 6}})), "1,2,3 4,5,6", "a list of points")
S.eq(tiles(Find.rect(2, 2, 2, 5, 0)), "", "an empty rectangle has no tiles")

-- ------------------------------------------------------------------ the walk
local function grid(x1, y1, x2, y2, z)
    for y = y1, y2 do for x = x1, x2 do square(x, y, z) end end
end
cells = {}
grid(0, 0, 9, 9, 0)
local seen = {}
local state = Find.sweep(me, {tiles = Find.rect(0, 0, 4, 3, 0), visit = function(sq) seen[#seen + 1] = sq.x .. "," .. sq.y end})
S.eq(#seen, 12, "every tile of a 4 x 3 rectangle was read")
S.eq(state.tiles, 12, "and counted")
S.eq(state.unloaded + state.denied, 0, "none unloaded or refused")
S.check(not state.truncated, "within the budget")

-- The budget: a tile is a tile, loaded or not. Ten tiles of a rectangle of twelve; the walk says it stopped.
seen = {}
state = Find.sweep(me, {tiles = Find.rect(0, 0, 4, 3, 0), budget = 10, visit = function(sq) seen[#seen + 1] = sq.x .. "," .. sq.y end})
S.eq(state.tiles, 10, "ten tiles")
S.check(state.truncated, "and there were more")
S.eq(#seen, 10, "ten read")
-- A budget exactly the size of the scope is not a truncation.
state = Find.sweep(me, {tiles = Find.rect(0, 0, 4, 3, 0), budget = 12})
S.check(not state.truncated and state.tiles == 12, "twelve of twelve is the whole")

-- A tile with no square (not loaded) is counted and told of; one the rules refuse is counted and told of; one left out is counted.
cells["1:0:0"] = nil
local refusedSquare = cells["2:1:0"]
client = true
SafeHouse = {isSafehouseAllowInteract = function(sq) return sq ~= refusedSquare end, isSafehouseAllowLoot = function(sq) return sq ~= refusedSquare end}
local read, missed, refused = {}, {}, {}
state = Find.sweep(me, {tiles = Find.rect(0, 0, 4, 2, 0), mode = "interact",
    only = function(sq) return sq.x ~= 3 end,
    visit = function(sq) read[#read + 1] = sq.x .. "," .. sq.y end,
    missing = function(x, y) missed[#missed + 1] = x .. "," .. y end,
    denied = function(sq) refused[#refused + 1] = sq.x .. "," .. sq.y end})
-- Rows y = 0 and y = 1 of x = 0..3: 8 tiles. (1,0) is not loaded, (2,1) is refused, x = 3 is left out.
S.eq(table.concat(read, " "), "0,0 2,0 0,1 1,1", "what was read")
S.eq(table.concat(missed, " "), "1,0", "what was not loaded")
S.eq(table.concat(refused, " "), "2,1", "what the rules refused")
S.eq(state.tiles, 8, "all eight counted")
S.eq(state.unloaded, 1, "one not loaded")
S.eq(state.denied, 1, "one refused")
client = false
SafeHouse = nil
cells["1:0:0"] = square(1, 0, 0)

-- A tile skipped before it is asked for costs no read of the game's, and still counts against the budget.
reads = 0
state = Find.sweep(me, {tiles = Find.rect(0, 0, 4, 3, 0), skip = function(x) return x >= 2 end, visit = function() end})
S.eq(reads, 6, "only the six tiles of x = 0, 1 were asked for")
S.eq(state.tiles, 12, "all twelve counted")

-- Resumable: a few tiles at a time, or until the clock says stop, gives the same answer as all at once.
seen = {}
local step, progress = Find.scan(me, {tiles = Find.rect(0, 0, 4, 3, 0), visit = function(sq) seen[#seen + 1] = sq.x .. "," .. sq.y end})
local calls = 0
while true do
    calls = calls + 1
    local finished = step(5)
    if finished then break end
    S.check(calls < 10, "ends")
end
S.eq(calls, 3, "12 tiles, 5 at a time: 5, 5, 2 and then the end is met in the third call")
S.eq(#seen, 12, "all read")
S.eq(progress.tiles, 12, "and counted as it went")
local again = Find.scan(me, {tiles = Find.rect(0, 0, 4, 3, 0), visit = function() end})
local stop, polled = 0, 0
local over = function() polled = polled + 1; return polled == 4 end
S.check(not again(nil, over), "the clock says stop after the fourth tile: not finished")
S.eq(select(2, again(0)).tiles, 4, "four tiles were read when it stopped")
S.check(again(nil, nil), "and the rest goes on from there")

-- The rooms of a place, nearest first, a room's tiles row by row, the rooms read in full (Places.tiles).
local function room(id, z, x1, y1, x2, y2) return {id = id, z = z, rects = {{x = x1, y = y1, x2 = x2, y2 = y2}}} end
local scope = {rooms = {room("far", 0, 20, 0, 22, 2), room("near", 0, 4, 0, 6, 1), room("up", 1, 0, 0, 1, 1), room("empty", 0, 7, 0, 7, 0)}}
-- (a room is [x, x2) x [y, y2): far is 20..21 x 0..1, near 4..5 x 0, up one tile, empty none)
cells = {}
grid(0, 0, 30, 5, 0)
grid(0, 0, 1, 0, 1)
local order = {}
local nextTile, done = Places.tiles(scope, {[0] = true, [1] = true}, {x = 0, y = 0, z = 0})
-- From (0,0,0): near is 4 tiles away, up is 0 + 12 (a floor), far is 20, the empty room 7 (it has no tiles).
state = Find.sweep(me, {tiles = nextTile, done = done, visit = function(sq, x, y, z, r) order[#order + 1] = r.id .. x .. y end})
S.eq(table.concat(order, " "), "near40 near50 up00 far200 far210 far201 far211",
    "nearest rooms first, a room row by row (near is 2 x 1, up 1 x 1, far 2 x 2)")
S.eq(state.tiles, 7, "seven tiles")
S.check(state.done.near and state.done.up and state.done.far and state.done.empty, "every room read in full, an empty one too")
-- Stopped by the budget in the middle of a room: that room is not read in full, the ones before it are.
nextTile, done = Places.tiles(scope, {[0] = true, [1] = true}, {x = 0, y = 0, z = 0})
state = Find.sweep(me, {tiles = nextTile, done = done, budget = 5, visit = function() end})
S.eq(state.tiles, 5, "five tiles")
S.check(state.truncated, "and the rest left")
S.check(state.done.near and state.done.up and state.done.far == nil, "near and up were read in full, far (two of its four tiles) was not")

-- The tile to stand on nearest the middle of a rectangle, and how much of it is not loaded.
cells = {}
grid(0, 0, 3, 3, 0)
for _, c in pairs(cells) do c.isFree = function() return true end end
-- [0,4) x [0,4): the middle is (1.5, 1.5), so (1,1), (2,1), (1,2) and (2,2) are alike near (0.5 away squared): the first of them wins.
local best, unloaded = Find.waypoint(me, 0, 0, 4, 4, 0)
S.eq(best.x .. "," .. best.y, "1,1", "the tile nearest the middle, the first of equals")
S.eq(unloaded, 0, "all loaded")
cells["1:1:0"].isFree = function() return false end
best = Find.waypoint(me, 0, 0, 4, 4, 0)
S.eq(best.x .. "," .. best.y, "2,1", "one that is not free is passed over")
best = Find.waypoint(me, 0, 0, 4, 4, 0, {accept = function(sq) return sq.x ~= 2 end})
S.eq(best.x .. "," .. best.y, "1,2", "and one the feature will not have")
best = Find.waypoint(me, 0, 0, 4, 4, 0, {only = function(sq) return sq.y == 3 end})
S.eq(best.x .. "," .. best.y, "1,3", "or one outside what it reads")
cells["3:3:0"], cells["0:3:0"] = nil, nil
best, unloaded = Find.waypoint(me, 0, 0, 4, 4, 0)
S.eq(unloaded, 2, "two tiles of the sixteen are not loaded")
best, unloaded = Find.waypoint(me, 0, 0, 4, 4, 0, {unloaded = function(x) return x == 3 end})
S.eq(unloaded, 1, "and the feature says which of them are a loss")
cells = {}
S.eq((Find.waypoint(me, 0, 0, 2, 2, 0)), nil, "nothing loaded, nowhere to stand")

-- ------------------------------------------------------------------ the reach
cells = {}
grid(0, 0, 9, 9, 0)
grid(0, 0, 9, 9, 1)
walls = {}
local here = cells["5:5:0"]
local function stand(x, y, sq)
    local c = {}
    function c:getCurrentSquare() return sq end
    function c:getX() return x end
    function c:getY() return y end
    return c
end
local player = stand(5.5, 5.5, here)
S.check(Find.reach(player, here), "the square under the character")
S.check(Find.reach(player, cells["6:6:0"]) and Find.reach(player, cells["4:5:0"]), "one of the eight round it")
S.check(not Find.reach(player, cells["7:5:0"]), "not two tiles away")
S.check(not Find.reach(player, cells["5:5:1"]), "not on another floor")
S.check(not Find.reach(player, nil), "no square, no reach")
walls["5,5>6,5"] = true
S.check(not Find.reach(player, cells["6:5:0"]), "not through a wall: the square cannot be reached from here")
walls = {}
-- A square that cannot say whether there is a wall in between is taken as open.
local blind = {x = 6, y = 5, z = 0, getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function() return 0 end}
local blindHere = {x = 5, y = 5, z = 0, getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function() return 0 end}
S.check(Find.reach(stand(5.5, 5.5, blindHere), blind), "a square without a wall check is open")
-- The walk-to rule: by where the character stands, within 1.6 of the square's centre (luautils.walkAdj).
-- Standing at the far edge of its tile, a neighbouring square's centre is 1.45 away: within 1.6, not within 1.
local edge = stand(5.05, 5.5, here)
S.check(Find.reach(edge, cells["6:5:0"], {within = 1.6}), "a neighbour 6.5 - 5.05 = 1.45 away: near enough")
S.check(not Find.reach(edge, cells["6:5:0"], {within = 1}), "but not within a tile")
S.check(not Find.reach(stand(5.95, 5.5, here), cells["7:5:0"], {within = 1.6}), "two tiles away is never reached, whatever the distance (native canReachTo)")
S.check(not Find.reach(edge, cells["7:5:0"]), "nor by the loot window's own rule")
-- Not through a wall for a grab (ISGrabItemAction.isValid: the item's square blocked to the character's).
blocked["6,5>5,5"] = true
S.check(Find.reach(player, cells["6:5:0"]) and not Find.reach(player, cells["6:5:0"], {walls = true}), "a wall the grab would refuse")
blocked = {}
-- A goal tile to stand on instead.
S.check(Find.reach(player, cells["8:8:0"], {from = cells["7:7:0"]}), "from another square")
S.check(not Find.reach(player, cells["8:8:0"], {from = cells["6:6:0"]}), "not from two away")
S.check(Find.beside(cells["5:5:0"], cells["6:4:0"]) and not Find.beside(cells["5:5:0"], cells["7:5:0"]) and not Find.beside(cells["5:5:0"], cells["5:5:1"]),
    "beside: one tile apart on a floor")

-- The squares of the loot window's 3 x 3, row by row, the character's own among them, walled ones out.
walls["5,5>4,5"] = true
local around = {}
for _, sq in ipairs(Find.here(player)) do around[#around + 1] = sq.x .. "," .. sq.y end
S.eq(table.concat(around, " "), "4,4 5,4 6,4 5,5 6,5 4,6 5,6 6,6", "(4,5) is behind a wall")
walls = {}
S.eq(#Find.here(stand(5.5, 5.5, nil)), 0, "nobody standing, nothing in reach")

-- Where a container is, and whether it can be reached.
local function box(fields)
    local c = {}
    function c:getSourceGrid() return fields.grid end
    function c:getContainingItem() return fields.holder end
    function c:getOutermostContainer() return fields.outer or self end
    function c:getParent() return fields.parent end
    function c:getVehiclePart() return fields.part end
    return c
end
local onFloor = {getWorldItem = function() return {getSquare = function() return cells["6:5:0"] end} end}
S.eq(Find.squareOf(box({grid = cells["4:4:0"]})), cells["4:4:0"], "a shelf is on its own square")
S.eq(Find.squareOf(box({holder = onFloor})), cells["6:5:0"], "a bag lying on the floor is on its square")
S.eq(Find.squareOf(box({holder = {getWorldItem = function() return nil end}})), nil, "a carried bag is on none")
local car = {getSquareForArea = function() return cells["5:6:0"] end, getSquare = function() return cells["5:6:0"] end,
    canAccessContainer = function(_, index) return index == 2 end}
local part = {getVehicle = function() return car end, getArea = function() return "Trunk" end, getIndex = function() return 2 end}
local trunk = box({part = part})
S.eq(Find.squareOf(trunk), nil, "a car's storage has no square of its own...")
S.eq(Find.squareOf(trunk, function() return car, cells["5:7:0"] end), cells["5:7:0"], "...unless the feature's rule says where")
local dead = {kind = "IsoDeadBody", getSquare = function() return cells["4:6:0"] end, isAnimal = function() return false end,
    isFakeDead = function() return false end, getReanimateTime = function() return -1 end}
local pockets = box({parent = dead})
S.eq(Find.bodyOf(pockets), dead, "a body's pockets belong to it")
S.eq(Find.squareOf(pockets, function() end), cells["4:6:0"], "and are where it lies")
S.eq(Find.partOf(trunk), part, "a car's storage belongs to its part")
S.check(Find.access(player, trunk), "a car's storage: the game's own answer (canAccessContainer) from a square on this floor")
car.canAccessContainer = function() return false end
S.check(not Find.access(player, trunk), "and no when the game says no")
car.canAccessContainer = function() return true end
S.check(not Find.accessPart(stand(5.5, 5.5, cells["5:5:1"]), part), "not from another floor")
client = true
SafeHouse = {isSafehouseAllowInteract = function() return false end, isSafehouseAllowLoot = function() return false end}
S.check(not Find.accessPart(player, part), "not in a safehouse that is not the character's")
SafeHouse = nil
client = false
-- A server that lets everyone loot but only members interact: an open trunk in another's safehouse is for the loot rule.
client = true
SafeHouse = {isSafehouseAllowInteract = function() return false end, isSafehouseAllowLoot = function() return true end}
S.check(not Find.accessPart(player, part), "taking needs interact too")
S.check(Find.accessPart(player, part, nil, "loot"), "the loot rule alone lets Logistics use it")
S.check(Find.access(player, trunk, {mode = "loot"}), "through access too")
SafeHouse = nil
client = false
S.check(Find.access(player, pockets, {reach = true}), "a body's pockets while it lies there")
dead.getReanimateTime = function() return 3 end
S.check(not Find.access(player, pockets, {reach = true}), "not once it is about to get up")
dead.getReanimateTime = function() return -1 end
S.check(Find.access(player, box({grid = cells["6:5:0"]})) and not Find.access(player, box({grid = cells["8:5:0"]})), "anything else by its square")
S.check(not Find.access(player, box({grid = cells["6:5:0"]}), {reach = false}), "a feature that has judged the square says so")

-- ------------------------------------------------------------------ what lies on a square, and the squares round a character
local function items(...) local held = {...}; return {size = function() return #held end, get = function(_, i) return held[i + 1] end} end
local sq = cells["5:5:0"]
local pocketItem, loose, packed = {name = "pocket"}, {name = "loose"}, {name = "packed"}
local pocketsC = {getItems = function() return items(pocketItem) end, isLockedToCharacter = function() return false end}
local bag = {name = "bag", getCategory = function() return "Container" end}
bag.inv = {getItems = function() return items(packed) end, isLockedToCharacter = function() return false end}
function bag:getInventory() return self.inv end
local corpse = {kind = "IsoDeadBody", isAnimal = function() return false end, isFakeDead = function() return false end,
    getReanimateTime = function() return -1 end, getContainer = function() return pocketsC end}
sq.getObjects = function() return items() end
sq.getMovingObjects = function() return items() end
sq.getStaticMovingObjects = function() return items(corpse) end
sq.getWorldObjects = function() return items({getItem = function() return bag end}, {getItem = function() return loose end}) end
local lyingOrder = {}
Find.lying(me, sq, function(item, container, world, holder, body)
    lyingOrder[#lyingOrder + 1] = item.name .. (container and "/c" or "") .. (world and "/w" or "") .. (holder and "/h" or "") .. (body and "/b" or "")
end)
S.eq(table.concat(lyingOrder, " "), "pocket/c/b bag/w packed/c/h loose/w", "a body's pockets, the bag, what is in it, the loose item")

local roofed = {}
for _, c in pairs(cells) do c.getBuilding = function() return nil end end
cells["5:5:0"].getBuilding = function() return roofed end
cells["5:4:0"].getBuilding = function() return roofed end
cells["6:5:0"].getBuilding = function() return roofed end
local seenAround = {}
Find.around(stand(5.5, 5.5, cells["5:5:0"]), 1, function(s, dx, dy) seenAround[#seenAround + 1] = s.x .. "," .. s.y .. "(" .. dx .. "," .. dy .. ")" end)
S.eq(table.concat(seenAround, " "), "5,4(0,-1) 5,5(0,0) 6,5(1,0)", "radius 1: the squares of the circle in the character's own building, columns first")
seenAround = {}
Find.around(stand(5.5, 5.5, cells["5:5:0"]), 1, function(s) seenAround[#seenAround + 1] = s.x .. "," .. s.y end, true)
S.eq(table.concat(seenAround, " "), "4,5 5,4 5,5 5,6 6,5", "with the open air too, the whole circle: (4,5) and (5,6) are open air, (5,4) and (6,5) roofed like (5,5)")

-- ------------------------------------------------------------------ the loot window's list
local refreshes, listed = 0, {"a"}
local page = {refreshBackpacks = function() refreshes = refreshes + 1 end}
getPlayerLoot = function() return page end
getPlayerInventory = function() return {} end
local clock = 1000
getTimestampMs = function() return clock end
ISInventoryPaneContextMenu = {getContainers = function() return listed end}
local walker = {getPlayerNum = function() return 0 end, getCurrentSquare = function() return cells["5:5:0"] end}
S.eq(Find.pane(walker), listed, "the game's own list, with no rebuild asked")
S.eq(refreshes, 0, "looking needs none")
Find.pane(walker, {refresh = "stale"})
S.eq(refreshes, 1, "the first look rebuilds it")
clock = clock + 29999
Find.pane(walker, {refresh = "stale"})
S.eq(refreshes, 1, "not again within 30 s on the same square")
clock = clock + 1
Find.pane(walker, {refresh = "stale"})
S.eq(refreshes, 2, "at 30 s")
Find.pane(walker, {refresh = "arriving"})
S.eq(refreshes, 2, "arriving: not within a second")
clock = clock + 1000
Find.pane(walker, {refresh = "arriving"})
S.eq(refreshes, 3, "at a second")
walker.getCurrentSquare = function() return cells["6:5:0"] end
Find.pane(walker, {refresh = "stale"})
S.eq(refreshes, 4, "a new square rebuilds it at once")
getPlayerLoot = function() return nil end
S.eq(Find.pane(walker, {refresh = "stale"}), nil, "without the window there is nothing to rebuild or list")
-- Only the floor: a read that asks for no containers never opens a body or a bag lying there.
local touched = false
local pocketsBody = {kind = "IsoDeadBody", isAnimal = function() return false end, isFakeDead = function() return false end,
    getReanimateTime = function() return -1 end, getContainer = function() touched = true end}
sq.getStaticMovingObjects = function() return items(pocketsBody) end
local bagTouched = false
local lyingBag = {getCategory = function() return "Container" end, getInventory = function() bagTouched = true end}
sq.getWorldObjects = function() return items({getItem = function() return lyingBag end}) end
local floorSeen = 0
Find.square(me, sq, {loot = true, objects = false, vehicles = function() return nil end, floor = function() floorSeen = floorSeen + 1 end})
S.check(floorSeen == 1 and not touched and not bagTouched, "the items lying there are told, no body or bag is opened")
S.pass("items/find-scan")
