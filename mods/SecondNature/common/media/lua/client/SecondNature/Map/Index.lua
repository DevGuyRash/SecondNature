-- The index as partitions, each with the fingerprint of what it is built from (PRD DAT-05).
-- A fingerprint is a short text read from the game: the version, the active mods and their
-- layout, the map, the sandbox options the loot depends on. When one differs from the one a
-- partition was built under, that partition and whatever is built from it are built again,
-- aside and in steps (the builders put a finished partition in place in one go), and every
-- consumer of the old data is cancelled first: a search, the selection, a route being
-- worked out and a menu being filled. Nothing that was begun on the old data ends on the new.
-- Plain Lua; Game says how to read each fingerprint and how to build each partition.
local Work = require "SecondNature/Core/Runtime/Work"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Index = { ready = false, epoch = 0, seen = {}, building = {}, failed = {}, starters = {}, stale = {}, fresh = {}, rebuilt = {} }

-- `lootScale` is the game's loot multiplier now, which diminishing loot lowers as the days pass
-- (SandboxOptions.getCurrentLootMultiplier); `loot` is the options themselves; `lootRule` the
-- options only the per-building rule reads (RuralLooted, Search.lootAt), not the tables.
Index.KEYS = { "game", "mods", "map", "loot", "lootScale", "lootRule" }

-- In the order they are built. `needs` are the fingerprints a partition is read from; `after` the
-- partitions it is made from (rebuilt with them); `jobs` the Work keys it runs under.
Index.PARTS = {
    { name = "items", needs = { "game", "mods" }, jobs = { "items" } },
    { name = "recipes", needs = { "game", "mods" }, after = { "items" }, jobs = { "recipes" } },
    { name = "models", needs = { "game", "mods" }, jobs = { "models" } },
    -- Fluids, traits, professions and skills (Defs).
    { name = "definitions", needs = { "game", "mods" }, jobs = { "definitions" } },
    { name = "buildings", needs = { "game", "mods", "map" }, jobs = { "buildings" } },
    { name = "basements", needs = {}, after = { "buildings" }, jobs = { "basements" } },
    { name = "loot", needs = { "game", "mods", "loot", "lootScale" }, jobs = { "loot" } },
    { name = "roads", needs = { "game", "mods", "map" }, jobs = { "streets", "roads" } },
    -- The map's Region zones (World.regionsBuilder), for where the game's loot differs.
    { name = "regions", needs = { "game", "mods", "map" }, jobs = { "regions" } },
    -- Nothing built: the per-building loot rule read again (Game.readLootRule) in one step. Being
    -- a partition is what makes a change of it stop and ask again what reads the index.
    { name = "lootRule", needs = { "lootRule" }, jobs = { "lootRule" } },
}

-- Work keys of what reads the index, cancelled when any of it goes stale. `menu` is a prefix: the
-- menus' lazily filled submenus run as menu1, menu2, ...
Index.CONSUMERS = { "search", "select", "pickAll", "route", "routePreview" }
Index.CONSUMER_PREFIX = "menu"
-- The partitions a consumer reads, where it is not all of them: a route reads the roads and the
-- buildings (stops made from them), so the loot being read again does not stop one.
Index.READS = { route = { roads = true, buildings = true }, routePreview = { roads = true, buildings = true } }

local function reads(key, set)
    local only = Index.READS[key]
    if not only then return true end
    for name in pairs(set) do if only[name] then return true end end
    return false
end

function Index.names()
    local out = {}
    for _, p in ipairs(Index.PARTS) do out[#out + 1] = p.name end
    return out
end

local function partOf(name)
    for _, p in ipairs(Index.PARTS) do if p.name == name then return p end end
    return nil
end

-- Adds to `set` (names) every partition made from one in it, and so on.
local function withDependents(set)
    local grew = true
    while grew do
        grew = false
        for _, p in ipairs(Index.PARTS) do
            for _, from in ipairs(p.after or {}) do
                if set[from] and not set[p.name] then set[p.name], grew = true, true end
            end
        end
    end
    return set
end

-- The partitions to build again when these fingerprints changed, in build order: those that read
-- one, and those made from them, and so on.
function Index.affected(keys)
    local set = {}
    for _, key in ipairs(keys) do
        for _, p in ipairs(Index.PARTS) do
            for _, need in ipairs(p.needs) do
                if need == key then set[p.name] = true end
            end
        end
    end
    withDependents(set)
    local out = {}
    for _, p in ipairs(Index.PARTS) do if set[p.name] then out[#out + 1] = p.name end end
    return out
end

-- Remembers what the partitions are being built from.
function Index.remember(values)
    for _, key in ipairs(Index.KEYS) do
        if values[key] ~= nil then Index.seen[key] = values[key] end
    end
end

-- Compares fingerprints read now with those last seen. A fingerprint that cannot be read (nil) is
-- not a change, and one never read before has nothing to differ from. Returns the keys that
-- changed; they are remembered, so a change is acted on once.
function Index.changes(values)
    local changed = {}
    for _, key in ipairs(Index.KEYS) do
        local v, old = values[key], Index.seen[key]
        if v ~= nil then
            if old ~= nil and old ~= v then changed[#changed + 1] = key end
            Index.seen[key] = v
        end
    end
    return changed
end

local function fire(list, ...)
    for i = 1, #list do Log.guard("index hook", list[i], ...) end
end

local function anyOf(set)
    for _ in pairs(set) do return true end
    return false
end

-- Cancels what reads the index, then builds these partitions again with the starters Game
-- registered: starters[name](done, failed) queues the partition's jobs and calls done() after the
-- last (failed() if one fails). The index is not ready until every partition being built is done.
function Index.rebuild(names, why)
    if #names == 0 and not anyOf(Index.failed) then return end
    Index.epoch = Index.epoch + 1
    -- Something changed: a partition that fails now has its tries again.
    if why ~= "retry" then Index.retries = 0 end
    -- A partition that failed earlier is tried again with them, and so is what is made from it.
    local set = {}
    for _, name in ipairs(names) do set[name] = true end
    for name in pairs(Index.failed) do set[name] = true end
    withDependents(set)
    names = {}
    for _, p in ipairs(Index.PARTS) do
        if set[p.name] then
            names[#names + 1] = p.name
            for _, job in ipairs(p.jobs) do Work.cancel(job) end
            Index.building[p.name], Index.failed[p.name], Index.rebuilt[p.name] = Index.epoch, nil, true
        end
    end
    -- Which of them were under way, so those hooked to Index.stale can say what stopped.
    local interrupted = {}
    for _, key in ipairs(Index.CONSUMERS) do
        if reads(key, set) then
            if Work.busy(key) then interrupted[#interrupted + 1] = key end
            Work.cancel(key)
        end
    end
    Work.cancelLike(Index.CONSUMER_PREFIX)
    Index.ready = false
    log:event("index", { what = "building", partitions = names, why = why, epoch = Index.epoch, interrupted = interrupted })
    fire(Index.stale, names, Index.epoch, interrupted)
    for _, p in ipairs(Index.PARTS) do
        if set[p.name] then
            local epoch, name = Index.epoch, p.name
            Index.starters[name](function() Index.finished(name, epoch) end, function() Index.fail(name, epoch) end)
        end
    end
end

-- Once nothing is being built: the hooks are told what was built and what failed. The index is
-- ready only with nothing failed; what the rest of the mod can do meanwhile is the hooks' to say
-- (a failed partition keeps its old data, whole but out of date, or none on the first load).
local function settle(epoch)
    if anyOf(Index.building) then return end
    local names, failed = {}, {}
    for _, p in ipairs(Index.PARTS) do
        if Index.failed[p.name] then failed[#failed + 1] = p.name
        elseif Index.rebuilt[p.name] then names[#names + 1] = p.name end
    end
    Index.rebuilt = {}
    Index.ready = #failed == 0
    if Index.ready then Index.retries, Index.retryAt = 0, nil end
    fire(Index.fresh, names, epoch, failed)
end

function Index.finished(name, epoch)
    if Index.building[name] ~= epoch then return end
    Index.building[name] = nil
    settle(epoch)
end

-- A partition's build failed: its old data is whole but out of date and the new is not there, so
-- the index stays not ready (unknown is not safe) until a change of its fingerprint builds it again.
-- What is made from it is not built from the old data either: it is stopped and fails with it,
-- to be built again together.
local function failWith(name, epoch)
    Index.building[name], Index.failed[name] = nil, true
    -- Its own jobs still queued (the roads are read in two) stop too: the half read is not put in
    -- place over what it had.
    local own = partOf(name)
    for _, job in ipairs(own and own.jobs or {}) do Work.cancel(job) end
    log:error("index", { what = "partition not built", partition = name, epoch = epoch })
    for _, p in ipairs(Index.PARTS) do
        for _, from in ipairs(p.after or {}) do
            if from == name and Index.building[p.name] == epoch then
                for _, job in ipairs(p.jobs) do Work.cancel(job) end
                failWith(p.name, epoch)
            end
        end
    end
end
function Index.fail(name, epoch)
    if Index.building[name] ~= epoch then return end
    failWith(name, epoch)
    -- The wait starts at the failure (looked at with the other checks, every 10 s in play; not
    -- while another partition is being built).
    if Index.clock and not Index.retryAt and (Index.retries or 0) < Index.RETRY_TIMES then
        Index.retryAt = Index.clock() + math.min(Index.RETRY_MOST, Index.RETRY_MS * 2 ^ (Index.retries or 0))
    end
    settle(epoch)
end

-- A failed partition is tried again by itself, not only when a fingerprint changes: an error may
-- pass. RETRY_MS after it failed, then twice as long each time, at most RETRY_MOST apart, and
-- RETRY_TIMES times; after that only a changed fingerprint builds it again (each try stops what
-- reads it, so one that never succeeds must not keep interrupting the player). `Index.clock()`
-- gives the time in ms (Game sets it). Returns true when it started a retry.
Index.RETRY_MS, Index.RETRY_MOST, Index.RETRY_TIMES, Index.retries = 10000, 300000, 5, 0
function Index.retryDue(now)
    if not Index.retryAt or anyOf(Index.building) or not anyOf(Index.failed) then return false end
    if now < Index.retryAt then return false end
    Index.retries, Index.retryAt = (Index.retries or 0) + 1, nil
    Index.rebuild({}, "retry")
    return true
end

-- Whether any partition is being built now (what reads the index waits).
function Index.busy() return anyOf(Index.building) end

-- The names of the partitions that failed, in build order.
function Index.failedNames()
    local out = {}
    for _, p in ipairs(Index.PARTS) do if Index.failed[p.name] then out[#out + 1] = p.name end end
    return out
end

-- Builds again what the fingerprints say changed. Returns the keys that changed and the
-- partitions built again.
function Index.check(values, why)
    local changed = Index.changes(values)
    if #changed == 0 then return changed, {} end
    local names = Index.affected(changed)
    Index.rebuild(names, why)
    return changed, names
end

return Index
