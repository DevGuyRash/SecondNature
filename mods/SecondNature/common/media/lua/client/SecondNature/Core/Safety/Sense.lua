-- Safety perception (from Defense's Sense): what the threat picture reads of the game world. It turns live objects
-- into the plain tables Assess consumes: the snapshot of the survivor and the zombies that matter, pursuit evidence,
-- sight and hearing, the room the survivor is shut in, its car.
-- `ctl`, taken by the snapshot and the helpers around it, is the per-body memory Threat keeps: { model, memory,
-- watched, prevZeds, armour, shutMemo, unread, fight }. A caller with its own record of those fields can pass it.
-- Time is seconds of wall clock (Clock.wallMs). Nothing here runs at load.
-- The readers only the Defense planner uses (the planner's world over the cell, hide sight, weapon profiles, climbs,
-- throwables, the survivor's character table, recoil and strike timing, building entries) are not here: they are in
-- Defense/Readers.lua (building entries move to World/Access when that lands).

local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Model = require "SecondNature/Core/Safety/Model"
local Assess = require "SecondNature/Core/Safety/Assess"
local Rules = require "SecondNature/Core/Safety/Rules"
local Spotted = require "SecondNature/Core/Safety/Spotted"

local Sense = {}

local function now() return Clock.wallMs() / 1000 end
Sense.now = now

-- What zombie `zed` at (zx, zy) has to climb to come straight at (px, py): the first low fence, or open or broken
-- window, across its way: { kind, x, y (a point where its climb starts: half a tile before the edge, as traced),
-- nx, ny (a unit vector across it, toward the zombie) }, or nil when there is none, or its way is shut (a wall, a
-- door, a window it would have to break). (Whether it comes that way is the engine's to say.)
Sense.FENCE_NEAR = 6    -- looked for of zombies this near
function Sense.fence(cell, zed, zx, zy, px, py, pz)
    local steps = math.max(1, math.ceil(math.max(math.abs(px - zx), math.abs(py - zy)) * 2))
    local cx, cy = math.floor(zx), math.floor(zy)
    local sq = cell:getGridSquare(cx, cy, pz)
    for k = 1, steps do
        local nx, ny = math.floor(zx + (px - zx) * k / steps), math.floor(zy + (py - zy) * k / steps)
        -- (Across a corner: over the one edge, then the other.)
        for turn = 1, 2 do
            local tx, ty = nx, turn == 1 and cy or ny
            if tx ~= cx or ty ~= cy then
                local to = cell:getGridSquare(tx, ty, pz)
                if not sq or not to then return nil end
                local hop = sq:getHoppableTo(to)
                if hop then
                    local window = instanceof(hop, "IsoWindow")
                    if window and not hop:canClimbThrough(zed) then return nil end
                    local ex, ey = tx - cx, ty - cy
                    return { kind = (window or sq:isWindowTo(to)) and "window" or "fence", nx = -ex, ny = -ey,
                        x = math.max(cx, tx) - 0.5 * ex, y = math.max(cy, ty) - 0.5 * ey }
                end
                -- (A wall or a shut door: it goes some other way.)
                if sq:isBlockedTo(to) then return nil end
                cx, cy, sq = tx, ty, to
            end
        end
    end
    return nil
end

-- A square nothing stands in the way on: open ground, and no car on it (a car's squares count as free). Furniture under a
-- window or by a low fence is stood on, as the engine has it (IsoGridSquare.canStand: one climbs out over the bed under a
-- window), though it stands in the way anywhere else.
function Sense.open(sq)
    if sq:isFree(false) then return not sq:isVehicleIntersecting() end
    return sq:getProperties():has(IsoFlagType.solidtrans) and sq:canStand() and not sq:isVehicleIntersecting()
end

-- Zombie speed class from the replicated walk type, using the game's own classifier.
function Sense.zombieClass(z)
    if z:isCrawling() or z:isFakeDead() then return Model.CRAWLER end
    local walk = z:getWalkType()
    if walk then return IsoZombie.getSpeedTypeFromWalkType(walk) end
    local st = z:getSpeedType()
    if st >= 1 and st <= 3 then return st end
    return Model.FAST
end

-- A zombie's climb over a fence or in through a window, as the engine plays it (ClimbOverFenceState,
-- ClimbThroughWindowState): what it has become of it, set as it starts, and whether it has come over the top. nil
-- when `state`, the engine state it is in, is neither.
function Sense.climb(z, state)
    local what = state:find("ClimbOverFence", 1, true) and "Fence" or (state:find("ClimbThroughWindow", 1, true) and "Window") or nil
    if not what then return nil end
    return { kind = what:lower(), outcome = z:getVariableString("Climb" .. what .. "Outcome"),
        started = z:getVariableBoolean("Climb" .. what .. "Started") }
end

-- Down means temporarily harmless: knocked over or dead. Crawlers and fake-dead zombies are
-- on the floor too, but they bite whoever comes close, so they are never "down".
local function isDown(z)
    if z:isDead() or z:isKnockedDown() then return true end
    return z:isOnFloor() and not z:isCrawling() and not z:isFakeDead()
end

Sense.isDown = isDown

local function stateName(obj)
    local st = obj:getCurrentState()
    return st and tostring(st) or ""
end
Sense.stateName = stateName

-- Does engine state `state` of a zombie mean that it reels, from a blow, a shove or a bump?
function Sense.reeling(state)
    return state:find("Stagger", 1, true) ~= nil or state:find("HitReaction", 1, true) ~= nil or state:find("Bumped", 1, true) ~= nil
end

-- On the floor after a fall, a failed vault or a knock-down: nothing can be done until the
-- survivor is up again.
function Sense.playerDown(player)
    if player:isKnockedDown() then return true end
    local name = stateName(player)
    return name:find("FallDown", 1, true) ~= nil or name:find("GetUp", 1, true) ~= nil
        or name:find("KnockedDown", 1, true) ~= nil
end

-- In a car (nil outside one): its seat, whether the survivor drives it and it is moving or its engine running, and what
-- holds between the seat and what is outside, as the engine has it (AttackVehicleState.isPassengerExposed): a zombie can
-- get at the survivor only standing in its seat's area, through its seat's door when that is open or gone, or through
-- the door's window when that is open, broken or gone (`exposed`); a shut window there is thumped until its health
-- (`health`) is gone; a seat with no door, or a door with no window, holds for good. Where getting out leaves it: a
-- seat's outside place (as ISVehicleMenu finds it), for its own seat and the free ones it could change to (`exits`).
function Sense.vehicle(player)
    local car = player:getVehicle()
    if not car then return nil end
    local seat = car:getSeat(player)
    local out = { obj = car, seat = seat, driver = car:isDriver(player), stopped = car:isStopped(),
        engine = car:isEngineRunning(), area = car:getPassengerArea(seat), blocked = car:isExitBlocked(player, seat),
        lore = Sense.lore() }
    local door = car:getPassengerDoor(seat)
    if door and door:getDoor() then
        if not door:getInventoryItem() or door:getDoor():isOpen() then
            out.exposed = true
        else
            out.locked = door:getDoor():isLocked()
            local window = door:findWindow()
            if window then
                if window:isHittable() then out.health = window:getHealth() else out.exposed = true end
            end
        end
    end
    out.door = door
    -- Each way out (`exits`): its own seat's, and any free seat's it can change to first (ISSwitchVehicleSeat), where
    -- that seat's way out is not blocked; each from where the game puts one that gets out there.
    out.exits = {}
    for to = 0, car:getMaxPassengers() - 1 do
        local free = to == seat or (car:canSwitchSeat(seat, to) and not car:isSeatOccupied(to))
        local outside = free and not car:isExitBlocked(player, to) and car:getPassengerPosition(to, "outside")
        if outside then
            -- (Where the engine puts one that gets out there, BaseVehicle.setCharacterPosition: its area's place to stand
            -- where the position names an area, else the position itself.)
            local areaId = outside:getArea()
            local area = areaId and car:getScript():getAreaById(areaId)
            local x, y
            if area then
                local at = car:areaPositionWorld4PlayerInteract(area)
                x, y = at:getX(), at:getY()
            else
                local at = car:getWorldPos(outside:getOffset(), Vector3f.new())
                x, y = at:x(), at:y()
            end
            out.exits[#out.exits + 1] = { seat = to, x = x, y = y, switch = to ~= seat }
        end
    end
    if out.exits[1] then out.exitX, out.exitY = out.exits[1].x, out.exits[1].y end
    return out
end

-- Engine states in which a zombie is free to come for the survivor: idle, turning, walking or
-- finding its way. In any other (reeling, on the floor, getting up, lunging, biting, climbing,
-- thumping its way through something, eating) it is kept from it, or coming.
local FREE_TO_COME = { "Idle", "Turn", "Walk", "PathFind" }
local function freeToCome(state)
    for _, part in ipairs(FREE_TO_COME) do
        if state:find(part, 1, true) then return true end
    end
    return false
end

-- Where the survivor looks this frame, a unit vector: its animated body and twist
-- (getLookAngleRadians), which turn after the facing. A bite from the front of it does
-- nothing while we swing or shove (Rules.engine.guardDot), and a blow lands only in its cone
-- around it (Rules.engine.proneCone).
function Sense.look(player)
    local look = player:getLookAngleRadians()
    return math.cos(look), math.sin(look)
end

-- How a zombie on the floor lies: its pose (GameFacts.poses) and where its head is toward. On its
-- back its head is behind its facing; on its front, or crawling, ahead of it.
function Sense.lying(z, crawling)
    local fx, fy = z:getForwardDirectionX(), z:getForwardDirectionY()
    local l = math.sqrt(fx * fx + fy * fy)
    if l < 1e-6 then return nil end
    if crawling then return "crawl", fx / l, fy / l end
    if z:isFallOnFront() then return "front", fx / l, fy / l end
    return "back", -fx / l, -fy / l
end

-- The sandbox's rules for zombies' health and armour and for blows that hit several (SandboxVars, which
-- the game keeps in step with the server's), or the game's defaults where it does not say.
function Sense.lore()
    local lore = SandboxVars and SandboxVars.ZombieLore or {}
    return { toughness = tonumber(lore.Toughness) or Rules.TOUGHNESS_NORMAL, armour = tonumber(lore.ZombiesArmorFactor) or 1,
        armourMost = tonumber(lore.ZombiesMaxDefense) or 100, multiHit = SandboxVars ~= nil and SandboxVars.MultiHitZombies == true,
        -- (With it, no climb over a tall fence fails or is a struggle: Climb.wall.)
        easyClimbing = SandboxVars ~= nil and SandboxVars.EasyClimbing == true,
        -- (A zombie's strength and its cognition, by the sandbox's numbers: Rules.doorHolds.)
        strength = tonumber(lore.Strength), cognition = tonumber(lore.Cognition),
        -- (Zombies' speed by the sandbox: 1 sprinters, 2 fast shamblers, 3 shamblers, the engine's speed types as Model's
        -- classes are, 4 random.)
        speed = tonumber(lore.Speed),
        -- (How long they remember the survivor out of sight: Rules.forget.)
        memory = tonumber(lore.Memory),
        -- (Whether a climber near the survivor may lunge as it comes over a fence or through a window: the engine's
        -- IsoZombie.shouldDoFenceLunge asks it first. On in every preset.)
        fenceLunge = lore.ZombiesFenceLunge ~= false,
        -- (How keenly they see: 1 eagle eyes, 2 normal, 3 poor, 4 any of those at random, 5 normal or poor: Rules.visionRadius.)
        sight = tonumber(lore.Sight) }
end

-- What a shut door or window has left to take before it gives: its own health and, ahead of it, its barricades' on
-- either side (the thumps go to a barricade first: getThumpableFor).
function Sense.entryHealth(door)
    local health = math.max(0, door:getHealth())
    -- (Each side by itself: a barricade on the far side counts when there is none on the near one.)
    local near, far = door:getBarricadeOnSameSquare(), door:getBarricadeOnOppositeSquare()
    if near then health = health + math.max(0, near:getHealth()) end
    if far then health = health + math.max(0, far:getHealth()) end
    return health
end

-- The room the survivor is shut in, if it is: the squares of its floor a zombie could walk to it from without breaking
-- anything (no wall, shut door or shut window between; an open door or window, a broken pane or a low fence is no bar
-- to one), `inside(x, y)` saying whether a point is in it, with the shut doors and windows round it that a zombie can
-- stand at the far side of (`entries`: { kind, obj, x, y (the square inside), outX, outY, health (Sense.entryHealth),
-- locked }) and the sandbox's lore. Not shut in (nil) outside a building, or where those squares take in a stair (a way
-- to another floor) or lie over one, or one is outside the building or Sense.SHUT_REACH
-- tiles off. Looked at again each Sense.SHUT_EVERY s, or once the survivor is on another square.
Sense.SHUT_REACH = 12   -- tiles to each side (as far as the survivor's ways are flooded: Route.RADIUS)
Sense.SHUT_EVERY = 0.5
local sides4

-- The room as a resumable job: `step(over)` walks squares until `over()` says the time is up and returns true once it knows
-- (the room in `job.shut`, nil for not shut in), reading nothing more once it has. A room already looked at lately is
-- answered at once.
function Sense.shutJob(ctl, player, t)
    local start = player:getCurrentSquare()
    local job = { shut = nil }
    if not start or not start:getBuilding() then
        function job.step() return true end
        return job
    end
    local memo = ctl.shutMemo
    if memo and memo.sq == start and t - memo.t < Sense.SHUT_EVERY then
        job.shut = memo.shut
        function job.step() return true end
        return job
    end
    sides4 = sides4 or { IsoDirections.N, IsoDirections.S, IsoDirections.E, IsoDirections.W }
    local x0, y0 = start:getX(), start:getY()
    local squares, queue, head, entries, met = { [x0 .. "," .. y0] = true }, { start }, 1, {}, {}
    local shut = { squares = squares, entries = entries, lore = Sense.lore() }
    local function finish()
        if shut then
            function shut.inside(x, y) return squares[math.floor(x) .. "," .. math.floor(y)] == true end
        end
        ctl.shutMemo = { sq = start, t = t, shut = shut }
        job.shut = shut
        return true
    end
    function job.step(over)
        while shut and queue[head] do
            local sq = queue[head]
            head = head + 1
            local x, y = sq:getX(), sq:getY()
            if sq:HasStairs() or not sq:getBuilding() or math.abs(x - x0) >= Sense.SHUT_REACH or math.abs(y - y0) >= Sense.SHUT_REACH then
                shut = nil
                break
            end
            for _, side in ipairs(sides4) do
                local o = sq:getAdjacentSquare(side)
                local key = o and (o:getX() .. "," .. o:getY())
                -- (A stair up to this floor comes up through the squares above it: runs p38 and p39, a room upstairs taken
                -- for shut in with its stair in it.)
                local under = o and not squares[key] and getCell():getGridSquare(o:getX(), o:getY(), o:getZ() - 1)
                if under and under:HasStairs() then
                    shut = nil
                    break
                end
                if o and not squares[key] then
                    local door = sq:getDoorTo(o)
                    local window = not door and sq:getWindowTo(o) or nil
                    local bar = door or window
                    local barred = window and window:isBarricaded()
                    local open = (door and door:IsOpen()) or (window and not barred and (window:IsOpen() or window:isSmashed()))
                    if bar and not open then
                        if not met[bar] and Sense.open(o) then
                            met[bar] = true
                            entries[#entries + 1] = { kind = door and "door" or "window", obj = bar, x = x + 0.5, y = y + 0.5,
                                outX = o:getX() + 0.5, outY = o:getY() + 0.5, health = Sense.entryHealth(bar),
                                locked = (door and (door:isLocked() or door:isLockedByKey())) or (window and window:isLocked()) or false }
                        end
                    elseif (bar or not sq:isBlockedTo(o) or sq:getHoppableTo(o)) and Sense.open(o) then
                        squares[key] = true
                        queue[#queue + 1] = o
                    end
                end
            end
            if over and over() and queue[head] and shut then return false end
        end
        return finish()
    end
    return job
end

function Sense.shutIn(ctl, player, t)
    local job = Sense.shutJob(ctl, player, t)
    job.step(nil)
    return job.shut
end

-- Live reads the engine did not answer, by name (ctl.unread): what they would change then counts for nothing.
local function answer(ctl, name, default, read)
    local ok, value = pcall(read)
    ctl.unread = ctl.unread or {}
    if ok and type(value) == "number" then
        ctl.unread[name] = nil
        return value
    end
    ctl.unread[name] = true
    return default
end

-- The share of a blow that zombie z's clothes let through to its body (the parts a standing blow
-- picks from, and a floor blow on the body: hands to neck), its head (head and neck) and its legs
-- (groin to feet), on average over the parts (IsoGameCharacter.getBodyPartClothingDefense, as the
-- engine adds it up: Rules.letsThrough). Clothes hardly change, so it is read once in a while.
Sense.NEAR_ARMOUR, Sense.ARMOUR_EVERY = 8, 6
local PARTS = { body = { 0, 9 }, head = { 8, 9 }, legs = { 10, 16 } }
function Sense.armour(ctl, z, t)
    -- Zombies come and go: what was read of them is let go now and then.
    if not ctl.armour or t - ctl.armourT > 60 then ctl.armour, ctl.armourT = {}, t end
    local a = ctl.armour[z]
    if a and t - a.t < Sense.ARMOUR_EVERY then return a end
    a = { t = t }
    local lore = ctl.lore or Sense.lore()
    for name, range in pairs(PARTS) do
        local sum, n = 0, 0
        for i = range[1], range[2] do
            local scratch = answer(ctl, "armour", 0, function() return z:getBodyPartClothingDefense(i, false, false) end)
            local bite = answer(ctl, "armour", 0, function() return z:getBodyPartClothingDefense(i, true, false) end)
            sum, n = sum + Rules.letsThrough(scratch, bite, lore.armour, lore.armourMost), n + 1
        end
        a[name] = sum / n
    end
    ctl.armour[z] = a
    return a
end

-- What zombie z is doing and since when (Assess.watched), as seen at time t: reels, bites, falls and
-- getting up run on the engine's clocks from when they start.
local function watched(ctl, z, t)
    local state = z:getCurrentStateName() or ""
    local down = isDown(z)
    local reeling = Sense.reeling(state)
    -- (One getting up is one thing it does, though it counts as down only for the first of it. One climbing
    -- comes up to the top first, then goes by its clips from coming over it on: Rules.climbing.)
    local climb = Sense.climb(z, state)
    local key = state
    if climb then key = climb.started and state .. "|over" or state
    elseif down and not state:find("GetUp", 1, true) then key = state .. "|down" end
    local w = Assess.watched(ctl.watched[z], key, reeling, z:getHitTime(), t)
    ctl.watched[z] = w
    return w, state, down, reeling
end

-- Every frame, the zombies near: what each is doing is then timed to the frame, not to the snapshot.
Sense.WATCH_NEAR = 8
function Sense.watch(ctl, t)
    if not ctl.snap then return end
    ctl.watched = ctl.watched or {}
    for _, e in ipairs(ctl.snap.nearby) do
        if not e.id:isDead() then watched(ctl, e.id, t) end
    end
end

-- The survivor's own velocity (tiles/s), over the last tenth of a second of frames: nil until there is one.
Sense.MOTION_OVER = 0.1
function Sense.motion(ctl, player, t)
    local m = ctl.motion
    local x, y = player:getX(), player:getY()
    if not m or t - m.t > 1 then m = { x = x, y = y, t = t }; ctl.motion = m
    elseif t - m.t >= Sense.MOTION_OVER then
        m.vx, m.vy = (x - m.x) / (t - m.t), (y - m.y) / (t - m.t)
        m.x, m.y, m.t = x, y, t
    end
    return m.vx, m.vy
end

-- A blow or a shove of ours landed on zombie z at time t (Assess.watched).
function Sense.struck(ctl, z, t)
    local w = ctl.watched and ctl.watched[z]
    if w then w.struck = t end
end

-- Snapshot: player state plus every relevant zombie with velocity from the previous sample.
-- The survivor's health and how many wounds it has (scratched, bitten and bleeding parts): what a hit shows in, in
-- multiplayer too, where the damage events are not raised on the client.
function Sense.body(player)
    local body = player:getBodyDamage()
    -- (A Java Integer is no number to Lua: the counts are converted, as everything read from the engine is.)
    return Num.of(body:getOverallBodyHealth(), 100),
        Num.of(body:getNumPartsScratched(), 0) + Num.of(body:getNumPartsBitten(), 0) + Num.of(body:getNumPartsBleeding(), 0)
end

-- What a zombie's target is, in words for the decision log: a player by name, another zombie, an animal, or something.
function Sense.who(target)
    -- (An animal first: the game's animals are players to instanceof.)
    if instanceof(target, "IsoAnimal") then return "an animal" end
    if instanceof(target, "IsoZombie") then return "a zombie" end
    if instanceof(target, "IsoPlayer") then
        local ok, name = pcall(function() return target:getUsername() end)
        return "player " .. tostring(ok and name or "?")
    end
    return "something else"
end

-- Path goals can survive cancellation and the end of a walk. Only read them while the
-- zombie is following the path. A remote walk may supply a location without a character.
function Sense.pursuit(z, player, me, entry)
    local target = z:getTarget()
    entry.targetsMe = target == player
    entry.sees = entry.targetsMe and z:isTargetVisible()
    entry.remote = z:isRemoteZombie()
    entry.otherTarget = target ~= nil and target ~= player
    if entry.otherTarget then entry.biting, entry.outcome = false, nil end
    -- (Whose target it has, for the decision log: another player by name, or what else it is after.)
    if entry.otherTarget then entry.targetWho = Sense.who(target) end
    local state = entry.state
    if not (state:find("WalkToward", 1, true) or state:find("PathFind", 1, true)) then return end
    local path = z:getPathFindBehavior2()
    if not path:isMovingUsingPathFind() then return end
    local who = path:getTargetChar()
    entry.pathToMe = who == player
    if not target and who and who ~= player then entry.otherTarget, entry.targetWho = true, Sense.who(who) end
    local here = math.floor(path:getTargetZ()) == me.z and math.floor(path:getTargetX()) == math.floor(me.x)
        and math.floor(path:getTargetY()) == math.floor(me.y)
    local sound = path:isGoalSound()
    -- On its way to a noise a player made (IsoZombie.isMovingToPlayerSound: the sound's source was a player). Its goal is
    -- the sound's square scattered by up to a 2.5th of how far off it heard it (RespondToSound), so where it walks is no
    -- test of whose sound it was. Where this client runs it, the engine says; a remote one's states are the network's,
    -- and one going to the survivor's own square is going to it.
    local fromPlayer = z:isMovingToPlayerSound()
    entry.hears = sound and (fromPlayer or here)
    -- (For the decision log: whether the engine says a player made it, or only that it leads to the survivor's square.)
    entry.noiseFromPlayer = sound and fromPlayer or false
    -- (A sound no player made, where this client knows: an alarm, a car. Where it runs elsewhere, whose it was is unknown.)
    entry.soundElsewhere = sound and not entry.hears and not entry.remote
    -- (Where it is going: a sound elsewhere draws it along a way the survivor's may cross.)
    if entry.soundElsewhere then entry.goalX, entry.goalY = path:getTargetX(), path:getTargetY() end
    entry.pathToMe = entry.pathToMe or (here and not who and path:isGoalLocation())
    if here and entry.z ~= me.z and (entry.pathToMe or entry.hears) and z:hasPath() then
        entry.pathLength = path:getPathLength()
    end
end

function Sense.sprintStatus(player, stats)
    return (stats or player:getStats()):get(CharacterStat.ENDURANCE), player:canSprint() and player:isAllowSprint()
end

-- The survivor as the zombies' world has it: its place, state, load, exertion, what the zombies can find it by.
local function meOf(player, ctl, t, lore)
    local stats = player:getStats()
    local endurance, canSprint = Sense.sprintStatus(player, stats)
    local lx, ly = Sense.look(player)
    local me = {
        x = player:getX(), y = player:getY(), z = math.floor(player:getZ()),
        endurance = endurance,
        weight = player:getInventoryWeight(), maxWeight = player:getMaxWeight(),
        canSprint = canSprint,
        canRun = player:isAllowRun(),
        sneaking = player:isSneaking(),
        down = Sense.playerDown(player),
        climbing = player:isClimbing(),
        -- Floor attacks (stomps, weapon blows on a downed zombie) only happen with the
        -- player's "auto prone attack" option; a client mod cannot press the manual key.
        canStomp = getCore():isOptionAutoProneAtk(),
        -- How near a standing zombie keeps a press from being aimed at the floor (the player's option).
        proneIgnore = getCore():getIgnoreProneZombieRange(),
        heavyLoad = player:getMoodles():getMoodleLevel(MoodleType.HEAVY_LOAD),
        panic = player:getMoodles():getMoodleLevel(MoodleType.PANIC),
        strength = player:getPerkLevel(Perks.Strength),
        sitting = player:isSitting(),
        resting = player:isResting(),
        indoors = player:getCurrentBuilding() ~= nil,
        -- Facing, and where the survivor looks (Sense.look).
        fx = player:getForwardDirectionX(), fy = player:getForwardDirectionY(),
        lx = lx, ly = ly,
        building = player:getCurrentBuilding(),
    }
    local time = getGameTime()
    local elapsed = time:getRealworldSecondsSinceLastUpdate()
    local multiplayer = isClient()
    local updates = multiplayer and getServerFPS() or getAverageFPS()
    me.exertion = {
        pacing = player:getPacingMod(), recovery = player:getRecoveryMod(), heat = player:getHyperthermiaMod(),
        fatigue = stats:get(CharacterStat.FATIGUE), regen = getSandboxOptions():getEnduranceRegenMultiplier(),
        overweight = player:hasTrait(CharacterTrait.OVERWEIGHT), athletic = player:hasTrait(CharacterTrait.ATHLETIC),
        asthmatic = player:hasTrait(CharacterTrait.ASTHMATIC), dragging = player:isDraggingCorpse(),
        unlimited = player:isUnlimitedEndurance(),
        ticks = not multiplayer and elapsed > 0 and time:getMultiplier() / elapsed or nil,
        updates = updates and updates > 0 and updates or nil,
        runBase = ZomboidGlobals.RunningEnduranceReduce, sprintBase = ZomboidGlobals.SprintingEnduranceReduce,
        recoverBase = ZomboidGlobals.ImobileEnduranceIncrease,
    }
    -- How far the zombies find the survivor again once they have spotted it (Rules.visionRadius): by the light on its
    -- square for this player and the weather, at the keenest sight the sandbox lets one have and at the usual; and how
    -- long they remember it out of that (Rules.forget). Beyond the one for the whole of the other, they have lost it.
    do
        local sq = player:getCurrentSquare()
        local light = sq and sq:getLightLevel(player:getPlayerNum()) or 1
        local climate = getClimateManager()
        local rain, fog = climate and climate:getRainIntensity() or 0, climate and climate:getFogIntensity() or 0
                local keenest, sight = Rules.sightClasses(lore.sight)
        me.seeRadius = { doom = Rules.visionRadius(light, rain, fog, keenest),
            normal = Rules.visionRadius(light, rain, fog, sight) }
        me.forget = Rules.forget(lore)
        -- (The room it is in, for how its sounds carry: Rules.hears; false outdoors.)
        me.room = sq ~= nil and sq:getRoom() or false
        -- How loud its steps are (Rules.footstepRadius): the engine's own Lightfoot, Nimble and sneak shares, its traits, its
        -- shoes, and whether it is in a room.
        me.steps = { lightfoot = player:getLightfootMod(), nimble = player:getNimbleMod(), sneakMod = player:getSneakSpotMod(),
            graceful = player:hasTrait(CharacterTrait.GRACEFUL), clumsy = player:hasTrait(CharacterTrait.CLUMSY),
            barefoot = player:getWornItem(ItemBodyLocation.SHOES) == nil, indoors = sq ~= nil and sq:getRoom() ~= nil }
    end
    -- In a car the seat is what holds (Sense.vehicle), not a room.
    me.vehicle = Sense.vehicle(player)
    return me, multiplayer
end

-- One zombie read in full into the job's lists. `d` is its distance, `track` how it is followed from one refresh to the next.
local function readFull(job, z, zx, zy, d, track)
    local ctl, me, t = job.ctl, job.me, now()
    local prev, nextPrev, seen, zeds, nearby = job.prev, job.nextPrev, job.seen, job.zeds, job.nearby
    local sounds, cell, viewer, spotted, player = job.sounds, job.cell, job.viewer, job.spotted, job.player
    local dx, dy = zx - me.x, zy - me.y
    local p = prev[z]
    if not p or p.track ~= track then
        ctl.watched[z] = nil
        if ctl.armour then ctl.armour[z] = nil end
        p = nil
    end
    local zz = math.floor(z:getZ())
    local w, state, down, reeling = watched(ctl, z, t)
    seen[z] = w
    local entry = { id = z, track = track, x = zx, y = zy, z = zz, dist = d, class = Sense.zombieClass(z), down = down,
        crawling = z:isCrawling(), prone = z:isProne() }
    -- On a multiplayer client the lunge state is "LungeNetworkState".
    entry.state = state
    entry.climbing = state:find("Climb", 1, true) ~= nil
    entry.climb = entry.climbing and Sense.climb(z, state) or nil
    if d <= Sense.FENCE_NEAR and zz == me.z and not entry.climbing and not entry.crawling and not down then
        entry.fence = Sense.fence(cell, z, zx, zy, me.x, me.y, zz)
        if entry.fence then entry.fence.lunges = job.lore.fenceLunge end
    end
    entry.lunging = state:find("Lunge", 1, true) ~= nil
    -- Reeling from a blow, a shove or a bump: it cannot attack for a moment.
    entry.staggered = reeling
    -- Biting: the engine's attack state (bite start, then success or fail).
    entry.biting = state:find("Attack", 1, true) ~= nil and state:find("Vehicle", 1, true) == nil
    entry.outcome = entry.biting and z:getAttackOutcome() or nil
    entry.health = z:getHealth()
    entry.walk = z:getWalkType()
    -- How well it hears (the sandbox's hearing, as the engine has it for this one) and the room it is in: what
    -- the survivor's blows call in (Rules.hears).
    entry.hearing = sounds:getHearingMultiplier(z)
    local zsqRoom = z:getCurrentSquare()
    entry.room = zsqRoom ~= nil and zsqRoom:getRoom() or false
    -- Whether the survivor can see it: its square is one the game draws for this player (light, walls, trees
    -- and the view cone, as the game judges them).
    entry.visible = zsqRoom ~= nil and zsqRoom:isCanSee(viewer) or false
    -- Whether the survivor has it in sight (the engine's spotted list; not one playing dead). `entry.seen`,
    -- below, is another thing: how long the zombie has watched its target.
    entry.spotted = spotted[z] == true
    -- Whether the survivor itself has struck or shoved it (Fight's own count: the engine's counts every blow,
    -- whoever landed it).
    entry.struckByMe = ctl.fight ~= nil and ctl.fight.struck ~= nil and (ctl.fight.struck[z] or 0) > 0
    entry.look = z:getLookAngleRadians()
    -- The blows it has taken (the engine counts them: Rules.hitWeight), how it lies, if it is on
    -- the floor, and what its clothes let through.
    entry.hits = z:getHitTime()
    if entry.down or entry.crawling then
        entry.pose, entry.hx, entry.hy = Sense.lying(z, entry.crawling)
    end
    if d <= Sense.NEAR_ARMOUR then
        local a = Sense.armour(ctl, z, t)
        entry.takes, entry.takesHead, entry.takesLegs = a.body, a.head, a.legs
    end
    -- How long it has watched its target: a bite needs half a second of it.
    entry.seen = z:getTargetSeenTime()
    do
        local zsq = z:getCurrentSquare()
        local building = zsq and zsq:getBuilding()
        entry.indoors = building ~= nil
        if me.building then entry.inside = building == me.building end
    end
    -- Outside the room the survivor is shut in: on another floor, or on its own beyond the room's doors.
    if me.shut then entry.shutOut = zz ~= me.z or not me.shut.inside(zx, zy) end
    local window = p and p.window or { x = zx, y = zy, t = t }
    -- How far it has come nearer by its own moving since gainT, when it last came a
    -- body's width (so jitter in where it is reported does not count as coming).
    local gain, gainT = 0, t
    if p and t > p.t then
        local dt = t - p.t
        entry.vx, entry.vy = (zx - p.x) / dt, (zy - p.y) / dt
        if d > 0.01 then entry.approach = -(entry.vx * dx + entry.vy * dy) / d end
        gain, gainT = math.max(0, p.gain + (entry.approach or 0) * dt), p.gainT
        if gain > Rules.engine.bodyGap or entry.down or not freeToCome(state) then gain, gainT = 0, t end
    end
    local trackNow = { track = track, x = zx, y = zy, t = t, window = window, gain = gain, gainT = gainT }
    nextPrev[z] = trackNow
    -- How long it has been free to come and come no nearer (Combat.standsOff).
    entry.stalledFor = t - gainT
    -- Seconds in the current engine state (a bite lands 0.51 s after it starts; a
    -- stagger or hit reaction lasts a known time, from the last blow).
    entry.stateFor = t - w.since
    Sense.pursuit(z, player, me, entry)
    entry.moving = z:isMoving()
    if entry.remote and not entry.down and (entry.moving or entry.lunging) then
        Assess.remoteMotion(entry, me, p, trackNow)
    end
    -- Whether it knows where the survivor is (IsoZombie.isTargetLocationKnown: it saw it within its bonus, or
    -- since its last update), and so what it is doing about the survivor (Assess.activity).
    entry.knows = entry.targetsMe and z:isTargetLocationKnown()
    entry.sameFloor = zz == me.z
    entry.activity = Assess.activity(entry)
    -- Where it last knew the survivor to be (IsoZombie.isTargetLocationKnown), kept while it goes there.
    if entry.knows then
        entry.lastKnownX, entry.lastKnownY = me.x, me.y
    elseif p then
        entry.lastKnownX, entry.lastKnownY = p.lastKnownX, p.lastKnownY
    end
    trackNow.lastKnownX, trackNow.lastKnownY = entry.lastKnownX, entry.lastKnownY
    -- One on the floor: whether anyone stands on it, and, where this client runs it, what its reanimate timer
    -- has left (it gets up when that is out, unless it is stood on then: Rules.pinReach). In the lab's game the
    -- client ran every zombie near it.
    if entry.down and state == "ZombieOnGroundState" then
        entry.pinned = z:isBeingSteppedOn()
        if z:isLocal() then entry.lieLeft = math.max(0, z:getReanimateTimer()) / Rules.engine.thirty end
    end
    -- Learn the real pursuit speed of each class from zombies actively closing in,
    -- measured over at least a second so lunges and position jitter average out.
    local win = nextPrev[z].window
    if t - win.t >= 1.0 then
        if entry.targetsMe and entry.approach and entry.approach > 0.2 and not entry.down then
            ctl.model:observeZombie(entry.class, Geom.dist(win.x, win.y, zx, zy) / (t - win.t), entry.walk)
        end
        nextPrev[z].window = { x = zx, y = zy, t = t }
    end
    if d <= Sense.WATCH_NEAR and zz == me.z then nearby[#nearby + 1] = entry end
    zeds[#zeds + 1] = entry
end

-- The snapshot is a job a few zombies at a time, so no frame pays for all of them (issue 264). Every loaded zombie is
-- first looked at cheaply (its place, whether it is dead, whether it targets the survivor: five calls); only those that
-- matter are read in full: within Sense.NEAR_TILES, or targeting the survivor, or still remembered as after it, the
-- nearest Sense.MAX_FULL of them. The rest are counted by bearing in `snap.far` (Assess adds them to the horde and the
-- sectors), and cost nothing more. NEAR_TILES is beyond how far a zombie sees (Rules.visionRadius at its best), so a
-- zombie left out can neither make the level aware nor be a pursuer the survivor has not noticed it has.
Sense.NEAR_TILES = 30
Sense.MAX_FULL = 60
Sense.SECTORS = Assess.SECTORS -- the bearings `snap.far` is counted in

-- A snapshot under way: Sense.snapshotJob(player, ctl) -> job; job.step(over) does zombies until over() says the time is
-- up and returns true once the snapshot is whole in job.result. `over` may be nil (all at once).
function Sense.snapshotJob(player, ctl)
    local t = now()
    local lore = Sense.lore()
    ctl.lore = lore
    ctl.memory = ctl.memory or Assess.newMemory()
    ctl.model = ctl.model or Model.new()
    local me, multiplayer = meOf(player, ctl, t, lore)
    ctl.watched = ctl.watched or {}
    local cell = getCell()
    local job = { player = player, ctl = ctl, me = me, lore = lore, prev = ctl.prevZeds or {}, nextPrev = {}, seen = {},
        zeds = {}, nearby = {}, sounds = getWorldSoundManager(), cell = cell, viewer = player:getPlayerNum(),
        spotted = Spotted.set(player), list = cell:getZombieList(), at = 0, phase = "look", cands = {},
        far = { count = 0, otherFloor = 0, nearest = math.huge, sectors = {} }, t = t }
    for k = 1, Sense.SECTORS do job.far.sectors[k] = 0 end
    local engaged = ctl.memory.engagedUntil

    local function far(zx, zy, zz, d)
        local f = job.far
        if zz ~= me.z then f.otherFloor = f.otherFloor + 1 return end
        f.count = f.count + 1
        if d < f.nearest then f.nearest = d end
        local k = Geom.sector(zx - me.x, zy - me.y, Sense.SECTORS)
        f.sectors[k] = f.sectors[k] + 1
    end

    -- Phase 1: look at each zombie: dead ones are forgotten, those that matter become candidates.
    local function look(over)
        -- (The game's list changes between slices: its size is read again as one begins, and a place that is no longer there
        -- is skipped.)
        -- (Nothing changes the list inside one slice: its size is read once for each.)
        local size = job.list:size()
        while job.at < size do
            local z = job.list:get(job.at)
            job.at = job.at + 1
            if z == nil then
                -- nothing there any more
            elseif z:isDead() then
                local online = multiplayer and z:getOnlineID()
                engaged[online and online >= 0 and online or z] = nil
            else
                local zx, zy = z:getX(), z:getY()
                local d = Geom.dist(me.x, me.y, zx, zy)
                local online = multiplayer and z:getOnlineID()
                local track = online and online >= 0 and online or z
                local zz = math.floor(z:getZ())
                if d <= Sense.NEAR_TILES or (engaged[track] or -1) > t or z:getTarget() == player then
                    job.cands[#job.cands + 1] = { z = z, x = zx, y = zy, zz = zz, d = d, track = track }
                else
                    far(zx, zy, zz, d)
                end
            end
            if over and over() then return false end
        end
        return true
    end

    -- Phase 2: the nearest MAX_FULL are read in full; the others are counted. (The sort is a job of its own, so no slice
    -- carries all of it.)
    local sorting
    local function choose(over)
        local c = job.cands
        if #c > Sense.MAX_FULL then
            sorting = sorting or Sort.job(c, function(a, b) return a.d < b.d end)
            if not sorting(nil, over) then return false end
            for i = #c, Sense.MAX_FULL + 1, -1 do
                far(c[i].x, c[i].y, c[i].zz, c[i].d)
                c[i] = nil
            end
        end
        job.at = 1
        return true
    end

    local function finish()
        ctl.prevZeds, ctl.watched = job.nextPrev, job.seen
        job.result = { t = t, me = me, zeds = job.zeds, nearby = job.nearby, forget = me.forget, far = job.far,
            fireKillRate = job.burn }
        job.phase = "done"
    end

    function job.step(over)
        if job.phase == "look" then
            if not look(over) then return false end
            job.phase = "choose"
        end
        if job.phase == "choose" then
            if not choose(over) then return false end
            job.phase = "room"
            -- (The room the survivor is shut in, before any zombie is read: what is outside it is priced by what holds it.)
            job.shutJob = not me.vehicle and Sense.shutJob(ctl, player, t) or nil
        end
        if job.phase == "room" then
            if job.shutJob then
                if not job.shutJob.step(over) then return false end
                me.shut = job.shutJob.shut
            end
            job.phase = "read"
        end
        if job.phase == "read" then
            local c = job.cands
            while job.at <= #c do
                local e = c[job.at]
                job.at = job.at + 1
                if not job.burn then job.burn = e.z:getFireKillRate() end
                readFull(job, e.z, e.x, e.y, e.d, e.track)
                if over and over() then return false end
            end
            finish()
        end
        return true
    end
    return job
end

-- The whole snapshot at once (tests, and a caller that waits for it).
function Sense.snapshot(player, ctl)
    local job = Sense.snapshotJob(player, ctl)
    job.step(nil)
    return job.result
end

return Sense
