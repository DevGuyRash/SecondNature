-- The wording pattern: a row carries a short tag for its state and the full sentence is the row's explanation. Run with the mod's own
-- English strings (read from the translation file, plain Lua only), with %1 and %2 put in as getText does, and a stand-in font in
-- which every character is 7 px wide at either text size (the game's real widths were not measured). Expected values are worked out
-- by hand: the sentences that moved from the English file as it was before the rows were shortened.
--   lua5.1 tests/map/wording.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
if T.plain("the mod's English strings are read from the translation file") == false then return end
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
local D = T.ui()
T.localPlayer()
local strings = T.englishWords()
local function say(key, ...) return getText("UI_SecondNature_map_" .. key, ...) end

local Kit = require "SecondNature/Core/UI/Kit"
local Rows = require "SecondNature/Core/UI/Kit/Rows"
local Theme = require "SecondNature/Core/UI/Theme"
local Menu = require "SecondNature/Core/UI/Menu"
T.loadKeepingEnv("SecondNature/Map/Game")
local Fuel = require "SecondNature/Map/Fuel"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Actions = require "SecondNature/Map/UI/Actions"
local Dock = require "SecondNature/Map/UI/Dock"

-- The font of each text size: 7 px a character whether it is the small font or the larger one (the stand-in's larger font is one
-- px wider a character, so the large setting starts one px narrower).
local function size(large)
    if large then D.font(6, 12) else D.font(7, 12) end
    Theme.forget()
    Theme.apply(large and "large" or "normal", "normal")
end
local function normal(text) return (string.gsub(text, "%s+", " ")) end

-- One line ------------------------------------------------------------------------------------------------------------
-- The narrowest the dock is: a third of a 1024 px map, 348, its list 346. A title or a tag is one line there, not cut. A row with an
-- icon has less room than one without. A row is drawn in a list of that width, and what is drawn must be the whole text.
local NARROW = 346
local function drawnWhole(row, text)
    D.reset()
    local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list:setWidth(NARROW) list:setHeight(400)
    list:setRows({ row })
    list:prerender()
    for _, e in ipairs(D.texts_of(list)) do if e.text == text then return true end end
    return false
end

-- { what, text, icon }: every title and tag of a row the wording pattern was applied to, with an example of what fills the blanks.
local ONE_LINE = {
    -- The search field's notices: the tag is the row, the sentence is in its menu.
    { "roads not read", say("roadsMissing") },
    { "part of the index not read", say("indexMissing", "roads, loot") },
    { "vehicle models", say("modelsMissing") },
    { "recipes", say("recipesMissing") },
    { "fluids, traits and skills", say("defsMissing") },
    { "loot is off", say("lootOffShort") },
    { "loot is off outside regions with no name", say("lootOffShortNameless") },
    { "stops no building holds, in a route search", say("searchUncoveredUnknown", "12") },
    { "stops no building holds, in a trip", say("tripUnknownStops", "12") },
    { "pattern too slow", say("searchSlow") },
    { "too broad", say("searchTooBroad", "kind:item") },
    -- A value a field does not take: the title is short, the words the field takes are lines under it.
    { "a value a field does not take", say("searchBadValue", "evidence:rumour") },
    { "a straight leg that is close by", say("whyClose"), true },
    { "a straight leg that is shorter on foot", say("whyFoot"), true },
    { "coordinates", say("coordsSub"), true },
    -- The Navigate view and the route panel: what the quietest route goes by.
    { "fewest zombies, map and sightings", say("quietSightings", "12"), true },
    { "fewest zombies, sightings only", say("quietSightingsOnly", "12"), true },
    { "fewest zombies, nothing to go by", say("quietNone"), true },
    { "fewest zombies, map only", say("quietMapOnly"), true },
    { "fewest zombies, no sightings", say("quietNoSightings"), true },
    { "newest sighting", say("quietSightingsTag", "10 h 00 min"), true },
    { "so the shortest way", say("quietNoneTag"), true },
    { "sightings off", say("quietMapOnlyTag"), true },
    { "no sightings lately", say("quietNoSightingsTag"), true },
    -- The route panel's warnings.
    { "a stop before one it follows", say("orderBroken", "Farm", "Gas"), true },
    { "a locked stop in the way", say("orderBrokenTag"), true },
    { "a chosen road out of reach", say("conflict"), true },
    { "what keeps it out of reach", say("conflictTag"), true },
    { "left the planned way", say("offProposal", "3"), true },
    { "something in the way", say("offProposalTag"), true },
    { "a road choice no longer on the map", say("roadLost", "Main St"), true },
    { "a road choice not in use", say("roadLostTag"), true },
    -- The cards.
    { "nothing remembered", say("memoryNothing") },
    { "loot here, the longest tag", say("lootHere", say("lootTag_rule")) },
    { "loot is off", say("lootOffShort") },
}

for _, large in ipairs({ false, true }) do
    test("the titles and tags of the rows shortened by the wording pattern are one line at the dock's narrowest width" .. (large and ", with large text" or ""), function()
        size(large)
        for _, e in ipairs(ONE_LINE) do
            local icon = e[3] and "map_skull" or nil
            assert(drawnWhole({ title = e[2], icon = icon }, e[2]), string.format("%s is cut as a title: %s", e[1], e[2]))
            assert(drawnWhole({ title = "x", sub = e[2], icon = icon }, e[2]), string.format("%s is cut as a tag: %s", e[1], e[2]))
        end
        size(false)
    end)
end

-- The card's header: the title above and the subtitle beside the icon, as Dock:prerender draws them: the distance and direction, then
-- the state of the search, from the icon to 10 px short of the edge. The dock on a 1024 px map is the narrowest it is.
for _, large in ipairs({ false, true }) do
    test("the card's header with the longest of what comes before the state is one line at the dock's narrowest width" .. (large and ", with large text" or ""), function()
        size(large)
        D.reset()
        local map = ISPanel:new(0, 0, 1024, 600)
        map:initialise() map:instantiate()
        map.playerNum = 0
        local dock = Dock:new(map)
        dock:initialise()
        map:addChild(dock)
        dock.buttonCount = 0
        dock:layout()
        -- "12.5 km NW", then two figures of two digits.
        local header = "12.5 km NW" .. "  -  " .. say("searchedOfBelow", "12", "20")
        dock.view = { title = "A building", sub = header, icon = "map_skyscraper", rows = {} }
        dock.head = 60
        dock:prerender()
        local found = false
        for _, e in ipairs(D.texts_of(dock)) do if e.text == header then found = true end end
        assert(found, string.format("the header is cut in a dock %d wide: %s", dock.width, header))
        size(false)
    end)
end

-- Nothing true is dropped ---------------------------------------------------------------------------------------------
-- Each sentence is as it was in the English file before its row was shortened (copied from it, not from the code). The one that
-- named the former mod names the mod as it is now.
local MOVED = {
    roadsMissingWhy = "The roads could not be read from the game, so searches wait for them and routes use the roads read before; they are read again by themselves a few times, and whenever the game's data changes (the log says why)",
    indexMissingWhy = "Part of what Second Nature reads from the game could not be read (%1), so results may be missing; it is tried again by itself a few times, and whenever the game's data changes (the log says why)",
    modelsMissingWhy = "The game's vehicle models are not all read yet, or some could not be read, so some may be missing (the log says why)",
    recipesMissingWhy = "The game's recipes could not all be read, so some may be missing (the log says why)",
    searchUncoveredUnknownWhy = "%1 stops are not in or beside a building, so what they hold is not known",
    tripUnknownStopsWhy = "%1 stops are not in or beside a building and could not be checked",
    orderBrokenHelp = "A locked stop is in the way. Unlock it or change the rule from the stop's menu.",
    conflictHelp = "Roads you never drive or areas you never enter keep it out of reach. Choose what gives way.",
    quietMapOnlyHelp = "Zombies you have seen are not used (the setting is off). Places the map cannot be read for count as half dangerous, not as safe.",
    quietNoSightingsHelp = "You have not seen zombies yet, or not for long. A place nobody saw is not counted as safe.",
    fuelWhyNoTank = "This vehicle's tank cannot be read, so fuel is not known",
    fuelWhyWorking = "The route is still being worked out, so how much fuel it needs is not known yet.",
    fuelWhyUnlearned = "Fuel use not learned yet for this vehicle (%1 of %2 drives)",
    searchedOfBelowWhy = "%1 of at least %2 containers searched; a basement was never loaded to be counted",
    offProposalHelp = "Something may be in the way. Avoid this road if possible?",
    roadLostHelp = "It is not being used. Right-click to forget it.",
    searchSlowWhy = "That pattern takes too long to try on everything. Try a simpler one.",
    searchTooBroadWhy = "%1 matches too many things to look up together. Narrow it down.",
    memoryNothingWhy = "Nothing remembered yet: containers you look into are remembered here.",
    whyAvoided = "straight line: every way uses a road you avoid",
    fuelWhyUnlearnedTow = "Fuel use not learned yet for this vehicle with this trailer (%1 of %2 drives)",
}
test("the sentences behind the shortened rows are kept, word for word", function()
    for key, sentence in pairs(MOVED) do eq(strings["UI_SecondNature_map_" .. key], sentence, key) end
end)

test("the roads notice keeps that searches wait, and the door menu keeps the basement sentence", function()
    assert(string.find(say("roadsMissing"), "search waits", 1, true), say("roadsMissing"))
    local saved = Memory.totals
    Memory.totals = function() return { looted = 2, looked = 2, known = 5, complete = false, missing = 1 } end
    local ok, why = pcall(function()
        eq(Actions.searchedText("b"), "2 of 5+, basement unread")
        eq(Actions.searchedWhy("b"), "2 of at least 5 containers searched; a basement was never loaded to be counted")
    end)
    Memory.totals = saved
    if not ok then error(why, 0) end
    Memory.totals = function() return { looked = 2, known = 5, complete = true, missing = 0 } end
    eq(Actions.searchedWhy("b"), nil, "nothing to say when none is missing")
    -- A building with a basement under it and nothing counted yet has no "0 of at least 0".
    Memory.totals = function() return { looked = 0, known = 0, complete = false, missing = 1 } end
    eq(Actions.searchedWhy("b"), nil, "nothing counted, so nothing to say of a basement")
    Memory.totals = saved
end)

test("the map card's menu offers the basement sentence, only where there is something counted and a basement not", function()
    local entry
    for _, action in ipairs(Actions.place) do if action.id == "building" then entry = action end end
    assert(entry, "the building's entry of the place menu")
    local savedTotals, savedById = Memory.totals, World.byId
    World.byId = { b1 = { id = "b1", cx = 1, cy = 1 } }
    local ok, why = pcall(function()
        local ctx = { target = { building = "b1", kind = "building" } }
        local function row(list) for _, r in ipairs(list) do if r.id == "searchedWhy" then return r end end end
        Memory.totals = function() return { looked = 2, known = 5, complete = false, missing = 1 } end
        local r = row(entry.children(ctx))
        assert(r, "the row is in the menu")
        eq(r.when(), true)
        Memory.totals = function() return { looked = 0, known = 0, complete = false, missing = 1 } end
        eq(row(entry.children(ctx)).when(), false, "hidden while nothing is counted")
    end)
    Memory.totals, World.byId = savedTotals, savedById
    if not ok then error(why, 0) end
end)

test("what the quiet route went by before is still said: unseen is not safe, and sightings are places", function()
    local seen = say("quietSightingsHelp", "10 h 00 min")
    assert(string.find(seen, "A place you did not see is not counted as safe", 1, true), seen)
    assert(string.find(seen, "places where you saw zombies", 1, true), seen)
    assert(string.find(seen, "10 h 00 min ago", 1, true), seen)
    local none = say("quietNoneHelp")
    assert(string.find(none, "so the shortest way", 1, true) and string.find(none, "danger is off", 1, true) and string.find(none, "not seen zombies lately", 1, true), none)
end)

-- The fuel row ----------------------------------------------------------------------------------------------------------
local function distance(d) return string.format("%d m", d) end
test("a fuel line that is not known is a tag, and the explanation holds the whole sentence", function()
    local noTank = Fuel.lines({ state = "noTank", tiles = 100 }, say, distance)
    eq(noTank.title, "Fuel: tank cannot be read") eq(noTank.lines[1], "fuel not known")
    eq(noTank.why[2], "This vehicle's tank cannot be read, so fuel is not known")
    local working = Fuel.lines({ state = "working", tiles = 100 }, say, distance)
    eq(working.lines[1], "not known yet") eq(working.why[2], "The route is still being worked out, so how much fuel it needs is not known yet.")
    local unlearned = Fuel.lines({ state = "unlearned", tiles = 100, tank = 4, capacity = 10, n = 1, min = 3 }, say, distance)
    eq(unlearned.title, "Fuel use not learned yet") eq(unlearned.lines[1], "this vehicle: 1 of 3 drives") eq(unlearned.lines[2], "tank 40%")
    eq(unlearned.why[2], "Fuel use not learned yet for this vehicle (1 of 3 drives)")
    local towing = Fuel.lines({ state = "unlearned", tiles = 100, tank = 4, capacity = 10, n = 0, min = 3, towing = true }, say, distance)
    eq(towing.lines[1], "this vehicle with this trailer: 0 of 3 drives")
    eq(towing.why[2], "Fuel use not learned yet for this vehicle with this trailer (0 of 3 drives)")
end)

-- The row's menu ---------------------------------------------------------------------------------------------------------
test("a row with an explanation opens it as information rows, the whole sentence in order, and can be stepped to and highlighted", function()
    D.reset_all()
    Theme.forget()
    local sentence = say("roadsMissingWhy")
    local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list:setWidth(346) list:setHeight(400)
    list.surface = "results"
    local row = { title = say("roadsMissing"), explain = { sentence } }
    list:setRows(Dock.finish({ { kind = "head", text = "Head" }, row }))
    -- Stepping lands on it though it has no click of its own.
    eq(list:step(1), true) eq(list.index, 2)
    list:openMenu(2)
    local menu = getPlayerContextMenu(0)
    eq(menu:isVisible(), true, "the explanation was opened")
    local said = {}
    for _, option in ipairs(menu.options) do
        said[#said + 1] = option.name
        -- A line of a menu is at most 560 px in the menu's font (Medium by default, ISContextMenu:setFontFromOption) on a wide screen.
        assert(Theme.width(option.name, UIFont.Medium) <= 560, "a line is wider than a menu line: " .. option.name)
    end
    eq(normal(table.concat(said, " ")), sentence, "every word, in order")
    assert(#said > 1, "a long sentence is broken into lines")
    eq(#Actions.explainActions(nil), 0)
    -- A row with a menu of its own keeps it.
    menu:closeAll()
    local own
    local list2 = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list2:setWidth(346) list2:setHeight(400)
    list2:setRows(Dock.finish({ { title = "x", explain = { sentence }, menu = function() own = true end } }))
    list2:openMenu(1)
    eq(own, true)
end)

-- Go through the actual tab, layout and draw paths. A pending leg has no daylight
-- line, so its rules and state used to share one cut-to-fit subtitle.
test("a long route and the next stop keep their figures above the list even at 1024", function()
    require("SecondNature/Map/Dusk").env.read = function() return nil end
    local Route = require "SecondNature/Map/Route"
    local Trip = require "SecondNature/Map/Trip"
    local Travel = require "SecondNature/Map/Travel"
    local Game = require "SecondNature/Map/Game"
    local a = { id = 1, name = "North Railway Station Passenger Terminal", x = 9354, y = 0, z = 2,
        locked = true, optional = true, dwell = 10, approach = { x = 9300, y = 0 } }
    local b = { id = 2, name = "Farm", x = 12000, y = 0, z = 0 }
    Route.plan = { name = "Morning circuit", active = true, stops = { a, b }, vias = {}, avoid = {}, areas = {} }
    Route.legs = { { stop = a, length = 9354, startGap = 0, endGap = 0, roads = {}, direct = true },
        { stop = b, length = 2646, startGap = 0, endGap = 0, roads = {}, direct = true } }
    Route.length = 12000
    Route.env.driving = function() return true end
    Game.steadySpeed = function() return 12 end
    Travel.interval = function(n) return n * 0.8, n * 1.2 end
    local map = ISPanel:new(0, 0, 1024, 600)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local dock = Dock:new(map)
    dock:initialise() map:addChild(dock)
    local function show(tab)
        dock:chooseTab(tab)
        dock:sync()
        assert(dock.view and dock:tabName() == tab)
        D.reset()
        dock:prerender() dock.list:prerender()
        local parts = {}
        for _, e in ipairs(D.texts_of(dock)) do
            assert(e.x + e.w <= dock.width and e.y + e.h <= dock.list.y, "heading outside its box")
            if e.font == Theme.metrics().small then parts[#parts + 1] = e.text end
        end
        return normal(table.concat(parts, " "))
    end
    for _, large in ipairs({ false, true }) do
        size(large)
        Trip.view = { stop = a, remaining = 8470, seconds = 670, total = 11116, more = 1, direct = true, compass = "E" }
        local totals = show("plan")
        assert(totals:find("from earlier trips", 1, true) and totals:find("at this speed, no stops", 1, true), "totals:[" .. totals .. "]")
        assert(totals:find("plus 10 min at stops", 1, true), totals)
        eq(show("navigate"), a.name .. " - 8.5 km - 11 min (+1 stop)")
        Trip.view = nil
        Route.legs[1].pending = true
        show("plan")
        local lines = {}
        for _, e in ipairs(D.texts_of(dock.list)) do lines[#lines + 1] = e.text end
        assert(normal(table.concat(lines, " ")):find("vehicle left 55 m away - Working...", 1, true), "the pending state is missing")
        Route.legs[1].pending = nil
    end
    size(false)
    local skip, more = "UI_SecondNature_map_skipStop", "UI_SecondNature_map_more"
    local oldSkip, oldMore = strings[skip], strings[more]
    strings[skip], strings[more] = "Diesen Halt ueberspringen", "Weitere Optionen"
    show("navigate")
    strings[skip], strings[more] = oldSkip, oldMore
    for i = 1, dock.buttonCount do
        local b = dock.buttons[i]
        assert(b.x + b.width <= dock.width and b.y >= dock.list.y + dock.list.height - 0.01, b.title)
    end
end)

test("a fuel warning never runs past the half-screen strip", function()
    local Hud = require "SecondNature/Map/UI/Hud"
    local CoreHud = require "SecondNature/Core/UI/Hud"
    local Vehicles = require "SecondNature/Map/Vehicles"
    local Trip = require "SecondNature/Map/Trip"
    local view = { stop = { name = "Farm" }, direct = true, compass = "E", remaining = 650, seconds = 60, total = 650, more = 0, bearing = 0 }
    Trip.view = view
    Trip.current = function() return view end
    CoreHud.screen = function() return 0, 0, 1024, 600 end
    Vehicles.assess = function() return { state = "short", tank = 1, capacity = 100, need = { lo = 99 } } end
    D.font(9, 12) -- a wider face: ten pixels in the large setting
    Theme.forget() Theme.apply("large", "normal")
    local frame = ISPanel:new(0, 0, 1024, 600)
    frame:initialise() frame:instantiate()
    frame.num, frame.look = 0, { text = Theme.colors.text, muted = Theme.colors.dim }
    frame.DrawTextureAngle = function() end
    local player = T.localPlayer()
    local w, h = Hud.def.size(frame, player)
    D.reset()
    Hud.def.draw(frame, player, 0, 0, w, h)
    local parts = {}
    for _, e in ipairs(D.texts_of(frame)) do
        assert(e.x + e.w <= w and e.y + e.h <= h, e.text)
        parts[#parts + 1] = e.text
    end
    assert(normal(table.concat(parts, " ")):find("Fuel: may not reach (needs at least 99%, tank 1%)", 1, true))
    size(false)
end)

T.finish()
