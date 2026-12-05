-- Simple answers about zombies for jobs. See docs/core/index.md, "Safety".
--   Danger.read(body)         -> "clear" | "wary" | "engaged", reason
--                                engaged: hands off, the player or the survivor's legs are needed;
--                                wary: stay where you are, only care that needs no walking and no noise
--   Danger.bleeding(body)     -> true when the survivor has a bleeding wound (an injury to treat, not a danger to wait out)
--   Danger.quietFor(body[, now]) -> milliseconds with no zombie seen, close or heard, or since the survivor was first
--                                watched (Autopilot's outdoor quiet memory)
--   Danger.near(body[, value]) -> whether a zombie was in sight or within Danger.NEAR_TILES when quietFor last looked;
--                                with `value`, sets it (Autopilot's Outdoors.gate says so when it finds one itself)
--   Danger.within(body, tiles[, x, y]) -> awake zombies the game has loaded within `tiles` of the survivor (or of the point
--                                x, y: the way to a room it would walk) on the survivor's floor or next to it
--   Danger.forget(body)       -> drop the quiet memory
-- Always the game's own three live counts, exactly as Autopilot's Danger read them, whatever else is known (Stats from
-- IsoPlayer.updateLOS and IsoZombie.postUpdateInternal): fire is engaged; so is any loaded zombie that targets the
-- survivor (getNumChasingZombies: at any distance, in any state), or one in sight within 3 tiles (getNumVeryCloseZombies,
-- a zombie playing dead too); one in sight within 7 tiles in the same room is wary (getNumVisibleZombies). It never reads
-- the threat picture and never makes one. Time is wall-clock milliseconds (Clock.wallMs).
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Danger = {}

Danger.CHASE_TILES, Danger.CLOSE_TILES, Danger.SIGHT_TILES = 10, 3, 7 -- the engine's (IsoPlayer.updateLOS)
Danger.HEARD_TILES, Danger.NEAR_TILES = 15, 8                         -- Autopilot's Outdoors.heardTiles, nearTiles
Danger.WATCH_GAP_MS = 15000                                           -- unwatched this long, the gap says nothing
Danger.LOOK_MS = 1000                                                 -- quietFor looks at most this often

local function count(value) return Num.of(value, 0) end

function Danger.read(body)
    if not body then return "clear" end
    local c = body.character
    if Safe.call(c, "isOnFire") == true then return "engaged", "the survivor is on fire" end
    local stats = Safe.call(c, "getStats")
    local chasing = count(Safe.call(stats, "getNumChasingZombies"))
    local close = count(Safe.call(stats, "getNumVeryCloseZombies"))
    local visible = count(Safe.call(stats, "getNumVisibleZombies"))
    if chasing > 0 then return "engaged", "zombies are after the survivor" end
    if close > 0 then return "engaged", "zombies are nearby" end
    if visible > 0 then return "wary", "zombies are nearby" end
    return "clear"
end

function Danger.bleeding(body)
    if not body then return false end
    local damage = Safe.call(body.character, "getBodyDamage")
    return count(Safe.call(damage, "getNumPartsBleeding")) > 0
end

-- The loaded zombies, once: awake ones on this floor or next to it (the nearest a survivor could hear), counted within
-- each of `radii` tiles of the survivor (or of cx, cy); with `first`, stops as soon as every radius has one. Returns the
-- counts.
local function scan(body, radii, first, cx, cy)
    local counts = {}
    for i = 1, #radii do counts[i] = 0 end
    local c = body.character
    local cell = type(getCell) == "function" and Safe.try(getCell)
    local list = Safe.call(cell, "getZombieList")
    local size = list and count(Safe.call(list, "size")) or 0
    local px, py, pz = Num.of(Safe.call(c, "getX"), nil), Num.of(Safe.call(c, "getY"), nil), Num.of(Safe.call(c, "getZ"), nil)
    if not px or not py then return counts end
    if cx and cy then px, py = cx, cy end
    for index = 0, size - 1 do
        local zombie = Safe.call(list, "get", index)
        if zombie and Safe.call(zombie, "isDead") ~= true then
            local x, y, z = Num.of(Safe.call(zombie, "getX"), nil), Num.of(Safe.call(zombie, "getY"), nil),
                Num.of(Safe.call(zombie, "getZ"), nil)
            if x and y and (not pz or not z or math.abs(z - pz) <= 1) then
                local d2 = (x - px) ^ 2 + (y - py) ^ 2
                local all = true
                for i, tiles in ipairs(radii) do
                    if d2 <= tiles * tiles then counts[i] = counts[i] + 1 end
                    if counts[i] == 0 then all = false end
                end
                if first and all then break end
            end
        end
    end
    return counts
end

function Danger.within(body, tiles, x, y)
    if not body then return 0 end
    return scan(body, { tiles }, false, Num.of(x, nil), Num.of(y, nil))[1]
end

local function memory(body)
    local m = body.danger
    if not m then
        m = {}
        body.danger = m
    end
    return m
end

function Danger.forget(body)
    if body then body.danger = nil end
end

local function observe(body, now)
    local m = memory(body)
    if m.at and now >= m.at and now - m.at < Danger.LOOK_MS then return m end
    -- Not watched for a while (no job running, a long pause): that stretch says nothing about quiet.
    if m.at and (now < m.at or now - m.at > Danger.WATCH_GAP_MS) then m.since = now end
    m.at = now
    if not m.since or now < m.since then m.since = now end
    local level = Danger.read(body)
    if level ~= "clear" then m.seenAt = now end
    -- (One pass over the zombies, stopped once one is heard and one is near.)
    -- (Not looking for a near one when the counts already say there is one.)
    local radii = level == "clear" and { Danger.HEARD_TILES, Danger.NEAR_TILES } or { Danger.HEARD_TILES }
    local counts = scan(body, radii, true)
    if counts[1] > 0 then m.heardAt = now end
    m.near = level ~= "clear" or (counts[2] or 0) > 0
    return m
end

function Danger.quietFor(body, now)
    if not body then return 0 end
    now = now or Clock.wallMs()
    local m = observe(body, now)
    -- Nothing is credited from before the watching began again (a gap in it says nothing about quiet).
    local last = math.max(m.seenAt or -math.huge, m.heardAt or -math.huge, m.since or now)
    if now < last then return 0 end
    return now - last
end

function Danger.near(body, value)
    if not body then return false end
    local m = memory(body)
    if value ~= nil then m.near = value == true end
    return m.near == true
end

return Danger
