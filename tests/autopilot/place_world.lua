-- A several-floor building double for the place tests: rooms are RoomDef rectangles on a floor, an edge
-- between two rooms is a wall unless set to a door, a locked, barricaded or forceLocked door, a window or an opening,
-- and a flight of stairs is three HasStairs squares that land beyond their top on the floor above.
local M = {}
local function list(values)
    return {size=function() return #values end, get=function(_, i) return values[i+1] end,
        contains=function(_, v) for _, x in ipairs(values) do if x == v then return true end end return false end}
end
ArrayList = {new=function()
    local l = {values={}}
    function l:clear() self.values = {} end
    function l:add(v) self.values[#self.values+1] = v end
    function l:size() return #self.values end
    function l:get(i) return self.values[i+1] end
    return l
end}

-- ------------------------------------------------------------------ the world double
local W
local function ekey(a, b) return a.x..":"..a.y..":"..a.z.."|"..b.x..":"..b.y..":"..b.z end
local function newWorld()
    W = {cells={}, records={}, edges={}, reads=0, doorObjs={}}
    local grid = {}
    function grid:getBuildingsIntersecting(x, y, w, h, out)
        for _, r in ipairs(W.records) do
            if r.x < x + w and x < r.x + r.w and r.y < y + h and y < r.y + r.h then out:add(r) end
        end
    end
    function getWorld() return {getMetaGrid=function() return grid end} end
    function getCell() return {getGridSquare=function(_, x, y, z) W.reads = W.reads + 1; return W.cells[x..":"..y..":"..z] end} end
    require("SecondNature/Core/World/Places").forget()
end
local function square(x, y, z)
    local key = x..":"..y..":"..z
    if W.cells[key] then return W.cells[key] end
    local s = {x=x, y=y, z=z, objects={}, world={}}
    function s:getX() return self.x end
    function s:getY() return self.y end
    function s:getZ() return self.z end
    function s:getObjects() return list(self.objects) end
    function s:getWorldObjects() return list(self.world) end
    function s:canReachTo(other) return self.z == other:getZ() and math.abs(self.x-other:getX()) <= 1 and math.abs(self.y-other:getY()) <= 1 end
    function s:getRoom()
        if not self.def then return nil end
        return {getRoomDef=function() return self.def end}
    end
    local function kind(from, to)
        local k = W.edges[ekey(from, to)]
        if k then return k end
        if from.def ~= to.def then return "wall" end
        return "open"
    end
    local doors = {door=true, locked=true, barricaded=true, forced=true}
    function s:isDoorTo(to) return doors[kind(self, to)] == true end
    function s:isWallTo(to) return kind(self, to) == "wall" end
    function s:isWindowTo(to) return kind(self, to) == "window" end
    -- A door is one object with a state, whichever side it is asked from: it stays open until something shuts it.
    function s:getDoorTo(to)
        local k = kind(self, to)
        if not doors[k] then return nil end
        local a, b = ekey(self, to), ekey(to, self)
        local id = a < b and a or b
        W.doorObjs = W.doorObjs or {}
        local door = W.doorObjs[id]
        if not door then
            -- forced: a door whose sprite carries forceLocked (the game never opens it from inside).
            door = {open = false, kind = k,
                isLocked = function() return k == "locked" or k == "forced" end, isLockedByKey = function() return k == "locked" end,
                isBarricaded = function() return k == "barricaded" end,
                getProperties = function() return {has = function(_, name) return k == "forced" and name == "forceLocked" end} end}
            function door:IsOpen() return self.open end
            function door:ToggleDoor() self.open = not self.open end
            W.doorObjs[id] = door
        end
        return door
    end
    function s:HasStairs() return self.stair == true end
    function s:HasStairsNorth() return self.stair == true and self.north == true end
    function s:HasStairsWest() return false end
    W.cells[key] = s
    return s
end
local function rect(x, y, w, h)
    return {getX=function() return x end, getY=function() return y end, getW=function() return w end, getH=function() return h end}
end
local function record(x, y, w, h)
    local r = {x=x, y=y, w=w, h=h, rooms={}}
    function r:getRooms() return list(self.rooms) end
    function r:getX() return self.x end
    function r:getY() return self.y end
    function r:getW() return self.w end
    function r:getH() return self.h end
    W.records[#W.records+1] = r
    return r
end
-- A room: a rectangle on one floor of a record. Its tiles are loaded unless `unloaded`.
local function room(rec, name, x, y, w, h, z, unloaded)
    local def = {name=name, z=z, id=name.."@"..z, building=rec, rect=rect(x, y, w, h)}
    function def:getRects() return list({self.rect}) end
    function def:getZ() return self.z end
    function def:getName() return self.name end
    function def:getIDString() return self.id end
    function def:getID() return self.id end
    function def:getArea() return w * h end
    function def:getBuilding() return self.building end
    rec.rooms[#rec.rooms+1] = def
    def.x, def.y, def.w, def.h = x, y, w, h
    if not unloaded then
        for yy = y, y + h - 1 do for xx = x, x + w - 1 do square(xx, yy, z).def = def end end
    end
    return def
end
local function edge(kind, ax, ay, bx, by, z)
    local a, b = {x=ax, y=ay, z=z}, {x=bx, y=by, z=z}
    W.edges[ekey(a, b)] = kind
    W.edges[ekey(b, a)] = kind
    W.doorObjs = {}       -- a changed edge is a different door
end
-- A flight of three squares climbing north from (x, y) on floor z; it lands at (x, y-3, z+1).
local function stairs(x, y, z)
    for i = 0, 2 do local s = square(x, y - i, z); s.stair, s.north = true, true end
end
local function yard(x1, y1, x2, y2, z)
    for y = y1, y2 do for x = x1, x2 do square(x, y, z) end end
end

local function item(props) props = props or {}; function props:isSealed() return false end; return props end
local function container(items, explored)
    local c = {items=items or {}, explored=explored ~= false}
    function c:getItems() return list(self.items) end
    function c:isExplored() return self.explored end
    return c
end
local function furniture(x, y, z, items, explored)
    local s = square(x, y, z)
    local o = {kind="IsoObject", square=s, containers={container(items, explored)}}
    function o:getSquare() return self.square end
    function o:getMasterObject() return self end
    function o:hasWater() return false end
    function o:getContainerCount() return #self.containers end
    function o:getContainerByIndex(i) return self.containers[i+1] end
    s.objects[#s.objects+1] = o
    return o.containers[1], o
end

-- The house: a basement under it, three floors up (the top a ladder-only attic).
--   z=0: kitchen (0,0 5x10) | door at y=2 | pantry (5,0 5x5); hall (5,5 5x5) open to the kitchen
--        at x=4|5; hall|pantry door at x=7. Stairs up in the hall at x=7, y=8..6, landing (7,5) on z=1.
--   z=1: bedroom (0,0 5x10), bathroom (5,0 5x5), landing (5,5 5x5); doors bedroom|bathroom at y=2,
--        bedroom|landing at y=7, bathroom|landing at x=8.
--   z=-1: cellar (0,0 10x10), stairs up at x=2, y=8..6, landing (2,5) in the kitchen on z=0.
--   z=2: attic (0,0 5x5): a ladder only, so no stairs reach it.
local H
local function house()
    newWorld()
    local rec = record(0, 0, 10, 10)
    local cellarRecord = record(0, 0, 10, 10)
    H = {rec=rec}
    H.kitchen, H.pantry, H.hall = room(rec, "kitchen", 0, 0, 5, 10, 0), room(rec, "pantry", 5, 0, 5, 5, 0), room(rec, "hall", 5, 5, 5, 5, 0)
    H.bedroom, H.bath, H.landing = room(rec, "bedroom", 0, 0, 5, 10, 1), room(rec, "bathroom", 5, 0, 5, 5, 1), room(rec, "landing", 5, 5, 5, 5, 1)
    H.cellar = room(cellarRecord, "cellar", 0, 0, 10, 10, -1)
    H.attic = room(rec, "attic", 0, 0, 5, 5, 2)
    edge("door", 4, 2, 5, 2, 0)      -- kitchen | pantry
    for y = 5, 9 do edge("open", 4, y, 5, y, 0) end -- kitchen | hall
    edge("door", 7, 4, 7, 5, 0)      -- pantry | hall
    edge("door", 4, 2, 5, 2, 1)      -- bedroom | bathroom
    edge("door", 4, 7, 5, 7, 1)      -- bedroom | landing
    edge("door", 8, 4, 8, 5, 1)      -- bathroom | landing
    stairs(7, 8, 0)
    stairs(2, 8, -1)
    yard(10, 0, 14, 9, 0)            -- ground outside
    -- Where things are.
    H.pantryShelf = furniture(6, 1, 0, {item({food=true})})
    H.kitchenShelf = furniture(1, 1, 0, {})
    H.bathCabinet = furniture(6, 1, 1, {})
    H.atticBox = furniture(1, 1, 2, {item({food=true, book=true})})
    return H
end
local function player(x, y, z)
    local p = {sq=square(x, y, z)}
    function p:getSquare() return self.sq end
    return p
end
function M.world() return W end
M.list, M.newWorld, M.square, M.rect, M.record, M.room = list, newWorld, square, rect, record, room
M.edge, M.stairs, M.yard, M.item, M.container, M.furniture = edge, stairs, yard, item, container, furniture
M.house, M.player = house, player
function M.houseData() return H end
return M
