-- Decide a training turn without touching the player or timed action queue.
-- The controller owns eligibility, the in-flight action and native receipts.
local TrainingCycle = {}

local function skill(kind)
    if kind == "meditation" or kind == "yoga" then return kind end
end

function TrainingCycle.normalizePolicy(policy)
    if policy == "lowest" or policy == "closest" or policy == "sequential" then return policy end
    return "alternate"
end

local function needed(entry)
    if type(entry) ~= "table" or entry.needed ~= true then return false end
    if entry.allowCapped == true then return true end
    local progress = entry.progress
    return type(progress) ~= "table" or (progress.capped ~= true and progress.level ~= 10)
end

local function progressRank(entry)
    local progress = entry.progress
    if type(progress) ~= "table" then return nil end
    local level, fraction = progress.level, progress.fraction
    if type(level) ~= "number" or not (level >= 0 and level < 10 and level == math.floor(level))
            or type(fraction) ~= "number" or not (fraction >= 0 and fraction <= 1) then return nil end
    -- Meditation exposes cumulative XP; Yoga exposes XP within its rank. Only
    -- level and the fraction of the next rank are directly comparable here.
    return level + fraction
end

-- The first candidate after `last` in the plan's order, wrapping round; the first one when `last` is not in it.
local function nextAfter(entries, candidates, last)
    local from = 0
    for index, entry in ipairs(entries) do if entry.id == last then from = index end end
    for step = 1, #entries do
        local entry = entries[(from + step - 1) % #entries + 1]
        if candidates[entry] then return entry end
    end
end

local function preference(policy, last, entries, list)
    if policy == "sequential" then return list[1] end
    local candidates = {}
    for _, entry in ipairs(list) do candidates[entry] = true end
    if policy ~= "alternate" then
        local low, high, comparable, ranks = math.huge, -math.huge, true, {}
        for _, entry in ipairs(list) do
            local rank = progressRank(entry)
            if not rank then comparable = false; break end
            ranks[entry] = rank
            low, high = math.min(low, rank), math.max(high, rank)
        end
        -- A tie or a missing sample alternates instead.
        if comparable and low ~= high then
            local goal = policy == "lowest" and low or high
            candidates = {}
            for _, entry in ipairs(list) do if ranks[entry] == goal then candidates[entry] = true end end
        end
    end
    return nextAfter(entries, candidates, last)
end

-- Entries are {id, needed, eligible, progress, allowCapped}, in the plan's order; eligible may be a function,
-- asked only when the answer is needed. Returns {id, preferred, owed, reason}: "ready" (the preferred entry runs),
-- "fallback" (another ready entry runs and the preferred one keeps its turn), "blocked" or "complete".
-- Owed means the policy preferred an entry its rules did not yet allow; a fallback, even a completed one,
-- cannot spend that entry's turn.
function TrainingCycle.pick(policy, lastCompleted, owed, entries)
    local list, byId, asked = {}, {}, {}
    for _, entry in ipairs(entries) do
        if needed(entry) then list[#list + 1] = entry; byId[entry.id] = entry end
    end
    if #list == 0 then return {reason = "complete"} end
    local function ready(entry)
        if asked[entry] == nil then
            local value = entry.eligible
            if type(value) == "function" then value = value() end
            asked[entry] = value == true
        end
        return asked[entry]
    end
    if not byId[owed] then owed = nil end
    local desired = owed and byId[owed] or #list == 1 and list[1]
        or preference(TrainingCycle.normalizePolicy(policy), lastCompleted, entries, list)
    if ready(desired) then return {id = desired.id, preferred = desired.id, owed = owed, reason = "ready"} end
    local others = {}
    for _, entry in ipairs(list) do if entry ~= desired then others[entry] = true end end
    local entry = nextAfter(entries, others, desired.id)
    while entry do
        if ready(entry) then return {id = entry.id, preferred = desired.id, owed = desired.id, reason = "fallback"} end
        others[entry] = nil
        entry = nextAfter(entries, others, entry.id)
    end
    return {preferred = desired.id, owed = desired.id, reason = "blocked"}
end

-- Call after an entry's turn really ended: it becomes the last completed and settles its own debt.
function TrainingCycle.settle(lastCompleted, owed, id)
    if type(id) ~= "string" then return lastCompleted, owed end
    if id == owed then owed = nil end
    return id, owed
end

-- Train Both's two entries through the same chooser.
function TrainingCycle.choose(policy, lastCompleted, owed, meditation, yoga)
    local function entry(id, value)
        if type(value) ~= "table" then return {id = id} end
        return {id = id, needed = value.needed, eligible = value.eligible, progress = value.progress, allowCapped = value.allowCapped}
    end
    local plan = TrainingCycle.pick(policy, lastCompleted, owed, {entry("meditation", meditation), entry("yoga", yoga)})
    return {kind = plan.id, preferred = plan.preferred, owed = plan.owed, reason = plan.reason}
end

-- Call only after verified native completion of this skill's practice (not
-- queueing, a posture change, incidental XP, or an interrupted action).
function TrainingCycle.complete(lastCompleted, owed, kind)
    local completed = skill(kind)
    owed = skill(owed)
    if not completed then return skill(lastCompleted), owed end
    if completed == owed then owed = nil end
    return completed, owed
end

-- Yoga's hidden skill is XP *within* the current rank. Compare ranks first:
-- crossing a threshold (including rank 10) is real progress even if XP wraps.
local function further(sample, previous)
    return sample and previous and (sample.level > previous.level
        or (sample.level == previous.level and sample.current > previous.current))
end

-- A pose can provisionally keep its own running action alive, but it cannot
-- forgive prior stalled practice. Lifestyle can deduct more than it awarded
-- in stop(). Only its terminal receipt commits a new retained high-water mark.
function TrainingCycle.observeYoga(meter, work, current, elapsed)
    meter.hoursWithoutXP = meter.hoursWithoutXP + elapsed
    meter.retained = meter.retained or work.entry
    if further(current, work.peak or work.entry) then
        work.peak, work.sincePose = current, 0
    elseif work.sincePose then
        work.sincePose = work.sincePose + elapsed
    end
    return work.sincePose or meter.hoursWithoutXP
end

function TrainingCycle.settleYoga(meter, work, current)
    if work.settled then return end
    work.settled = true
    -- Require progress over *both* this admission and prior retained work.
    -- Foreign XP between our actions, regaining a loss, and a temporary
    -- in-pose peak are not a new native training receipt.
    if further(current, work.entry) and further(current, meter.retained or work.entry) then
        work.productive, meter.retained = true, current
        meter.hoursWithoutXP = 0
        meter.positiveXPGains = meter.positiveXPGains + 1
    end
end

return TrainingCycle
