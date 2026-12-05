-- SYS-01: adapter seams preserve the restock rules and the searcher's lazy reads.
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
-- Game pulls in the windows' modules, which ask the game for its ISUI classes: the core's doubles stand in for them.
T.S.load("core/ui/doubles.lua")
T.quietLog()
local Game = require "SecondNature/Map/Game"
local Restock = require "SecondNature/Map/Restock"
local Search = require "SecondNature/Map/Search"
local Items = require "SecondNature/Map/Items"
local Options = require "SecondNature/Map/Options"
local Recipes = require "SecondNature/Map/Recipes"

local values, server, client, sandboxReads = {}, nil, false, 0
getSandboxOptions = function()
    sandboxReads = sandboxReads + 1
    return { getOptionByName = function(_, name)
        if values[name] == nil then return nil end
        return { getValue = function() return values[name] end }
    end }
end
getServerOptions = function() return { getOptionByName = function()
    if server == nil then return nil end
    return { getValue = function() return server end }
end } end
isClient = function() return client end
getCore = function() return { getVersion = function() return "42.22.2 3d39148846" end } end

test("restock rules preserve missing, disabled and unverified states through Game", function()
    values = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5,
        SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = false }
    Restock.verdict = nil
    sandboxReads = 0
    local rules = Restock.rules()
    eq(sandboxReads, 1) eq(rules.interval, 168) eq(rules.maxItems, 5)
    eq(rules.construction, false) eq(rules.safehouse, false) eq(rules.unverified, nil)
    eq(Restock.check().state, "verified")
    client = true
    eq(Restock.safehouseRule(), nil)
    eq(Restock.check().state, "unverified")
    eq(Restock.rules().unverified, true)
    server = false
    eq(Restock.safehouseRule(), false)
    server = true
    eq(Restock.safehouseRule(), true)
    eq(Restock.check().state, "verified")
    values.HoursForLootRespawn = 0
    values.MaxItemsForLootRespawn = nil
    values.SeenHoursPreventLootRespawn = nil
    rules = Restock.rules()
    eq(rules.interval, 0) eq(rules.maxItems, nil) eq(rules.seenHours, 0)
end)

test("restock place preserves unreadable, absent zones and half-open safehouse bounds", function()
    getWorld = function() return nil end
    eq(Restock.place(4, 5), nil)
    getWorld = function() return { getMetaGrid = function() return { getZoneAt = function() error("unreadable") end } end } end
    eq(Restock.place(4, 5), nil)
    local zone = nil
    getWorld = function() return { getMetaGrid = function() return { getZoneAt = function(_, x, y, z)
        eq(x, 4) eq(y, 5) eq(z, 0) return zone
    end } end } end
    eq(Restock.place(4.9, 5.9).zone, nil)
    zone = { getType = function() return "TownZone" end, haveCons = function() return false end }
    local right = 5
    SafeHouse = { getSafehouseList = function() return T.list({ {
        getX = function() return 4 end, getX2 = function() return right end,
        getY = function() return 5 end, getY2 = function() return 6 end,
    } }) end }
    local place = Restock.place(4.9, 5.9)
    eq(place.zone, "TownZone") eq(place.built, false) eq(place.safehouse, true)
    right = 4
    eq(Restock.place(4, 5).safehouse, false)
    client = false
    SafeHouse = nil
    eq(Restock.place(4, 5).safehouse, false)
end)

test("Options reveal permission follows the same server sandbox rule through Game", function()
    local allowed
    for _, row in ipairs(Options.schema) do if row.id == "unexplored" then allowed = row.allowed end end
    client = false
    eq(allowed(), true)
    client = true
    values["Map.MapAllKnown"] = nil
    local ok, why = allowed()
    eq(ok, false) eq(why, "server")
    values["Map.MapAllKnown"] = false
    eq(allowed(), false)
    values["Map.MapAllKnown"] = true
    eq(allowed(), true)
end)

test("recipe resource classification compares the engine's actual enum values", function()
    ResourceType = { Item = {}, Fluid = {}, Energy = {} }
    eq(Recipes.env.resourceKind(ResourceType.Item), "item")
    eq(Recipes.env.resourceKind(ResourceType.Fluid), "fluid")
    eq(Recipes.env.resourceKind(ResourceType.Energy), nil)
end)

test("search weight is read lazily, cached and stays unknown on failed or nonnumeric reads", function()
    local count, answer = 0, 2.5
    local script = T.item("Hammer", "Base.Hammer", "Tool")
    script.getTags = function() return { toArray = function() return {} end } end
    script.getActualWeight = function()
        count = count + 1
        if answer == "error" then error("unreadable weight") end
        return answer
    end
    local function index()
        local step = Items.builder(T.list({ script }))
        while not step() do end
    end
    index()
    eq(#Search.run("kind:item hammer", 0, 0, 10), 1) eq(count, 0)
    eq(#Search.run("kind:item weight<3", 0, 0, 10), 1) eq(count, 1)
    eq(#Search.run("kind:item weight>3", 0, 0, 10), 0) eq(count, 1)
    for _, value in ipairs({ "error", "not a number" }) do
        answer = value
        index()
        local rows, _, _, job = Search.run("kind:item weight<3", 0, 0, 10)
        eq(#rows, 0) eq(job.unknown, 1)
        Search.run("kind:item weight<3", 0, 0, 10)
    end
    eq(count, 3, "one read per index group, even when unreadable")
end)

T.finish()
