-- Private files under Zomboid/Lua/KnoxAtlas/<world>/. A file is written twice,
-- first beside the old copy and then over it, and ends with a marker, so a crash
-- while saving loses at most the newest change.
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
local Store = { root = "KnoxAtlas/", world = nil }

local END = "#end"

local function readLines(path)
    local reader = getFileReader(path, false)
    if not reader then return nil end
    local lines = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        lines[#lines + 1] = line
    end
    reader:close()
    if #lines == 0 or lines[#lines] ~= END then return nil, #lines end
    lines[#lines] = nil
    return lines
end

local function writeLines(path, lines)
    local writer = getFileWriter(path, true, false)
    if not writer then return false end
    for i = 1, #lines do writer:write(lines[i] .. "\n") end
    writer:write(END)
    writer:close()
    return true
end

local function safe(s)
    return (string.gsub(tostring(s), "[^%w%-_]", "_"))
end

-- Identifies the save. In singleplayer an id is kept inside the save itself, so a
-- restored backup finds its history and a new world with an old name does not. The
-- game writes that only on a full save, so a copy is kept beside it: after a crash in
-- a world's first session it is the copy that still knows the id. On a server the
-- game's own folder name holds the address, port and a hash of the account.
function Store.worldKey()
    if isClient() then return safe("mp-" .. tostring(getWorld():getWorld())) end
    local data = ModData.getOrCreate("KnoxAtlas")
    local name = safe("sp-" .. tostring(getWorld():getWorld()))
    local copy = Store.root .. "ids/" .. name .. ".txt"
    if not data.world then
        local known = not Store.newGame and readLines(copy)
        data.world = known and known[1] or string.format("%d%04d", getTimestamp(), ZombRand(10000))
    end
    writeLines(copy, { data.world })
    return name .. "-" .. data.world
end

local function path(name) return Store.root .. Store.world .. "/" .. name .. ".txt" end

-- PrintWriter hides write errors (a full disk, say), so the copy is read back
-- before the good one is replaced.
local function writeChecked(target, lines)
    if not writeLines(target, lines) then return false end
    local back = readLines(target)
    if not back or #back ~= #lines then return false end
    for i = 1, #lines do if back[i] ~= lines[i] then return false end end
    return true
end

-- A list of JSON lines, or nil when there is nothing usable.
function Store.load(name)
    local lines, partial = readLines(path(name))
    local used = "main"
    if not lines then
        lines = readLines(path(name .. ".new"))
        used = "backup"
    end
    if not lines then
        if partial and partial > 0 then Log.error("store", { what = "unreadable", file = name, lines = partial }) end
        return nil
    end
    local out, bad = {}, 0
    for i = 1, #lines do
        local value = Json.decode(lines[i])
        if value ~= nil then out[#out + 1] = value else bad = bad + 1 end
    end
    Log.info("store", { what = "loaded", file = name, rows = #out, bad = bad, copy = used })
    return out
end

function Store.save(name, rows)
    local lines = {}
    for i = 1, #rows do lines[i] = Json.encode(rows[i]) end
    local ok = writeChecked(path(name .. ".new"), lines) and writeChecked(path(name), lines)
    if ok then Log.debug("store", { what = "saved", file = name, rows = #rows })
    else Log.error("store", { what = "could not save", file = name, rows = #rows }) end
    return ok
end

-- A wiped server keeps its address. Its clock is the tell: less than half the age it
-- had is taken as a wipe and gets a separate history, anything closer as a restored
-- backup.
function Store.open(worldAgeHours)
    local base = Store.worldKey()
    Store.world = base
    local meta = Store.load("world")
    meta = meta and meta[1]
    local generation = meta and meta.generation or 0
    if isClient() and meta and meta.age and worldAgeHours < meta.age - 24 and worldAgeHours < meta.age / 2 then
        generation = generation + 1
        Log.warn("store", { what = "world restarted", before = meta.age, now = worldAgeHours, generation = generation })
    end
    Store.base, Store.generation = base, generation
    Store.stamp(worldAgeHours)
    if generation > 0 then Store.world = base .. "-" .. tostring(generation) end
    Log.info("store", { what = "open", world = Store.world })
end

function Store.stamp(worldAgeHours)
    if not Store.base then return end
    local active = Store.world
    Store.world = Store.base
    Store.save("world", { { age = worldAgeHours, generation = Store.generation } })
    Store.world = active
end

return Store
