-- Movement training: sprinting (Sprinting), walking while aiming (Nimble) and sneak-walking (Sneaking and Lightfooted). Each is a
-- walk back and forth along one straight, open line of squares indoors, queued in the game's own action queue: the sneak walk as
-- ISPathFindAction legs, the other two as an auto-walk action of ours (see "the walk" below for why). Nothing is tuned: the
-- numbers are read from the game. (This file requires only Endurance at load: the Registry loads it with every activity, in
-- suites that have no settings.)
--   * Sprinting, Fitness (while running or sprinting with Endurance above the warning), Nimble (while aiming and having moved) and
--     Strength (walking above half the carry limit) come from XpUpdate.onPlayerMove, which the game fires from IsoPlayer's update
--     only where there is no network (single player); a loopback client earned no Sprinting XP in 4.5 minutes of sprinting, and a
--     single player survivor earned Sprinting XP sprinting and Nimble XP walking aimed. Each check is IsoPlayer.isRandXp(1000,
--     0.05): at most one roll a real second, 1 in 20, so about 3 raw XP a real minute a skill.
--   * Sneaking and Lightfooted XP come only from IsoZombie.spottedNew: every frame, for each zombie it is called for, when the
--     player is sneaking, has just moved and the zombie neither saw nor could see them, 1 in 1100 x the game's inverse speed
--     multiplier for Sneaking and again for Lightfooted; so XP scales with the zombies it is called for. It is called (from
--     IsoPlayer.updateLOS) only for a zombie on a square the player's line of sight reaches, so a zombie a wall hides may not be
--     tested at all (read from the bytecode; in single player zombies in plain view beside the survivor paid Lightfooted XP, and the run
--     with zombies only behind walls ended when the survivor died, so that case is not measured). The spot search counts the zombies
--     a wall hides, as the plan asked, and the XP watch sets the walk aside when no XP comes.
local Endurance = require "AutoMindful/Endurance"

local Movement = {}

-- A leg is between 6 and 10 tiles when jogging (the plan's rule), 3 to 6 when walking quietly or aimed.
Movement.legs = {jog = {6, 10}, aim = {4, 8}, sneak = {3, 6}}
-- Jogging stops at this Endurance and starts again at the higher one (the plan's rule: jog above 0.6, rest to 0.9).
Movement.tired, Movement.rested = 0.6, 0.9
-- Wander from where the plan began no further than this (the roaming area's default, plan section 4.9).
Movement.radius = 30
-- Sneak practice: zombies count within this many tiles (the game's own "could be seen" distance is 15), and it keeps still when
-- one is within `close`.
Movement.range, Movement.close = 15, 4
-- Whether a client earns movement XP, and whether a zombie on the floor above or below pays Sneaking XP (both set from the
-- real-game checks, see docs/release-0.25.0.md).
Movement.clientEarns, Movement.otherFloors = false, false
-- Loops queued at once: the walk ends sooner when Endurance or a zombie says so.
Movement.loops = 30

local function number(value) return tonumber(tostring(value)) or 0 end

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
    return ok and number(value) or 0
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

-- Open floor from one square to the next: no wall, door, window, furniture or stairs between.
local function open(from, to)
    if not from or not to then return false end
    local ok, free = pcall(function()
        return to:isFree(false) and not to:HasStairs() and not from:isBlockedTo(to) and not from:isDoorTo(to) and not from:isWindowTo(to)
    end)
    return ok and free == true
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
        if not (open(here, nextSquare) and indoors(nextSquare)) then break end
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
-- path. IsoPlayer's auto-walk takes a direction as an input does, and with `setForceSprint` (or `setForceAim`) set every frame the
-- survivor really sprints (about 4.5 tiles a second against 1.9 walking) or aims. The sneak walk needs neither: the pathfinder does
-- follow `setSneaking` (1.3 tiles a second).

-- How close to the end of a leg the survivor turns: a sprint cannot stop on a point.
Movement.turn = {sprint = 1.5, aim = 0.7}

-- The auto-walk action: `legs` legs between the two squares of the line, then done. `want` is "sprint" or "aim".
local function moveClass()
    if Movement.Action then return Movement.Action end
    if not (ISBaseTimedAction and ISBaseTimedAction.derive and Vector2 and Vector2.new) then return nil end
    local class = ISBaseTimedAction:derive("SNMoveAction")
    function class:new(player, line, legs, want)
        local o = ISBaseTimedAction.new(self, player)
        o.line, o.legs, o.want, o.leg, o.maxTime = line, legs, want, 1, -1
        o.stopOnAim, o.stopOnWalk, o.stopOnRun = false, false, false
        return o
    end
    function class:isValid() return true end
    function class:clear()
        local player = self.character
        pcall(function() player:setAutoWalk(false) end)
        pcall(function() player:setForceSprint(false) end)
        pcall(function() player:setForceAim(false) end)
    end
    function class:update()
        local player, line = self.character, self.line
        -- As the stock path action does: the player at the controls ends it.
        if player:pressedMovement(false) or player:pressedCancelAction() then self:forceStop() return end
        local goal = self.leg % 2 == 1 and line.b or line.a
        local dx, dy = goal:getX() + 0.5 - player:getX(), goal:getY() + 0.5 - player:getY()
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance < Movement.turn[self.want] then
            self.leg = self.leg + 1
            if self.leg > self.legs then self:forceComplete() return end
        end
        if distance > 0 then player:setAutoWalkDirection(Vector2.new(dx / distance, dy / distance)) end
        player:setAutoWalk(true)
        if self.want == "sprint" then player:setForceSprint(true) else player:setForceAim(true) end
    end
    function class:stop() self:clear(); ISBaseTimedAction.stop(self) end
    function class:perform() self:clear(); ISBaseTimedAction.perform(self) end
    Movement.Action = class
    return class
end

-- One sneak leg: the game's path action to the middle of a square, with the survivor set to sneak once it has started. `stand`
-- puts the survivor back on its feet when the leg is stopped, and when `last` is done (the plan being dropped never settles it).
local function pathLeg(player, square, stand, last)
    local action = ISPathFindAction:pathToLocationF(player, square:getX() + 0.5, square:getY() + 0.5, square:getZ())
    local start, stop, perform = action.start, action.stop, action.perform
    function action:start()
        start(self)
        pcall(function() player:setSneaking(true) end)
    end
    function action:stop() stand(); return stop(self) end
    function action:perform()
        if last then stand() end
        return perform(self)
    end
    return action
end

-- The Runner's step for a walk back and forth along the line, ending where it began. spec: {phase, want = "sprint" | "aim" |
-- "sneak"}. Progress is tiles walked (what a stall is judged by); a unit of work is one leg.
function Movement.step(ctx, setup, spec)
    local player, line = ctx.player, setup.line
    local sneaking = player:isSneaking() == true
    local function stand() if not sneaking then pcall(function() player:setSneaking(false) end) end end
    local walked, last = 0, nil
    local function tiles()
        local x, y = player:getX(), player:getY()
        if last then walked = walked + math.sqrt((x - last.x) ^ 2 + (y - last.y) ^ 2) end
        last = {x = x, y = y}
        return walked
    end
    tiles()
    return {phase = spec.phase, message = setup.label .. ".", unitMs = 600,
        queue = function()
            if spec.want == "sneak" then
                for loop = 1, Movement.loops do
                    ISTimedActionQueue.add(pathLeg(player, line.b, stand, false))
                    ISTimedActionQueue.add(pathLeg(player, line.a, stand, loop == Movement.loops))
                end
                return
            end
            local class = moveClass()
            if class then ISTimedActionQueue.add(class:new(player, line, Movement.loops * 2, spec.want)) end
        end,
        progress = function() return math.floor(tiles()) end,
        units = function() return math.floor(tiles() / math.max(1, line.length) + 0.5) end,
        settled = function() return tiles() >= line.length * 0.5, "the survivor did not walk" end,
        done = function() if spec.want == "sneak" then stand() end end}
end

-- ------------------------------------------------------------------ jogging: Endurance up and down

-- Resting after a jog until Endurance is back (the plan's rule), and true while it is.
function Movement.resting(player, plan)
    local endurance = Endurance.read(player)
    if not endurance or not plan then return false end
    if endurance <= Movement.tired then plan.jogResting = true
    elseif endurance >= Movement.rested then plan.jogResting = nil end
    return plan.jogResting == true
end

-- The chance a leg of `length` tiles pays XP at `tilesPerSecond`: one roll a real second at 1 in 20 (isRandXp), of which only
-- `share` of the frames count (the game keeps the survivor aimed on about a sixth of them while auto-walking).
function Movement.legChance(length, tilesPerSecond, share)
    return 1 - (1 - 0.05 * (share or 1)) ^ math.max(1, length / tilesPerSecond)
end

-- Measured speeds (tiles a real second) of the walks above, and the share of frames the game keeps an auto-walking survivor aimed.
Movement.speed = {sprint = 4.5, aim = 1.1, sneak = 1.3}
Movement.aimShare = 0.17

-- Sneaking: each zombie rolls 1 in 1100 a frame (x the inverse speed multiplier, 1 at normal speed) for Sneaking and again for
-- Lightfooted. At 30 frames a second that is about 1.6 raw XP a real minute a zombie, each skill.
Movement.sneakPerZombie = 1.6
function Movement.sneakChance(length)
    local frames = math.max(1, length / Movement.speed.sneak) * 30
    return 1 - (1 - 1 / 1100) ^ frames
end

-- ------------------------------------------------------------------ sneak practice: zombies behind walls

-- How far from the survivor the search for a spot reaches (tiles each way), and how long a search is kept.
Movement.scan, Movement.lookMs = 12, 3000

-- The live zombies close enough to matter to a survivor on `square` or to any spot the search tries: {zombie, x, y, z}.
local function gather(square)
    local cell = getCell and getCell()
    local list = cell and cell:getZombieList()
    local found = {}
    if not list or not square then return found, cell end
    local px, py, reach = square:getX(), square:getY(), Movement.range + Movement.scan
    for index = 0, list:size() - 1 do
        local zombie = list:get(index)
        pcall(function()
            if zombie:isDead() then return end
            local x, y, z = math.floor(zombie:getX()), math.floor(zombie:getY()), math.floor(zombie:getZ())
            if math.abs(x - px) <= reach and math.abs(y - py) <= reach then found[#found + 1] = {zombie = zombie, x = x, y = y, z = z} end
        end)
    end
    return found, cell
end

-- What the zombies of `found` mean for a survivor on `square`: how many are within range with a wall between (the ones the check
-- rolls for), and whether any can see the survivor, targets it, is breaking in, or is close. A zombie on another floor counts only
-- where `Movement.otherFloors` says the game pays for it.
local function assess(found, cell, player, square)
    local result = {hidden = 0, seen = false, close = false, thumping = false}
    local px, py, pz = square:getX(), square:getY(), square:getZ()
    for _, entry in ipairs(found) do
        local distance = math.sqrt((entry.x - px) ^ 2 + (entry.y - py) ^ 2)
        if distance <= Movement.range and (entry.z == pz or (Movement.otherFloors and math.abs(entry.z - pz) == 1)) then
            pcall(function()
                local zombie = entry.zombie
                if zombie:getTarget() == player then result.seen = true end
                local state = tostring(zombie:getCurrentStateName())
                if state == "ThumpState" or state == "AttackState" or state == "LungeState" then result.thumping = true end
                if distance <= Movement.close and entry.z == pz then result.close = true end
                if LosUtil.lineClear(cell, entry.x, entry.y, entry.z, px, py, pz, false) == LosUtil.TestResults.Blocked then
                    result.hidden = result.hidden + 1
                else
                    result.seen = true
                end
            end)
        end
    end
    return result
end

function Movement.zombies(player, square)
    if not square then return {hidden = 0} end
    local found, cell = gather(square)
    return assess(found, cell, player, square)
end

local memo

-- The best line for sneaking: the one through a square near the survivor with the most zombies hidden by walls (none seeing,
-- none close). Squares are tried every other tile within `scan`; the answer is kept a few seconds. Returns line, count; or nil and
-- why when no square has a hidden zombie in range.
function Movement.sneakSpot(player, origin)
    local here = player:getSquare()
    if not here then return nil, "Not on a square." end
    local x, y, z = here:getX(), here:getY(), here:getZ()
    local at = getTimestampMs and getTimestampMs() or 0
    if memo and memo.player == player and memo.x == x and memo.y == y and memo.z == z and at >= memo.at and at - memo.at < Movement.lookMs then
        return memo.line, memo.count
    end
    local found, cell = gather(here)
    local best, bestCount
    for dx = -Movement.scan, Movement.scan, 2 do
        for dy = -Movement.scan, Movement.scan, 2 do
            local square = squareAt(x + dx, y + dy, z)
            local line = square and indoors(square) and Movement.line(square, "sneak", origin)
            if line then
                local middle = squareAt(math.floor((line.a:getX() + line.b:getX()) / 2), math.floor((line.a:getY() + line.b:getY()) / 2), z)
                local zombies = assess(found, cell, player, middle or square)
                if not zombies.seen and not zombies.close and not zombies.thumping and zombies.hidden > 0
                        and (not best or zombies.hidden > bestCount) then
                    best, bestCount = line, zombies.hidden
                end
            end
        end
    end
    local why = "Needs zombies nearby with a wall between (none hidden within " .. Movement.range .. " tiles)."
    memo = {player = player, x = x, y = y, z = z, at = at, line = best, count = best and bestCount or why}
    return memo.line, memo.count
end

-- Why sneak practice may not run now, or nil: it is for when the player is here unless the setting allows it away.
function Movement.sneakHeld(player, now)
    local Presence, Options = require "AutoMindful/Presence", require "AutoMindful/Options"
    if Presence.away(player, now) and not Options.sneakAway() then
        return "Sneak practice runs while you are here (Settings: allow it while you are away)."
    end
end

-- A reason to stop at once and keep still: a zombie that sees or targets the survivor, thumps a door or window, or is close.
function Movement.sneakDanger(player)
    local stats = player:getStats()
    if number(stats:getNumChasingZombies()) > 0 or number(stats:getNumVisibleZombies()) > 0 then return "A zombie has seen the survivor." end
    local zombies = Movement.zombies(player, player:getSquare())
    if zombies.seen then return "A zombie can see the survivor." end
    if zombies.thumping then return "A zombie is breaking in." end
    if zombies.close then return "A zombie is close." end
end

return Movement
