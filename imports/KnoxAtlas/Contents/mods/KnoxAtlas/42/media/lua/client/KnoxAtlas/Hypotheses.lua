-- Conditional periodic support when the game cannot give the rules. Four phase aliases per
-- period, plus disabled and residual custom support; never a precise server-rule claim.
local Hypotheses = {}

-- Revisits weighed before a range is said (the default of Hypotheses.range).
Hypotheses.LEAST = 10
Hypotheses.CANDIDATES = { 24, 48, 72, 168, 336, 720 } -- hours
Hypotheses.ROLL = 0.5 -- chance a due refill shows new contents
Hypotheses.STRAY = 0.05 -- chance of new contents with no refill due (others, mods)
Hypotheses.OTHER = 0.3 -- chance of new contents under "something else"

-- Shares: one per candidate interval, then "never" (no respawn), then "something else".
Hypotheses.NEVER = #Hypotheses.CANDIDATES + 1
Hypotheses.ELSE = #Hypotheses.CANDIDATES + 2
Hypotheses.SIZE = #Hypotheses.CANDIDATES + 2
-- Saved with eight decimals, so a share is never let below what survives that.
Hypotheses.FLOOR = 1e-6

Hypotheses.PHASES = 4
Hypotheses.MAX_PERIODS = 32 -- 128 periodic hypotheses; never/other are separate

function Hypotheses.new()
    local h = { w = {}, n = 0, c = {}, phase = {}, never = 1 / 8, other = 1 / 8 }
    for i, period in ipairs(Hypotheses.CANDIDATES) do
        h.c[i] = period
        for j = 1, Hypotheses.PHASES do h.phase[(i - 1) * Hypotheses.PHASES + j] = 1 / 32 end
    end
    Hypotheses.project(h)
    return h
end

-- The eight legacy shares remain a summary only. Expanded intervals belong to the
-- residual in that summary, rather than being reported as the old largest interval.
function Hypotheses.project(h)
    for i = 1, Hypotheses.SIZE do h.w[i] = 0 end
    h.w[Hypotheses.NEVER], h.w[Hypotheses.ELSE] = h.never, h.other
    for i, period in ipairs(h.c) do
        local slot = Hypotheses.ELSE
        for k, old in ipairs(Hypotheses.CANDIDATES) do if old == period then slot = k end end
        for j = 1, Hypotheses.PHASES do h.w[slot] = h.w[slot] + h.phase[(i - 1) * Hypotheses.PHASES + j] end
    end
end

function Hypotheses.opportunities(period, phase, l, u)
    return math.max(0, math.floor((u - phase) / period) - math.floor((l - phase) / period))
end

local function periodWeight(h, i)
    local w = 0
    for j = 1, Hypotheses.PHASES do w = w + h.phase[(i - 1) * Hypotheses.PHASES + j] end
    return w
end

-- Split boundary support with a new outer period and an inner midpoint. This is a
-- support refinement, not a posterior reconstructed from observations never kept.
-- At the hard cap the edge remains unknown (range), never the inferred cap.
local function refine(h)
    if h.n < 4 or #h.c + 2 > Hypotheses.MAX_PERIODS then return end
    local inside = 1 - h.never - h.other
    local edge
    if periodWeight(h, 1) >= inside * 0.4 then edge = 1
    elseif periodWeight(h, #h.c) >= inside * 0.4 then edge = #h.c end
    if not edge then return end
    local period = h.c[edge]
    local outer = edge == 1 and period / 2 or period * 2
    local inner = edge == 1 and (period + h.c[2]) / 2 or (period + h.c[edge - 1]) / 2
    local entries = {}
    for i, v in ipairs(h.c) do
        local weights = {}
        for j = 1, Hypotheses.PHASES do weights[j] = h.phase[(i - 1) * Hypotheses.PHASES + j] end
        entries[#entries + 1] = { c = v, w = weights }
    end
    for _, v in ipairs({ outer, inner }) do
        local weights = {}
        for j = 1, Hypotheses.PHASES do weights[j] = entries[edge].w[j] / 3 end
        entries[#entries + 1] = { c = v, w = weights }
    end
    for j = 1, Hypotheses.PHASES do entries[edge].w[j] = entries[edge].w[j] / 3 end
    table.sort(entries, function(x, y) return x.c < y.c end)
    h.c, h.phase = {}, {}
    for i, entry in ipairs(entries) do
        h.c[i] = entry.c
        for j = 1, Hypotheses.PHASES do h.phase[(i - 1) * Hypotheses.PHASES + j] = entry.w[j] end
    end
end

-- Endpoints are world hours. The duration-only compatibility call marginalizes an
-- unknown start uniformly over a period; it must not pretend the start was hour zero.
function Hypotheses.observe(h, l, u, found)
    local durationOnly = type(u) == "boolean"
    if durationOnly then found, u, l = u, l, 0 end
    if type(l) ~= "number" or type(u) ~= "number" or l ~= l or u ~= u or l < 0 or u < l or u == math.huge then return h end
    -- A legacy accumulator has no phase evidence. Retain it separately at migration;
    -- do not fabricate phase likelihoods from its old eight shares.
    if not h.c then return h end
    local total = 0
    for i, period in ipairs(h.c) do
        for j = 1, Hypotheses.PHASES do
            local miss
            if durationOnly then
                local ticks = (u - l) / period
                local k = math.floor(ticks)
                miss = (1 - Hypotheses.ROLL) ^ k * (1 - (ticks - k) * Hypotheses.ROLL)
            else
                local k = Hypotheses.opportunities(period, (j - 1) * period / Hypotheses.PHASES, l, u)
                miss = (1 - Hypotheses.ROLL) ^ k
            end
            local p = 1 - miss * (1 - Hypotheses.STRAY)
            local slot = (i - 1) * Hypotheses.PHASES + j
            h.phase[slot] = h.phase[slot] * (found and p or 1 - p)
            total = total + h.phase[slot]
        end
    end
    h.never = h.never * (found and Hypotheses.STRAY or 1 - Hypotheses.STRAY)
    h.other = h.other * (found and Hypotheses.OTHER or 1 - Hypotheses.OTHER)
    total = total + h.never + h.other
    local again = 0
    for i, w in ipairs(h.phase) do h.phase[i] = math.max(w / total, Hypotheses.FLOOR) again = again + h.phase[i] end
    h.never, h.other = math.max(h.never / total, Hypotheses.FLOOR), math.max(h.other / total, Hypotheses.FLOOR)
    again = again + h.never + h.other
    for i, w in ipairs(h.phase) do h.phase[i] = w / again end
    h.never, h.other = h.never / again, h.other / again
    h.n = h.n + 1
    refine(h)
    Hypotheses.project(h)
    return h
end

-- The shortest range of candidates holding at least `mass` of the belief in intervals,
-- as { lo, hi } in hours; nil and why when there are fewer than `least` revisits
-- ("sparse"), when no respawn is likelier than any interval ("never"), or when
-- "something else" holds a third or more ("other").
function Hypotheses.range(h, mass, least)
    if h.n < (least or Hypotheses.LEAST) then return nil, "sparse" end
    if not h.c then return nil, "other" end
    local c, weights = h.c, {}
    for i = 1, #c do weights[i] = periodWeight(h, i) end
    if h.other >= 1 / 3 then return nil, "other" end
    local inside, top = 0, 0
    for i = 1, #c do
        inside = inside + weights[i]
        if weights[i] > top then top = weights[i] end
    end
    -- "No respawn fits better than any interval": better than the likeliest one.
    if h.never >= top then return nil, "never" end
    local best = nil
    for a = 1, #c do
        local sum = 0
        for b = a, #c do
            sum = sum + weights[b] / inside
            if sum >= (mass or 0.8) then
                if not best or (c[b] - c[a]) < (c[best[2]] - c[best[1]]) then best = { a, b } end
                break
            end
        end
    end
    if not best then return nil, "spread" end
    if best[1] == 1 or best[2] == #c then return nil, "boundary" end
    return { c[best[1]], c[best[2]] }
end

return Hypotheses
