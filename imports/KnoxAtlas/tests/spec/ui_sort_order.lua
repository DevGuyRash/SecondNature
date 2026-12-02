-- The order of the UI's lists that grow with play: tags and folders in the + Filter menu, the kinds in a container's summary,
-- reminders in What I remember, and what a building could hold. The game's table.sort is a quicksort on the first element,
-- quadratic on a list already in order, so these go through Util.sort; the order shown must be the one the request states.
-- Expected orders are worked out by hand, or by an insertion sort written here from the stated order, never by the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] ui_sort_order
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Util = require "KnoxAtlas/Util"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Memory = require "KnoxAtlas/Memory"
local Loot = require "KnoxAtlas/Loot"
local Work = require "KnoxAtlas/Work"
local Query = require "KnoxAtlas/Query"
local Journal = require "KnoxAtlas/Journal"
T.quietLog()

local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installFonts()
T.loadKeepingEnv("KnoxAtlas/Game")

-- A stable insertion sort: the independent answer for a list and the order the request states.
local function insertion(input, less)
    local out = {}
    for i, value in ipairs(input) do
        local j = i
        while j > 1 and less(value, out[j - 1]) do out[j] = out[j - 1] j = j - 1 end
        out[j] = value
    end
    return out
end
-- Runs fn with table.sort counted: none of these lists may go through it.
local function noTableSort(fn)
    local real, calls = table.sort, 0
    table.sort = function(...) calls = calls + 1 return real(...) end
    local ok, why = pcall(fn)
    table.sort = real
    if not ok then error(why, 0) end
    return calls
end
local function find(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
local function labels(rows, skip)
    local out = {}
    for _, r in ipairs(rows) do if not (skip and skip[r.id]) then out[#out + 1] = r.label end end
    return out
end

test("+ Filter: tags in byte order, folders by name ignoring case with ties in the order first saved, and a long list already in order", function()
    local FilterMenu = T.loadKeepingEnv("KnoxAtlas/ui/FilterMenu")
    -- By hand: tags "saw", "Axe", "barn", "axe" (and "saw" again) in byte order, capitals first: Axe, axe, barn, saw.
    -- Folders "beta", "Alpha", "alpha", "Gamma" by lower case: alpha (Alpha, saved first), alpha (alpha), beta, gamma.
    Places.list = {
        { name = "1", tags = { "saw", "Axe" }, folder = "beta" },
        { name = "2", tags = { "barn" }, folder = "Alpha" },
        { name = "3", tags = { "axe", "saw" }, folder = "alpha" },
        { name = "4", folder = "Gamma" },
    }
    local rows = FilterMenu.add(Query.parse("x"), { facets = {}, none = {}, labels = {} }, function() end)
    local tags, folders
    eq(noTableSort(function() tags = find(rows, "tag").children() folders = find(rows, "folder").children() end), 0)
    eq(table.concat(labels(tags), ","), "Axe,axe,barn,saw")
    eq(table.concat(labels(folders), ","), "Alpha,alpha,beta,Gamma")
    -- 600 tags, saved in order (the case the first-element quicksort takes n squared steps on), then 300 more in reverse.
    local list, want = {}, {}
    for i = 1, 600 do list[#list + 1] = { name = "p" .. i, tags = { string.format("t%04d", i) } } end
    for i = 900, 601, -1 do list[#list + 1] = { name = "p" .. i, tags = { string.format("t%04d", i) } } end
    for i = 1, 900 do want[i] = string.format("t%04d", i) end
    Places.list = list
    eq(noTableSort(function() tags = find(rows, "tag").children() end), 0)
    eq(#tags, 900)
    for i = 1, 900 do eq(tags[i].label, want[i], "tag " .. i) end
    -- A facet's values (the mods results came from): the table's keys in byte order, the typed row last.
    local mods, input = {}, {}
    for i = 1, 400 do local m = "mod" .. ((i * 7919) % 400) mods[m] = 1 input[#input + 1] = m end
    want = insertion(input, function(a, b) return a < b end)
    local job = { facets = { mod = mods }, none = {}, labels = {} }
    local modRows
    eq(noTableSort(function() modRows = find(FilterMenu.add(Query.parse("x"), job, function() end), "mod").children() end), 0)
    eq(#modRows, 401)
    for i = 1, 400 do eq(modRows[i].label, want[i], "mod " .. i) end
    eq(modRows[401].id, "modTyped")
    Places.list = {}
end)

test("a container's summary: the most plentiful first, then by name, then by item ID", function()
    local Actions = T.loadKeepingEnv("KnoxAtlas/ui/Actions")
    local names = { ["Base.Nails"] = "Nails", ["Base.Axe"] = "Axe", ["Mod.Axe"] = "Axe", ["Base.Saw"] = "Saw", ["Base.Pipe"] = "Pipe" }
    local savedName = Items.name
    Items.name = function(id) return names[id] or id end
    local ok, why = pcall(function()
        -- By hand: 5 Nails and 5 Saws (by name, Nails first), then 2 Pipes, then the two Axes by ID (Base before Mod).
        local lines, rows = Actions.contentLines({ ["Base.Axe"] = 1, ["Mod.Axe"] = 1, ["Base.Saw"] = 5, ["Base.Nails"] = 5, ["Base.Pipe"] = 2 }, 12)
        eq(table.concat(lines, ","), "Nails x5,Saw x5,Pipe x2,Axe,Axe")
        eq(rows[4].item, "Base.Axe") eq(rows[5].item, "Mod.Axe")
        -- 500 kinds, many with the same count and name.
        local items, input = {}, {}
        for i = 1, 500 do
            local id = string.format("Base.K%03d", i)
            local n = (i * 37) % 9 + 1
            names[id] = "Kind" .. (i % 23)
            items[id] = n
            input[#input + 1] = { item = id, name = names[id], n = n }
        end
        local want = insertion(input, function(a, b)
            if a.n ~= b.n then return a.n > b.n end
            if a.name ~= b.name then return a.name < b.name end
            return a.item < b.item
        end)
        local got
        eq(noTableSort(function() lines, got = Actions.contentLines(items, 12) end), 0)
        eq(#got, 500)
        for i = 1, 500 do eq(got[i].item, want[i].item, "row " .. i) end
        eq(#lines, 13) eq(lines[13], "UI_KnoxAtlas_andMore")
    end)
    Items.name = savedName
    if not ok then error(why, 0) end
end)

test("What I remember: reminders due first, those due at the same hour in the order they were set", function()
    -- The game's panel classes, as far as loading the dock asks them (the view itself draws nothing).
    local saved = { getGameTime = getGameTime, isClient = isClient, getTexture = getTexture, ISPanel = ISPanel, ISPanelJoypad = ISPanelJoypad,
        button = package.preload["ISUI/ISButton"], panel = package.preload["ISUI/ISPanel"], joypad = package.preload["ISUI/ISPanelJoypad"] }
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
    ISPanel = ISPanelJoypad
    getGameTime = function() return { getWorldAgeHours = function() return now end } end
    isClient = function() return true end
    getTexture = function() return {} end
    local ok, why = pcall(function()
        local Dock = T.loadKeepingEnv("KnoxAtlas/ui/Dock")
        local function shown()
            local out = {}
            for _, r in ipairs(Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 0, entered = 0, searched = 0 } }).rows) do
                if r.icon == "map_exclamation" then out[#out + 1] = r.title end
            end
            return out
        end
        -- By hand: due 10 (A, then D, as set), then due 50 (B, then C).
        Journal.reminders = { { name = "B", due = 50, x = 0, y = 0 }, { name = "A", due = 10, x = 0, y = 0 }, { name = "C", due = 50, x = 0, y = 0 }, { name = "D", due = 10, x = 0, y = 0 } }
        local got
        eq(noTableSort(function() got = shown() end), 0)
        eq(table.concat(got, ","), "A,D,B,C")
        eq(Journal.reminders[1].name, "B", "the journal's own list is left as it was")
        -- As many as the journal keeps, set in order of when they are due, a few at each hour.
        local input = {}
        for i = 1, Journal.REMINDERS do input[i] = { name = "r" .. i, due = math.floor(i / 4), x = 0, y = 0 } end
        Journal.reminders = input
        local want = insertion(input, function(a, b) return a.due < b.due end)
        got = shown()
        eq(#got, Journal.REMINDERS)
        for i = 1, #want do eq(got[i], want[i].name, "reminder " .. i) end
    end)
    Journal.reminders = {}
    getGameTime, isClient, getTexture, ISPanel, ISPanelJoypad = saved.getGameTime, saved.isClient, saved.getTexture, saved.ISPanel, saved.ISPanelJoypad
    package.preload["ISUI/ISButton"], package.preload["ISUI/ISPanel"], package.preload["ISUI/ISPanelJoypad"] = saved.button, saved.panel, saved.joypad
    if not ok then error(why, 0) end
end)

test("a building's view: what it could hold, the most likely first and ties by item ID, put in order a bounded step at a time", function()
    -- Seven rooms of a kind each, a shelf of 40 kinds in each (the view takes 40 a room) and one roll: a weight of w in 100 is a
    -- chance of w/100 (the game's roll), so the order is the weights' from the most, and kinds of the same weight by their full ID.
    local scripts, suburbs, rooms, input = {}, {}, {}, {}
    for r = 1, 7 do
        local entries = {}
        for k = 1, 40 do
            local i = (r - 1) * 40 + k
            local short = string.format("K%03d", (i * 101) % 280)
            local w = (i * 13) % 17 + 1
            scripts[#scripts + 1] = T.item("Kind " .. short, "Base." .. short, "Tool")
            entries[#entries + 1] = short entries[#entries + 1] = w
            input[#input + 1] = { item = "Base." .. short, w = w }
        end
        rooms[r] = "room" .. r
        suburbs[rooms[r]] = { shelves = { rolls = 1, items = entries } }
    end
    local want = insertion(input, function(a, b) if a.w ~= b.w then return a.w > b.w end return a.item < b.item end)
    local step = Items.builder(T.list(scripts))
    while not step() do end
    step = World.builder(T.list({ T.building(50, 0, unpack(rooms)) }))
    while not step() do end
    T.build({ suburbs = suburbs })
    Memory.reset() Loot.rule = nil
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getText = getText or function(k) return k end
    local Select = T.loadKeepingEnv("KnoxAtlas/ui/Select")
    local Targets = require "KnoxAtlas/ui/Targets"
    local clock, player, visited, sortJob = getTimestampMs, getSpecificPlayer, WorldMapVisited, Util.sortJob
    local t = 0
    getSpecificPlayer = function() return nil end
    WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
    getTimestampMs = function() t = t + 1 return t end
    -- Each step of the sort is counted, with the moves it made.
    local steps, most = 0, 0
    Util.sortJob = function(list, less)
        local inner = sortJob(list, less)
        return function(units, over)
            local finished, used = inner(units, over)
            steps, most = steps + 1, math.max(most, used)
            return finished, used
        end
    end
    local ok, why = pcall(function()
        local calls = noTableSort(function()
            Select.target(Targets.building(World.buildings[1]))
            for _ = 1, 2000 do Work.tick(3, 3) if Select.current.ready then break end end
        end)
        eq(calls, 0)
        eq(Select.current.ready, true)
        local contents = Select.current.contents
        eq(#contents, 280)
        for i = 1, 280 do
            eq(contents[i].item, want[i].item, "row " .. i)
            T.near(contents[i].chance, want[i].w / 100, 1e-9, "chance of row " .. i)
        end
        assert(steps > 1, "the sort ran over more than one step")
        assert(most <= Util.SORT_STEP, "a step moved " .. most)
        Select.clear()
    end)
    Util.sortJob, getTimestampMs, getSpecificPlayer, WorldMapVisited = sortJob, clock, player, visited
    if not ok then error(why, 0) end
end)

T.finish()
