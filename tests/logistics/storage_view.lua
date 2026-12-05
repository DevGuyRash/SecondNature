-- Labels on container titles, icons and tooltips, the "goes to" lines on the item card, and "show me". Windows, buttons and
-- the world's answers are doubles; Describe, Labels, the runtime's Hooks and Log and the core's Marker, Theme and Tooltip
-- sections are real. (The item card and the tooltip wrapper have their own suites in tests/core/ui.)
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local D = S.load("core/ui/doubles.lua")
next = nil -- Kahlua has none
D.font(10, 16)

local f
function getTimestampMs() return f.now end
function instanceof(object, class) return type(object) == "table" and object.class == class end
function getTextOrNull() return nil end
function getItemNameFromFullType(value) return (value:gsub("^Base%.", "")) end
function getSpecificPlayer(index) return f.players[index] end
local events = S.events({"OnRefreshInventoryWindowContainers", "OnGameStart", "OnTick", "OnPlayerDeath"})
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Hooks"
local log = Log.module("logistics")
local warnings = function() return #log:recent(1000, " W ") end
package.loaded["SecondNature/Logistics/App"] = {
    get = function(index) return f.apps[index] end, peek = function(index) return f.apps[index] end,
    category = function() end,
}
package.loaded["SecondNature/Logistics/Options"] = { get = function(key) return f.preferences[key] ~= false end }
-- The loot window's list of finds is its own suite; here it only says which containers are its own.
package.loaded["SecondNature/Logistics/Spotted"] = { owns = function(c) return c ~= nil and c.spotted == true end }
local function marker() return {
    addPlayerHomingPoint = function(_, player, x, y) f.marks[#f.marks + 1] = {player = player, x = x, y = y}; return f.marks[#f.marks] end,
    removePlayerHomingPoint = function(_, _, mark) mark.gone = true end} end
function getWorldMarkers() return f.markers end
function getPlayer() return f.players[0] end
function getNumActivePlayers() return 1 end
local Marker = S.fresh "SecondNature/Core/UI/Marker"
-- The card's own readers are not under test here (tests/core/ui/tooltip_*.lua): only that it asks the section.
package.loaded["ISUI/ISToolTipInv"] = true
ISToolTipInv = { render = function() end }
local P = "SecondNature/Core/UI/Tooltip/"
package.loaded[P .. "Stats"] = { card = function() return nil end, title = function() return "" end }
package.loaded[P .. "Catalog"] = { call = function(item, method) return item[method] end }
package.loaded[P .. "Formulas"] = {}
package.loaded[P .. "Lines"] = { active = function() return false end, read = function() return { lines = {} } end, replay = function() end }
local Sections = S.fresh(P .. "Sections")
S.fresh(P .. "Card")
S.fresh "SecondNature/Core/UI/Tooltip"
local View = S.fresh "SecondNature/Logistics/StorageView"
View.install()

local function container(kind, fields)
    local c = {kind = kind}
    for key, value in pairs(fields or {}) do c[key] = value end
    function c:getType() return self.kind end
    function c:getContainingItem() return self.item end
    function c:getParent() return self.parent end
    function c:getVehiclePart() end
    return c
end
local function fixture()
    f = {now = 100000, marks = {}, preferences = {}, labels = {}, details = {}}
    f.markers = marker()
    f.main = container("main")
    local square = {getX = function() return f.x or 0 end, getY = function() return 0 end, getZ = function() return f.z or 0 end}
    local player = {getInventory = function() return f.main end, getCurrentSquare = function() return square end,
        getPlayerNum = function() return 0 end}
    f.players = {[0] = player}
    local world = {graph = {matchesFilter = function() return f.wanted == true end}}
    function world:pass(run) return run() end
    function world:givenName(c) return f.details[c] and f.details[c].name end
    function world:owns(c) return c == f.main end
    function world:home() return f.home, f.placed, f.full end
    function world:describe() return {} end
    f.app = {player = player, world = world}
    function f.app:labels(c) return f.labels[c] or {} end
    function f.app:storageDetails(c) return f.details[c] or {} end
    function f.app:isKept() return f.kept == true end
    function f.app:isTypeKept() return false end
    function f.app:getChecklist() return {ids = {}, types = {}} end
    f.apps = {[0] = f.app}
    f.page = {player = 0, width = 600, backpacks = {}}
    Marker.reset()
end
local function icon(c, name)
    local button = {inventory = c, name = name, tooltip = name, height = 40, draws = 0}
    function button:render() self.draws = self.draws + 1 end
    function button:drawRect() self.marked = true end
    f.page.backpacks[#f.page.backpacks + 1] = button
    return button
end
local function refresh(phase) events.fire("OnRefreshInventoryWindowContainers", f.page, phase or "buttonsAdded") end
local function item(where)
    return {class = "InventoryItem", getContainer = function() return where or f.main end, getFullType = function() return "Base.Nails" end}
end
local passed = 0
local function test(name, run)
    fixture()
    local before = warnings()
    run()
    assert(warnings() == before, "a handler or wrapper failed: " .. table.concat(log:recent(5, " W "), " | "))
    passed = passed + 1
    print("PASS " .. name)
end

test("a labelled container says what belongs in it, in its title, tooltip and icon", function()
    local crate, plain = container("crate"), container("crate")
    f.labels[crate], f.details[crate] = {"type:Base.Nails", "native:Tool", "rest:"}, {name = "Workshop", order = "last"}
    local a, b, main = icon(crate, "Crate"), icon(plain, "Crate"), icon(f.main, "Inventory")
    refresh("end")
    assert(a.name == "Crate", "Only once the icons are there and before the window reads their names")
    refresh()
    assert(a.name == "Workshop: Nails, Tool +1" and b.name == "Crate" and main.name == "Inventory")
    assert(a.tooltip == "Workshop\nBelongs here: Nails, Tool, Anything else\nFilled when others are full")
    a:render(); b:render()
    assert(a.marked and not b.marked and a.draws == 1)
end)

test("an icon used again for another container loses the mark, and is wrapped once", function()
    local crate, plain = container("crate"), container("crate")
    f.labels[crate] = {"native:Tool"}
    local button = icon(crate, "Crate")
    refresh(); refresh()
    button:render()
    assert(button.draws == 1)
    button.inventory, button.name, button.marked = plain, "Crate", nil
    refresh()
    button:render()
    assert(not button.marked and button.name == "Crate")
end)

test("the window that shows a labelled bag says what belongs in it", function()
    local bag = container("bag", {item = {}})
    f.labels[bag] = {"native:Food"}
    f.page.title, f.page.inventoryPane = "Duffel", {inventory = bag}
    refresh("end")
    assert(f.page.title == "Duffel: Food")
end)

test("a bag keeps its own name, which the game compares, and a long title is cut", function()
    local bag, crate = container("bag", {item = {}}), container("crate")
    f.labels[bag], f.labels[crate] = {"native:Food"}, {"native:AVeryLongCategoryNameThatWouldRunOverTheButtons", "native:Tool"}
    local a, b = icon(bag, "Duffel"), icon(crate, "Crate")
    refresh()
    assert(a.name == "Duffel" and a.tooltip == "Duffel\nBelongs here: Food" and #b.name == 30)
end)

test("turned off, nothing is changed", function()
    local crate = container("crate")
    f.labels[crate], f.preferences.storageTitles = {"native:Tool"}, false
    local button = icon(crate, "Crate")
    refresh()
    assert(button.name == "Crate" and button.tooltip == "Crate" and not button.logisticsLabelled)
end)

test("an item's tooltip says where it goes, that it is in its place, or that its place is full", function()
    f.home = {name = "Pantry", tiles = 12, container = {}}
    assert(View.lines(item(), 0)[1].text == "Goes to Pantry (12 tiles away)")
    f.home = {name = "Pantry", tiles = 1, container = {}}
    assert(View.lines(item(), 0)[1].text == "Goes to Pantry")
    f.home, f.full = nil, {name = "Pantry"}
    assert(View.lines(item(), 0)[1].text == "Goes to Pantry, which is full")
    f.full, f.placed = nil, true
    assert(View.lines(item(), 0)[1].text == "In its place")
    f.placed, f.kept = nil, true
    local lines = View.lines(item(), 0)
    assert(#lines == 1 and lines[1].text == "Keep")
    f.kept, f.wanted = nil, true
    assert(#View.lines(item(), 0) == 0 and View.lines(item(container("crate")), 0)[1].text == "On your loot list")
    f.preferences.storageTips, f.kept = false, true
    assert(#View.lines(item(), 0) == 0)
end)

test("each player's tooltip answers from their own storage", function()
    f.home = {name = "Pantry", tiles = 1, container = {}}
    local one = item()
    assert(#View.lines(one, 0) == 1)
    assert(#View.lines(one, 1) == 0, "A player without a session has no storage")
end)

test("the item card gets the lines as a section after its own, and only while the option is on", function()
    f.home = {name = "Pantry", tiles = 12, container = {}}
    f.kept = true
    local read = Sections.read(item(), f.players[0], {})
    -- "below": on the card when it is drawn, and in a card of its own after the game's tooltip when the item card is off, as
    -- the former tooltip lines were drawn under the game's tooltip (Core/UI/Tooltip/Sections).
    assert(#read.below == 1 and #read.card == 0 and #read.replace == 0, "A section meant to go below the game's tooltip")
    local rows = read.below[1].rows
    assert(#rows == 2 and rows[1].text == "Goes to Pantry (12 tiles away)" and rows[2].text == "Keep")
    assert(rows[1].valueTone == "accent" and rows[2].valueTone == "info", "In the tone of the line")
    f.preferences.storageTips = false
    Sections.forget()
    assert(#Sections.read(item(), f.players[0], {}).below == 0)
end)

test("a switched-off module's lines are not asked for", function()
    f.home = {name = "Pantry", tiles = 1, container = {}}
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    Hooks.off("logistics")
    Sections.forget()
    assert(#Sections.read(item(), f.players[0], {}).below == 0)
    Hooks.enable("logistics")
    Sections.forget()
    assert(#Sections.read(item(), f.players[0], {}).below == 1)
end)

test("a tooltip whose owner cannot be resolved says nothing, never another player's storage", function()
    f.home = {name = "Pantry", tiles = 1, container = {}}
    assert(View.section(item(), nil) == nil, "No character")
    assert(View.section(item(), {}) == nil, "A character with no player number")
    assert(#View.lines(item()) == 0, "No player index")
end)

test("show me marks the way, outlines what is loaded, and stops on arrival or after a while", function()
    local object = {}
    function object:setOutlineHighlight(_, on) self.on = on end
    function object:setOutlineHighlightCol() end
    local storage = {name = "Pantry", tiles = 12, point = {x = 12, y = 0, z = 1}, container = container("crate", {parent = object})}
    local ok, text = View.show(0, storage)
    assert(ok and text == "Pantry (12 tiles away), upstairs" and f.marks[1].x == 12 and object.on)
    Marker.tick()
    assert(not f.marks[1].gone)
    f.z, f.x = 1, 11 -- upstairs, beside it
    Marker.tick()
    assert(f.marks[1].gone and object.on, "The outline stays a moment to tell it from its neighbours")
    f.now = f.now + 5000
    Marker.tick()
    assert(not object.on)
    f.z, f.x = 0, 0
    View.show(0, storage)
    View.show(0, storage)
    assert(f.marks[2].gone and not f.marks[3].gone, "One marker at a time")
    f.now = f.now + 20000
    Marker.tick()
    assert(f.marks[3].gone)
    ok, text = View.show(0, {name = "Pack", carried = true})
    assert(ok and text == "You are carrying Pack" and #f.marks == 3)
    assert(View.show(0, {name = "Truck", tiles = math.huge}) == nil)
    View.show(0, storage)
    View.closeAll()
    assert(f.marks[4].gone, "Closing the windows takes the marker away")
end)

print(passed .. " storage view cases passed")
