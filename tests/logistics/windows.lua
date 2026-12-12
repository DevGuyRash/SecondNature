-- The Logistics window and its pages over Kit and the ISUI doubles: what a player meets. The rail of pages, where the window is
-- kept, the Settings page that writes the options, Help, the planner (cards, menus, Start), the loot list, the categories and
-- storage pages, and that none of it touches the game's speed. The app, the places and the storage window are doubles, as in
-- the former page suites; Kit, Theme, Menu, Options, Settings, Picker and the pages are real. Expected values are what the
-- former pages showed (their texts and defaults) and counts worked by hand from Options.groups.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local P = S.load("core/data/pzapi.lua")
local check, eq = S.check, S.eq
P.install(game)
local clock = S.clock(100000)
S.events({ "OnTickEvenPaused", "OnPostUIDraw", "OnKeyPressed" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/Body/Body"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
local Rows = S.fresh "SecondNature/Core/UI/Kit/Rows"
S.fresh "SecondNature/Core/UI/Kit"
S.fresh "SecondNature/Core/UI/Kit/Window"
S.fresh "SecondNature/Core/UI/Kit/Dialog"
S.fresh "SecondNature/Core/UI/Menu"
S.fresh "SecondNature/Core/Data/Store"
S.fresh "SecondNature/Core/Data/Schema"
local Settings = S.fresh "SecondNature/Core/Data/Settings"
local Options = S.fresh "SecondNature/Logistics/Options"

-- The game's functions the pages ask for -----------------------------------------------------------------------------------------
function getItemNameFromFullType(value) return value end
function getTextOrNull() return nil end
function instanceof() return false end
getPlayerLoot, getPlayerInventory = function() return nil end, function() return nil end

local f
local function player()
    local p = { dead = false }
    function p:isDead() return self.dead end
    function p:getPlayerNum() return 0 end
    function p:getCurrentSquare() return nil end
    return p
end
function getSpecificPlayer(index) return index == 0 and f and f.player or nil end

-- The modules a page leans on that belong to other parts of the mod ----------------------------------------------------------------
local said, acted, jobs = {}, {}, {}
package.loaded["SecondNature/Logistics/UI"] = {
    say = function(index, text) said[#said + 1] = text end,
    snapshot = function(index) f.snapshotFor = index; return f.snapshotPath end,
    act = function(index, request, opts)
        acted[#acted + 1] = { index = index, request = request, opts = opts }
        return f.act.ok, f.act.err, f.act.outcome
    end,
    showJob = function(index) jobs[#jobs + 1] = index end,
    open = function() end,
}
package.loaded["SecondNature/Logistics/StorageView"] = { refresh = function() f.refreshed = (f.refreshed or 0) + 1 end,
    show = function(_, entry) f.shown = entry; return true, entry.name end }
package.loaded["SecondNature/Core/World/Places"] = { around = function() return nil end }
package.loaded["SecondNature/Logistics/Around"] = { rows = function() return {} end }
local catalog = { items = { { name = "Axe", fullType = "Base.Axe" }, { name = "Bandage", fullType = "Base.Bandage" } },
    categories = { { id = "native:Food", name = "Food", kind = "native" }, { id = "native:Tool", name = "Tool", kind = "native" },
        { id = "custom:mine", name = "Mine", kind = "custom" } } }
package.loaded["SecondNature/Logistics/App"] = {
    get = function(index) return index == 0 and f.app or nil end, peek = function(index) return index == 0 and f.app or nil end,
    category = function() end, categoryName = function(id) return id end, customCategories = function() return f.custom end,
    catalog = function() return catalog end,
    saveCategory = function(definition)
        f.saved = definition
        return "custom:saved"
    end,
    deleteCategory = function(id) f.deleted = id; return true end,
}
local Main = S.fresh "SecondNature/Logistics/MainWindow"
local Info = require "SecondNature/Logistics/InfoPages"
local Plan = require "SecondNature/Logistics/PlanPage"

local function container(name, key)
    local c = { name = name, key = key }
    function c:getType() return "crate" end
    function c:getContainingItem() return nil end
    return c
end

local function fixture()
    D.reset_all()
    Theme.forget()
    Theme.apply("normal", "normal")
    Rows.focused = nil
    game.files = {}
    said, acted, jobs = {}, {}, {}
    for _, host in pairs(Main.open) do host:close() end
    f = { player = player(), act = { ok = true, err = "started", outcome = "started" }, custom = {}, labels = {}, storage = {} }
    f.checklist = { ids = {}, types = {} }
    local world = {}
    function world:key(c) return c.key end
    function world:owns() return false end
    function world:valid() return true end
    function world:storages() return {} end
    function world:deletionAllowed() return false end
    function world:knownBins() return {} end
    f.app = { player = f.player, world = world, state = { containerLabels = {} }, storageRevision = 0 }
    function f.app:getChecklist() return f.checklist end
    function f.app:setChecklist(list) f.checklist = list; f.checklistSet = list end
    function f.app:lastSetup() return nil end
    function f.app:getSetups() return { presets = f.presets or {} } end
    function f.app:labelCount() return 0 end
    function f.app:knownVehicles() return {} end
    function f.app:preview(request)
        f.previewed = request
        return { moves = { { itemName = "Axe", to = "Crate", from = "Floor" } }, skipped = {}, warnings = {}, pending = 0, records = {} }
    end
    function f.app:labels() return {} end
    function f.app:storageDetails() return {} end
    f.tick = function(ms) clock.ms = clock.ms + (ms or 16); D.tick() end
end

-- Finds a row by its title (or key) and clicks it, as a player does.
local function rowIndex(list, title)
    for i, entry in ipairs(list.layout) do
        local row = entry.row
        if row.title == title or row.key == title or row.text == title then return i, entry end
    end
end
local function clickRow(list, title, x)
    local _, entry = rowIndex(list, title)
    check(entry, "no row '" .. tostring(title) .. "'")
    D.click(list, x or 60, entry.y - list.scroll + 3)
end
local function titles(list)
    local out = {}
    for _, entry in ipairs(list.layout) do out[#out + 1] = entry.row.title or entry.row.text end
    return out
end
local function menuOf() return getPlayerContextMenu(0) end
local function choose(name)
    local menu = menuOf()
    local option = D.option(menu, name)
    check(option, "no option '" .. name .. "' in " .. table.concat(D.optionNames(menu), " | "))
    menu:select(option)
end

-- The window and its rail ---------------------------------------------------------------------------------------------------------
fixture()
local host = Main.show(0)
local window = host.window
eq(window.title, "Logistics", "the window carries the module's name")
eq(host.current, "plan", "it opens on the planner")
check(window:getIsVisible(), "and is shown")
local rail = window.tabs
check(rail.vertical, "the pages are a rail down the left side")
local names = {}
for _, tab in ipairs(rail.tabs) do names[#names + 1] = tab.title end
eq(table.concat(names, "|"), "Plan a job|Loot list|Categories|Storage|Settings|Help", "the six pages, in the former order")
check(window.body.x == rail.width and window.body.x > 0, "the pages are right of the rail")
check(Main.show(0) == host, "asking again gives the same window")
eq(Main.show(0, "help").current, "help", "asking for a page opens that page")
host:go("plan")

-- Nothing here pauses or slows the game ------------------------------------------------------------------------------------------
eq(D.speedTouched, nil, "opening the window never touches the game speed")

-- Where it was left: kept per player number, once the mouse is up ------------------------------------------------------------------
window:setX(window.x + 40)
D.mouse.down[0] = true
D.tick()
local before = 0
for name in pairs(game.files) do if name:find("window-0", 1, true) then before = before + 1 end end
eq(before, 0, "nothing is written while the window is held")
D.mouse.down[0] = nil
D.tick()
local wrote
for name in pairs(game.files) do if name:find("logistics/window-0", 1, true) then wrote = name end end
check(wrote, "once it is let go the place is kept under logistics/window-0")
local x, y, width = window.x, window.y, window.width
window:close()
eq(Main.open[0], nil, "closing forgets the open window")
host = Main.show(0)
eq(host.window.x, x, "it comes back where it was left") eq(host.window.y, y, "both ways") eq(host.window.width, width, "and as wide")
window = host.window

-- Settings: one row per option, a tick writes the option -----------------------------------------------------------------------------
host:go("settings")
local page = host.pages.settings
check(page.body:getIsVisible() and not host.pages.plan.body:getIsVisible(), "only the page chosen is shown")
local ticks, heads = 0, 0
for _, entry in ipairs(page.list.layout) do
    if entry.row.kind == "head" then heads = heads + 1 elseif entry.row.check ~= nil then ticks = ticks + 1 end
end
eq(heads, 9, "nine groups of settings") eq(ticks, 37, "thirty-seven switches, as before")
eq(Options.get("jobBar"), true, "the job strip is on by default")
local _, rowEntry = rowIndex(page.list, "Show the job strip")
check(rowEntry.row.check == true, "and shown ticked")
clickRow(page.list, "Show the job strip")
eq(Options.get("jobBar"), false, "a click on the row turns the option off")
eq(Settings.get("logistics.jobBar"), false, "which is the core settings page's option")
_, rowEntry = rowIndex(page.list, "Show the job strip")
eq(rowEntry.row.check, false, "and the row shows it")
clickRow(page.list, "Show the job strip")
eq(Options.get("jobBar"), true, "a second click turns it back on")
check(game.files["ModOptions.ini"] ~= nil and game.files["ModOptions.ini"]:find("logistics.jobBar", 1, true), "the choice is saved in Mod Options")
eq(Options.get("autoPutAway"), false, "off by default, as before")
f.snapshotPath = "Zomboid/Lua/SecondNature/log/logistics/log-1.txt"
D.click(page.snapshot, 5, 5)
eq(f.snapshotFor, 0, "the snapshot button asks for this player's snapshot")
check(page.message.content:find("log-1.txt", 1, true), "and says where it was saved")

-- Help: topics on the left, the words on the right, a button to set one up ------------------------------------------------------------
host:go("help")
page = host.pages.help
check(#page.list.layout >= 5, "the topics are listed")
local startText = page.text.text
check(startText:find("Logistics moves things for you", 1, true), "the first topic is shown, in the module's name")
check(not page.try:getIsVisible(), "the first topic has nothing to set up")
clickRow(page.list, "Loot a room or building")
check(page.text.text:find("Collect only what you care about", 1, true), "choosing a topic shows it")
check(page.try:getIsVisible(), "a topic with a job offers to set it up")
D.click(page.try, 3, 3)
eq(host.current, "plan", "setting it up opens the planner")
eq(host.pages.plan.request.scope, "room", "with the job the topic describes") eq(host.pages.plan.request.destination.kind, "inventory", "to the bags")

-- The planner ------------------------------------------------------------------------------------------------------------------------
fixture()
host = Main.show(0, "plan")
page = host.pages.plan
local function cardValue(card) return card.value end
eq(cardValue(page.what), "Choose...", "nothing is chosen yet")
eq(cardValue(page.from), "What I carry", "from what I carry") eq(cardValue(page.to), "Where it belongs", "to where it belongs")
check(not page.start.enable, "Start waits for a choice")
D.click(page.what, 3, 3)
local menu = menuOf()
local labels = D.optionNames(menu)
check(labels[1] == "Everything", "the first choice is Everything: " .. table.concat(labels, "|"))
local expect = { Everything = true, ["My categories"] = true, ["Game categories"] = true, ["Pick several..."] = true }
for _, name in ipairs(labels) do expect[name] = nil end
local missing = 0
for _ in pairs(expect) do missing = missing + 1 end
check(missing == 0, "the menu offers my categories, game categories and Pick several")
check(not D.option(menu, "Clear"), "Clear is hidden while nothing is chosen")
check(not D.option(menu, "My loot list (0)"), "an empty loot list is hidden")
do
    local seen = {}
    for _, option in ipairs(menu.options) do
        local name = option.iconTexture and option.iconTexture:getName()
        check(name and not seen[name], "every option has its own icon: " .. tostring(option.name))
        seen[name] = true
    end
end
choose("Everything")
eq(cardValue(page.what), "Everything", "the card says so")
check(page.start.enable, "Start is ready")
D.tick()
f.tick(300)
check(f.previewed, "a look at what would move is made on its own")
check(page.summary.shown == "1 item", "and summarised: " .. tostring(page.summary.shown))
check(titles(page.rows)[1] == "To Crate", "the rows say where things go")
-- A category from the submenu.
D.click(page.what, 3, 3)
menu = menuOf()
menu:select(D.option(menu, "Game categories"))
local sub = menu:getSubMenu(D.option(menu, "Game categories").subOption)
check(D.option(sub, "Food") and D.option(sub, "Tool"), "the game's categories are listed")
sub:select(D.option(sub, "Food"))
eq(page.request.filter.ids[1], "native:Food", "choosing one adds it") eq(page.request.filter.all, false, "and drops Everything")
eq(cardValue(page.what), "Food", "the card names it")
-- Where from and where to.
D.click(page.from, 3, 3)
menu = menuOf()
check(D.option(menu, "What I carry") and D.option(menu, "Within reach"), "the sources offered: " .. table.concat(D.optionNames(menu), "|"))
choose("Within reach")
eq(page.request.scope, "reach", "chosen") eq(cardValue(page.from), "Within reach", "and shown")
D.click(page.to, 3, 3)
menu = menuOf()
check(not D.option(menu, "A trash can (deletes)"), "no trash can option while deleting is not allowed")
choose("The floor here")
eq(page.request.destination.kind, "floor", "the floor") eq(cardValue(page.to), "The floor", "shown")
-- Start runs the job through the app and leaves the window to the job strip.
D.click(page.start, 3, 3)
eq(#acted, 1, "Start asks for the job once") eq(acted[1].index, 0, "for this player")
eq(acted[1].request.scope, "reach", "with the request on the page") eq(acted[1].opts.quiet, true, "the page shows its own refusals")
eq(acted[1].request.destination.ref, nil, "the floor is this moment's square (none in the double)")
eq(#jobs, 1, "a job that started brings up the job strip")
check(host.closed and Main.open[0] == nil, "and the planner window closes")
-- A refusal stays on the page.
fixture()
f.act = { ok = nil, err = "Get out of the vehicle first" }
host = Main.show(0, "plan")
page = host.pages.plan
D.click(page.what, 3, 3); choose("Everything")
D.click(page.start, 3, 3)
check(not host.closed, "a job that cannot start leaves the window open")
eq(page.message.content, "Get out of the vehicle first", "and says why")
-- Presets: named through the core's own dialog, never the game's text box.
fixture()
host = Main.show(0, "plan")
page = host.pages.plan
f.app.saveSetup = function(_, name, request) f.presetName = name; return "p1" end
D.click(page.what, 3, 3); choose("Everything")
D.click(page.presets, 3, 3)
menu = menuOf()
menu:select(D.option(menu, "Save as a preset..."))
local dialog
for _, jo in ipairs(D.ui) do if jo.lua.Type and jo.lua.Type == "SecondNatureDialog" and jo.visible then dialog = jo.lua end end
check(dialog, "naming a preset opens the core's dialog")
eq(D.speedTouched, nil, "which leaves the game's speed alone")
dialog.entry:setText("Quick loot")
D.key(Keyboard.KEY_RETURN)
eq(f.presetName, "Quick loot", "Return saves it under that name")
check(page.message.content:find("Saved.", 1, true), "and the page says so")

-- A search and an exact trunk must survive all the way to the request.
fixture()
host = Main.show(0, "plan")
page = host.pages.plan
do
    local function answer(text)
        for _, jo in ipairs(D.ui) do
            if jo.lua.Type == "SecondNatureDialog" and jo.visible then
                jo.lua.entry:setText(text)
                D.key(Keyboard.KEY_RETURN)
                return
            end
        end
        error("expected a planner question")
    end
    local trunk, seat = container("Trunk", "trunk"), container("Seat", "seat")
    local car = {}
    function car:getPartCount() return 2 end
    function car:getPartByIndex(index)
        return {getItemContainer = function() return index == 0 and seat or trunk end,
            isVehicleTrunk = function() return index == 1 end}
    end
    function f.app:knownVehicles() return {car} end
    function f.app.world:canAccess(c) return c == trunk or c == seat end
    page.request.scope, page.request.sourceContainer, page.request.sourceLabels = "container", trunk, {"native:Tool"}
    D.click(page.what, 3, 3); choose("Search...")
    answer("/[broken/")
    answer("soap, thread")
    eq(page.request.filter.query, "soap, thread", "correcting an invalid search")
    D.click(page.from, 3, 3); choose("Outdoors around me...")
    answer("6")
    eq(page.request.radius, 6)
    eq(page.request.scope, "outside")
    eq(#page.request.sourceLabels, 0)
    eq(page.request.sourceContainer, nil)
    D.click(page.to, 3, 3)
    local top = menuOf()
    local exact = D.option(top, "A specific trunk")
    top:select(exact)
    local pick = top:getSubMenu(exact.subOption)
    eq(#pick.options, 1, "only the trunk, not the seat")
    pick:select(pick.options[1])
    eq(page.request.destination.ref, trunk)
    eq(page.request.destination.kind, "container")
end

-- Every dropdown of the planner gives each option its own real icon, at every level --------------------------------------------------
fixture()
host = Main.show(0, "plan")
page = host.pages.plan
local function iconsOk(menu, label)
    local seen = {}
    for _, option in ipairs(menu.options) do
        local name = option.iconTexture and option.iconTexture:getName()
        check(name, label .. ": '" .. tostring(option.name) .. "' has an icon")
        check(not seen[name], label .. ": '" .. tostring(option.name) .. "' repeats an icon")
        seen[name] = true
        if option.subOption then iconsOk(menu:getSubMenu(option.subOption), label .. " > " .. tostring(option.name)) end
    end
end
local Root = require "SecondNature/Logistics/MenuRoot"
for _, path in pairs(Root.art) do D.files[path] = true end
f.presets = { { id = "a", name = "One", setup = {} }, { id = "b", name = "Two", setup = {} } }
for _, card in ipairs({ page.what, page.from, page.to, page.presets }) do
    D.click(card, 3, 3)
    iconsOk(menuOf(), "the " .. tostring(card == page.what and "What" or card == page.from and "From" or card == page.to and "To" or "Presets") .. " menu")

end

-- A controller player has a list to work in: every page's, and the planner's controls as its first rows ----------------------------
fixture()
f.player.getJoypadBind = function() return 0 end
host = Main.show(0, "plan")
page = host.pages.plan
check(host.window.list == page.rows, "the planner's list is the window's: A runs a row, the bumpers change page")
local first = titles(page.rows)
check(first[1] and first[1]:find("^What: "), "the first rows are the page's controls: " .. table.concat(first, "|"))
check(rowIndex(page.rows, "Start") and rowIndex(page.rows, "Presets..."), "Start and Presets are reachable")
for _, id in ipairs({ "loot", "categories", "storage", "settings", "help" }) do
    host:go(id)
    check(host.window.list ~= nil, id .. " gives the controller a list")
end
host:go("plan")
page.request.filter.all = true
f.player.getJoypadBind = function() return 0 end
Plan.changed(page)
local _, entry = rowIndex(page.rows, "Start")
entry.row.run(entry.row, page.rows)
eq(#acted, 1, "A on Start starts the job through the app")
-- Marking an area needs a mouse: not offered to a controller player.
fixture()
f.player.getJoypadBind = function() return 0 end
host = Main.show(0, "plan")
page = host.pages.plan
D.click(page.from, 3, 3)
check(not D.option(menuOf(), "Mark an area..."), "no area picker for a controller")

fixture()
host = Main.show(0, "plan")
page = host.pages.plan
D.click(page.from, 3, 3)
check(D.option(menuOf(), "Mark an area..."), "but a mouse player has it")

-- The window closes with the player's death.
check(host.window.opts.closeOnDeath == true, "the main window closes when its survivor dies")

-- Opened from the main menu's Options page, with no survivor in the game, it stays open: there is no one to die.
fixture()
f.player = nil
host = Main.show(0, "settings")
check(host.window.opts.closeOnDeath == false, "a window with no survivor does not close on death")
for _ = 1, 5 do f.tick(100) end
check(host.window:getIsVisible() and Main.open[0] == host, "the Settings page opened at the main menu is still there after the game has run")
host.window:close()

-- The question a page asked closes with the page ----------------------------------------------------------------------------------------
fixture()
host = Main.show(0, "plan")
page = host.pages.plan
f.app.saveSetup = function() return "p1" end
D.click(page.what, 3, 3); choose("Everything")
D.click(page.presets, 3, 3)
menu = menuOf()
menu:select(D.option(menu, "Save as a preset..."))
local asked = page.prompt
check(asked and asked:isVisible(), "naming a preset asks")
host:close()
check(not asked:isVisible(), "closing the planner closes the question with it")

-- Picker: rows that only say something are inert; a controller has its confirm row ---------------------------------------------------
fixture()
do
    local Picker = require "SecondNature/Logistics/Picker"
    local body = ISPanel:new(0, 0, 400, 300)
    local picker = Picker.new(body, { player = 0, selection = { ids = {}, types = {} } })
    picker:toggle({ key = "more", title = "3 more. Type to narrow the list." })
    picker:toggle({ key = "problem", title = "no catalogue", tone = "warn" })
    eq(#picker.selection.ids + #picker.selection.types, 0, "a notice row never becomes a chosen category")
    picker:toggle({ key = "native:Food", what = "category" })
    eq(picker.selection.ids[1], "native:Food", "a category row does")
end
fixture()
f.player.getJoypadBind = function() return 0 end
host = Main.show(0, "plan")
local chosenSelection
local win = host:pick("What to move", { ids = {}, types = {} }, function(selection) chosenSelection = selection end)
check(win.list ~= nil and win.opts.closeOnDeath == true, "the choose-several window has a list for the controller, and closes on death")
local _, confirm = rowIndex(win.list, "confirm")
check(confirm, "a controller player's first row confirms")
confirm.row.run(confirm.row, win.list)
check(chosenSelection ~= nil and win.closed, "A on it hands over the choice and closes the window")

-- The loot list ----------------------------------------------------------------------------------------------------------------------
fixture()
f.checklist = { ids = { "native:Food" }, types = {} }
host = Main.show(0, "loot")
page = host.pages.loot
check(page.picker.search:getIsVisible(), "a game is running: the chooser is there")
eq(#page.picker.chosen.layout, 1, "what is on the list is shown on the right")
clickRow(page.picker.list, "Tool")
eq(f.checklistSet.ids[2], "native:Tool", "choosing a category adds it to the list")
clickRow(page.picker.chosen, "native:Tool")
eq(#f.checklistSet.ids, 1, "choosing it on the right takes it off again")
D.click(page.picker.itemTab, 3, 3)
check(rowIndex(page.picker.list, "Axe"), "the Items tab lists items")
-- No game: the page says so.
f.player = nil
host:go("loot")
check(not page.picker.search:getIsVisible() and page.empty:getIsVisible(), "without a game the list belongs to nobody, and says so")

-- Categories ----------------------------------------------------------------------------------------------------------------------------
fixture()
f.custom = { { id = "custom:mine", name = "Mine", types = { "Base.Axe" }, includes = {} } }
host = Main.show(0, "categories")
page = host.pages.categories
eq(page.name:getText(), "Mine", "the first category is opened for editing")
eq(#page.picker.chosen.layout, 1, "with its items on the right")
check(page.message.content:find("1 item", 1, true), "and counted")
page.name:setText("Mine too")
D.click(page.save, 3, 3)
eq(f.saved.name, "Mine too", "Save sends the name") eq(f.saved.types[1], "Base.Axe", "and what is in it")
check(page.message.content == "Saved.", "and says so")
D.click(page.remove, 3, 3)
eq(f.deleted, "custom:mine", "Delete removes the category")

-- A controller-only player makes and saves a category from the list alone: its editor's controls are the list's first rows.
fixture()
f.player.getJoypadBind = function() return 0 end
f.custom = {}
host = Main.show(0, "categories")
page = host.pages.categories
local function run(key)
    local _, entry = rowIndex(page.list, key)
    check(entry, "the controller's list has a row '" .. key .. "'")
    entry.row.run(entry.row, page.list)
end
run("pad.new")
local Kit = require "SecondNature/Core/UI/Kit"
local realAsk, askedFor = Kit.ask, nil
Kit.ask = function(opts) askedFor = opts; opts.ok("From the pad") end
run("pad.name")
Kit.ask = realAsk
check(askedFor and askedFor.player == 0, "the name is asked in a dialog for that player")
local picked
local realPick = host.pick
host.pick = function(self, title, filter, done) picked = filter; done({ ids = { "native:Food" }, types = { "Base.Axe" } }) end
run("pad.items")
host.pick = realPick
check(picked and picked.exclude == nil, "the items are chosen in the choose-several window")
run("pad.save")
eq(f.saved.name, "From the pad", "Save, reached from the list, sends the typed name")
eq(f.saved.types[1], "Base.Axe", "and the chosen items") eq(f.saved.includes[1], "native:Food", "and categories")

-- Storage ----------------------------------------------------------------------------------------------------------------------------------
fixture()
host = Main.show(0, "storage")
page = host.pages.storage
check(page.list.emptyText:find("Logistics knows what goes in it", 1, true), "the page speaks in the module's name")
check(not page.name:getIsVisible(), "nothing is chosen: the details are hidden")

-- Every page fits its window at the normal and the large text size ---------------------------------------------------------------------------
for _, size in ipairs({ { 7, 16, "normal" }, { 10, 22, "large" } }) do
    fixture()
    D.font(size[1], size[2])
    Theme.forget()
    Theme.apply(size[3], "normal")
    f.checklist = { ids = { "native:Food" }, types = { "Base.Axe" } }
    f.custom = { { id = "custom:mine", name = "Mine", types = { "Base.Axe" }, includes = {} } }
    local w = Main.show(0, "plan")
    for _, id in ipairs({ "plan", "loot", "categories", "storage", "settings", "help" }) do
        w:go(id)
        local body = w.pages[id].body
        local seen = 0
        for _, child in pairs(body.children) do
            if child:getIsVisible() and child.width > 1 then
                seen = seen + 1
                check(child.x >= 0 and child.y >= 0, id .. " (" .. size[3] .. "): a widget starts inside its page")
                check(child.x + child.width <= body.width + 1, id .. " (" .. size[3] .. "): a widget of " .. child.width .. " at " .. child.x .. " runs past the page's " .. body.width)
                check(child.y + child.height <= body.height + 1, id .. " (" .. size[3] .. "): a widget ends at " .. (child.y + child.height) .. ", past the page's " .. body.height)
            end
        end
        check(seen >= 2, id .. " has widgets on show")
    end
    w:close()
end
Theme.forget(); Theme.apply("normal", "normal"); D.font(7, 16)

-- At 44 pixels per row the window must fit the screen and every switch must still explain itself in full.
fixture()
D.screen.width, D.screen.height = 1280, 900
D.font(14, 32)
Theme.forget()
host = Main.show(0, "settings")
window, page = host.window, host.pages.settings
eq(Theme.metrics().row, 44, "the largest synthetic row")
check(window.y >= 0 and window.y + window.height <= 900, "Settings stays on screen")
check(page.list.y + page.list.height <= page.snapshot.y and page.snapshot.y + page.snapshot.height <= page.body.height,
    "the snapshot button stays below the list and inside the page")
for _, group in ipairs(Options.groups) do
    for _, option in ipairs(group[2]) do
        local i, entry = rowIndex(page.list, option[1])
        check(entry, "missing switch " .. option[1])
        page.list:showRow(i)
        local top = entry.y - page.list.scroll
        check(top >= 0 and top + entry.h <= page.list.height, "can see the whole row for " .. option[1])
        D.reset()
        page.list:prerender()
        local words = {}
        for _, line in ipairs(D.texts_of(page.list)) do
            if line.y >= top and line.y < top + entry.h then
                check(line.x >= 0 and line.x + line.w <= page.list.width and line.y + line.h <= top + entry.h,
                    "text fits the row for " .. option[1])
                words[#words + 1] = line.text
            end
        end
        eq(table.concat(words, " "), option[2] .. (option[4] and " " .. option[4] or ""), "full setting text for " .. option[1])
    end
end
check(page.list.scroll > 0, "the last switch is reached by scrolling")
local beforeLog = Options.get("detailedLog")
clickRow(page.list, "detailedLog")
eq(Options.get("detailedLog"), not beforeLog, "the last switch works below the fold")
host:close()

-- No other dialogs, no pausing -------------------------------------------------------------------------------------------------------
local function source(name)
    local path = "mods/SecondNature/common/media/lua/client/SecondNature/Logistics/" .. name .. ".lua"
    local text
    if loadTest then
        text = readSource and readSource(path)
    else
        local h = io.open(path, "r"); text = h:read("*a"); h:close()
    end
    return text
end
if not loadTest then
    for _, name in ipairs({ "MainWindow", "PlanPage", "ListPages", "InfoPages", "Picker", "Review", "JobBar", "AreaPicker", "PlanList" }) do
        local text = source(name)
        for _, banned in ipairs({ "ISModalDialog", "ISTextBox", "SetCurrentGameSpeed", "setGameSpeed", "setPaused", "getSpeedControls" }) do
            check(not text:find(banned, 1, true), name .. " never uses " .. banned)
        end
    end
end
eq(D.speedTouched, nil, "and in the end the game's speed was never touched")
S.pass("logistics windows")
