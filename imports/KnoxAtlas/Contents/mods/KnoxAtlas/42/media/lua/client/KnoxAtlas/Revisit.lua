-- Is a revisit worth it? Learned only from what the player sees (PRD 11.4 to 11.7).
--
-- The question is the one that can be observed: "on a revisit of a looted container
-- after about this long, were there new contents?" It is not "did the game restock it":
-- other players, identical replacements and unseen checks all hide the cause, so the
-- answer is worded as revisit evidence, never as stock.
--
-- Revisits are counted in groups: the rules in force (a change of rules starts a new
-- generation), single player or not, the kind of room, and how long it had been. Each
-- group is a Beta(1, 1) prior plus successes and failures. Revisits of several containers
-- in one building in one window are one piece of evidence, not many. Before each outcome
-- is counted, the forecast the group would have given is scored against it (Brier), as
-- is a constant 0.5 baseline: percentages are shown only once there are enough outcomes
-- across enough buildings and windows, and the forecasts beat the baseline. Until then
-- the answer is words, or no answer at all.
local Hypotheses = require "KnoxAtlas/Hypotheses"
local Revisit = { groups = {}, scores = {}, seen = {}, dirty = false, version = 0, hypo = Hypotheses.new() }

Revisit.BUCKETS = { 24, 72, 168, 720 } -- hours: under a day, three days, a week, a month, more
Revisit.WINDOW = 24 -- hours: revisits in one building within one window are one outcome
Revisit.GATE = { outcomes = 100, buildings = 20, windows = 5 }
Revisit.MOST_GROUPS = 400
Revisit.MOST_SEEN = 2000 -- building/window pairs remembered for the correlation rule
Revisit.MOST_COVER = 300 -- buildings and windows counted towards the gate, each

function Revisit.bucket(hours)
    for i, h in ipairs(Revisit.BUCKETS) do if hours < h then return i end end
    return #Revisit.BUCKETS + 1
end

-- The rules generation: a change in any of them separates the evidence.
function Revisit.generation(rules)
    if not rules then return "?" end
    return tostring(rules.interval) .. "/" .. tostring(rules.maxItems) .. "/" .. tostring(rules.seenHours)
end

function Revisit.groupKey(gen, mp, roomClass, hours)
    return gen .. "|" .. (mp and "mp" or "sp") .. "|" .. (roomClass or "?") .. "|" .. Revisit.bucket(hours)
end

local function group(key)
    local g = Revisit.groups[key]
    if not g then
        -- Past the most groups, one under other rules makes room first (the smallest),
        -- else the smallest of the rest; the group being started is never the one let go.
        local scope = Revisit.scopeOf(key)
        local n, least, leastKey, leastOther = 0, nil, nil, false
        for k, other in pairs(Revisit.groups) do
            n = n + 1
            local isOther = Revisit.scopeOf(k) ~= scope
            local size = other.s + other.f
            if (isOther and not leastOther) or (isOther == leastOther and (not least or size < least)) then
                least, leastKey, leastOther = size, k, isOther
            end
        end
        if n >= Revisit.MOST_GROUPS and leastKey then Revisit.groups[leastKey] = nil end
        g = { s = 0, f = 0 }
        Revisit.groups[key] = g
    end
    return g
end

-- The mean of a group's Beta(1 + s, 1 + f), and how many outcomes it rests on.
function Revisit.estimate(key)
    local g = Revisit.groups[key]
    local s, f = g and g.s or 0, g and g.f or 0
    return (1 + s) / (2 + s + f), s + f
end

-- Building and window pairs already counted, in the order counted: past the most kept the
-- first counted go first (in practice the oldest windows), except pairs of the window
-- being counted now. One step each, not a scan.
function Revisit.remember(pair, window)
    Revisit.seen[pair] = true
    Revisit.order = Revisit.order or {}
    Revisit.head = Revisit.head or 1
    -- An explicit end: the list has a gap at its start once pairs are let go, where # is
    -- not to be trusted.
    Revisit.tail = (Revisit.tail or 0) + 1
    Revisit.order[Revisit.tail] = pair
    Revisit.seenCount = (Revisit.seenCount or 0) + 1
    while Revisit.seenCount > Revisit.MOST_SEEN do
        local old = Revisit.order[Revisit.head]
        if not old then break end
        local w = tonumber(string.match(old, "@(%-?%d+)$"))
        if w and w >= window then break end
        Revisit.order[Revisit.head] = nil
        Revisit.head = Revisit.head + 1
        if Revisit.seen[old] then Revisit.seen[old] = nil Revisit.seenCount = Revisit.seenCount - 1 end
    end
end

-- When the loot rules cannot be read, each counted revisit also weighs what the respawn
-- interval could be (Hypotheses). `hours` is the time since the visit before.
function Revisit.weigh(hours, found)
    Hypotheses.observe(Revisit.hypo, hours, found)
    Revisit.dirty = true
end

-- One revisit. `found` is whether new contents were seen. Returns what was done: "counted",
-- or "correlated" when that building already gave an outcome in this window.
function Revisit.observe(key, building, at, found)
    local window = math.floor(at / Revisit.WINDOW)
    -- One refill event is one piece of evidence: per building and window, whatever room
    -- or time bucket the containers fall in.
    local pair = tostring(building or "?") .. "@" .. window
    if Revisit.seen[pair] then return "correlated" end
    Revisit.remember(pair, window)
    -- Scored before it is learned from: the forecast came from earlier outcomes only.
    local p = Revisit.estimate(key)
    local y = found and 1 or 0
    -- Scores and coverage are kept per rules generation and mode: evidence under other rules
    -- does not calibrate these.
    local sc = Revisit.scope(key)
    sc.n, sc.brier, sc.base = sc.n + 1, sc.brier + (p - y) ^ 2, sc.base + (0.5 - y) ^ 2
    -- Reliability: in each fifth of forecasts, how often new contents were really found.
    local bin = math.min(5, math.floor(p * 5) + 1)
    sc.bins = sc.bins or {}
    local b = sc.bins[bin] or { n = 0, y = 0, p = 0 }
    b.n, b.y, b.p = b.n + 1, b.y + y, b.p + p
    sc.bins[bin] = b
    local g = group(key)
    if found then g.s = g.s + 1 else g.f = g.f + 1 end
    local b = tostring(building or "?")
    -- Counted up to a few hundred each: the gate needs far fewer, and memory is a budget.
    if not sc.buildings[b] and sc.nb < Revisit.MOST_COVER then sc.buildings[b] = true sc.nb = sc.nb + 1 end
    if not sc.windows[window] and sc.nw < Revisit.MOST_COVER then sc.windows[window] = true sc.nw = sc.nw + 1 end
    Revisit.dirty = true
    Revisit.version = Revisit.version + 1
    return "counted"
end

-- The rules generation and mode part of a group key: what scores are kept by.
function Revisit.scopeOf(key) return string.match(key, "^([^|]*|[^|]*)") or key end
function Revisit.scope(key)
    local id = Revisit.scopeOf(key)
    local sc = Revisit.scores[id]
    if not sc then
        sc = { n = 0, brier = 0, base = 0, buildings = {}, windows = {}, nb = 0, nw = 0 }
        Revisit.scores[id] = sc
    end
    return sc
end

-- Whether percentages may be shown for a group: enough outcomes, buildings and windows
-- under the same rules and mode, and forecasts that did better than always saying a half.
function Revisit.calibrated(key)
    local sc, gate = Revisit.scores[Revisit.scopeOf(key or "")], Revisit.GATE
    if not sc or sc.n < gate.outcomes or sc.nb < gate.buildings or sc.nw < gate.windows then return false end
    return sc.brier < sc.base
end

-- How well the revisit forecasts did, for the scope of a group: outcomes scored, Brier
-- score against always saying a half, and per fifth of forecasts the mean forecast and
-- how often new contents were found. nil before any outcome.
function Revisit.reliability(key)
    local sc = Revisit.scores[Revisit.scopeOf(key or "")]
    if not sc or sc.n == 0 then return nil end
    local bins = {}
    for i = 1, 5 do
        local b = sc.bins and sc.bins[i]
        if b and b.n > 0 then bins[#bins + 1] = { from = (i - 1) / 5, to = i / 5, n = b.n, forecast = b.p / b.n, found = b.y / b.n } end
    end
    return { n = sc.n, brier = sc.brier / sc.n, base = sc.base / sc.n, bins = bins, calibrated = Revisit.calibrated(key) }
end

-- What to tell the player about revisiting after `hours`, as { text = key, p = percent or
-- nil, n = outcomes }. Sparse groups say there is not enough evidence.
function Revisit.advice(key)
    local p, n = Revisit.estimate(key)
    if n < 10 then return { text = "revisit_sparse", n = n } end
    local out = { n = n }
    if p >= 0.6 then out.text = "revisit_likely"
    elseif p <= 0.2 then out.text = "revisit_unlikely"
    else out.text = "revisit_mixed" end
    if Revisit.calibrated(key) then out.p, out.raw = math.floor(p * 100 + 0.5), p end
    return out
end

function Revisit.rows()
    local rows = {}
    for id, sc in pairs(Revisit.scores) do
        local bs, ws = {}, {}
        for b in pairs(sc.buildings) do bs[#bs + 1] = b end
        for w in pairs(sc.windows) do ws[#ws + 1] = w end
        local bins = {}
        for i = 1, 5 do local b = sc.bins and sc.bins[i] bins[i] = b and { b.n, b.y, b.p } or false end
        rows[#rows + 1] = { t = "scope", id = id, n = sc.n, brier = sc.brier, base = sc.base, buildings = bs, windows = ws, bins = bins }
    end
    for key, g in pairs(Revisit.groups) do rows[#rows + 1] = { t = "group", key = key, s = g.s, f = g.f } end
    -- Building and window pairs already counted, so a reload does not count them again.
    for i = Revisit.head or 1, Revisit.tail or 0 do
        local pair = Revisit.order[i]
        if pair and Revisit.seen[pair] then rows[#rows + 1] = { t = "seen", id = pair } end
    end
    rows[#rows + 1] = { t = "hypo", w = Revisit.hypo.w, n = Revisit.hypo.n }
    return rows
end

local function num(v) return require("KnoxAtlas/Util").num(v, 0) end
-- For Store.load: a row that makes no sense is set aside, not dropped.
function Revisit.accept(row)
    if row.t == "scope" and type(row.id) == "string" and num(row.n) and num(row.brier) and num(row.base) and type(row.buildings) == "table" and type(row.windows) == "table" then return row end
    if row.t == "group" and type(row.key) == "string" and num(row.s) and num(row.f) then return row end
    if row.t == "seen" and type(row.id) == "string" then return row end
    if row.t == "hypo" and type(row.w) == "table" and #row.w == Hypotheses.SIZE and num(row.n) then
        local sum = 0
        for _, w in ipairs(row.w) do
            if not num(w) then return nil end
            sum = sum + w
        end
        if sum <= 0 then return nil end
        return row
    end
    return nil
end
function Revisit.load(rows)
    Revisit.reset()
    local groups = 0
    for _, row in ipairs(rows or {}) do
        if row.t == "scope" and type(row.id) == "string" and num(row.n) and num(row.brier) and num(row.base) and type(row.buildings) == "table" and type(row.windows) == "table" then
            local sc = { n = row.n, brier = row.brier, base = row.base, buildings = {}, windows = {}, nb = 0, nw = 0 }
            for _, b in ipairs(row.buildings) do if type(b) == "string" and not sc.buildings[b] then sc.buildings[b] = true sc.nb = sc.nb + 1 end end
            for _, w in ipairs(row.windows) do if num(w) and not sc.windows[w] then sc.windows[w] = true sc.nw = sc.nw + 1 end end
            if type(row.bins) == "table" then
                sc.bins = {}
                for i = 1, 5 do
                    local b = row.bins[i]
                    if type(b) == "table" and num(b[1]) and num(b[2]) and num(b[3]) and b[2] <= b[1] then sc.bins[i] = { n = b[1], y = b[2], p = b[3] } end
                end
            end
            Revisit.scores[row.id] = sc
        elseif row.t == "group" and type(row.key) == "string" and num(row.s) and num(row.f) and groups < Revisit.MOST_GROUPS then
            Revisit.groups[row.key] = { s = row.s, f = row.f }
            groups = groups + 1
        elseif row.t == "hypo" and type(row.w) == "table" and #row.w == Hypotheses.SIZE and num(row.n) then
            Revisit.hypo = { w = row.w, n = row.n }
        elseif row.t == "seen" and type(row.id) == "string" and not Revisit.seen[row.id] and (Revisit.seenCount or 0) < Revisit.MOST_SEEN then
            Revisit.seen[row.id] = true
            Revisit.tail = (Revisit.tail or 0) + 1
            Revisit.order[Revisit.tail] = row.id
            Revisit.seenCount = (Revisit.seenCount or 0) + 1
        end
    end
    Revisit.dirty = false
end

function Revisit.reset()
    Revisit.groups, Revisit.scores, Revisit.hypo = {}, {}, Hypotheses.new()
    Revisit.seen, Revisit.seenCount, Revisit.dirty, Revisit.order, Revisit.head, Revisit.tail = {}, 0, false, {}, 1, 0
    Revisit.version = Revisit.version + 1
end

return Revisit
