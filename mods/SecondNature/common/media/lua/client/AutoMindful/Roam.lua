-- The roaming area (plan 4.9): work that moves about outdoors (entries declared `roams = true`: hauling logs, fishing nets, trap
-- rounds) stays inside one circle per plan, and comes back to its middle between turns, for care, at the end of the plan and
-- after danger. The middle is the training spot, recorded as a care trip records it (Controller's rememberOrigin: the square
-- and the exact foot point), taken where the plan starts; the player may move it from the world menu. The radius is the
-- wander distance setting, horizontal from the origin, which keeps its floor.
--
-- Nothing here walks: the way back is the Controller's own return walk (returnToOrigin), given a trip whose origin is this one.
--
--   plan.roam = {origin = {x, y, z, pointX, pointY}, start = <where the plan started>, set = "start" | "player",
--                outAt = {x, y, z} (where the last roaming batch left the survivor), walk = <doors seen on the way out>}
--   plan.out  = the roaming entry whose round is under way: the survivor goes on from where it stands, not home first.
local Saved = require "AutoMindful/Saved"
local Log = require "AutoMindful/Log"

local Roam = {}
Roam.key = "AutoMindfulRoam"
-- A walk home that left the survivor where it stood is not tried again from the same square for this long.
Roam.retryMs = 30000

local function number(value) return tonumber(tostring(value)) or 0 end

-- The wander distance in tiles (the setting; 30 when the setting is not there).
function Roam.distance()
    -- Required here, not above: the Registry's activity kits load this module before the game's mod options exist in some tests.
    local Options = require "AutoMindful/Options"
    if type(Options.roamDistance) == "function" then
        local ok, value = pcall(Options.roamDistance)
        if ok and tonumber(value) then return tonumber(value) end
    end
    return 30
end

local function copy(origin)
    if type(origin) ~= "table" or origin.x == nil then return nil end
    return {x = origin.x, y = origin.y, z = origin.z, pointX = origin.pointX, pointY = origin.pointY}
end

-- Whether a plan holds an activity that roams.
function Roam.planRoams(plan)
    -- Required here, not above: the activity kits require this module while the Registry loads them.
    local Registry = require "AutoMindful/Registry"
    for _, entry in ipairs(plan and plan.entries or {}) do
        local def = Registry.get(entry.id)
        if def and def.roams then return true end
    end
    return false
end

-- Tiles from the origin's square to a square, horizontally, and whether that is inside the circle.
function Roam.reach(origin, x, y)
    local dx, dy = number(x) - origin.x, number(y) - origin.y
    local tiles = math.sqrt(dx * dx + dy * dy)
    return tiles <= Roam.distance(), math.floor(tiles + 0.5)
end

function Roam.inside(origin, x, y) return (Roam.reach(origin, x, y)) end

-- "the nearest water is 44 tiles from the roaming origin; the wander distance is 30"
function Roam.outside(what, tiles)
    return what .. " is " .. tiles .. " tiles from the roaming origin; the wander distance is " .. Roam.distance()
end

-- The floors roaming work looks at: the origin's, and the ground when the origin is upstairs (a base on floor 2 roams the yard).
function Roam.floors(origin)
    if origin.z == 0 then return {0} end
    return {origin.z, 0}
end

-- Each loaded square within `tiles` of the origin (the wander distance when not given) on the roaming floors:
-- visit(square, x, y, z, inside), where inside says whether it is in the circle. Unloaded squares are skipped.
function Roam.squares(origin, visit, tiles)
    local cell = getCell and getCell()
    if not cell then return end
    local radius, limit = Roam.distance(), tiles or Roam.distance()
    for _, z in ipairs(Roam.floors(origin)) do
        for x = origin.x - limit, origin.x + limit do
            for y = origin.y - limit, origin.y + limit do
                local dx, dy = x - origin.x, y - origin.y
                local far = dx * dx + dy * dy
                if far <= limit * limit then
                    local square = cell:getGridSquare(x, y, z)
                    if square then visit(square, x, y, z, far <= radius * radius) end
                end
            end
        end
    end
end

-- Where the survivor stands, to half a tile, as a number: a batch that walks a long way is still making progress (the plan's
-- stall watch reads a step's progress).
function Roam.motion(player)
    return math.floor(number(player:getX()) * 2) * 100000 + math.floor(number(player:getY()) * 2)
end

function Roam.at(square, origin)
    return square ~= nil and origin ~= nil and square:getX() == origin.x and square:getY() == origin.y and square:getZ() == origin.z
end

local function record(player)
    local data = player:getModData()
    return data and data[Roam.key]
end

local function save(player, origin, set, start)
    local value = copy(origin) or {}
    value.set, value.start = set, copy(start)
    Saved.set(player, Roam.key, value)
end

-- A roaming origin the player chose, when a plan starting here would use it: within the wander distance of here.
local function chosen(player, here)
    local saved = record(player)
    if not (saved and saved.set == "player" and saved.x) then return nil end
    if here and not Roam.inside(saved, here.x, here.y) then return nil end
    return copy(saved)
end

-- The origin roaming work would go out from now: the plan's, else the one a plan starting here would take.
function Roam.origin(player, state)
    local roam = state and state.plan and state.plan.roam
    if roam and roam.origin then return roam.origin end
    local square = player:getSquare()
    local here = square and {x = square:getX(), y = square:getY(), z = square:getZ()}
    return chosen(player, here) or here
end

-- A plan that roams starts: its circle is around `here` (the spot rememberOrigin records), or around the origin the player
-- chose when that is within the wander distance. After a load or a rejoin it is around the same place as before.
function Roam.begin(player, plan, here, resuming)
    if not plan or not here or not Roam.planRoams(plan) then return end
    local saved = record(player)
    local start = resuming and saved and copy(saved.start) or copy(here)
    local origin, set = start, "start"
    local mine = chosen(player, resuming and nil or here)
    if mine then origin, set = mine, "player" end
    plan.roam = {origin = origin, start = start, set = set}
    save(player, origin, set, start)
    Log.event(player, "roam.begin", "x", origin.x, "y", origin.y, "z", origin.z, "set", set, "tiles", Roam.distance())
end

-- The world menu's "Set roaming origin here": for the plan running now, and for later plans that start within the distance.
function Roam.set(player, state, square)
    local origin = {x = square:getX(), y = square:getY(), z = square:getZ()}
    local roam = state and state.plan and state.plan.roam
    local saved = record(player)
    local start = roam and roam.start or saved and saved.start
    if roam then roam.origin, roam.set, roam.homeFrom = origin, "player", nil end
    save(player, origin, "player", start)
    Log.event(player, "roam.set", "x", origin.x, "y", origin.y, "z", origin.z, "running", roam ~= nil)
end

-- "Roam from where the plan starts": the running plan goes back to its start, later plans to theirs.
function Roam.reset(player, state)
    local roam = state and state.plan and state.plan.roam
    local saved = record(player)
    if roam then
        roam.origin, roam.set, roam.homeFrom = copy(roam.start), "start", nil
        save(player, roam.origin, "start", roam.start)
    elseif saved then
        save(player, saved.start, "start", saved.start)
    end
    Log.event(player, "roam.reset", "running", roam ~= nil)
end

-- Whether the player chose the origin (the menu offers to put it back then).
function Roam.chosen(player, state)
    local roam = state and state.plan and state.plan.roam
    if roam then return roam.set == "player" end
    local saved = record(player)
    return saved ~= nil and saved.set == "player"
end

-- A roaming batch starts: its round is under way, and the doors it passes are watched as a trip's are.
function Roam.going(plan, def)
    if not (plan and plan.roam and def and def.roams) then return end
    plan.out = def.id
    plan.roam.walk = plan.roam.walk or {origin = plan.roam.origin, outdoor = true}
end

-- A roaming batch ended: the round goes on from here.
function Roam.left(player, plan, def)
    if not (plan and plan.roam and def and def.roams) then return end
    plan.roam.outAt = {x = player:getX(), y = player:getY(), z = player:getZ()}
end

-- What the Controller watches the doors with while a round is out (Outdoors.watchDoors takes a trip).
function Roam.walk(state)
    local plan = state and state.plan
    return plan and plan.out and plan.roam and plan.roam.walk or nil
end

-- Whether the survivor stands away from the origin of a plan that roams.
function Roam.away(player, plan)
    local origin = plan and plan.roam and plan.roam.origin
    return origin ~= nil and not Roam.at(player:getSquare(), origin)
end

-- Whether the survivor should walk back to the roaming origin now: the origin and the doors its round passed, or nil. Not
-- while anything is queued or a trip is out, not mid-round (unless a need calls it home), not while a batch waits to be read.
-- need: what would break off the plan's work now (Controller.planNeed).
function Roam.home(player, state, now, need)
    local plan = state and state.plan
    local roam = plan and plan.roam
    if not roam or not roam.origin or state.pending or state.excursion then return nil end
    local square = player:getSquare()
    if not square or Roam.at(square, roam.origin) then
        roam.homeFrom = nil
        return nil
    end
    -- A batch of the round that just ended waits to be read: the Runner decides whether the round goes on.
    if plan.current and plan.out and not need then return nil end
    local at = roam.outAt
    if plan.out and not need and at and at.z == square:getZ() and math.abs(player:getX() - at.x) <= 2 and math.abs(player:getY() - at.y) <= 2 then
        return nil
    end
    -- The last walk home began on this very square and did not move the survivor (the way is blocked): not again at once.
    local from = roam.homeFrom
    if from and from.x == square:getX() and from.y == square:getY() and from.z == square:getZ() and now >= from.at and now - from.at < Roam.retryMs then
        return nil
    end
    roam.homeFrom = {x = square:getX(), y = square:getY(), z = square:getZ(), at = now}
    plan.out = nil
    local walk = roam.walk
    roam.walk = nil
    return roam.origin, walk
end

return Roam
