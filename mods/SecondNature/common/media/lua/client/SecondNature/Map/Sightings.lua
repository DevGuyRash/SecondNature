local Files = require "SecondNature/Map/Files"
local Sort = require "SecondNature/Core/Lang/Sort"
-- Zombies the player has actually seen, kept as aged evidence for the quiet route (PRD 8,
-- "Risk without omniscience"). Plain Lua, tested outside the game; what the player sees
-- is read in Game from the core's Safety/Spotted (the engine's own list of what is in sight),
-- never a scan of the zombies that are loaded.
--
-- What is kept is the area, not the zombie: a square of CELL tiles holds the most zombies
-- seen there at once in the latest encounter, and when it was last seen. Frames of one
-- encounter are one observation: a cell seen again within GAP hours is the same encounter,
-- and only the larger count counts. Nothing is kept for an area where nothing was seen:
-- not noticing a zombie says nothing of the rest of the area, so absence of evidence is not
-- a safe road. What was seen weighs less as it ages, w = exp(-age / life), the PRD's
-- "possible rule", with a life the player sets; it is a modelling assumption, not a
-- measure of how zombies move.
local Sightings = { cells = {}, count = 0, dirty = false, version = 0 }

Sightings.CELL = 32
Sightings.MOST = 400      -- areas kept at most; the one seen longest ago is let go first
Sightings.GAP = 0.25      -- hours of not seeing any in an area before the next sighting is a new encounter
Sightings.SATURATE = 6    -- this many seen at once count as certain danger (another assumption)
Sightings.FLOOR = 0.05    -- weight under which evidence is let go
Sightings.LIFE = 48       -- hours; the default of the setting

local floor, exp, min, max = math.floor, math.exp, math.min, math.max

local function key(cx, cy) return cx * 100000 + cy end
local function cellOf(x, y) return floor(x / Sightings.CELL), floor(y / Sightings.CELL) end

-- How much evidence of that age counts: 1 now, less and less after.
function Sightings.weight(age, life)
    return exp(-max(age, 0) / max(life or Sightings.LIFE, 1))
end

local function bump() Sightings.version = Sightings.version + 1 Sightings.dirty = true end

-- The oldest area is let go to make room.
local function evict()
    local oldest, at = nil, nil
    for k, c in pairs(Sightings.cells) do
        if not at or c.at < at then oldest, at = k, c.at end
    end
    if oldest then
        Sightings.cells[oldest] = nil
        Sightings.count = Sightings.count - 1
    end
end

-- The points of the zombies in sight on the ground floor, from the core's Spotted.entries (`{ id, x, y, z }` each; the
-- game's list of what the player sees): { x1, y1, x2, y2, ... } for `Sightings.see`. A zombie on another floor than the road is
-- not a sighting.
function Sightings.points(entries)
    local points = {}
    for _, e in ipairs(entries or {}) do
        if e.z == 0 then points[#points + 1], points[#points + 2] = e.x, e.y end
    end
    return points
end

-- What is in sight now: { x1, y1, x2, y2, ... } of the zombies the player can see, at `now`
-- (world hours). Returns how many areas gained evidence.
function Sightings.see(points, now)
    local counts = {}
    for i = 1, #points, 2 do
        local cx, cy = cellOf(points[i], points[i + 1])
        local k = key(cx, cy)
        local c = counts[k]
        if not c then c = { cx = cx, cy = cy, n = 0 } counts[k] = c end
        c.n = c.n + 1
    end
    local gained = 0
    for k, seen in pairs(counts) do
        local c = Sightings.cells[k]
        local n = min(seen.n, 99)
        if c and now >= c.at and now - c.at <= Sightings.GAP then
            -- The same encounter: one observation however many frames it lasted.
            if n > c.n then c.n = n gained = gained + 1 bump() end
            -- Still being seen: its time moves on, and is saved now and then (not every frame),
            -- so what is saved is never much older than it is.
            c.savedAt = c.savedAt or c.at
            if now - c.savedAt >= 0.1 then c.savedAt = now Sightings.dirty = true end
            c.at = now
        else
            if not c then
                if Sightings.count >= Sightings.MOST then evict() end
                Sightings.count = Sightings.count + 1
            end
            Sightings.cells[k] = { cx = seen.cx, cy = seen.cy, n = n, at = now, from = now }
            gained = gained + 1
            bump()
        end
    end
    return gained
end

-- How dangerous the sightings say a place is, 0..1, or nil where nothing was seen (which is
-- not zero: it is not known). A saturated area is certain danger.
function Sightings.risk(x, y, now, life)
    local cx, cy = cellOf(x, y)
    local c = Sightings.cells[key(cx, cy)]
    if not c then return nil end
    return min(1, c.n * Sightings.weight(now - c.at, life) / Sightings.SATURATE)
end

-- Evidence too old to count, let go.
function Sightings.prune(now, life)
    local drop = {}
    for k, c in pairs(Sightings.cells) do
        if Sightings.weight(now - c.at, life) < Sightings.FLOOR then drop[#drop + 1] = k end
    end
    for _, k in ipairs(drop) do Sightings.cells[k] = nil end
    if #drop > 0 then
        Sightings.count = Sightings.count - #drop
        bump()
    end
    return #drop
end

-- For saying what the quiet route is going by: how many areas still count and how long ago
-- the newest was seen (nil when none count).
function Sightings.summary(now, life)
    local n, newest = 0, nil
    for _, c in pairs(Sightings.cells) do
        if Sightings.weight(now - c.at, life) >= Sightings.FLOOR then
            n = n + 1
            local age = max(now - c.at, 0)
            if not newest or age < newest then newest = age end
        end
    end
    return n, newest
end

-- Each area with its weight, for showing them: fn(cx, cy, size, weight).
function Sightings.each(now, life, fn)
    for _, c in pairs(Sightings.cells) do
        local w = Sightings.weight(now - c.at, life)
        if w >= Sightings.FLOOR then fn(c.cx, c.cy, c.n, w) end
    end
end

-- Kept with the world, a row to an area (see Game.KEPT).
local function rowOf(_, c) return { t = "cell", cx = c.cx, cy = c.cy, n = c.n, at = c.at, from = c.from } end
local function rowBefore(a, b)
    if a.at ~= b.at then return a.at < b.at end
    if a.cx ~= b.cx then return a.cx < b.cx end
    return a.cy < b.cy
end
function Sightings.rows()
    local rows = {}
    for _, c in pairs(Sightings.cells) do rows[#rows + 1] = rowOf(nil, c) end
    Sort.sort(rows, rowBefore, nil)
    return rows
end
-- The same rows, in the same order, as a job for the periodic save (Files.rowsJob): step, and a table that then holds `rows`.
function Sightings.rowsJob()
    return require("SecondNature/Map/Files").rowsJob({ { tbl = Sightings.cells, make = rowOf } }, rowBefore)
end

local function whole(v, lo, hi) return type(v) == "number" and v == floor(v) and v >= lo and v <= hi end
local Num = require("SecondNature/Core/Lang/Num")
-- Strictly inside the saved-data limit: a stamp of exactly Num.LIMIT is not one.
local function finite(v) return Num.finite(v) and v < Num.LIMIT and v > -Num.LIMIT end

function Sightings.accept(row)
    if row.t == "cell" and whole(row.cx, 0, 100000) and whole(row.cy, 0, 99999) and whole(row.n, 1, 99) and finite(row.at) and finite(row.from) and row.from <= row.at then return row end
    return nil
end

function Sightings.load(rows)
    Sightings.cells, Sightings.count = {}, 0
    for _, row in ipairs(rows or {}) do
        if Sightings.accept(row) then
            local k = key(row.cx, row.cy)
            if not Sightings.cells[k] then
                -- Past the most kept, the one seen longest ago goes (a file edited by hand, or a lower limit).
                if Sightings.count >= Sightings.MOST then evict() end
                Sightings.count = Sightings.count + 1
            end
            Sightings.cells[k] = { cx = row.cx, cy = row.cy, n = row.n, at = row.at, from = row.from }
        end
    end
    Sightings.dirty = false
    Sightings.version = Sightings.version + 1
end

function Sightings.reset()
    Sightings.cells, Sightings.count, Sightings.dirty = {}, 0, false
    Sightings.version = Sightings.version + 1
end

return Sightings
