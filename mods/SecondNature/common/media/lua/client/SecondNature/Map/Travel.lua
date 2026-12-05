-- Bounded statistics for travel: fuel per tile in each driving context, and how far the
-- expected times turned out wrong (PRD 13).
--
-- Each statistic is a running mean and spread (Welford). Past CAP samples it forgets: n
-- stays at CAP, so every new sample weighs 1/CAP and old ones fade geometrically. This
-- is a documented approximation, not a count of independent samples.
local Files = require "SecondNature/Map/Files"
local Sort = require "SecondNature/Core/Lang/Sort"
local Travel = { fuel = {}, eta = nil, dirty = false,
    -- The trip whose legs are being added up, as { trip, e, a, legs }: expected and actual seconds.
    pending = nil,
    -- How the intervals shown for trips not yet driven did: { n, hit }, held-out, newest forty.
    cover = { n = 0, hit = 0 },
    -- What was kept before trips were told apart from legs: per-leg samples, kept as they were and not used.
    legacy = nil,
    -- The rows of the estimate as 2.3.1 and earlier made it (per-trip statistics, the intervals' coverage and a trip
    -- waiting), as they were read: kept exactly, written back exactly, and never used. The estimate now counts the speed
    -- of each road (Route.timeOf), so what was learned against the plain one is another kind of number; an older version
    -- reads and writes these rows as its own. The statistics of this estimate are in a file of their own
    -- (Travel.Road, "roadtravel"), which an older version does not read.
    kept = {} }

Travel.CAP = 50
-- Bumped whenever fuel statistics change (learned or loaded): what a priced route is cached against (Vehicles.assess).
Travel.version = 0
Travel.MIN = 3 -- samples before a spread is shown
Travel.CONTEXTS = 200

function Travel.new() return { n = 0, mean = 0, m2 = 0 } end

function Travel.add(s, x)
    if s.n >= Travel.CAP then
        -- Keep the spread's scale while the count stays put.
        s.m2 = s.m2 * (Travel.CAP - 1) / Travel.CAP
        s.n = Travel.CAP - 1
    end
    s.n = s.n + 1
    local d = x - s.mean
    s.mean = s.mean + d / s.n
    s.m2 = s.m2 + d * (x - s.mean)
    return s
end

function Travel.sd(s)
    if not s or s.n < 2 then return nil end
    return math.sqrt(s.m2 / (s.n - 1))
end

-- The driving context a fuel sample belongs to: the vehicle, whether it tows, and whether
-- it is carrying a heavy load. Learning starts there and falls back to the vehicle alone.
-- `towing` is false or what is towed (its script name, or true when not known).
function Travel.context(script, towing, loadKg)
    local tow = ""
    if towing then tow = "|tow" .. (type(towing) == "string" and (":" .. towing) or "") end
    return script .. tow .. ((loadKg or 0) >= 100 and "|heavy" or "")
end

-- The class of the road under a vehicle, from the speed Roads.speed gives its street (width 13 and over 22, 8 to 12 16,
-- 5 to 7 12, narrower 8): the same four classes the router prices roads by. nil for any other number: not a class.
Travel.ROAD_SPEEDS = { [22] = "wide", [16] = "main", [12] = "ordinary", [8] = "narrow" }
function Travel.roadClass(speed) return Travel.ROAD_SPEEDS[speed] end

-- A fuel sample is of a road class when that class carries at least this share of the distance driven for it, the
-- stretches with no road found or a look cut short counting against it: a mixed run is not of any class.
Travel.ROAD_SHARE = 0.8

-- The class that carries ROAD_SHARE of `total` tiles, from `byRoad` (class to tiles), or nil.
function Travel.dominantRoad(byRoad, total)
    if not total or total <= 0 then return nil end
    for class, tiles in pairs(byRoad or {}) do
        if tiles >= total * Travel.ROAD_SHARE then return class end
    end
    return nil
end

function Travel.addFuel(context, perTile)
    local s = Travel.fuel[context]
    if not s then
        local n = 0
        for _ in pairs(Travel.fuel) do n = n + 1 end
        if n >= Travel.CONTEXTS then return nil end
        s = Travel.new()
        Travel.fuel[context] = s
    end
    Travel.add(s, perTile)
    Travel.dirty = true
    Travel.version = Travel.version + 1
    return s
end

-- Fuel per tile for a context, from the closest context with enough samples: the full
-- context, else the vehicle alone; nil when neither has any.
function Travel.fuelFor(script, towing, loadKg)
    local full = Travel.fuel[Travel.context(script, towing, loadKg)]
    if full and full.n >= Travel.MIN then return full, "context" end
    -- The vehicle alone stands in only when nothing is towed: towing costs more.
    local plain = not towing and Travel.fuel[script] or nil
    if plain and plain.n >= 1 then return plain, "vehicle" end
    if full and full.n >= 1 then return full, "context" end
    return nil
end

-- How far a full or partial tank goes: an estimate and, with enough samples, a range
-- from one spread either side.
function Travel.range(fuel, s)
    if not s or s.mean <= 0 then return nil end
    local est = fuel / s.mean
    local sd = s.n >= Travel.MIN and Travel.sd(s) or nil
    if not sd then return est end
    return est, fuel / (s.mean + sd), fuel / math.max(s.mean - sd, s.mean * 0.25)
end

-- Legs of one trip share a driver, a vehicle, the traffic and the weather, so their errors move
-- together: three legs that each ran a fifth long are one trip that ran a fifth long, not three
-- independent pieces of evidence. The unit of the statistics is the trip: its legs are added up
-- (expected and actual seconds) and the whole counts once, as the log of the ratio of the totals,
-- so too slow and too fast weigh alike and a long leg weighs as long as it took.

-- A leg driven: what was expected before it started and what it took, in active seconds, on the
-- trip `trip` (any text; nil is a leg that is a trip by itself). Legs are collected until the trip
-- ends (Travel.finishTrip) and then count once. A trip left before its end (another trip's leg
-- comes in) is not a sample: its total lacks the legs never driven.
-- `seeded`: the expectation was made with the driving pace still the one it was seeded with (Route.pace.prior: more
-- than Route.PRIOR_MAX of the prior's share left), which is not this player's pace on roads: such a leg, and the trip it is in,
-- is not a sample of how the estimate does.
function Travel.addLeg(expected, actual, trip, seeded)
    -- Another trip's leg means the one waiting was given up, whether or not this leg is a
    -- reading: dropped first (GPT's review: a rejected leg left it to be counted by the next
    -- finish).
    local p = Travel.pending
    if p and p.trip ~= trip then
        Travel.pending, p = nil, nil
        Travel.Road.dirty = true
        Travel.abandoned = (Travel.abandoned or 0) + 1
    end
    if expected <= 0 or actual <= 0 then return nil end
    -- A leg 150 times longer or shorter than expected is not a reading (as on loading).
    if math.abs(math.log(actual / expected)) > 5 then return nil end
    if trip == nil then
        if seeded then return nil end
        Travel.commit(expected, actual)
        return Travel.eta
    end
    p = p or { trip = trip, e = 0, a = 0, legs = 0 }
    p.e, p.a, p.legs = p.e + expected, p.a + actual, p.legs + 1
    -- A leg expected with the pace not yet learned from driving (seeded from the old one) makes its trip no sample.
    if seeded then p.seeded = true end
    Travel.pending = p
    Travel.Road.dirty = true
    return Travel.eta
end

-- The trip being added up is over (or given up): it becomes one sample. Returns the statistics, or
-- nil when no trip was waiting or its total was not a reading.
function Travel.finishTrip()
    local p = Travel.pending
    if not p then return nil end
    Travel.pending = nil
    Travel.Road.dirty = true
    if p.seeded then return nil end
    if math.abs(math.log(p.a / p.e)) > 5 then return nil end
    return Travel.commit(p.e, p.a)
end

-- One trip's total as a sample. Before it joins the earlier ones, the interval they gave for it is
-- held against what it took (Travel.cover): trips not used to make an interval are what judge it.
function Travel.commit(expected, actual)
    -- The interval as it was before any widening: the widening is what this judges, so it must not be
    -- judged by its own result (that would widen, then narrow, then widen again).
    local lo, hi = Travel.interval(expected, true)
    if lo then
        local c = Travel.cover
        if c.n >= Travel.COVER then c.hit, c.n = c.hit * (Travel.COVER - 1) / Travel.COVER, Travel.COVER - 1 end
        c.n = c.n + 1
        if actual >= lo and actual <= hi then c.hit = c.hit + 1 end
    end
    Travel.eta = Travel.eta or Travel.new()
    Travel.add(Travel.eta, math.log(actual / expected))
    Travel.Road.dirty = true
    return Travel.eta
end

-- Trips whose interval was held against them, at most (older ones fade out).
Travel.COVER = 40
-- Held-out trips before the coverage is trusted to widen anything.
Travel.COVER_LEAST = 8
-- What share of trips the interval is meant to hold, and below which it is widened.
Travel.NOMINAL, Travel.ACCEPT = 0.9, 0.8

-- By how much the interval is widened: 1 while the trips driven after it was made were within it
-- often enough; else by what share of them they should have been over what share they were, at
-- most twice. Needs COVER_LEAST trips to have been held against it.
function Travel.widening()
    local c = Travel.cover
    if c.n < Travel.COVER_LEAST then return 1 end
    local rate = c.hit / c.n
    if rate >= Travel.ACCEPT then return 1 end
    return math.min(2, Travel.NOMINAL / math.max(rate, 0.45))
end

-- An interval around the expected time of a trip from how earlier trips went: about 90 in 100
-- within it, if they are like those; nil until there are five trips.
function Travel.interval(expected, unwidened)
    local s = Travel.eta
    if not s or s.n < 5 then return nil end
    -- A prediction interval for the next trip: Student's t for the few trips there are, and
    -- the uncertainty of the mean itself; at least a tenth either way, since trips that
    -- agreed say little about the next. Widened when the trips driven since such intervals were
    -- shown did not stay in them as often as they should (held-out trips, Travel.widening).
    local sd = math.max(Travel.sd(s) or 0, 0.1)
    local df = s.n - 1
    local T = { [4] = 2.132, [5] = 2.015, [6] = 1.943, [7] = 1.895, [8] = 1.860, [9] = 1.833, [10] = 1.812 }
    -- Past the table, the value for the smallest degrees in each band (the wider one).
    local T2 = { [11] = 1.796, [12] = 1.782, [13] = 1.771, [14] = 1.761, [15] = 1.753 }
    local tq = T[df] or T2[df] or (df <= 20 and 1.746) or (df <= 30 and 1.721) or (df <= 60 and 1.697) or 1.671
    local w = tq * sd * math.sqrt(1 + 1 / s.n) * (unwidened and 1 or Travel.widening())
    return expected * math.exp(s.mean - w), expected * math.exp(s.mean + w)
end

-- Places where the player keeps leaving the planned way: after three times in about the
-- same place, a proposal the player may take up (avoid that road if possible) or dismiss.
-- Nothing about the map or the route changes by itself.
Travel.offs = {}
Travel.OFF_CELL = 40
Travel.OFF_TIMES = 3
function Travel.leftRoute(x, y)
    local key = math.floor(x / Travel.OFF_CELL) .. "_" .. math.floor(y / Travel.OFF_CELL)
    local o = Travel.offs[key]
    if not o then
        local n = 0
        for _ in pairs(Travel.offs) do n = n + 1 end
        if n >= 200 then return nil end
        o = { n = 0, x = math.floor(x), y = math.floor(y) }
        Travel.offs[key] = o
    end
    o.n = o.n + 1
    Travel.dirty = true
    return o
end

function Travel.proposals()
    local out = {}
    for key, o in pairs(Travel.offs) do if o.n >= Travel.OFF_TIMES and not o.dismissed then out[#out + 1] = { key = key, x = o.x, y = o.y, n = o.n } end end
    -- The stable merge sort (the game's table.sort is quadratic on ordered input), and ties by key: the walk of a table
    -- gives no order of its own, so places left as often are listed the same way every time.
    Sort.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.key < b.key end)
    return out
end

function Travel.dismiss(key)
    local o = Travel.offs[key]
    if not o then return false end
    o.dismissed = true
    Travel.dirty = true
    return true
end

function Travel.reset() Travel.load({}) end

local function offRow(key, o) return { t = "off", key = key, n = o.n, x = o.x, y = o.y, dismissed = o.dismissed } end
local function fuelRow(key, s) return { t = "fuel", key = key, n = s.n, mean = s.mean, m2 = s.m2 } end
-- The same rows as a job for the periodic save (Files.rowsJob): step, and a table that then holds `rows`. What an older version wrote and the
-- estimate of plain distance are a few rows, added at the end.
function Travel.rowsJob()
    local step, out = require("SecondNature/Map/Files").rowsJob({ { tbl = Travel.offs, make = offRow }, { tbl = Travel.fuel, make = fuelRow } })
    return function()
        if not step() then return false end
        local rows = out.rows
        if Travel.legacy then rows[#rows + 1] = { t = "eta", n = Travel.legacy.n, mean = Travel.legacy.mean, m2 = Travel.legacy.m2 } end
        for _, row in ipairs(Travel.kept) do rows[#rows + 1] = row end
        return true
    end, out
end
function Travel.rows()
    local rows = {}
    for key, o in pairs(Travel.offs) do rows[#rows + 1] = offRow(key, o) end
    for key, s in pairs(Travel.fuel) do rows[#rows + 1] = fuelRow(key, s) end
    if Travel.legacy then rows[#rows + 1] = { t = "eta", n = Travel.legacy.n, mean = Travel.legacy.mean, m2 = Travel.legacy.m2 } end
    -- What an older version wrote of the estimate: as it was.
    for _, row in ipairs(Travel.kept) do rows[#rows + 1] = row end
    return rows
end

local function finite(v) return require("SecondNature/Core/Lang/Num").finite(v) end
local function ok(row) return type(row.n) == "number" and row.n == math.floor(row.n) and row.n >= 0 and row.n <= Travel.CAP and finite(row.mean) and finite(row.m2) and row.m2 >= 0 end
-- For Store.load: a row that makes no sense is set aside, not dropped.
function Travel.accept(row)
    if row.t == "fuel" and type(row.key) == "string" and ok(row) and row.mean >= 0 then return row end
    -- A log ratio past 5 is a leg 150 times longer or shorter than expected: not a reading.
    if row.t == "eta" and ok(row) and math.abs(row.mean) <= 5 and (row.by == nil or row.by == "trip") then return row end
    -- A row of another estimator's (a marker this version does not know): kept as it is, never read as ours.
    if row.t == "eta" and type(row.by) == "string" and row.by ~= "trip" then return row end
    if row.t == "pending" and type(row.trip) == "string" and finite(row.e) and row.e > 0 and finite(row.a) and row.a > 0 and finite(row.legs) and row.legs >= 1 then return row end
    if row.t == "cover" and finite(row.n) and row.n >= 0 and row.n <= Travel.COVER and finite(row.hit) and row.hit >= 0 and row.hit <= row.n then return row end
    if row.t == "off" and type(row.key) == "string" and finite(row.n) and finite(row.x) and finite(row.y) then return row end
    return nil
end
function Travel.load(rows)
    Travel.version = Travel.version + 1
    Travel.fuel, Travel.eta, Travel.offs, Travel.pending, Travel.legacy, Travel.kept = {}, nil, {}, nil, nil, {}
    Travel.cover = { n = 0, hit = 0 }
    local contexts = 0
    for _, row in ipairs(rows or {}) do
        if row.t == "off" and type(row.key) == "string" and type(row.n) == "number" and type(row.x) == "number" and type(row.y) == "number" then
            Travel.offs[row.key] = { n = row.n, x = row.x, y = row.y, dismissed = row.dismissed == true or nil }
        end
        if row.t == "fuel" and type(row.key) == "string" and ok(row) and contexts < Travel.CONTEXTS then
            Travel.fuel[row.key] = { n = row.n, mean = row.mean, m2 = row.m2 }
            contexts = contexts + 1
        elseif row.t == "eta" and ok(row) and row.by == nil then
            -- From before trips were told apart from legs, the samples were legs, not independent of each other, and
            -- are only kept.
            Travel.legacy = { n = row.n, mean = row.mean, m2 = row.m2 }
        elseif (row.t == "eta" or row.t == "pending" or row.t == "cover") and Travel.accept(row) then
            -- The estimate of plain distance, as an older version learned it: kept as read, not used.
            Travel.kept[#Travel.kept + 1] = row
        end
    end
    Travel.dirty = false
end

-- The statistics of the estimate that counts the speed of each road: a file of its own ("roadtravel", Game.KEPT), a row
-- of the same shapes (`eta` by trip, `cover`, `pending`). An older version has no such file and leaves it alone, as
-- this version leaves the rows an older one wrote (Travel.kept). Read after the main file, which clears them.
Travel.Road = { dirty = false }
function Travel.Road.accept(row)
    if row.t == "eta" and row.by == "trip" then return Travel.accept(row) end
    if row.t == "pending" or row.t == "cover" then return Travel.accept(row) end
    return nil
end
function Travel.Road.load(rows)
    Travel.eta, Travel.pending = nil, nil
    Travel.cover = { n = 0, hit = 0 }
    for _, row in ipairs(rows or {}) do
        if row.t == "eta" and row.by == "trip" and ok(row) then Travel.eta = { n = row.n, mean = row.mean, m2 = row.m2 }
        elseif row.t == "pending" and Travel.accept(row) then
            -- `seeded`: a leg of it was expected with the prior pace, so it ends as no sample, also after a restart.
            Travel.pending = { trip = row.trip, e = row.e, a = row.a, legs = row.legs, seeded = row.seeded == true or nil }
        elseif row.t == "cover" and Travel.accept(row) then Travel.cover = { n = row.n, hit = row.hit } end
    end
    Travel.Road.dirty = false
end
function Travel.Road.rows()
    local rows = {}
    if Travel.eta then rows[#rows + 1] = { t = "eta", by = "trip", n = Travel.eta.n, mean = Travel.eta.mean, m2 = Travel.eta.m2 } end
    if Travel.pending then rows[#rows + 1] = { t = "pending", trip = Travel.pending.trip, e = Travel.pending.e, a = Travel.pending.a, legs = Travel.pending.legs, seeded = Travel.pending.seeded } end
    if Travel.cover.n > 0 then rows[#rows + 1] = { t = "cover", n = Travel.cover.n, hit = Travel.cover.hit } end
    return rows
end
-- An older version ran since the road estimate's file was written (the preferences are without the road pace it keeps): a trip
-- waiting in it may have been driven on by that version, which this one never saw, so it is not known to be whole and ends
-- as no sample. The file is written again with the mark. Returns the trip's name, or nil when none was waiting.
function Travel.Road.olderRan()
    local waiting = Travel.pending
    if not waiting then return nil end
    waiting.seeded = true
    Travel.Road.dirty = true
    return waiting.trip
end
function Travel.Road.reset() Travel.Road.load({}) end

-- Fuel per tile of a vehicle context on one class of road (TEL-05), learned beside Travel.fuel from the same drives but not in
-- the same way. Kept in a file of its own ("roadfuel", Game.KEPT) a row each, `{ t = "fuel", key = context .. "|road:" .. class,
-- n, mean, m2 }`, which an older version does not know and leaves alone, so what it keeps of the contexts is untouched by these
-- (and never crowded out of its own limit by them).
--
-- The unit of the statistic is the drive, not the sample: one long drive on one road gives many samples that are not independent
-- of each other (the same driver, the same traffic and weather), and fed one by one they would let that drive stand for all the
-- rest. So the samples of one drive are added up (the fuel and the tiles of each) and the drive is ONE value, its fuel over its
-- tiles, in the running mean and spread; `n` is the number of drives. A drive is what Vehicles counts (`Vehicles.driveNo`: it
-- ends when the player leaves the vehicle or the vehicle stands still for Vehicles.STOP seconds). The drive in progress is `cur`;
-- it counts as the last of the drives when a rate is asked for (RoadFuel.get) or written (rows), and is closed into the mean when
-- a sample of another drive comes. Travel.fuel, which an older version reads and writes, stays as it was: a value for each sample.
-- A class is not used for an estimate until it has Travel.ROAD_DRIVES drives (Travel.priceRoute).
--
-- At most ROAD_CONTEXTS of them. When one more is wanted the least recently learned is let go, and the add says which, for the
-- log: the vehicles and loads driven lately keep their classes. The rows are written oldest first, so the order of a file is the
-- order of letting go once it is read again.
Travel.ROAD_CONTEXTS = 400
Travel.ROAD_DRIVES = 3
Travel.ROAD_ORDER = { "wide", "main", "ordinary", "narrow" }
Travel.RoadFuel = { stats = {}, dirty = false, clock = 0 }
local RoadFuel = Travel.RoadFuel
function RoadFuel.key(context, class) return context .. "|road:" .. class end

-- The statistics of the drives, the one in progress included, as a table of its own: { n, mean, m2 }.
local function withCurrent(s)
    local out = { n = s.n, mean = s.mean, m2 = s.m2 }
    if s.cur and s.cur.tiles > 0 then Travel.add(out, s.cur.fuel / s.cur.tiles) end
    return out
end
function RoadFuel.get(context, class)
    local s = RoadFuel.stats[RoadFuel.key(context, class)]
    return s and withCurrent(s) or nil
end

-- Adds what a sample of fuel used over tiles driven learned, in drive number `drive` (nil: not known, a drive of its own).
-- Returns the statistics of the drives and, when a place was made by letting one go, the key that was let go.
function RoadFuel.add(context, class, fuel, tiles, drive)
    local key = RoadFuel.key(context, class)
    local s = RoadFuel.stats[key]
    local gone = nil
    if not s then
        local n, oldest, at = 0, nil, nil
        for k, other in pairs(RoadFuel.stats) do
            n = n + 1
            if not at or (other.last or 0) < at then oldest, at = k, other.last or 0 end
        end
        if n >= Travel.ROAD_CONTEXTS then
            RoadFuel.stats[oldest] = nil
            gone = oldest
        end
        s = Travel.new()
        RoadFuel.stats[key] = s
    end
    -- Another drive: the one in progress is closed into the mean.
    if s.cur and (drive == nil or s.cur.drive ~= drive) then
        Travel.add(s, s.cur.fuel / s.cur.tiles)
        s.cur = nil
    end
    s.cur = s.cur or { drive = drive, fuel = 0, tiles = 0 }
    s.cur.fuel, s.cur.tiles = s.cur.fuel + fuel, s.cur.tiles + tiles
    RoadFuel.clock = RoadFuel.clock + 1
    s.last = RoadFuel.clock
    RoadFuel.dirty = true
    Travel.version = Travel.version + 1
    return withCurrent(s), gone
end
function RoadFuel.accept(row)
    if row.t == "fuel" and type(row.key) == "string" and string.find(row.key, "|road:", 1, true) and ok(row) and row.mean >= 0 then return row end
    return nil
end
function RoadFuel.load(rows)
    RoadFuel.stats, RoadFuel.clock = {}, 0
    local n = 0
    for _, row in ipairs(rows or {}) do
        if RoadFuel.accept(row) and n < Travel.ROAD_CONTEXTS then
            n = n + 1
            -- The order of the file stands for how lately each was learned.
            RoadFuel.stats[row.key] = { n = row.n, mean = row.mean, m2 = row.m2, last = n }
        end
    end
    RoadFuel.clock = n
    RoadFuel.dirty = false
    Travel.version = Travel.version + 1
end
local function fuelRowOf(key, s)
    local v = withCurrent(s)
    return { t = "fuel", key = key, n = v.n, mean = v.mean, m2 = v.m2, last = s.last or 0 }
end
local function lastBefore(x, y) if x.last ~= y.last then return x.last < y.last end return x.key < y.key end
function RoadFuel.rows()
    local rows = {}
    for key, s in pairs(RoadFuel.stats) do rows[#rows + 1] = fuelRowOf(key, s) end
    Sort.sort(rows, lastBefore)
    for _, row in ipairs(rows) do row.last = nil end
    return rows
end
-- The same rows, in the same order (the order of the file stands for how lately each was learned), as a job for the periodic save.
function RoadFuel.rowsJob()
    local step, out = require("SecondNature/Map/Files").rowsJob({ { tbl = RoadFuel.stats, make = fuelRowOf } }, lastBefore)
    return function()
        if not step() then return false end
        for _, row in ipairs(out.rows) do row.last = nil end
        return true
    end, out
end
function RoadFuel.reset() RoadFuel.load({}) end

-- The rate for what is left of a route, priced by its own roads (TEL-05): each class of road at the rate learned on it for this
-- vehicle context once it has ROAD_DRIVES drives, else at the rate of the context `base` (the statistics Travel.fuelFor
-- gave: the context or the vehicle) on any road, which is also the rate for what is on no road (a gap, a straight line); the rates
-- are weighted by the share of the distance on each. `mix` = { by = { class = tiles }, total } (Route.mix: `total` is the distance
-- the rate is applied to). The spread is the sum over the shares of each rate's spread, as if the classes' errors moved together
-- (the wider answer); where a rate used has none (the context has too few drives for a spread) there is none. Returns
-- { mean, sd, used = { { class, drives } }, fell = { { class, drives } }, baseShare, need } or nil when there is no mix to weigh by:
-- the context's rate then stands as it is. `baseShare` is the share priced at the context's rate: the classes that fell back and
-- what is on no road.
function Travel.priceRoute(context, base, mix)
    if not base or not mix or not mix.total or mix.total <= 0 then return nil end
    local baseSd = base.n >= Travel.MIN and Travel.sd(base) or nil
    local mean, sd, covered, fellShare = 0, 0, 0, 0
    local used, fell = {}, {}
    for _, class in ipairs(Travel.ROAD_ORDER) do
        local tiles = mix.by and mix.by[class] or 0
        if tiles > 0 then
            local share = tiles / mix.total
            covered = covered + tiles
            local r = RoadFuel.get(context, class)
            local rsd = r and r.n >= Travel.MIN and Travel.sd(r) or nil
            if r and r.n >= Travel.ROAD_DRIVES and r.mean > 0 and rsd then
                used[#used + 1] = { class = class, drives = r.n }
                mean, sd = mean + share * r.mean, sd and sd + share * rsd
            else
                fell[#fell + 1] = { class = class, drives = r and r.n or 0 }
                fellShare = fellShare + share
                mean, sd = mean + share * base.mean, (sd and baseSd) and sd + share * baseSd or nil
            end
        end
    end
    -- What is on no road found (a gap, a straight line) is the context's rate too.
    local rest = math.max(mix.total - covered, 0) / mix.total
    if rest > 0 then mean, sd = mean + rest * base.mean, (sd and baseSd) and sd + rest * baseSd or nil end
    return { mean = mean, sd = sd, used = used, fell = fell, baseShare = fellShare + rest, need = Travel.ROAD_DRIVES }
end

return Travel
