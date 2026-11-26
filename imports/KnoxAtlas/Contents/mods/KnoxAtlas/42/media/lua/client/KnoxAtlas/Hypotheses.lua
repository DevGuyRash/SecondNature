-- What the loot respawn interval could be, when the game does not say (PRD 11, RSP-07).
--
-- Only used when the rules cannot be read: a direct setting always wins (RSP-01). The
-- candidates are a fixed, small set of intervals plus "something else" (no respawn,
-- another mod's rule, other players), so the work is bounded and no candidate is ever
-- the answer just because it is the largest. Each revisit of a looted container weighs
-- them: new contents after h hours fit intervals of h or less (the refill roll is taken
-- as a half), and fit longer ones only by chance; nothing new fits longer intervals
-- better. The answer is words over a range, or nothing, never a number of hours.
local Hypotheses = {}

Hypotheses.CANDIDATES = { 24, 48, 72, 168, 336, 720 } -- hours
Hypotheses.ROLL = 0.5 -- chance a due refill shows new contents
Hypotheses.STRAY = 0.05 -- chance of new contents with no refill due (others, mods)
Hypotheses.OTHER = 0.3 -- chance of new contents under "something else"

function Hypotheses.new()
    local w = {}
    for i = 1, #Hypotheses.CANDIDATES + 1 do w[i] = 1 end -- the last is "something else"
    return { w = w, n = 0 }
end

-- One revisit after `hours`; `found` is whether new contents were seen. Checks fall on
-- multiples of the interval by the world's clock (zombie.LootRespawn), so a gap shorter
-- than the interval still holds one with a chance of gap / interval.
function Hypotheses.observe(h, hours, found)
    local c = Hypotheses.CANDIDATES
    local total = 0
    for i = 1, #c + 1 do
        local p
        if i > #c then p = Hypotheses.OTHER
        else
            local tick = math.min(1, math.max(0, hours) / c[i])
            p = Hypotheses.ROLL * tick + Hypotheses.STRAY * (1 - tick)
        end
        h.w[i] = h.w[i] * (found and p or (1 - p))
        total = total + h.w[i]
    end
    -- Kept as shares that add up to one, never quite zero, so a long history neither
    -- underflows nor rules anything out for good.
    if total <= 0 then total = 1 end
    for i = 1, #c + 1 do h.w[i] = math.max(h.w[i] / total, 1e-9) end
    h.n = h.n + 1
    return h
end

-- The shortest range of candidates holding at least `mass` of the belief, as
-- { lo, hi } in hours, or nil when "something else" holds a third or more, or when there
-- are fewer than `least` revisits.
function Hypotheses.range(h, mass, least)
    if h.n < (least or 10) then return nil, "sparse" end
    local c = Hypotheses.CANDIDATES
    if h.w[#c + 1] >= 1 / 3 then return nil, "other" end
    -- Of the belief in the intervals themselves ("something else" set aside).
    local inside = 1 - h.w[#c + 1]
    local best = nil
    for a = 1, #c do
        local sum = 0
        for b = a, #c do
            sum = sum + h.w[b] / inside
            if sum >= (mass or 0.8) then
                if not best or (b - a) < (best[2] - best[1]) then best = { a, b } end
                break
            end
        end
    end
    if not best then return nil, "spread" end
    return { c[best[1]], c[best[2]] }
end

return Hypotheses
