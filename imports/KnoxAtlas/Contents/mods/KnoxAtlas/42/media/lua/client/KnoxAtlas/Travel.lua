-- Bounded statistics for travel: fuel per tile in each driving context, and how far the
-- expected times turned out wrong (PRD 13).
--
-- Each statistic is a running mean and spread (Welford). Past CAP samples it forgets: n
-- stays at CAP, so every new sample weighs 1/CAP and old ones fade geometrically. This
-- is a documented approximation, not a count of independent samples.
local Travel = { fuel = {}, eta = nil, dirty = false }

Travel.CAP = 50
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

-- A leg driven: what was expected before it started and what it took, in active seconds.
-- Kept as the log of their ratio, so too slow and too fast weigh alike.
function Travel.addLeg(expected, actual)
    if expected <= 0 or actual <= 0 then return nil end
    -- A leg 150 times longer or shorter than expected is not a reading (as on loading).
    if math.abs(math.log(actual / expected)) > 5 then return nil end
    Travel.eta = Travel.eta or Travel.new()
    Travel.add(Travel.eta, math.log(actual / expected))
    Travel.dirty = true
    return Travel.eta
end

-- An interval around an expected time from how earlier legs went: about 90 in 100 within
-- it, if they are like those; nil until there are five.
function Travel.interval(expected)
    local s = Travel.eta
    if not s or s.n < 5 then return nil end
    -- A prediction interval for the next leg: Student's t for the few legs there are, and
    -- the uncertainty of the mean itself; at least a tenth either way, since legs that
    -- agreed say little about the next. Legs of one trip are not independent: the
    -- interval is a guide, not a promise.
    local sd = math.max(Travel.sd(s) or 0, 0.1)
    local df = s.n - 1
    local T = { [4] = 2.132, [5] = 2.015, [6] = 1.943, [7] = 1.895, [8] = 1.860, [9] = 1.833, [10] = 1.812 }
    -- Past the table, the value for the smallest degrees in each band (the wider one).
    local T2 = { [11] = 1.796, [12] = 1.782, [13] = 1.771, [14] = 1.761, [15] = 1.753 }
    local tq = T[df] or T2[df] or (df <= 20 and 1.746) or (df <= 30 and 1.721) or (df <= 60 and 1.697) or 1.671
    local w = tq * sd * math.sqrt(1 + 1 / s.n)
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
    table.sort(out, function(a, b) return a.n > b.n end)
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

function Travel.rows()
    local rows = {}
    for key, o in pairs(Travel.offs) do rows[#rows + 1] = { t = "off", key = key, n = o.n, x = o.x, y = o.y, dismissed = o.dismissed } end
    for key, s in pairs(Travel.fuel) do rows[#rows + 1] = { t = "fuel", key = key, n = s.n, mean = s.mean, m2 = s.m2 } end
    if Travel.eta then rows[#rows + 1] = { t = "eta", n = Travel.eta.n, mean = Travel.eta.mean, m2 = Travel.eta.m2 } end
    return rows
end

local function finite(v) return require("KnoxAtlas/Util").num(v) end
local function ok(row) return type(row.n) == "number" and row.n == math.floor(row.n) and row.n >= 0 and row.n <= Travel.CAP and finite(row.mean) and finite(row.m2) and row.m2 >= 0 end
-- For Store.load: a row that makes no sense is set aside, not dropped.
function Travel.accept(row)
    if row.t == "fuel" and type(row.key) == "string" and ok(row) and row.mean >= 0 then return row end
    -- A log ratio past 5 is a leg 150 times longer or shorter than expected: not a reading.
    if row.t == "eta" and ok(row) and math.abs(row.mean) <= 5 then return row end
    if row.t == "off" and type(row.key) == "string" and finite(row.n) and finite(row.x) and finite(row.y) then return row end
    return nil
end
function Travel.load(rows)
    Travel.fuel, Travel.eta, Travel.offs = {}, nil, {}
    local contexts = 0
    for _, row in ipairs(rows or {}) do
        if row.t == "off" and type(row.key) == "string" and type(row.n) == "number" and type(row.x) == "number" and type(row.y) == "number" then
            Travel.offs[row.key] = { n = row.n, x = row.x, y = row.y, dismissed = row.dismissed == true or nil }
        end
        if row.t == "fuel" and type(row.key) == "string" and ok(row) and contexts < Travel.CONTEXTS then
            Travel.fuel[row.key] = { n = row.n, mean = row.mean, m2 = row.m2 }
            contexts = contexts + 1
        elseif row.t == "eta" and ok(row) then Travel.eta = { n = row.n, mean = row.mean, m2 = row.m2 } end
    end
    Travel.dirty = false
end

return Travel
