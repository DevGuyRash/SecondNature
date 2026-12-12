-- Movement training: running (Sprinting) and walking while aiming (Nimble). Each is a walk back and forth along one straight,
-- open line of squares indoors, run by an auto-walk action of ours (see "the walk" below for why). Nothing is tuned: the numbers
-- are read from the game. (This file requires only Endurance and the core's Body at load: the Registry loads it with every
-- activity, in suites that have no settings.)
--   * Sprinting, Fitness (while running or sprinting with Endurance above the warning) and Nimble (while aiming and having moved)
--     come from XpUpdate.onPlayerMove, which the game fires from IsoPlayer's update only where there is no network (single player);
--     a loopback client earned no Sprinting XP in 4.5 minutes of sprinting, and a single player survivor earned Sprinting XP
--     running and Nimble XP walking aimed. Each check is IsoPlayer.isRandXp(1000, 0.05): at most one roll a real second, 1 in 20,
--     so about 3 raw XP a real minute a skill, the same running as sprinting, and running costs far less Endurance.
--   * Sneaking and Lightfooted are not trained here: see docs/research/plan.md (the spotting check reaches only zombies in the
--     player's line of sight).
local Endurance = require "SecondNature/Autopilot/Endurance"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Body = require "SecondNature/Core/Body/Body"
local Control = require "SecondNature/Core/Body/Control"

local Movement = {}

-- A leg is between 6 and 10 tiles when running (the plan's rule), 4 to 8 when walking aimed.
Movement.legs = {jog = {6, 10}, aim = {4, 8}}
-- Running stops at this Endurance and starts again at the higher one: the game's Endurance warning (0.5, Stats.getEnduranceWarning;
-- XpUpdate pays only above it) and a little above it.
Movement.tired, Movement.rested = 0.5, 0.6
-- Wander from where the plan began no further than this (the roaming area's default, plan section 4.9).
Movement.radius = 30
-- Whether a client earns movement XP (the loopback check says no).
Movement.clientEarns = false
-- A batch is about this long (real seconds): then the plan's scheduler chooses again.
Movement.batchSeconds = 60

local function networked()
    return (isClient and isClient() == true) or (isServer and isServer() == true)
end

-- Why movement XP cannot come here, or nil.
function Movement.unavailable()
    if networked() and not Movement.clientEarns then
        return "Movement XP only comes in single player: the game does not give it to a player on a server."
    end
end

local function moodle(player, kind)
    local ok, value = pcall(function() return player:getMoodles():getMoodleLevel(kind) end)
    return ok and Num.of(value, 0) or 0
end

-- What stops any of the walks: the game's own limits on moving about.
function Movement.blocked(player)
    if player:getVehicle() then return "Not while in a vehicle." end
    if player:getModData().IsSittingOnSeat then return "Waiting for your seat activity to end." end
    if MoodleType and MoodleType.PAIN and moodle(player, MoodleType.PAIN) > 3 then return "In too much pain to walk about." end
end

-- ------------------------------------------------------------------ the line of squares

local directions = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}}

local function squareAt(x, y, z)
    local cell = getCell and getCell()
    return cell and cell:getGridSquare(x, y, z)
end

-- A square the survivor may cross: a solid floor under it (not a stairwell opening or a missing floor) and no fire on it.
local function safe(square)
    local ok, good = pcall(function() return square:TreatAsSolidFloor() and not square:haveFire() end)
    return ok and good == true
end

-- Open floor from one square to the next: no wall, door, window, furniture or stairs between, and safe to stand on.
function Movement.open(from, to, allowOpenDoor)
    if not from or not to then return false end
    local ok, free = pcall(function()
        if from:isDoorTo(to) then
            local Access = require "SecondNature/Core/World/Access"
            if not allowOpenDoor or not Access.open(Access.door(from, to)) then return false end
        end
        return to:isFree(false) and not to:HasStairs() and not from:isBlockedTo(to) and not from:isWindowTo(to)
    end)
    return ok and free == true and safe(to)
end

local function indoors(square)
    local ok, inside = pcall(function() return square:getRoom() ~= nil end)
    return ok and inside == true
end

-- How many open squares lie beyond `square` in a direction, indoors, up to `cap`.
local function extent(square, dx, dy, cap)
    local x, y, z, count, here = square:getX(), square:getY(), square:getZ(), 0, square
    while count < cap do
        local nextSquare = squareAt(x + dx * (count + 1), y + dy * (count + 1), z)
        if not (Movement.open(here, nextSquare) and indoors(nextSquare)) then break end
        count, here = count + 1, nextSquare
    end
    return count
end

-- The longest straight line through `square` (indoors, open, one floor) of at least `kind`'s shortest length, no longer than its
-- longest: {a, b, length}. `origin` ({x, y}) keeps it inside the roaming radius. nil, reason when there is none.
function Movement.line(square, kind, origin)
    local least, most = Movement.legs[kind][1], Movement.legs[kind][2]
    if not square or not indoors(square) then return nil, "It needs a room or a hallway to walk in." end
    local best
    for axis = 1, 2 do
        local dx, dy = directions[axis * 2 - 1][1], directions[axis * 2 - 1][2]
        local back, forward = extent(square, -dx, -dy, most), extent(square, dx, dy, most)
        if back + forward >= least then
            local behind = math.min(back, math.floor(most / 2))
            local ahead = math.min(forward, most - behind)
            behind = math.min(back, most - ahead)
            local x, y, z = square:getX(), square:getY(), square:getZ()
            local a, b = squareAt(x - dx * behind, y - dy * behind, z), squareAt(x + dx * ahead, y + dy * ahead, z)
            local far = a and b and origin and math.max(math.abs(a:getX() - origin.x), math.abs(a:getY() - origin.y),
                math.abs(b:getX() - origin.x), math.abs(b:getY() - origin.y)) or 0
            if a and b and far <= Movement.radius and (not best or behind + ahead > best.length) then
                best = {a = a, b = b, length = behind + ahead}
            end
        end
    end
    if best then return best end
    return nil, "No clear " .. least .. "-tile line indoors here (a hallway or a long room)."
end

-- The roaming origin of a plan: where its first walk began.
function Movement.origin(plan, player)
    if plan and not plan.moveOrigin then plan.moveOrigin = {x = math.floor(player:getX()), y = math.floor(player:getY())} end
    return plan and plan.moveOrigin
end

-- ------------------------------------------------------------------ the walk

-- Measured in the game (Build 42.22.2, stagehand): the pathfinder moves an ISPathFindAction survivor at walking speed whatever the
-- run, sprint or aim flags say (IsoPlayer resets them every frame from its input state), so a leg that must run or aim is not a
-- path. IsoPlayer's auto-walk takes a direction as an input does, and with `setForceRun` (or `setForceSprint`, `setForceAim`) set
-- every frame the survivor really runs (IsRunning() true on every frame for three minutes, about 3.3 tiles a second including the
-- turns, Endurance down about 0.15 a minute) or sprints (about 4.3 tiles a second, Endurance down about 1.1 a minute) or aims.
-- Running pays the same XP a minute as sprinting (the game rolls on the real clock), so it runs.

-- How close to the end of a leg the survivor turns: a run cannot stop on a point (it carries on about 1.4 tiles past the turn).
Movement.turn = {run = 1.5, aim = 0.7}

-- The auto-walk action: `legs` legs between the two squares of the line, then done. `want` is "run" or "aim". The walk and
-- the gait are written through Core/Body/Control, as the owner of the survivor only; its forced aim is the survivor's own,
-- not the player at the controls (Presence reads Control's aim gait).
function Movement.interrupted(player, raw)
    return player:pressedMovement(raw == true) or player:pressedCancelAction()
end

local function moveClass()
    if Movement.Action then return Movement.Action end
    if not (ISBaseTimedAction and ISBaseTimedAction.derive and Vector2 and Vector2.new) then return nil end
    local class = ISBaseTimedAction:derive("SNMoveAction")
    function class:new(player, line, legs, want)
        local o = ISBaseTimedAction.new(self, player)
        o.line, o.legs, o.want, o.leg, o.maxTime = line, legs, want, 1, -1
        -- Where it began: a finished batch walks back there.
        o.home = {x = player:getX(), y = player:getY()}
        o.stopOnAim, o.stopOnWalk, o.stopOnRun = false, false, false
        return o
    end
    function class:isValid() return true end
    function class:clear() Control.stop(Body.of(self.character), "autopilot") end
    function class:update()
        local player, line = self.character, self.line
        -- As the stock path action does: the player at the controls ends it.
        if Movement.interrupted(player, false) then self:forceStop() return end
        -- Only its owner moves the survivor (Core/Body/Control): when Defense holds it, this walk ends and writes nothing more.
        if not require("SecondNature/Autopilot/Controller").holdsBody(player, "walking") then self:forceStop() return end
        local homing = self.leg > self.legs
        local goal = self.leg % 2 == 1 and line.b or line.a
        local tx, ty = goal:getX() + 0.5, goal:getY() + 0.5
        if homing then tx, ty = self.home.x, self.home.y end
        local dx, dy = tx - player:getX(), ty - player:getY()
        local distance2 = Geom.hypot2(dx, dy) -- only compared with a limit, so squared
        if homing then
            if distance2 < 0.4 * 0.4 then self:forceComplete() return end
        elseif distance2 < Movement.turn[self.want] ^ 2 then
            self.leg = self.leg + 1
            -- Each leg looks at the square it goes to: a fire or a missing floor ends the walk where it stands.
            local nextGoal = self.leg % 2 == 1 and line.b or line.a
            if not safe(nextGoal) then self:forceComplete() return end
        end
        local body = Body.of(player)
        -- A write refused (Auto All took the survivor over) ends the walk where it stands.
        if not Control.move(body, "autopilot", {dx = dx, dy = dy}) then self:forceStop() return end
        -- Walking home is a plain walk, so that it stops on the square. A survivor the player left crouched stays
        -- crouched (keepSneak): the walk never touches sneaking.
        Control.gait(body, "autopilot", homing and "walk" or self.want, true)
    end
    function class:stop() self:clear(); ISBaseTimedAction.stop(self) end
    function class:perform() self:clear(); ISBaseTimedAction.perform(self) end
    Movement.Action = class
    return class
end

-- The Runner's step for a walk back and forth along the line, ending where it began. spec: {phase, want = "run" | "aim"}. Progress is tiles walked (what a stall is judged by); a unit of work is one leg.
function Movement.step(ctx, setup, spec)
    local player, line = ctx.player, setup.line
    local walked, last = 0, nil
    local function tiles()
        local x, y = player:getX(), player:getY()
        if last then walked = walked + Geom.dist(last.x, last.y, x, y) end
        last = {x = x, y = y}
        return walked
    end
    tiles()
    return {phase = spec.phase, message = setup.label .. ".", unitMs = 600,
        queue = function()
            local class = moveClass()
            -- About a minute of legs, then the plan chooses again; the walk ends back on the square it began on.
            local legs = math.max(2, math.ceil(Movement.batchSeconds * Movement.speed[spec.want] / math.max(1, line.length)))
            if class then ISTimedActionQueue.add(class:new(player, line, legs, spec.want)) end
        end,
        progress = function() return math.floor(tiles()) end,
        units = function() return math.floor(tiles() / math.max(1, line.length) + 0.5) end,
        settled = function() return tiles() >= line.length * 0.5, "the survivor did not walk" end}
end

-- ------------------------------------------------------------------ running: Endurance up and down

-- A run starts at Movement.rested or more and is held until Movement.tired, so the rest between is read from Endurance
-- itself and survives a save and a load. True while Endurance is below the level a run starts at.
function Movement.resting(player, unknown)
    local endurance = Endurance.read(player)
    if not endurance then return unknown == true end
    return endurance < Movement.rested
end

-- True once Endurance has fallen to where a run stops.
function Movement.tiredNow(player, unknown)
    local endurance = Endurance.read(player)
    if not endurance then return unknown == true end
    return endurance <= Movement.tired
end

-- The chance a leg of `length` tiles pays XP at `tilesPerSecond`: one roll a real second at 1 in 20 (isRandXp), of which only
-- `share` of the frames count (the game keeps the survivor aimed on about a sixth of them while auto-walking).
function Movement.legChance(length, tilesPerSecond, share)
    return 1 - (1 - 0.05 * (share or 1)) ^ math.max(1, length / tilesPerSecond)
end

-- Measured speeds (tiles a real second) of the walks above, and the share of frames the game keeps an auto-walking survivor aimed.
Movement.speed = {run = 3.3, aim = 1.1}
Movement.aimShare = 0.17

return Movement
