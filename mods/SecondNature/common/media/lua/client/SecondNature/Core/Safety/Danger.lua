-- Simple answers about zombies for jobs. See docs/core/index.md, "Safety".
--   Danger.read(body)         -> "clear" | "wary" | "engaged", reason
--                                engaged: hands off, the player or the survivor's legs are needed;
--                                wary: stay where you are, only care that needs no walking and no noise
--   Danger.bleeding(body)     -> true when the survivor has a bleeding wound (an injury to treat, not a danger to wait out)
--   Danger.quietFor(body[, now]) -> milliseconds with no zombie seen, close or heard, or since the survivor was first
--                                watched (Autopilot's outdoor quiet memory)
--   Danger.near(body)         -> whether a zombie was in sight or within Danger.NEAR_TILES when quietFor last looked
--   Danger.within(body, tiles) -> awake zombies the game has loaded within `tiles` on this floor or next to it
--   Danger.forget(body)       -> drop the quiet memory
-- The thresholds are the ones Autopilot has always used, the game's own counts (Stats.getNumChasingZombies,
-- getNumVeryCloseZombies, getNumVisibleZombies): fire or a chaser or one within 3 tiles in sight is engaged, one in
-- sight within 7 tiles in the same room is wary. Where Safety/Threat has a picture of this body from the last
-- Danger.FRESH_MS the same three tests are made over it (a chaser targets the survivor within 10 tiles and is chasing
-- or attacking); otherwise the game's counts answer. Asking never makes Threat take a snapshot: a module that wants the
-- full picture asks Threat for it. Time is wall-clock milliseconds (Clock.wallMs).
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Danger = {}

Danger.CHASE_TILES, Danger.CLOSE_TILES, Danger.SIGHT_TILES = 10, 3, 7 -- the engine's (IsoPlayer.updateLOS)
Danger.HEARD_TILES, Danger.NEAR_TILES = 15, 8                         -- Autopilot's Outdoors.heardTiles, nearTiles
Danger.FRESH_MS = 1000                                                -- a picture older than this is not asked
Danger.WATCH_GAP_MS = 15000                                           -- unwatched this long, the gap says nothing
Danger.LOOK_MS = 1000                                                 -- quietFor looks at most this often

local function count(value) return Num.of(value, 0) end

-- The picture Threat last made of this body, when it is recent enough to answer for now: summary and snapshot.
local function picture(body)
    local rec = body.threat
    if not (rec and rec.summary and rec.snap) then return nil end
    local age = Clock.wallMs() - rec.at
    if age < 0 or age > Danger.FRESH_MS then return nil end
    return rec.summary, rec.snap
end

-- The same three tests as the game's counts, over a snapshot: how many chase, how many are very close, how many are
-- in sight in the room.
local function counted(snap)
    local me = snap.me
    local chasing, close, visible = 0, 0, 0
    for _, z in ipairs(snap.allZeds or snap.zeds or {}) do
        local d = z.flat or z.dist or math.huge
        if z.targetsMe and (z.activity == "chase" or z.activity == "attack") and d <= Danger.CHASE_TILES then
            chasing = chasing + 1
        end
        if z.spotted then
            if d < Danger.CLOSE_TILES then close = close + 1 end
            if d < Danger.SIGHT_TILES and z.z >= me.z - 1 and z.room == me.room then visible = visible + 1 end
        end
    end
    return chasing, close, visible
end

function Danger.read(body)
    if not body then return "clear" end
    local c = body.character
    if Safe.call(c, "isOnFire") == true then return "engaged", "the survivor is on fire" end
    local chasing, close, visible
    local _, snap = picture(body)
    if snap then
        chasing, close, visible = counted(snap)
    else
        local stats = Safe.call(c, "getStats")
        chasing = count(Safe.call(stats, "getNumChasingZombies"))
        close = count(Safe.call(stats, "getNumVeryCloseZombies"))
        visible = count(Safe.call(stats, "getNumVisibleZombies"))
    end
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

-- Awake zombies within `tiles` of the survivor, on this floor or next to it, from the game's own list of the zombies
-- it has loaded (the nearest a survivor could hear).
function Danger.within(body, tiles)
    if not body then return 0 end
    local c = body.character
    local cell = type(getCell) == "function" and Safe.try(getCell)
    local list = Safe.call(cell, "getZombieList")
    local size = list and count(Safe.call(list, "size")) or 0
    local px, py, pz = Num.of(Safe.call(c, "getX"), nil), Num.of(Safe.call(c, "getY"), nil), Num.of(Safe.call(c, "getZ"), nil)
    if not px or not py then return 0 end
    local n = 0
    for index = 0, math.min(size, 600) - 1 do
        local zombie = Safe.call(list, "get", index)
        if zombie and Safe.call(zombie, "isDead") ~= true then
            local x, y, z = Num.of(Safe.call(zombie, "getX"), nil), Num.of(Safe.call(zombie, "getY"), nil),
                Num.of(Safe.call(zombie, "getZ"), nil)
            if x and y and (not pz or not z or math.abs(z - pz) <= 1) and (x - px) ^ 2 + (y - py) ^ 2 <= tiles * tiles then
                n = n + 1
            end
        end
    end
    return n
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
    if Danger.within(body, Danger.HEARD_TILES) > 0 then m.heardAt = now end
    m.near = level ~= "clear" or Danger.within(body, Danger.NEAR_TILES) > 0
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

function Danger.near(body)
    return body ~= nil and memory(body).near == true
end

return Danger
