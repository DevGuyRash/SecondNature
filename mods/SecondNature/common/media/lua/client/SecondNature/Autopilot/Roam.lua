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
local Clock = require "SecondNature/Core/Runtime/Clock"
local State = require "SecondNature/Core/Data/State"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Keys = require "SecondNature/Autopilot/Keys"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")

local Roam = {}
Roam.key = Keys.Roam
-- A walk home that left the survivor where it stood is not tried again from the same square for this long.
Roam.retryMs = 30000

-- The wander distance in tiles (the setting; 30 when the setting is not there).
function Roam.distance()
    -- Required here, not above: the Registry's activity kits load this module before the game's mod options exist in some tests.
    local loaded, Options = pcall(require, "SecondNature/Autopilot/Options")
    if not loaded or type(Options) ~= "table" then return 30 end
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
    local Registry = require "SecondNature/Autopilot/Registry"
    for _, entry in ipairs(plan and plan.entries or {}) do
        local def = Registry.get(entry.id)
        if def and def.roams then return true end
    end
    return false
end

-- Tiles from the origin's square to a square, horizontally, and whether that is inside the circle.
function Roam.reach(origin, x, y)
    local tiles = Geom.dist(origin.x, origin.y, Num.of(x, 0), Num.of(y, 0))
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
                local far = Geom.dist2(origin.x, origin.y, x, y)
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
    return math.floor(Num.of(player:getX(), 0) * 2) * 100000 + math.floor(Num.of(player:getY(), 0) * 2)
end

-- Looks at the circle, kept a few seconds by what was looked for and the origin (not where the survivor stands), so the
-- Start list, the menu and the plan share them.
local looks, lookCount = {}, 0
function Roam.cached(kind, player, origin, ms, fn)
    local key = kind .. ":" .. origin.x .. ":" .. origin.y .. ":" .. origin.z .. ":" .. Roam.distance()
    local at = Clock.wallMs()
    local row = looks[key]
    if row and row.player == player and at >= row.at and at - row.at < ms then return row.value end
    if lookCount > 16 then looks, lookCount = {}, 0 end
    local value = fn()
    if not row then lookCount = lookCount + 1 end
    looks[key] = {player = player, at = at, value = value}
    return value
end

-- What changed the world (a log picked up, a net placed): looks of that kind are made again.
function Roam.forget(kind)
    for key in pairs(looks) do if key:sub(1, #kind + 1) == kind .. ":" then looks[key] = nil end end
end

-- On demand, for the row's reason: how far from the origin the nearest loaded square outside the circle that `test` accepts lies.
function Roam.nearestOutside(origin, test)
    local best
    Roam.squares(origin, function(square, x, y, z, inside)
        if not inside and test(square, x, y, z) then
            local _, tiles = Roam.reach(origin, x, y)
            if not best or tiles < best then best = tiles end
        end
    end, 100)
    return best
end

function Roam.at(square, origin)
    return square ~= nil and origin ~= nil and square:getX() == origin.x and square:getY() == origin.y and square:getZ() == origin.z
end

local function record(player)
    local data = player:getModData()
    return data and data[Roam.key]
end

-- The saved record: the origin the player chose (if any), where the last roaming plan started, and which of the two that plan
-- uses (so a load or a rejoin roams from the same place). A plan that starts too far from the choice uses its own start and
-- leaves the choice for later plans.
local function save(player, chosenOrigin, start, using)
    local value = {chosen = copy(chosenOrigin), start = copy(start), using = using}
    State.set(player, "Roam", value)
end

-- The origin the player chose, when a plan starting here would use it: within the wander distance of here (any distance
-- when here is not given).
local function chosen(player, here)
    local saved = record(player)
    local mine = saved and copy(saved.chosen)
    if not mine then return nil end
    if here and not Roam.inside(mine, here.x, here.y) then return nil end
    return mine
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
    local mine
    if resuming then mine = saved and saved.using == "player" and chosen(player, nil) or nil else mine = chosen(player, here) end
    local origin, set = mine or start, mine and "player" or "start"
    plan.roam = {origin = origin, start = start, set = set}
    save(player, saved and saved.chosen, start, set)
    log:event("roam.begin", {"x", origin.x, "y", origin.y, "z", origin.z, "set", set, "tiles", Roam.distance()}, player)
end

-- A square a survivor can stand on: ground that is not water, nothing solid, no furniture taking it up.
local function standable(square)
    if not square then return false end
    local floor = square.getFloor and square:getFloor()
    if not floor or (IsoFlagType and floor:hasProperty(IsoFlagType.water)) then return false end
    if (square.isSolid and square:isSolid()) or (square.isSolidTrans and square:isSolidTrans()) then return false end
    if square.canStand and not square:canStand() then return false end
    if square.isFree and not square:isFree(false) then return false end
    return true
end

-- Where the origin goes for a square the player clicked: that square, or the nearest one beside it (up to two tiles, the same
-- floor) a survivor can stand on, so a crate, a tree or the water's edge gives the ground next to it. Nil when there is none.
function Roam.standable(square)
    if not square or standable(square) then return square end
    local cell = getCell and getCell()
    local x, y, z = square:getX(), square:getY(), square:getZ()
    for ring = 1, 2 do
        local best, bestAway
        for dx = -ring, ring do
            for dy = -ring, ring do
                if math.max(math.abs(dx), math.abs(dy)) == ring then
                    local other = cell and cell:getGridSquare(x + dx, y + dy, z)
                    if standable(other) and (not bestAway or dx * dx + dy * dy < bestAway) then best, bestAway = other, dx * dx + dy * dy end
                end
            end
        end
        if best then return best end
    end
    return nil
end

-- The world menu's "Set roaming origin here": for the plan running now, and for later plans that start within the distance.
-- The square is one Roam.standable gave.
function Roam.set(player, state, square)
    local origin = {x = square:getX(), y = square:getY(), z = square:getZ()}
    local roam = state and state.plan and state.plan.roam
    local saved = record(player)
    if roam then roam.origin, roam.set, roam.homeFrom = origin, "player", nil end
    save(player, origin, roam and roam.start or saved and saved.start, roam and "player" or saved and saved.using)
    log:event("roam.set", {"x", origin.x, "y", origin.y, "z", origin.z, "running", roam ~= nil}, player)
end

-- "Roam from where the plan starts": the choice is forgotten; the running plan goes back to its start.
function Roam.reset(player, state)
    local roam = state and state.plan and state.plan.roam
    local saved = record(player)
    if roam then roam.origin, roam.set, roam.homeFrom = copy(roam.start), "start", nil end
    save(player, nil, roam and roam.start or saved and saved.start, "start")
    log:event("roam.reset", {"running", roam ~= nil}, player)
end

-- Whether the player chose the origin (the menu offers to put it back then).
function Roam.chosen(player, state)
    local roam = state and state.plan and state.plan.roam
    if roam then return roam.set == "player" end
    local saved = record(player)
    return saved ~= nil and saved.chosen ~= nil
end

-- Targets (a log's square, a net, a trap) that a roaming chore could not get done are left for the rest of the plan, so one
-- that cannot be reached never stops the others: at once when the work itself failed, after a second try when the batch was
-- cut short (a path that fails stops itself, as a need or danger stops it).
function Roam.failed(plan, key) return plan ~= nil and plan.roamFailed ~= nil and plan.roamFailed[key] == true end

function Roam.miss(plan, key, cut)
    if not plan or not key then return false end
    plan.roamMisses, plan.roamFailed = plan.roamMisses or {}, plan.roamFailed or {}
    plan.roamMisses[key] = (plan.roamMisses[key] or 0) + 1
    if not cut or plan.roamMisses[key] >= 2 then plan.roamFailed[key] = true end
    return plan.roamFailed[key] == true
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
