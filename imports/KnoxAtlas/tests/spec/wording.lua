-- The wording pattern (docs/developing.md, "Wording"): a row carries a short tag for its state and the full sentence is the row's
-- explanation. Run with the mod's own English strings, with %1 and %2 put in as getText does, and a stand-in font in which every
-- character is 7 px wide (the game's real widths were not measured here). Expected values are worked out by hand: the room of a row from
-- the dock's narrow width, and the sentences that moved from the English file as it was before the rows were shortened.
--   lua5.1 tests/run.lua [path to the game's media folder] wording
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
T.quietLog()
T.installGame({})
T.installFonts()
package.preload["ISUI/ISPanelJoypad"] = function() return true end
package.preload["ISUI/ISButton"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
ISPanel = ISPanelJoypad
getTexture = function() return {} end
isClient = function() return false end
T.loadKeepingEnv("KnoxAtlas/Game")
local Rows = require "KnoxAtlas/ui/Rows"
local Theme = require "KnoxAtlas/ui/Theme"
local Fuel = require "KnoxAtlas/Fuel"

local strings
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    strings = assert(Json.decode(f:read("*a")))
    f:close()
end
local function say(key, ...)
    local text = assert(strings["UI_KnoxAtlas_" .. key], key)
    for i, v in ipairs({ ... }) do text = string.gsub(text, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
    return text
end

-- One line ------------------------------------------------------------------------------------------------------------
-- The narrowest the dock is (route_fuel_dusk.lua uses the same widths): a title or a tag is one line there, not cut. A row with an
-- icon has less room than one without.
local NARROW = 346
local function room(icon)
    local x, right = Rows.textSpan({ icon = icon and "map_skull" or nil }, NARROW, Theme.row)
    return right - x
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
-- The card's header: the title above and the subtitle beside the icon, as Dock:prerender draws them: the distance and direction, then the
-- state of the search, from the icon to 10 px short of the edge.
local function headerRoom() return NARROW - (Theme.pad + 34) - 10 end

-- Both text sizes. The stand-in font is as wide whatever the size (the game's Medium font is wider than its Small one, and was not
-- measured here), so what the large setting changes in this test is the padding.
for _, large in ipairs({ false, true }) do
    test("the titles and tags of the rows shortened by the wording pattern are one line at the dock's narrowest width" .. (large and ", with large text" or ""), function()
        Theme.apply(large, false)
        for _, e in ipairs(ONE_LINE) do
            local w = Theme.width(e[2])
            assert(w <= room(e[3]), string.format("%s is %d px, the room is %d: %s", e[1], w, room(e[3]), e[2]))
        end
        -- A header with the longest of what comes before the state: "12.5 km NW", then two figures of two digits.
        local header = "12.5 km NW" .. "  -  " .. say("searchedOfBelow", "12", "20")
        assert(Theme.width(header) <= headerRoom(), string.format("the header is %d px, the room is %d: %s", Theme.width(header), headerRoom(), header))
        Theme.apply(false, false)
    end)
end

test("the room is what the dock gives: 326 px beside nothing, 292 px beside an icon at 346 px; 322 and 288 with large text's padding", function()
    -- 346 less the padding on both sides (8 + 8 + 4 = 20) is 326; an icon takes 28 and 6 more.
    eq(room(false), 326) eq(room(true), 292) eq(headerRoom(), 294)
    Theme.apply(true, false)
    eq(room(false), 322) eq(room(true), 288) eq(headerRoom(), 292)
    Theme.apply(false, false)
end)

-- Nothing true is dropped ---------------------------------------------------------------------------------------------
-- Each sentence is as it was in the English file before its row was shortened (copied from it, not from the code).
local MOVED = {
    roadsMissingWhy = "The roads could not be read from the game, so searches wait for them and routes use the roads read before; they are read again by themselves a few times, and whenever the game's data changes (the log says why)",
    indexMissingWhy = "Part of what KnoxAtlas reads from the game could not be read (%1), so results may be missing; it is tried again by itself a few times, and whenever the game's data changes (the log says why)",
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
    for key, sentence in pairs(MOVED) do eq(strings["UI_KnoxAtlas_" .. key], sentence, key) end
end)

test("the roads notice keeps that searches wait, and the door menu keeps the basement sentence", function()
    assert(string.find(say("roadsMissing"), "search waits", 1, true), say("roadsMissing"))
    local Actions = require "KnoxAtlas/ui/Actions"
    local Memory = require "KnoxAtlas/Memory"
    local saved = Memory.totals
    Memory.totals = function() return { looted = 2, looked = 2, known = 5, complete = false, missing = 1 } end
    local ok, why = pcall(function()
        local old = getText
        getText = function(key, ...) return say((string.gsub(key, "^UI_KnoxAtlas_", "")), ...) end
        eq(Actions.searchedText("b"), "2 of 5+, basement unread")
        eq(Actions.searchedWhy("b"), "2 of at least 5 containers searched; a basement was never loaded to be counted")
        getText = old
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
    local Actions = require "KnoxAtlas/ui/Actions"
    local Memory = require "KnoxAtlas/Memory"
    local World = require "KnoxAtlas/World"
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
    local Actions = require "KnoxAtlas/ui/Actions"
    local sentence = say("roadsMissingWhy")
    local opened
    local list = setmetatable({ rows = {}, scroll = 0, height = 400, index = 0, surface = "results",
        getAbsoluteX = function() return 0 end, getAbsoluteY = function() return 0 end,
        openActions = function(actions, ctx, sx, sy) opened = { actions = actions, ctx = ctx } return true end }, { __index = Rows })
    local row = { title = say("roadsMissing"), explain = { sentence }, top = 0, height = 38 }
    list.rows = { { header = true, title = "Head", top = 0, height = 22 }, row }
    list:openMenu(2)
    assert(opened, "the explanation was opened")
    eq(opened.ctx.surface, "results")
    local said = {}
    for _, action in ipairs(opened.actions) do
        eq(action.info, true, "every row is information")
        said[#said + 1] = action.label
        -- A line of a menu is at most 560 px in the menu's font (Medium by default, ISContextMenu:setFontFromOption) on a wide screen.
        assert(Theme.width(action.label, UIFont.Medium) <= 560, "a line is wider than a menu line: " .. action.label)
    end
    eq((string.gsub(table.concat(said, " "), "%s+", " ")), sentence, "every word, in order")
    assert(#said > 1, "a long sentence is broken into lines")
    -- Stepping lands on it though it has no click of its own.
    eq(list:step(1), true) eq(list.index, 2)
    eq(Actions.explainActions(nil)[1], nil)
    -- A row with a menu of its own keeps it.
    local own
    row.menu = function() own = true end
    list:openMenu(2)
    eq(own, true) eq(#opened.actions, #said)
end)

T.finish()
