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
local Revisit = { groups = {}, score = { n = 0, brier = 0, base = 0 }, buildings = {}, windows = {}, nb = 0, nw = 0, seen = {}, dirty = false, version = 0 }

Revisit.BUCKETS = { 24, 72, 168, 720 } -- hours: under a day, three days, a week, a month, more
Revisit.WINDOW = 24 -- hours: revisits in one building within one window are one outcome
Revisit.GATE = { outcomes = 100, buildings = 20, windows = 5 }
Revisit.MOST_GROUPS = 400
Revisit.MOST_SEEN = 2000 -- building/window pairs remembered for the correlation rule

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

-- One revisit. `found` is whether new contents were seen. Returns what was done: "counted",
-- or "correlated" when that building already gave an outcome in this window.
function Revisit.observe(key, building, at, found)
    local window = math.floor(at / Revisit.WINDOW)
    local pair = tostring(building or "?") .. "@" .. window .. "|" .. key
    if Revisit.seen[pair] then return "correlated" end
    Revisit.seen[pair] = true
    Revisit.seenCount = (Revisit.seenCount or 0) + 1
    if Revisit.seenCount > Revisit.MOST_SEEN then Revisit.seen, Revisit.seenCount = { [pair] = true }, 1 end
    -- Scored before it is learned from: the forecast came from earlier outcomes only.
    local p = Revisit.estimate(key)
    local y = found and 1 or 0
    local sc = Revisit.score
    sc.n, sc.brier, sc.base = sc.n + 1, sc.brier + (p - y) ^ 2, sc.base + (0.5 - y) ^ 2
    local g = group(key)
    if found then g.s = g.s + 1 else g.f = g.f + 1 end
    local b = tostring(building or "?")
    if not Revisit.buildings[b] then Revisit.buildings[b] = true Revisit.nb = Revisit.nb + 1 end
    if not Revisit.windows[window] then Revisit.windows[window] = true Revisit.nw = Revisit.nw + 1 end
    Revisit.dirty = true
    Revisit.version = Revisit.version + 1
    return "counted"
end

-- Whether percentages may be shown: enough outcomes, buildings and windows, and forecasts
-- that did better than always saying a half.
function Revisit.calibrated()
    local sc, gate = Revisit.score, Revisit.GATE
    if sc.n < gate.outcomes or Revisit.nb < gate.buildings or Revisit.nw < gate.windows then return false end
    return sc.brier < sc.base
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
    if Revisit.calibrated() then out.p = math.floor(p * 100 + 0.5) end
    return out
end

function Revisit.rows()
    local rows = { { t = "score", n = Revisit.score.n, brier = Revisit.score.brier, base = Revisit.score.base } }
    for key, g in pairs(Revisit.groups) do rows[#rows + 1] = { t = "group", key = key, s = g.s, f = g.f } end
    for b in pairs(Revisit.buildings) do rows[#rows + 1] = { t = "b", id = b } end
    for w in pairs(Revisit.windows) do rows[#rows + 1] = { t = "w", id = w } end
    return rows
end

local function num(v) return type(v) == "number" and v == v and v >= 0 end
function Revisit.load(rows)
    Revisit.reset()
    local groups = 0
    for _, row in ipairs(rows or {}) do
        if row.t == "score" and num(row.n) and num(row.brier) and num(row.base) then Revisit.score = { n = row.n, brier = row.brier, base = row.base }
        elseif row.t == "group" and type(row.key) == "string" and num(row.s) and num(row.f) and groups < Revisit.MOST_GROUPS then
            Revisit.groups[row.key] = { s = row.s, f = row.f }
            groups = groups + 1
        elseif row.t == "b" and type(row.id) == "string" and not Revisit.buildings[row.id] then Revisit.buildings[row.id] = true Revisit.nb = Revisit.nb + 1
        elseif row.t == "w" and num(row.id) and not Revisit.windows[row.id] then Revisit.windows[row.id] = true Revisit.nw = Revisit.nw + 1 end
    end
    Revisit.dirty = false
end

function Revisit.reset()
    Revisit.groups, Revisit.score, Revisit.buildings, Revisit.windows = {}, { n = 0, brier = 0, base = 0 }, {}, {}
    Revisit.nb, Revisit.nw, Revisit.seen, Revisit.seenCount, Revisit.dirty = 0, 0, {}, 0, false
    Revisit.version = Revisit.version + 1
end

return Revisit
