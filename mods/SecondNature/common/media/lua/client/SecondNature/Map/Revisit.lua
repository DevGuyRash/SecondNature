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
local Hypotheses = require "SecondNature/Map/Hypotheses"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Json = require "SecondNature/Map/Json"
local Revisit = { groups = {}, scores = {}, seen = {}, dirty = false, version = 0, hypo = Hypotheses.new(),
    -- Which groups share a parent (rules generation, mode and time bucket, any kind of room).
    members = {},
    -- Counters that start new generations: one for the world being generated differently, one for
    -- rules that are not in a group's key (what the construction and safehouse options say). With
    -- the last profile and rules seen, so a change between sessions is noticed too.
    worldEpoch = 0, rulesEpoch = 0, world = nil, rulesSeen = nil,
    -- Goes up whenever any loot rule changed; a container seen under another serial is not a baseline
    -- for revisit evidence (an interval A, then B, then A again still separates what was seen under each).
    rulesSerial = 0,
    -- How many groups each scope (generation and mode) has: a scope with none keeps no scores.
    scopeGroups = {} }

-- Kept in a file older versions never open: adding row kinds or fields to revisit.txt
-- would be lost on downgrade. Four generations, in creation order; oldest goes first.
Revisit.MOST_HYPOTHESES = 4
-- `scopes`: the scopes (rules generation and mode, Revisit.scopeOf) whose counted revisits the
-- hypotheses weighed (Revisit.weigh), the only counts the pairing with revisit.txt is made of.
local Mechanics = { entries = {}, dirty = false, scopes = {} }
Revisit.Mechanics = Mechanics
local legacyHypo = { w = { 0.125, 0.125, 0.125, 0.125, 0.125, 0.125, 0.125, 0.125 }, n = 0 }

local function hypothesisId()
    return Revisit.generation(Revisit.rulesSeen) .. "/s" .. Revisit.rulesSerial .. "/w" .. Revisit.worldEpoch
end

local function keepHypothesis(id, h)
    if #Mechanics.entries >= Revisit.MOST_HYPOTHESES then
        local old = table.remove(Mechanics.entries, 1)
        require("SecondNature/Core/Runtime/Log").info("revisit", { what = "hypothesis generation let go", generation = old.id, why = "oldest at generation limit" })
    end
    Mechanics.entries[#Mechanics.entries + 1] = { id = id, h = h }
    Mechanics.dirty = true
end

local function activateHypothesis()
    local id = hypothesisId()
    for _, entry in ipairs(Mechanics.entries) do
        if entry.id == id then Revisit.hypo = entry.h return end
    end
    Revisit.hypo = Hypotheses.new()
end

function Revisit.hypothesis()
    local id = hypothesisId()
    for _, entry in ipairs(Mechanics.entries) do
        if entry.id == id then Revisit.hypo = entry.h return entry.h end
    end
    local h = Hypotheses.new()
    keepHypothesis(id, h)
    Revisit.hypo = h
    return h
end

-- The sum of entries 1 to n of a list, each a number from 0 to 1, or nil if one is not. Every index is read: a list read from a
-- file with a hole in it (a null) can say it is n long while ipairs stops at the hole.
local function shares(list, n)
    local sum = 0
    for i = 1, n do
        local w = list[i]
        if not Num.finite(w, 0, 1) then return nil end
        sum = sum + w
    end
    return sum
end

-- A proof as written ([[scope, count], ...]): the list, or nil when the text is not one. Every entry the text declares is
-- there (no null the decoder would drop, read by index, nothing but the list's own keys) and is a scope and a whole count.
local function proofList(text)
    if type(text) ~= "string" or Json.hasNull(text) then return nil end
    local list = Json.decode(text)
    if type(list) ~= "table" then return nil end
    local n = #list
    for k in pairs(list) do if not Num.integer(k, 1, n) then return nil end end
    for i = 1, n do
        local p = list[i]
        if type(p) ~= "table" or type(p[1]) ~= "string" or not Num.integer(p[2], 0, 1e12) then return nil end
        for k in pairs(p) do if k ~= 1 and k ~= 2 then return nil end end
    end
    return list
end

-- `line`, when Store gives it, is the text the row was read from: a null in it is an entry the decoder dropped, so the row
-- is not what was written.
function Mechanics.accept(row, _, line)
    if type(line) == "string" and Json.hasNull(line) then return nil end
    if (row.proof ~= nil and not proofList(row.proof)) or (row.weighed ~= nil and not proofList(row.weighed)) or type(row.id) ~= "string" or type(row.h) ~= "table" or not Num.integer(row.h.n, 0, 1e12) then return nil end
    local h = row.h
    if not h.c then
        if row.id ~= "unknown legacy" and string.sub(row.id, 1, 7) ~= "legacy/" then return nil end
        if type(h.w) ~= "table" or #h.w ~= Hypotheses.SIZE then return nil end
        local sum = shares(h.w, Hypotheses.SIZE)
        return sum and sum > 0 and row or nil
    end
    if type(h.c) ~= "table" or #h.c < 2 or #h.c > Hypotheses.MAX_PERIODS or type(h.phase) ~= "table" or #h.phase ~= #h.c * Hypotheses.PHASES
        or not Num.finite(h.never, 0, 1) or not Num.finite(h.other, 0, 1) then return nil end
    for i = 1, #h.c do
        local c = h.c[i]
        if not Num.finite(c, 1e-12, 1e12) or (i > 1 and c <= h.c[i - 1]) then return nil end
    end
    local sum = shares(h.phase, #h.c * Hypotheses.PHASES)
    if not sum or math.abs(sum + h.never + h.other - 1) > 0.0001 then return nil end
    return row
end

-- The sidecar and revisit.txt are separate atomic writes. A different cut of the
-- revisit counts cannot certify which baselines the sidecar already learned from.
-- Retain that support apart on load rather than applying an observation twice.
-- The proof is the count of each scope the hypotheses may have learned from, as [[scope, count], ...]
-- by scope: those weighed (Mechanics.scopes), and every scope whose revisits Watch weighs by its
-- rule, the ones whose interval could not be read (fallbackScope), weighed yet or not, so that one
-- first weighed in a round whose sidecar was not written still unpairs it. A revisit counted in a
-- scope whose interval was read is not learned from, and changing its count does not unpair the
-- sidecar. It is written as `weighed`, a field older versions do not read; `proof` stays what
-- they compare as a whole, every scope's count (allProof), so that the sidecar is written again
-- whenever any count changes and an older version reading it finds it paired. A row with no
-- `weighed` (an older version's) is checked on the fallback scopes of its `proof` only, the ones an
-- older version weighs (Watch weighs a revisit only when the interval could not be read): a revisit
-- counted under readable rules after going back to it does not set its support aside.
local function fallbackScope(id)
    return string.sub(id, 1, 2) == "?|" or string.sub(id, 1, 4) == "nil/"
end

local function allProof()
    local ids, proof = {}, {}
    for id in pairs(Revisit.scores) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do proof[#proof + 1] = { id, Revisit.scores[id].n } end
    return Json.encode(proof)
end

local function revisitProof()
    local ids, proof = {}, {}
    for id in pairs(Mechanics.scopes) do ids[#ids + 1] = id end
    for id in pairs(Revisit.scores) do if fallbackScope(id) and not Mechanics.scopes[id] then ids[#ids + 1] = id end end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local sc = Revisit.scores[id]
        proof[#proof + 1] = { id, sc and sc.n or 0 }
    end
    return Json.encode(proof)
end

-- Whether every count a saved proof lists is the count loaded (a scope with no scores counts 0),
-- and every fallback scope loaded that it does not list has none; and the scopes it lists. A proof
-- that cannot be read pairs nothing. `fallbackOnly`: only the fallback scopes it lists are compared
-- (an older version's every-scope proof).
local function provenBy(text, fallbackOnly)
    local list = proofList(text)
    if not list then return false end
    local listed = {}
    for i = 1, #list do
        local p = list[i]
        if not fallbackOnly or fallbackScope(p[1]) then
            local sc = Revisit.scores[p[1]]
            if (sc and sc.n or 0) ~= p[2] then return false end
            listed[p[1]] = true
        end
    end
    for id, sc in pairs(Revisit.scores) do
        if fallbackScope(id) and not listed[id] and sc.n ~= 0 then return false end
    end
    return true, list
end

function Mechanics.rowsJob()
    local out, rows, i = {}, {}, 1
    -- At most four small states; snapshot now so later updates cannot change the cut.
    local entries, proof, weighed = {}, allProof(), revisitProof()
    for _, entry in ipairs(Mechanics.entries) do
        local h, copy = entry.h, { n = entry.h.n, w = {} }
        for k, v in ipairs(h.w) do copy.w[k] = v end
        if h.c then
            copy.c, copy.phase, copy.never, copy.other = {}, {}, h.never, h.other
            for k, v in ipairs(h.c) do copy.c[k] = v end
            for k, v in ipairs(h.phase) do copy.phase[k] = v end
        end
        entries[#entries + 1] = { id = entry.id, h = copy, proof = proof, weighed = weighed }
    end
    return function()
        if entries[i] then rows[#rows + 1] = entries[i] i = i + 1 return false end
        out.rows = rows
        return true
    end, out
end
function Mechanics.rows()
    local step, out = Mechanics.rowsJob()
    while not step() do end
    return out.rows
end
function Mechanics.reset()
    Mechanics.entries, Mechanics.dirty, Mechanics.scopes = {}, false, {}
end
function Mechanics.load(rows)
    Mechanics.entries, Mechanics.scopes = {}, {}
    for _, row in ipairs(rows or {}) do
        -- Every argument passed: the game's Lua can hand a parameter not passed a stale value (docs/developing.md).
        if Mechanics.accept(row, false, false) then
            if row.h.c then
                -- Legacy shares are derived from validated phase support, not trusted input.
                row.h.w = {}
                Hypotheses.project(row.h)
            end
            local id = row.id
            if row.h.c and string.sub(id, 1, 9) ~= "unpaired/" then
                local paired, listed = provenBy(row.weighed or row.proof, row.weighed == nil)
                if paired then
                    -- The scopes it learned from stay in the proof the next save writes. (An older version's proof lists
                    -- every scope; of those, the ones it weighed are the fallback scopes, which every proof holds.)
                    if row.weighed then for _, p in ipairs(listed) do Mechanics.scopes[p[1]] = true end end
                else
                    id = "unpaired/" .. id
                    require("SecondNature/Core/Runtime/Log").warn("revisit", { what = "hypothesis support kept apart", generation = row.id, why = "saved revisit counts do not match", proof = row.weighed or row.proof })
                end
            end
            keepHypothesis(id, row.h)
        end
    end
    -- A single accumulator may already contain earlier generations. Its current rules
    -- are knowable only with no recorded changes; even then it has no phase history.
    if #Mechanics.entries == 0 and legacyHypo.n > 0 then
        local known = Revisit.rulesSeen and Revisit.world and Revisit.rulesSerial == 0 and Revisit.rulesEpoch == 0 and Revisit.worldEpoch == 0
        keepHypothesis(known and ("legacy/" .. hypothesisId()) or "unknown legacy", legacyHypo)
    end
    Mechanics.dirty = #Mechanics.entries > 0
    activateHypothesis()
end

Revisit.BUCKETS = { 24, 72, 168, 720 } -- hours: under a day, three days, a week, a month, more
Revisit.WINDOW = 24 -- hours: revisits in one building within one window are one outcome
Revisit.GATE = { outcomes = 100, buildings = 20, windows = 5 }
-- Revisits of one kind (a group) before there is anything to say of it, short of what other kinds
-- of room lend (Revisit.advice).
Revisit.LEAST = 10
Revisit.MOST_GROUPS = 400
Revisit.MOST_SEEN = 2000 -- building/window pairs remembered for the correlation rule
Revisit.MOST_COVER = 300 -- buildings and windows counted towards the gate, each

function Revisit.bucket(hours)
    for i, h in ipairs(Revisit.BUCKETS) do if hours < h then return i end end
    return #Revisit.BUCKETS + 1
end

-- The rules generation: a change in any of them separates the evidence. So does the world being
-- generated differently (noteWorld) and a change of what the construction or safehouse rule says
-- (noteRules): those add a counter, which stays out of the text while it is 0, so what was kept
-- before them is still found.
function Revisit.generation(rules)
    if not rules then return "?" end
    local g = tostring(rules.interval) .. "/" .. tostring(rules.maxItems) .. "/" .. tostring(rules.seenHours)
    if Revisit.rulesEpoch > 0 then g = g .. "/r" .. Revisit.rulesEpoch end
    if Revisit.worldEpoch > 0 then g = g .. "/w" .. Revisit.worldEpoch end
    return g
end

function Revisit.groupKey(gen, mp, roomClass, hours)
    return gen .. "|" .. (mp and "mp" or "sp") .. "|" .. (roomClass or "?") .. "|" .. Revisit.bucket(hours)
end

-- The parent a group borrows from: the same generation and mode and the same elapsed-time bucket,
-- whatever the kind of room.
local function parentOf(key)
    local scope, bucket = string.match(key, "^([^|]*|[^|]*)|[^|]*|(%d+)$")
    return scope and (scope .. "|*|" .. bucket) or nil
end

-- A group joins or leaves its parent and its scope. A scope left with no group keeps no scores
-- (past the most groups a generation that is no longer used would otherwise leave its coverage for
-- good), except the one `keep` names, which is being started.
local function link(key, on, keep)
    local scope = Revisit.scopeOf(key)
    local n = (Revisit.scopeGroups[scope] or 0) + (on and 1 or -1)
    Revisit.scopeGroups[scope] = n > 0 and n or nil
    if n <= 0 and scope ~= keep then
        Revisit.scores[scope] = nil
        -- A scope let go leaves both proofs: the sidecar is written again without it.
        Mechanics.scopes[scope] = nil
        Mechanics.dirty = #Mechanics.entries > 0 or Mechanics.dirty
    end
    local parent = parentOf(key)
    if not parent then return end
    local set = Revisit.members[parent]
    if on then
        if not set then set = {} Revisit.members[parent] = set end
        set[key] = true
    elseif set then
        set[key] = nil
        if Tables.isEmpty(set) then Revisit.members[parent] = nil end
    end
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
        if n >= Revisit.MOST_GROUPS and leastKey then
            Revisit.groups[leastKey] = nil
            link(leastKey, false, scope)
        end
        g = { s = 0, f = 0 }
        Revisit.groups[key] = g
        link(key, true)
    end
    return g
end

-- Pooling (RSP-09). A group with little evidence of its own borrows a prior from the groups
-- beside it: the same rules generation and mode and the same time bucket, other kinds of room.
-- Only when there is enough across groups (at least POOL.groups groups and POOL.outcomes outcomes of
-- the others, seen in POOL.buildings buildings and POOL.windows windows under these rules), and
-- only while they agree: if the groups with at least POOL.least outcomes differ by more than chance
-- (Cochran's Q against the 95th percentile of chi-square) they are not one model, the group is split
-- off and stands on its own, and the answer is widened (no percentage). The borrowed prior is the
-- others' mean worth at most POOL.kmax outcomes, so a few deposits in one kind of room cannot retune
-- the others. A group's own outcomes are never also counted as the prior.
Revisit.POOL = { groups = 2, outcomes = 10, buildings = 3, windows = 2, least = 5, per = 5, kmin = 2, kmax = 8, advice = 20 }
local CHI = { 3.841, 5.991, 7.815, 9.488, 11.070, 12.592, 14.067, 15.507, 16.919, 18.307 }
local function critical(df)
    if df <= 10 then return CHI[df] end
    local a = 2 / (9 * df)
    return df * (1 - a + 1.645 * math.sqrt(a)) ^ 3
end

-- { state = "own" | "pooled" | "split", mean, strength, outcomes, groups, q } for a group.
function Revisit.pool(key)
    local out = { state = "own", mean = 0.5, strength = 2, outcomes = 0, groups = 0 }
    local parent = parentOf(key)
    local set = parent and Revisit.members[parent]
    if not set then return out end
    local S, N, others = 0, 0, {}
    for other in pairs(set) do
        local g = other ~= key and Revisit.groups[other]
        if g and g.s + g.f > 0 then
            S, N, others[#others + 1] = S + g.s, N + g.s + g.f, g
        end
    end
    out.outcomes, out.groups = N, #others
    local P, sc = Revisit.POOL, Revisit.scores[Revisit.scopeOf(key)]
    if #others < P.groups or N < P.outcomes or not sc or sc.nb < P.buildings then return out end
    -- The windows must be those of the outcomes borrowed, not of the scope at large: a bucket
    -- whose donors were all seen in one window is one window's evidence. Only groups that lend
    -- count (those large enough to test; GPT's review: a one-outcome group supplied a window).
    local wins, nwin = {}, 0
    for _, g in ipairs(others) do
        if g.s + g.f >= P.least then
            for w in pairs(g.w or {}) do if not wins[w] then wins[w] = true nwin = nwin + 1 end end
        end
    end
    if nwin < P.windows then return out end
    -- Do the groups agree? Those with enough outcomes of their own, this one among them.
    local tested, ts, tn = {}, 0, 0
    for _, g in ipairs(others) do
        if g.s + g.f >= P.least then tested[#tested + 1] = g end
    end
    local own = Revisit.groups[key]
    if own and own.s + own.f >= P.least then tested[#tested + 1] = own end
    for _, g in ipairs(tested) do ts, tn = ts + g.s, tn + g.s + g.f end
    -- "Only while they agree": agreement has to be shown, by at least two groups large enough
    -- to test. Fewer, and nothing says they are one model: not pooled.
    if #tested < 2 then return out end
    local pbar = ts / tn
    if pbar > 0 and pbar < 1 then
        local q = 0
        for _, g in ipairs(tested) do
            local n = g.s + g.f
            q = q + (g.s - n * pbar) ^ 2 / (n * pbar * (1 - pbar))
        end
        out.q = q
        if q > critical(#tested - 1) then
            out.state = "split"
            return out
        end
    end
    -- The prior is the donors that were tested and agree; groups too small to test do not
    -- lend (Claude's review: four outcomes from a kind that plainly disagreed pulled the prior).
    local TS, TN = 0, 0
    for _, g in ipairs(others) do if g.s + g.f >= P.least then TS, TN = TS + g.s, TN + g.s + g.f end end
    if TN < P.outcomes then return out end
    out.state = "pooled"
    out.outcomes = TN
    out.mean = (1 + TS) / (2 + TN)
    out.strength = Num.clamp(TN / P.per, P.kmin, P.kmax)
    return out
end

-- The mean of a group's Beta(k * m + s, k * (1 - m) + f), and how many outcomes of its own it rests
-- on. The prior is Beta(1, 1) (k = 2, m = a half) unless the group borrows (see Revisit.pool).
function Revisit.estimate(key)
    local g = Revisit.groups[key]
    local s, f = g and g.s or 0, g and g.f or 0
    local pool = Revisit.pool(key)
    local k, m = 2, 0.5
    if pool.state == "pooled" then k, m = pool.strength, pool.mean end
    return (k * m + s) / (k + s + f), s + f
end

-- Building and window pairs already counted, in the order counted: past the most kept the
-- first counted go first (in practice the oldest windows), except pairs of the window
-- being counted now. One step each, not a scan. A pair of a later window than the one
-- counted (the world's clock went back) goes like any other: keeping every later window
-- kept them all (game test batch 9a: 5,120 pairs against a limit of 2,000).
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
        if w and w == window then break end
        Revisit.order[Revisit.head] = nil
        Revisit.head = Revisit.head + 1
        if Revisit.seen[old] then Revisit.seen[old] = nil Revisit.seenCount = Revisit.seenCount - 1 end
    end
end

-- When the loot rules cannot be read, each counted revisit also weighs what the respawn
-- interval could be (Hypotheses). `hours` is the time since the visit before.
-- It follows the revisit counted (Revisit.observe), whose scope is then one the proof holds.
function Revisit.weigh(l, u, found)
    Hypotheses.observe(Revisit.hypothesis(), l, u, found)
    if Revisit.lastCounted then Mechanics.scopes[Revisit.lastCounted] = true end
    Mechanics.dirty = true
    Revisit.dirty = true
end

-- What says that a revisit from this container's baseline was counted: the container's key and the
-- baseline's time as Json writes it (eight decimals), so one read back from disk is the same text. Kept
-- with the pairs (a "seen" row), where a version before 2.3.1 reads it as a pair no building has, keeps it
-- and lets it go first (it does not end in @<window>).
function Revisit.baseMark(container, since)
    if type(container) ~= "string" or not Num.finite(since) then return nil end
    return "b/" .. container .. "#" .. Json.encode(since)
end

-- One revisit. `found` is whether new contents were seen; `container` and `since` say which container's
-- baseline it was found from (nil for none known). Returns what was done: "counted", "correlated" when that
-- building already gave an outcome in this window, or "again" when a revisit from this same baseline was
-- already counted: the revisits are written before the container memory (Game.saveSoon), so after a crash
-- between the two the old baseline comes back, and the same revisit is found again.
function Revisit.observe(key, building, at, found, container, since)
    local window = math.floor(at / Revisit.WINDOW)
    local mark = Revisit.baseMark(container, since)
    if mark and Revisit.seen[mark] then return "again" end
    -- One refill event is one piece of evidence: per building and window, whatever room
    -- or time bucket the containers fall in; and per rules generation and mode, since a
    -- revisit under new rules is not the same evidence as one under the old.
    local pair = Revisit.scopeOf(key) .. "/" .. tostring(building or "?") .. "@" .. window
    -- A pair saved before pairs carried their rules (building@window) still counts once.
    if Revisit.seen[pair] or Revisit.seen[tostring(building or "?") .. "@" .. window] then return "correlated" end
    Revisit.remember(pair, window)
    if mark then Revisit.remember(mark, window) end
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
    -- Which windows its outcomes came from, as far as pooling asks (a few are enough to know
    -- the evidence is not one window's): bounded.
    g.w = g.w or {}
    if not g.w[window] and Tables.count(g.w) < Revisit.POOL.windows then g.w[window] = true end
    local b = tostring(building or "?")
    -- Counted up to a few hundred each: the gate needs far fewer, and memory is a budget.
    if not sc.buildings[b] and sc.nb < Revisit.MOST_COVER then sc.buildings[b] = true sc.nb = sc.nb + 1 end
    if not sc.windows[window] and sc.nw < Revisit.MOST_COVER then sc.windows[window] = true sc.nw = sc.nw + 1 end
    Revisit.lastCounted = Revisit.scopeOf(key)
    -- A count changed: the sidecar is written again with both proofs, weighed or not.
    if #Mechanics.entries > 0 then Mechanics.dirty = true end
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

-- How far the evidence is from letting a percentage be shown for a group's scope (the rules
-- generation and mode; Revisit.calibrated asks the same things): the outcomes, buildings and windows
-- (days) counted so far against Revisit.GATE, whether those counts are met, and, once they are,
-- whether the forecasts have done better than always saying a half. `done` is Revisit.calibrated.
-- A scope with nothing counted has zeros.
function Revisit.progress(key)
    local gate, sc = Revisit.GATE, Revisit.scores[Revisit.scopeOf(key or "")]
    local out = { outcomes = sc and sc.n or 0, buildings = sc and sc.nb or 0, windows = sc and sc.nw or 0, need = gate }
    out.counts = out.outcomes >= gate.outcomes and out.buildings >= gate.buildings and out.windows >= gate.windows
    if out.counts then out.beats = sc.brier < sc.base end
    out.done = out.counts and out.beats == true
    return out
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
-- nil, n = outcomes }. Sparse groups say there is not enough evidence, or say what the groups
-- beside them found when they agree (never a percentage: it would be theirs), and when the
-- groups beside them disagree there is no percentage and it is said so.
function Revisit.advice(key)
    local p, n = Revisit.estimate(key)
    local pool = Revisit.pool(key)
    local function word(v)
        if v >= 0.6 then return "likely" end
        if v <= 0.2 then return "unlikely" end
        return "mixed"
    end
    if n < Revisit.LEAST then
        if pool.state == "split" then return { text = "revisit_conflict", n = n, conflict = true } end
        if pool.state == "pooled" and pool.outcomes + n >= Revisit.POOL.advice then
            return { text = "revisit_pooled_" .. word(p), n = pool.outcomes + n, pooled = true }
        end
        return { text = "revisit_sparse", n = n, need = Revisit.LEAST }
    end
    local out = { n = n, text = "revisit_" .. word(p) }
    if pool.state == "split" then
        out.conflict = true
        return out
    end
    if Revisit.calibrated(key) then out.p, out.raw = math.floor(p * 100 + 0.5), p
    else out.progress = Revisit.progress(key) end
    return out
end

-- The world as generated, and what a new profile says about it (RSP-12). `profile` is { maps, seed,
-- cells } (strings), each only where this client can read it: the seed and the bounds of the
-- generated area are only there in single player (WorldGenParams is not loaded on a client).
-- Counts of buildings or rooms are not part of it: players can add buildings to a world. A field the
-- profile does not give is not known, which is not a change. A field that differs starts a new
-- world generation: evidence kept so far is kept, apart, and nothing the player made is touched.
-- Returns "first", "same" or "changed" and the names of what changed.
Revisit.WORLD = { "maps", "seed", "cells" }
function Revisit.noteWorld(profile)
    local old, merged, changed = Revisit.world, {}, {}
    for _, name in ipairs(Revisit.WORLD) do
        local v = profile[name]
        if type(v) ~= "string" then v = nil end
        if v ~= nil and old and old[name] ~= nil and old[name] ~= v then changed[#changed + 1] = name end
        merged[name] = v ~= nil and v or (old and old[name]) or nil
    end
    local same = old ~= nil
    for _, name in ipairs(Revisit.WORLD) do if (old and old[name]) ~= merged[name] then same = false end end
    Revisit.world = merged
    if #changed > 0 then Revisit.worldEpoch = Revisit.worldEpoch + 1 Revisit.hypo = Hypotheses.new() end
    if #changed > 0 or not same then
        Revisit.dirty = true
        Revisit.version = Revisit.version + 1
    end
    activateHypothesis()
    if not old then return "first", changed end
    return #changed > 0 and "changed" or "same", changed
end

-- The loot rules as read now (Restock.rules()) against those last seen, for noticing a change
-- made during play or between sessions (DAT-02). The numbers are in a group's key, so a change of
-- those is already a new generation; what the construction and safehouse options say is not, so a
-- change of either starts one. An option that cannot be read now is not a change.
-- Returns "first", "same" or "changed" and the names of what changed.
Revisit.RULES = { "interval", "maxItems", "seenHours", "construction", "safehouse" }
function Revisit.noteRules(rules)
    local old, merged, changed = Revisit.rulesSeen, {}, {}
    local keyed = true
    for _, name in ipairs(Revisit.RULES) do
        local v = rules[name]
        if v ~= nil and old and old[name] ~= nil and old[name] ~= v then
            changed[#changed + 1] = name
            if name == "construction" or name == "safehouse" then keyed = false end
        end
        if v == nil and old then v = old[name] end
        merged[name] = v
    end
    local fresh = old == nil
    for _, name in ipairs(Revisit.RULES) do if old and old[name] ~= merged[name] then fresh = true end end
    Revisit.rulesSeen = merged
    if #changed > 0 then Revisit.rulesSerial = Revisit.rulesSerial + 1 Revisit.hypo = Hypotheses.new() end
    -- Only a change the key does not carry needs a generation of its own.
    local others = false
    for _, name in ipairs(changed) do if name == "construction" or name == "safehouse" then others = true end end
    if others then Revisit.rulesEpoch = Revisit.rulesEpoch + 1 end
    if fresh then
        Revisit.dirty = true
        Revisit.version = Revisit.version + 1
    end
    activateHypothesis()
    if not old then return "first", changed end
    return #changed > 0 and "changed" or "same", changed
end

-- Everything but the pairs already counted.
local function counted()
    local rows = {}
    for id, sc in pairs(Revisit.scores) do
        local bs, ws = {}, {}
        for b in pairs(sc.buildings) do bs[#bs + 1] = b end
        for w in pairs(sc.windows) do ws[#ws + 1] = w end
        local bins = {}
        for i = 1, 5 do local b = sc.bins and sc.bins[i] bins[i] = b and { b.n, b.y, b.p } or false end
        rows[#rows + 1] = { t = "scope", id = id, n = sc.n, brier = sc.brier, base = sc.base, buildings = bs, windows = ws, bins = bins }
    end
    for key, g in pairs(Revisit.groups) do
        local w = {}
        for k in pairs(g.w or {}) do w[#w + 1] = k end
        rows[#rows + 1] = { t = "group", key = key, s = g.s, f = g.f, w = #w > 0 and w or nil }
    end
    -- A copy: the weights change in place, and the rows may be written over several frames.
    local hw = {}
    for k, v in ipairs(legacyHypo.w) do hw[k] = v end
    rows[#rows + 1] = { t = "hypo", w = hw, n = legacyHypo.n }
    if Revisit.world or Revisit.worldEpoch > 0 then
        local w = Revisit.world or {}
        rows[#rows + 1] = { t = "world", epoch = Revisit.worldEpoch, maps = w.maps, seed = w.seed, cells = w.cells }
    end
    if Revisit.rulesSeen or Revisit.rulesEpoch > 0 then
        local r = Revisit.rulesSeen or {}
        rows[#rows + 1] = { t = "rules", epoch = Revisit.rulesEpoch, serial = Revisit.rulesSerial > 0 and Revisit.rulesSerial or nil, interval = r.interval, maxItems = r.maxItems, seenHours = r.seenHours, construction = r.construction, safehouse = r.safehouse }
    end
    return rows
end

-- Building and window pairs already counted (and the baselines counted from, Revisit.baseMark), from
-- `from` to `to` in the order counted, so a reload does not count them again.
local function pairsCounted(rows, from, to)
    for i = from, to do
        local pair = Revisit.order[i]
        if pair and Revisit.seen[pair] then rows[#rows + 1] = { t = "seen", id = pair } end
    end
end

function Revisit.rows()
    local rows = counted()
    pairsCounted(rows, Revisit.head or 1, Revisit.tail or 0)
    return rows
end

-- The same as a job: step, and a table that then holds `rows`. The counts are taken in the first step,
-- with where the pairs counted so far end, and those pairs ROWS_STEP a step after it (in standard Lua 5.1
-- 2000 pairs took 0.5 ms of the 0.6 ms of all the rows). A pair counted later is not taken: what is
-- written then never has a pair without the count it was made with. One let go meanwhile is not written.
Revisit.ROWS_STEP = 400
function Revisit.rowsJob()
    local out, rows, i, last = {}, nil, nil, nil
    return function()
        if not rows then
            rows, i, last = counted(), Revisit.head or 1, Revisit.tail or 0
            return false
        end
        local stop = math.min(last, i + Revisit.ROWS_STEP - 1)
        pairsCounted(rows, i, stop)
        i = stop + 1
        if i <= last then return false end
        out.rows = rows
        return true
    end, out
end

local function num(v) return require("SecondNature/Core/Lang/Num").finite(v, 0) end
-- For Store.load: a row that makes no sense is set aside, not dropped.
function Revisit.accept(row)
    if row.t == "scope" and type(row.id) == "string" and num(row.n) and num(row.brier) and num(row.base) and type(row.buildings) == "table" and type(row.windows) == "table" then return row end
    if row.t == "group" and type(row.key) == "string" and num(row.s) and num(row.f) then return row end
    if row.t == "seen" and type(row.id) == "string" then return row end
    if row.t == "world" and require("SecondNature/Core/Lang/Num").integer(row.epoch, 0, 1e6) and (row.maps == nil or type(row.maps) == "string") and (row.seed == nil or type(row.seed) == "string")
        and (row.cells == nil or type(row.cells) == "string") then return row end
    if row.t == "rules" and require("SecondNature/Core/Lang/Num").integer(row.epoch, 0, 1e6) and (row.serial == nil or require("SecondNature/Core/Lang/Num").integer(row.serial, 0, 1e6)) and (row.interval == nil or num(row.interval)) and (row.maxItems == nil or num(row.maxItems))
        and (row.seenHours == nil or num(row.seenHours)) and (row.construction == nil or type(row.construction) == "boolean") and (row.safehouse == nil or type(row.safehouse) == "boolean") then return row end
    if row.t == "hypo" and type(row.w) == "table" and #row.w == Hypotheses.SIZE and num(row.n) then
        -- Every share read, so a hole in the list (a null in the file) is not taken for a whole one.
        local sum = 0
        for i = 1, Hypotheses.SIZE do
            local w = row.w[i]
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
            local w = nil
            if type(row.w) == "table" then
                for _, k in ipairs(row.w) do
                    if num(k) and (not w or Tables.count(w) < Revisit.POOL.windows) then w = w or {} w[k] = true end
                end
            end
            Revisit.groups[row.key] = { s = row.s, f = row.f, w = w }
            link(row.key, true)
            groups = groups + 1
        elseif row.t == "hypo" and type(row.w) == "table" and #row.w == Hypotheses.SIZE and num(row.n) then
            legacyHypo = { w = row.w, n = row.n }
        elseif row.t == "world" and Revisit.accept(row) then
            Revisit.worldEpoch, Revisit.world = row.epoch, { maps = row.maps, seed = row.seed, cells = row.cells }
        elseif row.t == "rules" and Revisit.accept(row) then
            Revisit.rulesEpoch, Revisit.rulesSerial = row.epoch, row.serial or 0
            Revisit.rulesSeen = { interval = row.interval, maxItems = row.maxItems, seenHours = row.seenHours, construction = row.construction, safehouse = row.safehouse }
        elseif row.t == "seen" and type(row.id) == "string" and not Revisit.seen[row.id] and (Revisit.seenCount or 0) < Revisit.MOST_SEEN then
            Revisit.seen[row.id] = true
            Revisit.tail = (Revisit.tail or 0) + 1
            Revisit.order[Revisit.tail] = row.id
            Revisit.seenCount = (Revisit.seenCount or 0) + 1
        end
    end
    -- Scores of a scope none of whose groups is kept are not kept.
    for id in pairs(Revisit.scores) do
        if not Revisit.scopeGroups[id] then Revisit.scores[id] = nil end
    end
    Revisit.dirty = false
end

function Revisit.reset()
    Mechanics.entries, Mechanics.dirty, Mechanics.scopes, Revisit.lastCounted = {}, false, {}, nil
    legacyHypo = { w = { 0.125, 0.125, 0.125, 0.125, 0.125, 0.125, 0.125, 0.125 }, n = 0 }
    Revisit.groups, Revisit.scores, Revisit.hypo, Revisit.members = {}, {}, Hypotheses.new(), {}
    Revisit.worldEpoch, Revisit.rulesEpoch, Revisit.world, Revisit.rulesSeen, Revisit.rulesSerial, Revisit.scopeGroups = 0, 0, nil, nil, 0, {}
    Revisit.seen, Revisit.seenCount, Revisit.dirty, Revisit.order, Revisit.head, Revisit.tail = {}, 0, false, {}, 1, 0
    Revisit.version = Revisit.version + 1
end

return Revisit
