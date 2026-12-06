-- What the Map module's main jobs cost, measured the same way on any commit so that two can be set side by side
-- (tools/bench.py runs this file in a checkout of each and prints the differences). Not a test: it asserts nothing about the
-- figures, only that each job ends.
--   lua5.1 tools/bench.lua [--only name] [--scale 0.5]       (from the repository root)
-- Output, one line a job, tab separated:
--   job  instructions  alloc_bytes  disk_bytes  disk_files  busiest_step  ms
--     instructions   Lua VM instructions run by the job (debug.sethook with a count of 1): the same on every machine
--     alloc_bytes    what the job allocated, from collectgarbage("count") with the collector stopped, so nothing it frees is
--                    taken off: the churn the game's collector would have to clear (plain Lua 5.1: the game's Kahlua prices a
--                    table at several times as much)
--     disk_bytes     bytes handed to getFileWriter(...):write, and disk_files the files opened for writing
--     busiest_step   the most instructions in one call of the job's step function (0 for a job done in one call)
--     ms             wall clock (os.clock) of a second run without the hook: a guide, it varies with the machine
-- A job that cannot be set up on the commit (a module or call that commit does not have) says "n/a" and why, so a comparison
-- of an old commit with a new one still pairs what both have. The data is made up (seeded), at the sizes the Map module's
-- budgets use: 5,000 items, 2,000 buildings, 200 kinds of room in the loot tables, a 24 by 24 grid of streets, 2,000
-- remembered containers, 2,000 saved rows.
-- Needs the whole Map module in place (SecondNature/Map/*) and the core's Data/Store, Owner and Runtime/Work behind its Files;
-- the game's side is the core suites' stand-in (tests/core/support.lua, S.game).
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path

local scale, only = 1, nil
for i = 1, #arg do
    if arg[i] == "--scale" then scale = tonumber(arg[i + 1]) or 1 end
    if arg[i] == "--only" then only = arg[i + 1] end
end
local function size(n) return math.max(1, math.floor(n * scale)) end

-- The game's side: files in memory (counting what is written), a fixed clock and a world ----------------
local S = dofile("tests/core/support.lua")
local game = S.game()
local written, opened = 0, 0
local gameWriter = getFileWriter
function getFileWriter(path, ...)
    local writer = gameWriter(path, ...)
    if not writer then return writer end
    opened = opened + 1
    return { write = function(self, s) written = written + #s return writer.write(self, s) end, close = function(self) return writer.close(self) end }
end
game.now = 1700000000000
function isClient() return false end
function getServerOptions() return { getOptionByName = function(_, name) return name == "ResetID" and { getValue = function() return "7" end } or nil end } end
local modData = {}
ModData = { getOrCreate = function(tag) modData[tag] = modData[tag] or {} return modData[tag] end }
function getTimestamp() return 1700000000 end
function ZombRand(n) return math.random(n) - 1 end
function getWorld() return { getGameMode = function() return "Sandbox" end, getWorld = function() return "Bench" end } end
function getGameTime() return { getWorldAgeHours = function() return 100 end } end

local out = io.write
-- The module writes its warnings to the console (here: the stand-in items have no tags); the report is written with io.write.
print = function() end
pcall(function() require("SecondNature/Core/Runtime/Log").module("map"):setLevel("off") end)
local real = {}
-- (The container memory and the building index are the core's now, World/Memory and World/Buildings; a checkout from before
-- that has them in Map, which is why the module is looked for in both places.)
local paths = { World = "SecondNature/Core/World/Buildings", Memory = "SecondNature/Core/World/Memory" }
for _, name in ipairs({ "Items", "World", "Loot", "Roads", "Search", "Memory", "Files", "Places" }) do
    local ok, module = false, nil
    if paths[name] then ok, module = pcall(require, paths[name]) end
    if not ok then ok, module = pcall(require, "SecondNature/Map/" .. name) end
    real[name] = ok and module or nil
end

local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function item(name, full) return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return "Tool" end,
    getObsolete = function() return false end, isHidden = function() return false end } end
local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
local function building(x, y, names)
    local rooms = {}
    for _, n in ipairs(names) do rooms[#rooms + 1] = room(n) end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
local KINDS = { "bedroom", "kitchen", "bathroom", "livingroom", "toolstore", "storage", "office", "grocery", "pharmacy", "gunstore" }

-- The jobs. `setup()` makes what the job needs and is not measured; it returns `step` (called until it
-- returns true) or `work` (called once).
local jobs = {}
local function job(name, setup) jobs[#jobs + 1] = { name = name, setup = setup } end

local function itemRows(n)
    math.randomseed(5)
    local rows = {}
    for i = 1, n do
        local word = {}
        for k = 1, 4 do word[k] = string.char(96 + math.random(26)) end
        rows[i] = item("Thing " .. table.concat(word) .. i, "Base.Thing" .. i)
    end
    return rows
end
local function buildIndex(items, buildings)
    local rows = itemRows(items)
    local step = real.Items.builder(list(rows))
    while not step() do end
    local houses = {}
    for i = 1, buildings do houses[i] = building((i % 100) * 40, math.floor(i / 100) * 40, { KINDS[i % #KINDS + 1], KINDS[(i * 3) % #KINDS + 1], KINDS[(i * 7) % #KINDS + 1] }) end
    step = real.World.builder(list(houses))
    while not step() do end
    local suburbs = {}
    for r = 1, size(200) do
        local entries = {}
        for k = 1, 25 do entries[#entries + 1] = "Thing" .. ((r * 31 + k * 17) % items + 1) entries[#entries + 1] = k end
        suburbs["kind" .. r] = { shelves = { rolls = 1, items = entries }, counter = { rolls = 2, items = entries } }
    end
    local build = real.Loot.builder({ suburbs = suburbs, modifier = function() return 1 end })
    while not build() do end
    real.Memory.reset() real.Places.list, real.Places.routes = {}, {}
end

job("index.items", function() local rows = itemRows(size(5000)) return { step = real.Items.builder(list(rows)) } end)
job("index.world", function()
    local houses = {}
    for i = 1, size(2000) do houses[i] = building((i % 100) * 40, math.floor(i / 100) * 40, { KINDS[i % #KINDS + 1], KINDS[(i * 3) % #KINDS + 1], KINDS[(i * 7) % #KINDS + 1] }) end
    return { step = real.World.builder(list(houses)) }
end)
job("index.loot", function()
    local n = size(5000)
    local step = real.Items.builder(list(itemRows(n)))
    while not step() do end
    local suburbs = {}
    for r = 1, size(200) do
        local entries = {}
        for k = 1, 25 do entries[#entries + 1] = "Thing" .. ((r * 31 + k * 17) % n + 1) entries[#entries + 1] = k end
        suburbs["kind" .. r] = { shelves = { rolls = 1, items = entries }, counter = { rolls = 2, items = entries } }
    end
    return { step = real.Loot.builder({ suburbs = suburbs, modifier = function() return 1 end }) }
end)
for _, text in ipairs({ "thing", "thing a", "kind:item cat:tool zq" }) do
    job("search '" .. text .. "'", function()
        buildIndex(size(5000), size(2000))
        local made = real.Search.job(text, 0, 0, 60, { now = 10 })
        return { step = made.step }
    end)
end
job("route.leg 24x24", function()
    local raw, k = {}, 24
    for i = 0, k - 1 do
        raw[#raw + 1] = { name = "H" .. i, width = 6, pts = { 0, i * 100, (k - 1) * 100, i * 100 } }
        raw[#raw + 1] = { name = "V" .. i, width = 6, pts = { i * 100, 0, i * 100, (k - 1) * 100 } }
    end
    real.Roads.build(raw)
    local step = real.Roads.routeJob(0, 0, (k - 1) * 100, (k - 1) * 100, { objective = "fast" })
    return { step = step }
end)

local words = {}
for i = 1, 400 do words[i] = "Item" .. i end
local function container(i)
    local c, k = math.floor(i / 25), i % 25
    local items = {}
    for n = 1, 12 do items["Base." .. words[(i * 7 + n * 13) % #words + 1]] = (i + n) % 9 + 1 end
    return { key = "k" .. i, x = (c % 40) * 300 + k * 10, y = math.floor(c / 40) * 300 + 5, z = 0, type = "crate", building = "b" .. math.floor(i / 6), room = "kitchen", rid = "r" .. i,
        items = items, count = 40, at = i / 3, looted = false }
end
local function remembered(n)
    game.files, modData = {}, {}
    real.Memory.reset()
    for i = 0, n - 1 do real.Memory.observe(container(i), true) end
end
job("memory.save", function()
    remembered(size(2000))
    return { work = function() real.Memory.save() end }
end)
job("memory.load", function()
    remembered(size(2000))
    real.Memory.save()
    real.Memory.reset()
    return { work = function() real.Memory.load() end }
end)
local function rows(n)
    local made = {}
    for i = 1, n do made[i] = { name = "Row " .. i, x = i * 3, y = i * 5, z = 0, note = "a note for row " .. i, tags = { "a", "b" } } end
    return made
end
job("store.write", function()
    game.files = {}
    local made = rows(size(2000))
    return { work = function() assert(real.Files.save("bench", made)) end }
end)
job("store.read", function()
    game.files = {}
    assert(real.Files.save("bench", rows(size(2000))))
    return { work = function() assert(#real.Files.load("bench") > 0) end }
end)

-- Measuring ------------------------------------------------------------------------------------------
local function run(j, hooked)
    local prepared = j.setup()
    collectgarbage("collect") collectgarbage("collect")
    collectgarbage("stop")
    written, opened = 0, 0
    local count, busiest = 0, 0
    if hooked then debug.sethook(function() count = count + 1 end, "", 1) end
    local before, clock = collectgarbage("count"), os.clock()
    if prepared.step then
        local steps = 0
        while true do
            local from = count
            local done = prepared.step()
            if count - from > busiest then busiest = count - from end
            steps = steps + 1
            if done then break end
            if steps > 1000000 then error("a job that does not end") end
        end
    else
        prepared.work()
    end
    local spent, after = os.clock() - clock, collectgarbage("count")
    debug.sethook()
    collectgarbage("restart")
    return { instructions = count, alloc = math.floor((after - before) * 1024), disk = written, files = opened, busiest = busiest, ms = spent * 1000 }
end

out("job\tinstructions\talloc_bytes\tdisk_bytes\tdisk_files\tbusiest_step\tms\n")
for _, j in ipairs(jobs) do
    if not only or j.name == only then
        local ok, hooked = pcall(run, j, true)
        if not ok then
            out(j.name .. "\tn/a\t" .. tostring(hooked):gsub("[\t\n]", " "):sub(1, 120) .. "\n")
        else
            local _, plain = pcall(run, j, false)
            out(string.format("%s\t%d\t%d\t%d\t%d\t%d\t%.1f\n", j.name, hooked.instructions, hooked.alloc, hooked.disk, hooked.files, hooked.busiest, type(plain) == "table" and plain.ms or 0))
        end
    end
end
