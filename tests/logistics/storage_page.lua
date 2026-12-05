-- The Storage page: names, orders and labels, with the real Picker, Kit and Menu over the ISUI doubles. The app, the places and
-- the storage window are doubles, as before. Expected values are the former page's own cases.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local P = S.load("core/data/pzapi.lua")
local check = S.check
P.install(game)
local clock = S.clock(1000)
S.events({ "OnTickEvenPaused", "OnPostUIDraw", "OnKeyPressed" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
local Rows = S.fresh "SecondNature/Core/UI/Kit/Rows"
S.fresh "SecondNature/Core/UI/Kit"
local Menu = S.fresh "SecondNature/Core/UI/Menu"
S.fresh "SecondNature/Core/Data/Store"
S.fresh "SecondNature/Core/Data/Settings"
S.fresh "SecondNature/Logistics/Options"

-- The game's entry box can be switched to read-only; the double has no such method.
function ISTextEntryBox:setEditable(on) self.editable = on end
local f
function getSpecificPlayer() return f.player end
function instanceof() return false end
function getItemNameFromFullType(value) return value end
function getTextOrNull() return nil end
package.loaded["SecondNature/Logistics/PlanPage"] = {
    openContainers = function() return f.open end,
    numbered = function(list)
        local names = {}
        for index, container in ipairs(list) do names[index] = container.name end
        return names
    end,
    dropdown = function(page, widget, entries) f.menu = Menu.open(0, entries, { module = "logistics" }, 0, 0) end,
}
package.loaded["SecondNature/Logistics/StorageView"] = { refresh = function() f.refreshed = (f.refreshed or 0) + 1 end, show = function(_, entry) f.shown = entry; return true, entry.name end }
package.loaded["SecondNature/Logistics/App"] = {get = function() return f.app end, category = function() end,
    categoryName = function(id) return id end, customCategories = function() return {} end,
    catalog = function()
        local categories = {{id = "native:Food", name = "Food"}, {id = "native:Tool", name = "Tool"}}
        for index = 1, f.many or 0 do categories[#categories + 1] = {id = "native:Extra" .. index, name = "Extra " .. index} end
        return {items = {}, categories = categories}
    end}
local Storage = S.fresh("SecondNature/Logistics/ListPages").Storage

local function container(name, key)
    local c = {name = name, key = key}
    function c:getType() return "crate" end
    function c:getParent() return {} end
    function c:getContainingItem() return self.item end
    function c:isLockedToCharacter() return self.locked == true end
    return c
end
local function fixture()
    D.reset_all()
    Theme.forget()
    Rows.focused = nil
    clock.ms = 1000
    f = {labels = {}, storage = {}, valid = true, player = {}}
    function f.player:getInventory() return f.main end
    f.crate, f.other, f.bin = container("Crate", "k1"), container("Shelves", "k2"), container("Bin", "k3")
    f.open = {f.crate, f.other, f.bin}
    local world = {}
    function world:key(c) return c.key end
    function world:isTrash(c) return c == f.bin end
    function world:owns() return false end
    function world:valid() return f.valid end
    function world:square() return {getX = function() return 3 end, getY = function() return 4 end, getZ = function() return 0 end} end
    function world.plainName() return "Crate" end
    function world:givenName(c) return f.storage[c.key] and f.storage[c.key].name end
    function world:labelsInside(c) return c.types or {}, c.categories or {} end
    function world:storages()
        local result = {}
        for _, key in ipairs({"k1", "k2", "far"}) do
            local labels, details = f.labels[key] or {}, f.storage[key] or {}
            if #labels > 0 or details.name or details.order then
                local live = f.valid and key ~= "far" and (key == "k1" and f.crate or f.other) or nil
                result[#result + 1] = {key = key, labels = labels, given = details.name, name = details.name or "Crate", kind = "Crate", container = live,
                    tiles = live and 1 or 40, nameable = live ~= nil}
            end
        end
        return result
    end
    f.app = {player = f.player, world = world, state = {}, storageRevision = 0}
    local function key(target) return type(target) == "string" and target or target.key end
    function f.app:setLabels(target, ids) f.labels[key(target)] = #ids > 0 and ids or nil; self.storageRevision = self.storageRevision + 1; return true end
    function f.app:labels(target) local r = {}; for i, id in ipairs(f.labels[key(target)] or {}) do r[i] = id end return r end
    function f.app:storageDetails(target) return f.storage[key(target)] or {} end
    function f.app:setStorage(target, details)
        if f.refuse then return nil, f.refuse end
        local now = f.storage[key(target)] or {}
        for field, value in pairs(details) do now[field] = value end
        if now.order == "usual" then now.order = nil end
        if now.name == "" then now.name = nil end
        f.storage[key(target)] = now
        self.storageRevision = self.storageRevision + 1
        return true
    end
    local body = ISPanel:new(0, 0, 500, 300)
    body:initialise()
    f.page = Storage.build({playerIndex = 0, window = body}, body)
    Storage.layout(f.page)
    Storage.opened(f.page)
end
local function typed(text) f.page.name.focused, f.page.name.text = true, text end
local function rowOf(list, title)
    for i, entry in ipairs(list.layout) do
        if entry.row.title == title or entry.row.text == title or entry.row.key == title then return i, entry end
    end
    error("No row " .. title)
end
local function click(list, title)
    local _, entry = rowOf(list, title)
    D.click(list, 60, entry.y - list.scroll + 3)
end
local function press(button) D.click(button, 2, 2) end
local function choice(name)
    check(f.menu, "no menu is open")
    local option = D.option(f.menu, name)
    check(option, "no option " .. name .. " in " .. table.concat(D.optionNames(f.menu), "|"))
    f.menu:select(option)
end
local function hasOption(name) return f.menu ~= nil and D.option(f.menu, name) ~= nil end
local function titles(list)
    local out = {}
    for _, entry in ipairs(list.layout) do out[#out + 1] = entry.row.title or entry.row.text end
    return table.concat(out, " ")
end
local passed = 0
local function test(name, run) fixture(); run(); passed = passed + 1; S.pass(name) end
local function eq(a, b, m) S.eq(a, b, m) end

test("open containers that can be labelled are listed, and trash cans are not", function()
    f.other.locked = true
    Storage.opened(f.page)
    eq(titles(f.page.list), "Open right now Crate", "the open list")
end)

test("a name typed before a click in the picker is saved, not lost", function()
    click(f.page.list, "Crate")
    typed("Workshop")
    f.page.name.focused = false -- the game takes the focus before the list is told
    click(f.page.picker.list, "Food")
    check(f.storage.k1.name == "Workshop" and f.labels.k1[1] == "native:Food" and f.page.name:getText() == "Workshop", "kept")
end)

test("a name goes to the container it was typed for", function()
    click(f.page.list, "Crate")
    typed("Workshop")
    click(f.page.list, "Shelves")
    check(f.storage.k1.name == "Workshop" and (f.storage.k2 == nil or f.storage.k2.name == nil), "the crate got it")
    typed("Pantry")
    Storage.opened(f.page, {container = f.crate})
    check(f.storage.k2.name == "Pantry" and f.storage.k1.name == "Workshop", "the shelves got theirs")
end)

test("clearing the box takes the name off, and typing saves nothing until it is done", function()
    click(f.page.list, "Crate")
    typed("W")
    Storage.tick(f.page)
    check(f.storage.k1 == nil, "nothing while typing")
    f.page.name.focused = false
    Storage.tick(f.page)
    check(f.storage.k1.name == "W", "saved when done")
    f.page.name:setText("")
    Storage.tick(f.page)
    check(f.storage.k1.name == nil, "cleared")
end)

test("a refused name is not left standing", function()
    click(f.page.list, "Crate")
    f.refuse = "This storage is in a safehouse you may not use"
    typed("Mine")
    f.page.name:onCommandEntered()
    check(f.page.name:getText() == "" and f.page.title.shown == f.refuse, "refused")
end)

test("choosing labels keeps both lists where they are scrolled", function()
    f.many = 40
    click(f.page.list, "Crate")
    f.app.labels = function() return {"native:Extra1", "native:Extra2", "native:Extra3", "native:Extra4", "native:Extra5", "native:Extra6", "native:Extra7", "native:Extra8", "native:Extra9", "native:Extra10"} end
    Storage.opened(f.page, {container = f.crate})
    local list, chosen = f.page.picker.list, f.page.picker.chosen
    check(list.contentHeight > list.height and chosen.contentHeight > chosen.height, "both lists are longer than they are tall")
    list.scroll, chosen.scroll = 90, 70
    click(list, "Extra 20")
    eq(list.scroll, 90, "the browse list stays where it was scrolled")
    eq(chosen.scroll, 70, "and so does the chosen list")
    eq(f.refreshed, 1, "and the storage window was told once")
end)

test("order and anything else are kept beside the labels", function()
    click(f.page.list, "Crate")
    click(f.page.picker.list, "Food")
    press(f.page.rest)
    eq(table.concat(f.labels.k1, " "), "native:Food rest:", "labels with the rest")
    press(f.page.orders[3])
    check(f.storage.k1.order == "last" and f.page.orders[3].tone == "primary" and f.page.orders[1].tone == "ghost", "the order")
    click(f.page.picker.list, "Food")
    eq(table.concat(f.labels.k1, " "), "rest:", "the label comes off, the rest stays")
end)

test("storage out of sight can be labelled and ordered but not named, and clearing it lets go of it", function()
    f.labels.far = {"native:Food"}
    Storage.opened(f.page)
    click(f.page.list, "Crate") -- the open one
    for _, entry in ipairs(f.page.list.layout) do
        if entry.row.key == "far" then Storage.choose(f.page, entry.row.container, entry.row.key) end
    end
    check(f.page.name.editable == false and f.page.name.clearButton == false, "named only near")
    check(f.page.title.shown:find("Go near it", 1, true), "it says to go near to rename")
    click(f.page.picker.list, "Tool")
    eq(table.concat(f.labels.far, " "), "native:Food native:Tool", "labelled")
    press(f.page.more)
    choice("Clear labels")
    check(f.page.key == nil and not f.page.picker.list:getIsVisible() and f.page.title.shown == "Choose a container on the left.", "let go")
end)

test("labels changed elsewhere show, and a container that is gone is let go", function()
    click(f.page.list, "Crate")
    f.app:setLabels(f.crate, {"native:Tool"})
    clock.ms = clock.ms + 1000
    Storage.tick(f.page)
    eq(f.page.picker.selection.ids[1], "native:Tool", "the new label shows")
    f.valid, clock.ms = false, clock.ms + 1000
    Storage.tick(f.page)
    check(f.page.container == nil and f.page.key == "k1", "the container is let go, its key kept")
end)

test("More offers only what would change something", function()
    click(f.page.list, "Shelves")
    f.menu = nil
    press(f.page.more)
    check(f.menu == nil and f.page.title.shown == "Nothing to copy or paste yet.", "nothing to offer")
    f.crate.categories, f.labels.k1 = {"native:Food"}, {"native:Food", "item:3:Base.Axe"}
    Storage.opened(f.page, {container = f.crate})
    press(f.page.more)
    check(hasOption("Copy labels") and hasOption("Clear labels") and not hasOption("Label with the categories inside (1)") and not hasOption("Paste labels"), "copy and clear")
    choice("Copy labels")
    f.menu = nil
    click(f.page.list, "Shelves")
    press(f.page.more)
    choice("Paste labels")
    eq(table.concat(f.labels.k2, " "), "native:Food", "pasted")
    press(f.page.show)
    eq(f.shown.key, "k2", "show me points at it")
end)

print(passed .. " storage page cases passed")
