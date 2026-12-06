-- Simple answers about zombies for jobs. See docs/core/index.md, "Safety".
--   Danger.read(body)         -> "clear" | "wary" | "engaged", reason
--                                engaged: hands off, the player or the survivor's legs are needed;
--                                wary: stay where you are, only care that needs no walking and no noise
--   Danger.bleeding(body)     -> true when the survivor has a bleeding wound (an injury to treat, not a danger to wait out)
--   Danger.quietFor(body[, now]) -> milliseconds with no zombie seen, close or heard, or since the survivor was first
--                                watched (Autopilot's outdoor quiet memory)
--   Danger.near(body[, value]) -> whether a zombie was in sight or within Danger.NEAR_TILES when quietFor last looked;
--                                with `value`, sets it (Autopilot's Outdoors.gate says so when it finds one itself)
--   Danger.within(body, tiles[, x1, y1, x2, y2 ...]) -> whether an awake zombie the game has loaded is within `tiles` of
--                                the survivor (or of any of the points: the way to a room it would walk) on the
--                                survivor's floor or next to it (deliberately: one two floors off must find stairs first).
--                                One walk that stops at the first such zombie, once per frame for the same question
--   Danger.first(body, key, hit) -> the first awake loaded zombie for which hit(x, y, z, zombie) is true, or nil, and
--                                whether any awake zombie was listed: every loaded zombie, no list cap, stopped at the
--                                first hit, asked once per frame under `key` (the key must name whatever the test
--                                depends on). The one zombie walk every module's question goes through
--   Danger.forget(body)       -> drop the quiet memory
-- Always the game's own three live counts, exactly as Autopilot's Danger read them, whatever else is known (Stats from
-- IsoPlayer.updateLOS and IsoZombie.postUpdateInternal): fire is engaged; so is any loaded zombie that targets the
-- survivor (getNumChasingZombies: at any distance, in any state), or one in sight within 3 tiles (getNumVeryCloseZombies,
-- a zombie playing dead too); one in sight within 7 tiles in the same room is wary (getNumVisibleZombies). It never reads
-- the threat picture and never makes one. Time is wall-clock milliseconds (Clock.wallMs).
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Work = require "SecondNature/Core/Runtime/Work"

local Danger = {}

Danger.CHASE_TILES, Danger.CLOSE_TILES, Danger.SIGHT_TILES = 10, 3, 7 -- the engine's (IsoPlayer.updateLOS)
Danger.HEARD_TILES, Danger.NEAR_TILES = 15, 8                         -- Autopilot's Outdoors.heardTiles, nearTiles
Danger.WATCH_GAP_MS = 15000                                           -- unwatched this long, the gap says nothing
Danger.LOOK_MS = 1000                                                 -- quietFor looks at most this often

local function count(value) return Num.of(value, 0) end

-- The engine's own zombie counts for a character: how many chase it, are in sight within 3 tiles, and are in sight
-- (each `unknown`, 0 unless given, when the game does not say).
local function counter(character, unknown)
    local stats = Safe.call(character, "getStats")
    return function(method) return Num.of(Safe.call(stats, method), unknown or 0) end
end

function Danger.counts(character, unknown)
    local read = counter(character, unknown)
    return read("getNumChasingZombies"), read("getNumVeryCloseZombies"), read("getNumVisibleZombies")
end

-- Only how many chase the character: one engine counter read, not three.
function Danger.chasing(character, unknown)
    return counter(character, unknown)("getNumChasingZombies")
end

function Danger.read(body)
    if not body then return "clear" end
    local c = body.character
    if Safe.call(c, "isOnFire") == true then return "engaged", "the survivor is on fire" end
    local chasing, close, visible = Danger.counts(c)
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

-- The one walk over the loaded zombies: each awake one whose place the game gives is shown to `hit(x, y, z, zombie)`,
-- and the walk stops at the first for which it says true. Every loaded zombie is looked at (no list cap: the one that
-- matters can be the 601st). Returns that zombie or nil, and whether any awake zombie with a place was listed.
local function walk(hit)
    local cell = type(getCell) == "function" and Safe.try(getCell)
    local list = Safe.call(cell, "getZombieList")
    local size = list and count(Safe.call(list, "size")) or 0
    local listed = false
    for index = 0, size - 1 do
        local zombie = Safe.call(list, "get", index)
        if zombie and Safe.call(zombie, "isDead") ~= true then
            local x, y = Num.of(Safe.call(zombie, "getX"), nil), Num.of(Safe.call(zombie, "getY"), nil)
            if x and y then
                listed = true
                if hit(x, y, Num.of(Safe.call(zombie, "getZ"), nil), zombie) then return zombie, true end
            end
        end
    end
    return nil, listed
end

-- A question about the loaded zombies, asked under `key`, is answered by one walk per frame: the answer is kept on the
-- body until the frame (Runtime/Work) or the clock (Runtime/Clock) moves on, so callers that ask it several times in
-- one update pay for one walk.
function Danger.first(body, key, hit)
    if not body then return nil, false end
    local frame, at = Work.frame, Clock.now()
    local kept = body.dangerScan
    if not kept or kept.frame ~= frame or kept.at ~= at then
        kept = { frame = frame, at = at, found = {}, listed = {} }
        body.dangerScan = kept
    end
    local found = kept.found[key]
    if found == nil then
        local zombie, listed = walk(hit)
        found = zombie or false
        kept.found[key], kept.listed[key] = found, listed
    end
    return found or nil, kept.listed[key]
end

-- Zombies two floors or more away do not count: that is deliberate (Autopilot's Outdoors counted only the survivor's
-- floor and the next one, the nearest a survivor could hear): one two floors off must find stairs before it is near.
function Danger.within(body, tiles, ...)
    if not body then return false end
    local points = { ... }
    local c = body.character
    local px, py, pz = Num.of(Safe.call(c, "getX"), nil), Num.of(Safe.call(c, "getY"), nil), Num.of(Safe.call(c, "getZ"), nil)
    if #points == 0 then
        if not px or not py then return false end
        points = { px, py }
    end
    for i = 1, #points do
        points[i] = Num.of(points[i], nil)
        if points[i] == nil then return false end
    end
    local reach = Num.of(tiles, 0) ^ 2
    local key = "within " .. tostring(tiles) .. " " .. table.concat(points, " ") .. " " .. tostring(pz)
    local zombie = Danger.first(body, key, function(x, y, z)
        if pz and z and math.abs(z - pz) > 1 then return false end
        for i = 1, #points - 1, 2 do
            if (x - points[i]) ^ 2 + (y - points[i + 1]) ^ 2 <= reach then return true end
        end
        return false
    end)
    return zombie ~= nil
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
    -- (One pass over the zombies, stopped once one is near: near is heard too. Not looking for a near one when the
    -- counts already say there is one: the pass stops at the first one heard.)
    local px, py, pz = Num.of(Safe.call(body.character, "getX"), nil), Num.of(Safe.call(body.character, "getY"), nil),
        Num.of(Safe.call(body.character, "getZ"), nil)
    local heard, near = false, level ~= "clear"
    if px and py then
        local hearD2, nearD2 = Danger.HEARD_TILES ^ 2, Danger.NEAR_TILES ^ 2
        walk(function(x, y, z)
            if pz and z and math.abs(z - pz) > 1 then return false end
            local d2 = (x - px) ^ 2 + (y - py) ^ 2
            if d2 <= hearD2 then heard = true end
            if d2 <= nearD2 then near = true end
            return heard and near
        end)
    end
    if heard then m.heardAt = now end
    m.near = near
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
