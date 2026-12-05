-- Categories: the graph of the player's own item groups (union of types and nested groups, memberships, cycle refusal)
-- and the salvage of a damaged saved list. Persistence is Core/Data's (its own suites); this is the pure module.
if package and package.path and package.path ~= "" then
    package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
end

local Categories = require "SecondNature/Logistics/Categories"
local passed, failures = 0, {}

local function equal(actual, expected, message)
    if actual ~= expected then
        error((message or "Values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function rejected(value, err)
    equal(value, nil, "Invalid input must be rejected")
    assert(type(err) == "string" and #err > 0, "A rejection must explain the failure")
end

local function same(actual, expected)
    equal(type(actual), type(expected))
    if type(expected) ~= "table" then equal(actual, expected); return end
    for key, value in pairs(expected) do same(actual[key], value) end
    for key in pairs(actual) do assert(expected[key] ~= nil, "Unexpected saved key " .. tostring(key)) end
end


local function case(name, run)
    local ok, err = pcall(run)
    if ok then
        passed = passed + 1
        print("PASS " .. name)
    else
        failures[#failures + 1] = name .. ": " .. tostring(err)
        print("FAIL " .. failures[#failures])
    end
end

local function item(fullType, categoryId, labels)
    return { fullType = fullType, categoryId = categoryId, labels = labels or {} }
end

case("Every native category remains selectable without a whitelist", function()
    local graph = assert(Categories.new({}))
    equal(graph:matches("native:Modded_AlienParts", item("Space.Capacitor", "native:Modded_AlienParts")), true)
    equal(graph:matches("native:WaterContainer", item("Base.Bottle", "native:WaterContainer")), true)
    equal(graph:matches("native:Food", item("Base.Bottle", "native:WaterContainer")), false)
end)

case("Custom categories unite their types and nested native or custom categories", function()
    local graph = assert(Categories.new({
        { id = "custom:packing", name = "Packing", types = { "Base.Nails" }, includes = { "native:WaterContainer" } },
        { id = "custom:tools", name = "Tools", includes = { "native:Tool" } },
        { id = "custom:supplies", name = "Supplies", types = { "Base.Bandage" }, includes = { "custom:packing", "custom:tools" } },
    }))
    equal(graph:matches("custom:supplies", item("Base.Nails", "native:Material")), true)
    equal(graph:matches("custom:supplies", item("Base.Bottle", "native:WaterContainer")), true)
    equal(graph:matches("custom:supplies", item("Base.Saw", "native:Tool")), true)
    equal(graph:matches("custom:supplies", item("Base.Bandage", "native:FirstAid")), true)
    equal(graph:matches("custom:supplies", item("Base.Apple", "native:Food")), false)
end)

case("An instance can have multiple memberships without relabeling its item type", function()
    local graph = assert(Categories.new({
        { id = "custom:camp", name = "Camp" },
        { id = "custom:trip", name = "Trip", includes = { "custom:camp" } },
    }))
    local marked = item("Base.Rope", "native:Material", { "custom:camp", "native:Tool" })
    equal(graph:matches("custom:camp", marked), true)
    equal(graph:matches("custom:trip", marked), true)
    equal(graph:matches("native:Tool", marked), true)
    equal(graph:matches("native:Material", marked), true)
    equal(graph:matches("custom:camp", item("Base.Rope", "native:Material")), false)
end)

case("An item type is selected across categories and the checklist uses union", function()
    local graph = assert(Categories.new({}))
    local filter = { types = { "Base.Rope" }, ids = { "native:Food", "native:FirstAid" } }
    equal(graph:matchesFilter(filter, item("Base.Rope", "native:Material")), true)
    equal(graph:matchesFilter(filter, item("Base.Apple", "native:Food")), true)
    equal(graph:matchesFilter(filter, item("Base.Bandage", "native:FirstAid")), true)
    equal(graph:matchesFilter(filter, item("Base.Nails", "native:Material")), false)
    equal(graph:matchesFilter({}, item("Base.Apple", "native:Food")), false)
    equal(graph:matchesFilter({ all = true }, item("Base.Nails", "native:Material")), true)
end)

case("Empty custom categories select nothing", function()
    local graph = assert(Categories.new({ { id = "custom:empty", name = "Empty" } }))
    equal(graph:matches("custom:empty", item("Base.Apple", "native:Food")), false)
end)

case("Shared custom memberships follow current item labels and keep definition order", function()
    local graph = assert(Categories.new({
        { id = "custom:both", name = "Both", includes = { "custom:left", "custom:right" } },
        { id = "custom:right", name = "Right", includes = { "custom:base" } },
        { id = "custom:base", name = "Base", types = { "Mod.Direct" }, includes = { "native:Marked" } },
        { id = "custom:left", name = "Left", includes = { "custom:base" } },
    }))
    local descriptor = item("Mod.Other", "native:Other", { "native:Marked" })
    local all = { "custom:both", "custom:right", "custom:base", "custom:left" }
    same(graph:customMatches(descriptor), all)
    descriptor.labels[1] = "custom:left"
    same(graph:customMatches(descriptor), { "custom:both", "custom:left" })
    descriptor.labels[1] = nil
    same(graph:customMatches(descriptor), {})
    descriptor.fullType = "Mod.Direct"
    same(graph:customMatches(descriptor), all)
end)

case("Category definitions cannot be changed by mutating returned editor data", function()
    local definitions = { { id = "custom:keep", name = "Keep", types = { "Base.Nails" } } }
    local graph = assert(Categories.new(definitions))
    definitions[1].types[1] = "Base.Apple"
    local editor = graph:list()
    editor[1].name = "Changed"
    editor[1].types[1] = "Base.Apple"
    equal(graph:list()[1].name, "Keep")
    equal(graph:matches("custom:keep", item("Base.Nails", "native:Material")), true)
    equal(graph:matches("custom:keep", item("Base.Apple", "native:Food")), false)
end)

case("Custom category cycles are refused", function()
    rejected(Categories.new({ { id = "custom:self", name = "Self", includes = { "custom:self" } } }))
    rejected(Categories.new({
        { id = "custom:a", name = "A", includes = { "custom:b" } },
        { id = "custom:b", name = "B", includes = { "custom:c" } },
        { id = "custom:c", name = "C", includes = { "custom:a" } },
    }))
end)

case("Missing custom references are refused while arbitrary native categories remain valid", function()
    rejected(Categories.new({ { id = "custom:trip", name = "Trip", includes = { "custom:missing" } } }))
    local graph = assert(Categories.new({ { id = "custom:trip", name = "Trip", includes = { "native:NewModCategory" } } }))
    equal(graph:matches("custom:trip", item("Mod.NewItem", "native:NewModCategory")), true)
end)

case("Duplicate IDs or category members are refused", function()
    rejected(Categories.new({ { id = "custom:a", name = "A" }, { id = "custom:a", name = "Other A" } }))
    rejected(Categories.new({ { id = "custom:a", name = "A", types = { "Base.Nails", "Base.Nails" } } }))
    rejected(Categories.new({ { id = "custom:a", name = "A", includes = { "native:Food", "native:Food" } } }))
end)

case("Malformed category arrays and incomplete editor values are refused", function()
    rejected(Categories.new({ [2] = { id = "custom:a", name = "A" } }))
    rejected(Categories.new({ { id = "custom:a", name = "A", types = { [2] = "Base.Nails" } } }))
    rejected(Categories.new({ { id = "custom:a", name = "A", includes = false } }))
    rejected(Categories.new({ { id = "native:a", name = "A" } }))
    rejected(Categories.new({ { id = "custom:a", name = " " } }))
end)

case("Long nested categories retain union membership", function()
    local definitions = { { id = "custom:1", name = "1", types = { "Base.Nails" } } }
    for index = 2, 1200 do
        definitions[index] = { id = "custom:" .. index, name = tostring(index), includes = { "custom:" .. (index - 1) } }
    end
    local graph = assert(Categories.new(definitions))
    equal(graph:matches("custom:1200", item("Base.Nails", "native:Material")), true)
    equal(graph:matches("custom:1200", item("Base.Apple", "native:Food")), false)
end)

case("Salvage keeps every usable category and says what was lost", function()
    local graph, notes = Categories.salvage({
        { id = "custom:good", name = "Good", types = { "Base.Nails" }, includes = { "native:Food" } },
        { id = "custom:gone", name = "Uses a missing one", types = { "Base.Rope" }, includes = { "custom:missing" } },
        { id = "custom:a", name = "A", types = { "Base.Axe", "Base.Axe", 4 }, includes = { "custom:b" } },
        { id = "custom:b", name = "B", types = { "Base.Bow" }, includes = { "custom:a" } },
        { id = "custom:good", name = "Second copy" },
        { id = "native:bad", name = "Wrong kind" },
        "not a category",
        { id = "custom:unnamed", name = " ", types = { "Base.Cup" } },
    })
    equal(#graph:list(), 5)
    equal(graph:matches("custom:good", item("Base.Apple", "native:Food")), true)
    equal(graph:matches("custom:gone", item("Base.Rope", "native:Material")), true)
    equal(graph:matches("custom:a", item("Base.Bow", "native:Weapon")), true, "One direction of a cycle survives")
    equal(graph:matches("custom:b", item("Base.Axe", "native:Weapon")), false)
    equal(graph:matches("custom:unnamed", item("Base.Cup", "native:Material")), true)
    -- missing include, duplicate type, non-text type, cycle, duplicate ID, wrong ID, not a table, no name
    equal(#notes, 8)
    local clean, none = Categories.salvage({ { id = "custom:good", name = "Good" } })
    equal(#clean:list(), 1)
    equal(#none, 0)
    local empty, lost = Categories.salvage("damaged")
    equal(#empty:list(), 0)
    equal(#lost, 1)
end)

case("Salvage follows long chains without recursion", function()
    local definitions = { { id = "custom:1", name = "1", types = { "Base.Nails" } } }
    for index = 2, 1200 do
        definitions[index] = { id = "custom:" .. index, name = tostring(index), includes = { "custom:" .. (index - 1) } }
    end
    definitions[1].includes = { "custom:1200" }
    local graph, notes = Categories.salvage(definitions)
    equal(#graph:list(), 1200)
    equal(#notes, 1)
end)

print("Category contracts: " .. passed .. " passed, " .. #failures .. " failed")
if #failures > 0 then error(table.concat(failures, "\n"), 0) end
return passed
