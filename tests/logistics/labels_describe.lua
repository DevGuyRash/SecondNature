-- Labels (the grammar of a container's label list) and Describe (plain-language names for menus, windows and the log),
-- including the request line the log carries. Expected values are worked out by hand from the grammar.
if package and package.path and package.path ~= "" then
    package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
end

local Labels = require "SecondNature/Logistics/Labels"
local Describe = require "SecondNature/Logistics/Describe"

local passed = 0
local function test(name, run)
    run()
    passed = passed + 1
    print("PASS " .. name)
end
local function eq(actual, expected) assert(actual == expected, "expected " .. tostring(expected) .. ", got " .. tostring(actual)) end

test("labels are exact items, kinds, custom or native categories, or the rest", function()
    eq(Labels.ofType("Base.Nails"), "type:Base.Nails")
    eq(Labels.ofItem(12, "Base.Nails"), "item:12:Base.Nails")
    eq(Labels.typeOf("type:Base.Nails"), "Base.Nails")
    eq(Labels.typeOf("type:"), nil)
    local id, fullType = Labels.itemOf("item:-3:Base.Axe")
    eq(id, "-3"); eq(fullType, "Base.Axe")
    eq(Labels.itemOf("item:x:Base.Axe"), nil)
    assert(Labels.direct(Labels.REST) and Labels.direct("type:Base.Axe") and not Labels.direct("native:Tool"))
    eq(Labels.closeness("item:1:Base.Axe"), 1); eq(Labels.closeness("type:Base.Axe"), 2)
    eq(Labels.closeness("custom:1"), 3); eq(Labels.closeness("native:Tool"), 4); eq(Labels.closeness(Labels.REST), 5)
end)

test("a label list is split for a picker and edited without aliasing", function()
    local selection, rest = Labels.split({ "native:Tool", "type:Base.Axe", Labels.REST, "custom:2" })
    eq(rest, true); eq(#selection.ids, 2); eq(selection.types[1], "Base.Axe")
    local list = { "a", "b" }
    local without = Labels.without(list, "a")
    eq(#without, 1); eq(#list, 2)
    assert(Labels.has(list, "b") and not Labels.has(list, "c"))
end)

test("categories are named in plain words", function()
    eq(Describe.category("custom:1", { name = "Camp" }), "Camp")
    eq(Describe.category(Labels.REST), "Anything else")
    eq(Describe.category("native:Tool"), "Tool")
    eq(Describe.labels({ "a1", "a2", "a3" }, function(id) return { name = id } end), "a1, a2 +1")
    eq(Describe.what({ all = true }), "everything")
    eq(Describe.what({ ids = {}, types = {} }), "nothing yet")
    eq(Describe.what({ ids = { "native:Tool" }, types = { "Base.Axe", "Base.Saw" } }), "Tool, Base.Axe +1")
end)

test("a job title reads verb first", function()
    local request = { scope = "room", filter = { all = true }, destination = { kind = "trash" } }
    eq(Describe.title(request), "Throw away everything from this room")
    request.destination.kind = "inventory"
    eq(Describe.title(request), "Take everything from this room")
    request.title = "Mine"
    eq(Describe.title(request), "Mine")
end)

test("a request is one braced log value", function()
    eq(Describe.request(nil), "{none}")
    eq(Describe.request({ scope = "room", filter = { all = true }, destination = { kind = "floor" } }), "{what=everything from=room to=floor - bags=true}")
    local text = Describe.request({ scope = "area", filter = { ids = { "native:Tool" }, types = { "Base.Axe" } },
        destination = { kind = "matching", mode = "nearby", labels = { "type:Base.Axe" } },
        area = { x1 = 1, y1 = 2, x2 = 3, y2 = 4, z = 0 }, only = { a = true, b = true } })
    eq(text, '{what="native:Tool types:Base.Axe" from=area area=1,2..3,4@0 to=matching mode=nearby labels=type:Base.Axe bags=true only=2}')
end)

print(passed .. " label and description cases passed")
