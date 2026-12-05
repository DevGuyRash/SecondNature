package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
-- Places: the home place, floors, exploration and what a search costs, over a several-floor
-- building double with rooms, doors and stairs. Expected values come from the game's own rules
-- (rooms are RoomDef rectangles; a door is a way through unless barricaded or sealed; stairs
-- are HasStairs* squares whose flight lands beyond its top; ladders are never routes), from the
-- facts measured in a multiplayer client (a world container arrives explored, with its contents)
-- and from arithmetic done here by hand, never from Second Nature's own code.
package.loaded["SecondNature/Autopilot/Consumables"] = {inspect = function(_, item)
    return {food = item.food == true, water = item.water == true}
end}
package.loaded["SecondNature/Autopilot/Supplies"] = {scoutProbe=function()
    return function(entry) return entry.item ~= nil end
end,literatureInfo = function(_, item)
    if not item.book then return false end
    return "unread"
end}
package.loaded["SecondNature/Autopilot/Fluids"] = {inspect = function() return {} end}
local now, client = 1000, false
function isClient() return client end
function getTimestampMs() return now end
function instanceof(object, kind) return object and object.kind == kind end
SafeHouse = {isSafehouseAllowInteract=function() return true end, isSafehouseAllowLoot=function() return true end}
Fluid = {Water="water"}
local function forbidden() error("Discovery must not request, explore or generate contents") end
requestItemsForContainer=forbidden
sendClientCommand=forbidden
ItemPicker={fillContainer=forbidden}

local World = loadTest and loadTest("place_world.lua") or assert(loadfile("tests/place_world.lua"))()
local list, square, rect, record, room = World.list, World.square, World.rect, World.record, World.room
local edge, stairs, yard, item, container, furniture = World.edge, World.stairs, World.yard, World.item, World.container, World.furniture
local player = World.player
local W, H
local function newWorld() World.newWorld(); W = World.world() end
local function house() World.house(); W, H = World.world(), World.houseData(); return H end
local Nearby = require "SecondNature/Autopilot/Nearby"
local Places = require "SecondNature/Core/World/Places"
local Explore = require "SecondNature/Autopilot/Explore"
local ScoutMemory = require "SecondNature/Autopilot/ScoutMemory"
local function find(p, kind, rejected, memory, radius)
    Nearby.invalidate(p)
    return Nearby.find(p, kind, p:getSquare(), radius or 10, rejected, nil, nil, memory)
end
local function ids(scope)
    local names = {}
    for _, r in ipairs(scope.rooms) do names[#names+1] = r.id end
    table.sort(names)
    return table.concat(names, ",")
end

-- ----------------------------------------------------------------- 1. the home place
house()
local up = player(1, 1, 1)
local scope = Places.scope(up.sq, {mode="building"})
assert(scope, "a survivor inside a room has a place")
assert(ids(scope) == "bathroom@1,bedroom@1,cellar@-1,hall@0,kitchen@0,landing@1,pantry@0",
    "rooms joined by doors, openings and stairs, a basement record included; the ladder-only attic is not: "..ids(scope))
assert(table.concat(scope.floors, ",") == "-1,0,1", "stair-connected floors only: "..table.concat(scope.floors, ","))
assert(not scope.byId["attic@2"], "ladders, sheet ropes and windows are never routes")
assert(Places.scope(player(1, 1, 0).sq, {mode="building"}).key == scope.key, "one place, whichever room one starts in")
assert(not Places.scope(square(11, 1, 0), {mode="building"}), "the yard outside is no place: outdoors the radius applies")
local floorOnly = Places.scope(up.sq, {mode="floor"})
assert(ids(floorOnly) == "bathroom@1,bedroom@1,landing@1", "this floor: "..ids(floorOnly))
local roomOnly = Places.scope(up.sq, {mode="room"})
assert(ids(roomOnly) == "bedroom@1", "this room: "..ids(roomOnly))
assert(table.concat(Places.scope(up.sq, {mode="building", up=0, down=0}).floors, ",") == "1", "caps of none up or down")
assert(table.concat(Places.scope(up.sq, {mode="building", down=1}).floors, ",") == "0,1", "one floor down, unlimited up")
assert(table.concat(Places.scope(player(1, 1, 0).sq, {mode="building", up=0}).floors, ",") == "-1,0", "no floor up from the ground floor")
assert(Places.scope(up.sq, {mode="building", down=1}).key ~= scope.key, "the cache key includes the floor set")
assert(Places.together(up.sq, square(8, 8, 0)) and not Places.together(up.sq, square(11, 1, 0)))
print("PASS the home place: rooms joined by doors, openings and stairs, caps and narrower scopes, ladder-only attic excluded")

-- A locked inside door is a wall, as the plan says (the game would open it from inside; the plan still says wall): the
-- pantry with another way in is still in the place, and with every door locked it is kept out and reported.
house()
edge("locked", 4, 2, 5, 2, 0)
assert(Places.scope(player(1, 1, 1).sq, {mode="building"}).byId["pantry@0"], "the kitchen door still leads in")
house()
edge("locked", 4, 2, 5, 2, 0)
edge("locked", 7, 4, 7, 5, 0)
local lockedIn = Places.scope(player(1, 1, 1).sq, {mode="building"})
assert(not lockedIn.byId["pantry@0"] and lockedIn.byId["kitchen@0"], "every door locked is a wall")
print("PASS a locked inside door is a wall, as the plan says")
for _, sealedKind in ipairs({"barricaded", "forced"}) do
    house()
    edge(sealedKind, 4, 2, 5, 2, 0)
    local p = player(1, 1, 1)
    assert(Places.scope(p.sq, {mode="building"}).byId["pantry@0"], "the hall door still leads in: "..sealedKind)
    house()
    edge(sealedKind, 4, 2, 5, 2, 0)
    edge(sealedKind, 7, 4, 7, 5, 0)
    local sealed = Places.scope(player(1, 1, 1).sq, {mode="building"})
    assert(not sealed.byId["pantry@0"] and sealed.byId["kitchen@0"], "every door sealed is a wall: "..sealedKind)
    local walled = sealed.place.walled
    assert(#walled == 1 and walled[1].id == "pantry@0" and walled[1].reason:find("barricaded or sealed"),
        "the room kept out is reported with why")
end
print("PASS a barricaded or forceLocked inside door is a wall, and the room behind it is reported")

-- Two shops in one building record with no inside door are two places; with one, a single place.
do
    newWorld()
    local rec = record(0, 0, 10, 5)
    local gun = room(rec, "gunstore", 0, 0, 5, 5, 0)
    local camp = room(rec, "campstore", 5, 0, 5, 5, 0)
    local a = Places.scope(square(1, 1, 0), {mode="building"})
    local b = Places.scope(square(6, 1, 0), {mode="building"})
    assert(ids(a) == "gunstore@0" and ids(b) == "campstore@0" and a.key ~= b.key,
        "one record, no inside door: two places ("..ids(a).." / "..ids(b)..")")
    Places.forget()
    edge("door", 4, 2, 5, 2, 0)
    local joined = Places.scope(square(1, 1, 0), {mode="building"})
    assert(ids(joined) == "campstore@0,gunstore@0", "an inside door joins them: "..ids(joined))
    assert(Places.scope(square(6, 1, 0), {mode="building"}).key == joined.key)
    Places.forget()
    edge("window", 4, 2, 5, 2, 0)
    assert(ids(Places.scope(square(1, 1, 0), {mode="building"})) == "gunstore@0", "a window is not a route")
end
print("PASS two shops sharing a building record but no inside door are two places; an inside door makes one")

-- ----------------------------------------------------------- 2. searching the place
-- Food only in the pantry, one floor down from the survivor: a trip downstairs.
do
    house()
    local p = player(1, 1, 1)
    local target = find(p, "food")
    assert(target and target.container == H.pantryShelf and target.square:getZ() == 0 and not target.unknown,
        "food in a floor-0 pantry is found from floor 1")
    -- Hand-worked ranking, in tiles. The survivor is at (1,1); a floor costs 12.
    -- Books on the same floor 8 tiles away (8^2 = 64) beat books directly below (0 + 12 = 12; 144).
    local near = furniture(9, 1, 1, {item({book=true})})
    local below = furniture(1, 1, 0, {item({book=true})})
    assert(find(p, "literature").container == near, "same floor 8 tiles away beats directly below (64 < 144)")
    near.items = {}
    Nearby.invalidate(p)
    assert(find(p, "literature").container == below, "books directly beneath the survivor are found")
    local far = furniture(9, 9, 1, {item({book=true})})
    -- 8 tiles right and 8 down is 11.3 tiles (128 < 144): still the same floor; at the corner (9,9) of
    -- a floor-1 room further than 12 tiles the floor below wins.
    assert(find(p, "literature").container == far, "11.3 tiles on the same floor still beats a floor down (128 < 144)")
    local farther = furniture(12 + 1, 1, 1, {item({book=true})}) -- outside the place: never in scope
    assert(find(p, "literature").container == far)
end
print("PASS food in a pantry one floor down and books directly beneath are found, ranked with 12 tiles a floor")

-- A basement, and an attic that only a ladder reaches.
do
    house()
    furniture(5, 5, -1, {item({food=true})})
    local p = player(1, 1, 0)
    H.pantryShelf.items = {}
    local target = find(p, "food")
    assert(target and target.square:getZ() == -1, "a basement's food is found from the ground floor")
    local seen = Nearby.scan(p, p:getSquare(), 10)
    for _, entry in ipairs(seen.food) do assert(entry.square:getZ() ~= 2, "the ladder-only attic is never scanned") end
    local atticOnly = player(1, 1, 1)
    furniture(5, 5, -1, {}).items = {}
    Nearby.invalidate(atticOnly)
    local c, o = furniture(5, 5, -1, {})
    for _, other in ipairs(W.cells["5:5:-1"].objects) do other.containers[1].items = {} end
    Nearby.invalidate(p)
    assert(not find(p, "food"), "food in an attic only a ladder reaches is never a target")
    for _, section in ipairs(Places.sections(Places.scope(p:getSquare(), {mode="building"}))) do
        assert(section.z ~= 2, "and its rooms are never walked to")
    end
end
print("PASS a basement is searched; a ladder-only attic is never targeted or explored")

-- Nearby buildings are not searched; the outdoor survivor keeps today's disc on its own floor.
do
    house()
    local other = record(12, 0, 5, 5)
    room(other, "garage", 12, 0, 5, 5, 0)
    furniture(12, 1, 0, {item({food=true})})       -- two tiles from the house wall
    H.pantryShelf.items = {}
    local p = player(8, 8, 0)
    assert(not find(p, "food"), "the building next door is not part of this place")
    local outside = player(11, 7, 0)
    local t = find(outside, "food")
    assert(t and t.square:getX() == 12, "outdoors the radius disc is as it was, on the current floor")
    furniture(1, 1, 1, {item({food=true})})
    Nearby.invalidate(outside)
    local scanned = Nearby.scan(outside, outside:getSquare(), 10)
    for _, entry in ipairs(scanned.food) do assert(entry.square:getZ() == 0, "outdoors only the current floor") end
end
print("PASS nearby buildings are not searched from indoors; outdoors is the current floor's disc")

-- ------------------------------------------------- 3. empty versus unknown
do
    house()
    client = true
    local p = player(1, 1, 1)
    H.pantryShelf.items = {}
    local cabinet = H.bathCabinet            -- explored, empty: empty
    assert(not find(p, "food"), "an explored container with no items is empty on a client")
    assert(#Nearby.scan(p, p:getSquare(), 10).unknownTargets == 0)
    -- An unexplored one is unknown, and goes on being unknown until the game's request has run.
    cabinet.explored = false
    Nearby.invalidate(p)
    local unknown = find(p, "food")
    assert(unknown and unknown.unknown and unknown.container == cabinet)
    -- The request runs through the game's loot path (not here); it marks the container explored at
    -- once. Looked at after the bounded wait with nothing in it: empty.
    cabinet.explored = true
    Nearby.invalidate(p)
    assert(not find(p, "food"), "after the request and the wait it is empty, not unknown again")
    local memory = {}
    local key = Nearby.scan(p, p:getSquare(), 10).emptyTargets[1].key
    assert(ScoutMemory.lookedEmpty(memory, key, cabinet, now))
    assert(ScoutMemory.verdict(memory, key, cabinet, now) == "looked")
    assert(not find(p, "food", nil, memory), "a container remembered as empty is not picked again")
    now = now + 9 * 60 * 1000
    Nearby.invalidate(p)
    assert(not find(p, "food", nil, memory), "not before its recheck time")
    now = now + 2 * 60 * 1000
    Nearby.invalidate(p)
    local again = find(p, "food", nil, memory)
    assert(again and again.recheck and again.unknown and again.container == cabinet, "one later look is due after ten minutes")
    ScoutMemory.lookedEmpty(memory, key, cabinet, now)
    assert(ScoutMemory.verdict(memory, key, cabinet, now) == "empty")
    now = now + 3 * 60 * 60 * 1000
    Nearby.invalidate(p)
    assert(not find(p, "food", nil, memory), "the second empty look stands: never a target again")
    -- Anything in it, a different container, or another sprite ends the verdict.
    cabinet.items = {item({food=true})}
    assert(ScoutMemory.verdict(memory, key, cabinet, now) == nil, "items in it end the verdict")
    ScoutMemory.lookedEmpty(memory, key, cabinet, now)
    assert(ScoutMemory.verdict(memory, key, container({}), now) == nil, "another container object (a reload) is not the same one")
    client = false
end
print("PASS explored empty is empty and remembered; unexplored is requested then decided; one later recheck; changes end it")

-- -------------------------------------------------------- 4. the walk through the rooms
do
    house()
    -- A wing of the house whose ground has not loaded: a second pantry room east of the hall.
    local wing = room(H.rec, "storeroom", 5, 10, 8, 8, 0, true)
    edge("door", 7, 9, 7, 10, 0)
    H.pantryShelf.items = {}
    local p = player(1, 1, 0)
    Places.forget()
    local t = find(p, "food")
    -- Nothing known in the place has food, and its ground east of the hall is not loaded yet, so the
    -- walk heads for a loaded tile of the place nearest to it: a frontier hop.
    assert(t and t.unknown and t.explore and t.explore.hop and t.explore.section.room.id == "storeroom@0",
        "the walk goes to the unloaded storeroom first")
    local hop = t.explore.square
    assert(hop:getZ() == 0 and Places.contains(Places.scope(p:getSquare(), {mode="building"}), hop),
        "the hop is a loaded tile of the place's own rooms")
    -- Nothing loaded became of it yet: the same hop is not chosen twice.
    local progress = Explore.progress({}, Places.scope(p:getSquare(), {mode="building"}))
    assert(progress.legs == 0)
    -- Arrive; the ground loads (its tiles appear).
    local memory = {}
    local first = find(p, "food", nil, memory)
    local sc = Places.scope(p:getSquare(), {mode="building"})
    Explore.arrived(Explore.progress(memory, sc), first.explore)
    for y = 10, 17 do for x = 5, 12 do square(x, y, 0).def = wing end end
    Nearby.invalidate(p)
    local after = find(p, "food", nil, memory)
    -- Every section of the storeroom is now loaded (the scan has seen them): nothing is left to walk to, and
    -- the loaded rooms are drained before anything else.
    assert(not after, "once the ground is loaded and has no food there is nothing left to walk to")
    local summary = Explore.summary(sc, Explore.progress(memory, sc))
    assert(summary.sections > 0 and summary.visited == summary.sections,
        "every section was looked at: "..summary.visited.."/"..summary.sections)
end
print("PASS nothing known: the walk goes to unloaded ground by a frontier hop through the place's own rooms, then ends")

-- Nearest first with 12 tiles a floor; one floor per hop; a reason for every room not reached.
do
    house()
    -- The place is read with the cellar loaded; then its ground streams out (the player moved away from it), the floor over it
    -- staying loaded. A missing basement tile under loaded ground would be earth, not out of sight (IsoChunk loads every level
    -- of its chunk at once), so this is only possible once the place is already known, as it is here.
    local p = player(1, 1, 1)
    assert(Places.scope(p.sq, {mode="building"}).byId["cellar@-1"], "the cellar is part of the place while it is loaded")
    for y = 0, 9 do for x = 0, 9 do W.cells[x..":"..y..":-1"] = nil end end -- the cellar's ground is not loaded
    H.pantryShelf.items = {}
    local memory = {}
    local t = find(p, "food", nil, memory)
    -- The cellar is two floors from floor 1 (24 tiles); from the survivor's own floor it needs a hop onto floor 0
    -- (one floor per hop): the frontier tile is on floor 0 (or 1), never on the cellar's own floor.
    assert(t and t.explore and t.explore.hop and t.explore.section.z == -1 and t.explore.square:getZ() == 0,
        "one floor per hop: toward the cellar by a tile on the floor between")
    -- A path failure to that hop is a rejection by key; the next best tile is chosen, then the section is given up on.
    local rejected = {}
    local failures = 0
    for _ = 1, 80 do
        local next = find(p, "food", rejected, memory)
        if not next then break end
        require("SecondNature/Autopilot/SurvivalRoute").reject(rejected, next, "food", now)
        failures = failures + 1
    end
    local sc = Places.scope(p:getSquare(), {mode="building"})
    local summary = Explore.summary(sc, Explore.progress(memory, sc))
    assert(failures >= 1 and failures < 80 and not find(p, "food", rejected, memory), "rejections end the walk to it: "..failures)
    local cellar
    for _, r in ipairs(summary.unreached) do if r.id == "cellar@-1" then cellar = r end end
    assert(cellar and cellar.reason ~= "", "a room that could not be reached has a recorded reason")
    local text = {}
    for _, r in ipairs(summary.unreached) do text[#text+1] = r.id..": "..r.reason end
    print("unreached: "..table.concat(text, " | "))
end
print("PASS the walk takes one floor per hop and records why a room could not be reached")
-- Known stock first, then an unopened container, and the walk through the rooms only when neither is left.
do
    house()
    H.pantryShelf.items = {}
    local unexplored = furniture(2, 2, 1, {}, false)
    local p = player(1, 1, 1)
    local t = find(p, "food")
    assert(t.container == unexplored and t.unknown and not t.explore, "an unopened container beats the walk")
    H.pantryShelf.items = {item({food=true})}
    Nearby.invalidate(p)
    assert(find(p, "food").container == H.pantryShelf, "known stock comes before an unopened container")
end
print("PASS known stock, then unopened containers, then the walk")

-- ------------------------------------------------------------ 5. what a scan costs
local function tower(floors)
    newWorld()
    local rec = record(0, 0, 48, 32)
    local made = {}
    for z = 0, floors - 1 do
        for j = 0, 3 do for i = 0, 5 do
            local r = room(rec, "r"..i..j, i * 8, j * 8, 8, 8, z)
            made[#made+1] = r
            -- a door to the room to the east and to the room to the south
            if i < 5 then edge("door", i * 8 + 7, j * 8 + 3, i * 8 + 8, j * 8 + 3, z) end
            if j < 3 then edge("door", i * 8 + 3, j * 8 + 7, i * 8 + 3, j * 8 + 8, z) end
        end end
        if z < floors - 1 then stairs(3, 6, z) end
    end
    return made
end
do
    tower(10)
    local p = player(3, 3, 5)
    local before = W.reads
    local started = os and os.clock and os.clock()
    local first = Nearby.scan(p, p:getSquare(), 10)
    local reads = W.reads - before
    local cost = started and (os.clock() - started) or nil
    assert(first.scope and #first.scope.floors == 10 and #first.scope.rooms == 240, "a ten-floor tower is one place")
    assert(not first.truncated, "ten floors of 1536 tiles are within the budget")
    -- The origin's floor (1536) plus nine other floors (13824), plus the radius disc outdoors (every
    -- tile of it is in a room here, so none): never more than the two budgets together.
    assert(reads <= 8000 + 16000 + 400, "bounded: "..reads.." tile reads")
    local again = W.reads
    now = now + 3000
    Nearby.scan(p, p:getSquare(), 10)
    local reread = W.reads - again
    assert(reread < 2000, "the other floors are kept ten seconds; only this floor is read again: "..reread)
    now = now + 10000
    again = W.reads
    Nearby.scan(p, p:getSquare(), 10)
    assert(W.reads - again > 10000, "after ten seconds the other floors are read again")
    print(string.format("scan of a 10-floor tower: %d tile reads first, %d for the next scan%s", reads, reread,
        cost and string.format(" (%.1f ms of plain Lua here)", cost * 1000) or ""))
    tower(14)
    for z = 0, 13 do furniture(3, 3, z, {item({food=true})}) end
    furniture(44, 28, 0, {item({food=true})}) -- the farthest corner of the farthest floor
    local big = player(3, 3, 7)
    before = W.reads
    Places.scope(big:getSquare(), {mode="building"})
    local graphReads = W.reads - before
    -- Reading how 336 rooms join (their shared edges and the stairs between floors) is a one-off per
    -- twenty seconds and far smaller than the tiles themselves.
    assert(graphReads < 12000, "the graph of a 14-floor tower costs a bounded number of reads: "..graphReads)
    before = W.reads
    local huge = Nearby.scan(big, big:getSquare(), 10)
    assert(huge.truncated and W.reads - before <= 8000 + 16000 + 400,
        "a building too big for the budget is read from where the survivor is outward, never past it: "..(W.reads - before))
    -- Read outward from the survivor's floor (7): the floors next to it are in, the farthest are what is left out.
    local seenFloors = {}
    for _, entry in ipairs(huge.food) do seenFloors[entry.square:getZ()] = true end
    assert(seenFloors[7] and seenFloors[6] and seenFloors[8] and seenFloors[2] and seenFloors[12],
        "the survivor's floor and the floors near it are read")
    local corner = false
    for _, entry in ipairs(huge.food) do if entry.square:getX() == 44 then corner = true end end
    assert(not corner, "rooms ranked by distance plus 12 a floor: the farthest corner of the farthest floor is what the budget leaves out")
    print(string.format("14-floor tower: graph %d reads, scan %d reads, truncated=%s", graphReads, W.reads - before, tostring(huge.truncated)))
end
print("PASS a scan of a large building is bounded, and its other floors are kept for ten seconds")

-- ------------------------------------------------------ review findings 5, 7, 8
-- 8. "This room" follows every wall-free opening, whatever the rooms are called: in the house the
-- kitchen is open to the hall along x = 4|5, y = 5..9 (no wall at all), so standing in the hall the room is both.
do
    house()
    local roomScope = Places.scope(player(8, 8, 0).sq, {mode="room"})
    assert(ids(roomScope) == "hall@0,kitchen@0", "rooms open to this one, by whatever name: "..ids(roomScope))
    assert(ids(Places.scope(player(1, 1, 1).sq, {mode="room"})) == "bedroom@1", "a door is not an opening")
end
print("PASS this room follows wall-free openings between rooms of different names")

-- 5. A door cleared on another floor changes the route evidence, so what lay behind it is tried again.
do
    house()
    local door = {kind="IsoDoor", open=false}
    function door:IsOpen() return self.open end
    function door:isBarricaded() return false end
    function door:isLocked() return false end
    function door:getContainerCount() return 0 end
    function door:getMasterObject() return self end
    function door:hasWater() return false end
    local s = square(3, 3, 0)
    door.square = s
    function door:getSquare() return self.square end
    s.objects[#s.objects+1] = door
    local p = player(1, 1, 1)
    now = 5000
    local before = Nearby.scan(p, p:getSquare(), 10, true).routeLayout
    door.open = true
    now = now + 11000
    local after = Nearby.scan(p, p:getSquare(), 10).routeLayout
    assert(before ~= after, "a door opened one floor down is part of the navigation evidence once the ten seconds are up")
end
print("PASS navigation evidence includes the other floors of the place")

-- 7. A tile cap hides stock; exploration must read what the cap left out, not call it visited.
do
    tower(14)
    local book = furniture(44, 28, 0, {item({book=true})})   -- the farthest corner of the farthest floor
    local p = player(3, 3, 7)
    local memory = {}
    local found
    for _ = 1, 8 do
        found = find(p, "literature", nil, memory)
        if found then break end
    end
    assert(Nearby.scan(p, p:getSquare(), 10, true).truncated, "the cap did skip it")
    assert(found and found.container == book, "the book beyond the scan cap is found by the walk")
    -- The snapshot expires; its section stays visited for half an hour, and the book is still found.
    now = now + 11000
    local again = find(p, "literature", nil, memory)
    assert(again and again.container == book, "a fresh snapshot still sees the book the walk read past the cap")
end
-- The rooms read in full on the survivor's own floor are reported, so exploration does not read them again.
do
    house()
    local p = player(1, 1, 1)
    local snap = Nearby.scan(p, p:getSquare(), 10, true)
    local own = 0
    for _, room in ipairs(Places.scope(p:getSquare(), {mode="building"}).rooms) do
        if room.z == 1 and snap.scannedRooms and snap.scannedRooms[room.id] then own = own + 1 end
    end
    assert(own > 0, "rooms read on the survivor's own floor are in scannedRooms")
end
print("PASS stock beyond the scan cap is found by exploration, which reads the sections it skipped")
