-- Fixes for defects of game test batch 6 (NAV-04, NAV-14, QRY-01).
--  1. The area question's text was one 201-character line, wider than the screen. The question is composed with a line break between
--     the warning that a leg is left without a road and the question, and each paragraph is broken to the dialog's room, none cut.
--     (How a dialog sizes itself, centres, wraps and keeps its buttons on the screen is the core's, tests/core/ui/dialog.lua.)
--  2. A straight leg that is "close" or "shorter on foot" showed only "straight line" on the stop's row.
--  3. detour<100 answered "detour<100 can't be searched for"; the field takes near, short, long or far.
-- Two fonts stand in for the game's Small font, since the game's widths were measured for that one sentence only: every character 7 px
-- and every character 6 px (the proportion the game gave for the reported text, 5.69, lies between them). What is checked is what is
-- drawn. What reads the mod's English file runs in plain Lua only.
--   lua5.1 tests/map/lab_b6_fixes.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local game = T.installGame({})
local D = T.ui()
local player = T.localPlayer()
T.quietLog()
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
getClimateManager = function() return nil end
WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }

local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Query = require "SecondNature/Map/Query"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Actions = require "SecondNature/Map/UI/Actions"
local Dock = require "SecondNature/Map/UI/Dock"
local SearchBox = require "SecondNature/Map/UI/SearchBox"

-- The words a test reads in: the mod's English where the lane can read its file (plain Lua), else the keys with their arguments.
-- `E` is the English table or nil; `pick(english, keys)` is the expected text for the mode.
local E
local function mode() T.keyWords() E = T.englishWords() return E end
local function pick(english, keys) if E then return english end return keys end
local function words(text) return (string.gsub(string.gsub(text, "%s+", " "), "^ ", "")) end
local function font(px) D.font(px, 12) Theme.forget() end

-- The question on the screen: the dialog on top of the UI manager, with its lines as the dialog broke them.
local function dialog()
    local top = D.ui[#D.ui]
    return top and top.lua
end
local function closeDialog()
    local box = dialog()
    if box then D.key(Keyboard.KEY_ESCAPE) end
end

-- 1. The question -------------------------------------------------------------------------------------------------------------
-- The question as the code composes it for "Never go near here within 25 m" put over the only road of a leg to B: the warning that
-- the way is lost and then the question that comes after, from Actions.preview with a preview the router would give.
local function composed(adding, shown)
    local preview = { length = 200, before = 330, timed = 100, turns = 0, beforeTimed = 100, beforeTurns = 0, shown = shown or 330,
        broke = { { why = "avoided roads", stop = "B" } } }
    closeDialog()
    local ok, why = pcall(Actions.preview, "Never go near here within 25 m", nil, adding, function(done) done(preview) return true end, {})
    if not ok then error(why, 0) end
    local box = dialog()
    assert(box and box.lines, "one question")
    return box
end
-- The dialog's text, its lines joined by what the dialog broke them at.
local function lineText(box) return table.concat(box.lines, "\n") end

local function reported() return pick("This leaves the way to B without a road (the roads it needs are avoided; 1 leg in all), drawn as a straight line.\n"
    .. "Never go near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?",
    "brokeAsk(B,brokeAvoided())\neditAsk(Never go near here within 25 m,200 m,330 m)") end
local function question() return pick("Never go near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?",
    "editAsk(Never go near here within 25 m,200 m,330 m)") end

test("the question is composed as the report had it, a line break between the warning and the question, 1 leg said as 1 leg", function()
    mode()
    D.reset_all()
    D.screen.width = 1600
    font(7)
    local box = composed(false)
    -- The warning is a paragraph, the question one of its own: the break between them is kept, whatever the width.
    eq(words(table.concat(box.lines, " ")), words(reported()))
    eq(box.lines[#box.lines], question())
    closeDialog()
end)

for _, px in ipairs({ 7, 6 }) do
    test("the reported question is broken to the room a line has: every line fits, nothing is cut, the question is a line of its own at " .. px .. " px a character", function()
        mode()
        D.reset_all()
        D.screen.width = 1600
        font(px)
        local box = composed(false)
        -- A line may take 40% of 1600 = 640 px.
        for _, line in ipairs(box.lines) do
            assert(Theme.width(line, UIFont.Small) <= 640, "a line is wider than the room: " .. line)
        end
        eq(words(table.concat(box.lines, " ")), words(reported()), "every word is there, in order")
        eq(string.find(lineText(box), "...", 1, true), nil, "nothing was cut")
        eq(box.lines[#box.lines], question(), "the question is a line of its own")
        -- The warning is 113 characters: over one line of 640 px at either measure (113 x 6 = 678 px; x 7 = 791 px) and under two, so it takes
        -- two lines, and the question (85 characters, 510 and 595 px) one.
        if E then eq(#box.lines, 3) end
        closeDialog()
    end)
end

-- A stop added keeps where the comparison was made from, too (the length shown was from elsewhere than here).
test("a stop added keeps the sentence that says the route was measured from elsewhere", function()
    mode()
    D.reset_all()
    D.screen.width = 1600
    font(7)
    local text = lineText(composed(true, 500))
    eq(string.find(text, getText("UI_SecondNature_map_previewFromHere"), 1, true) ~= nil, true, text)
    assert(string.find(words(text), pick("Add it as a stop%?", "detourAsk")), text)
    closeDialog()
    eq(string.find(lineText(composed(true)), getText("UI_SecondNature_map_previewFromHere"), 1, true), nil, "and not when the length shown is the one here")
    closeDialog()
end)

test("a change of an edit measured from elsewhere says so too", function()
    mode()
    D.reset_all()
    D.screen.width = 1600
    font(7)
    local text = lineText(composed(false, 500))
    eq(string.find(text, getText("UI_SecondNature_map_previewFromHere"), 1, true) ~= nil, true, text)
    closeDialog()
    eq(string.find(lineText(composed(false)), getText("UI_SecondNature_map_previewFromHere"), 1, true), nil, "and not when the length shown is the one here")
    closeDialog()
end)

-- A stop added keeps the warning that a leg is left without a road.
test("a stop added is asked about with the warning that another leg is left without a road, first", function()
    mode()
    D.reset_all()
    D.screen.width = 1600
    font(7)
    local text = words(lineText(composed(true)))
    assert(string.find(text, pick("^This leaves the way to B without a road %(the roads it needs are avoided; 1 leg in all%), drawn as a straight line%.", "^brokeAsk%(B,brokeAvoided%(%)%)")), text)
    assert(string.find(text, pick("Add it as a stop%?$", "detourAsk%(Never go near here within 25 m,[^ ]+ m,[^ ]+ [^ ]+%)$")), text)
    closeDialog()
end)

test("1 leg and 2 legs, in the singular and the plural", function()
    if not mode() then T.skip("the mod's English is read in plain Lua only") end
    local one = getText("UI_SecondNature_map_brokeAsk", "B", "the roads it needs are avoided")
    local many = getText("UI_SecondNature_map_brokeAskMany", "B", "the roads it needs are avoided", "2")
    eq(one, "This leaves the way to B without a road (the roads it needs are avoided; 1 leg in all), drawn as a straight line.")
    eq(many, "This leaves the way to B without a road (the roads it needs are avoided; 2 legs in all), drawn as a straight line.")
    assert(not string.find(one .. many, "(s)", 1, true))
end)

-- 2. The stop's row ----------------------------------------------------------------------------------------------------------
-- The trip as the dock shows it: a real dock on a 1024 px map, the narrowest it is (a third of the map, 348 wide, its list 346).
local px, py = 0, 0
local function stopRow(why, length)
    Route.clear() Route.resetUndo()
    Route.env = { position = function() return px, py end, driving = function() return false end }
    Trip.env = { now = function() return 0 end, arrive = function() return 15 end }
    px, py = 0, 0
    Route.goTo({ name = "Far", x = length, y = 0 })
    local stop = Route.plan.stops[1]
    Route.legs = { { stop = stop, direct = true, why = why, length = length, startGap = 0, endGap = 0, roads = {}, pts = { 0, 0, length, 0 } } }
    D.reset()
    local map = ISPanel:new(0, 0, 1024, 600)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local dock = Dock:new(map)
    dock:initialise()
    map:addChild(dock)
    local before = #game.console
    dock:sync()
    for i = before + 1, #game.console do assert(not string.find(game.console[i], "guard.fault", 1, true), game.console[i]) end
    for _, row in ipairs(dock.list.rows) do if row.number then return row, dock end end
end
-- The row's lines in the dock's list, drawn at both text sizes: every line whole, in order.
local function composedRow(row, dock)
    for _, large in ipairs({ false, true }) do
        Theme.apply(large and "large" or "normal", "normal")
        D.reset()
        local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
        list:setWidth(346) list:setHeight(400)
        list:setRows({ row })
        list:prerender()
        local said = {}
        for _, e in ipairs(D.texts_of(list)) do
            if e.text ~= row.title and e.text ~= row.number and e.text ~= row.right and e.text ~= ">" then said[#said + 1] = e.text end
        end
        local want = {}
        for _, line in ipairs(row.lines) do want[#want + 1] = line end
        -- Every character, in order (a word wider than the room is broken between characters, which spaces would show).
        eq((string.gsub(table.concat(said), "%s", "")), (string.gsub(table.concat(want), "%s", "")), "every word, in order")
        for _, line in ipairs(said) do eq(string.find(line, "...", 1, true), nil, "a line is cut: " .. line) end
        eq(D.insideBoxes(list), #said + 1 + (row.number and 1 or 0), "everything drawn is inside the list")
        Theme.apply("normal", "normal")
    end
end

for _, size in ipairs({ 7, 6 }) do
    local what = " (" .. size .. " px a character)"
    test("a straight leg that is close by says so on a line of its own, with the sentence in the stop's menu" .. what, function()
        mode()
        D.reset_all()
        font(size)
        local row, dock = stopRow("close", 100)
        eq(row.sub, nil)
        eq(row.lines[1]:find("^100 m  %-  ") ~= nil, true, row.lines[1])
        eq(row.lines[2], pick("straight: close by", "whyClose()"))
        for _, line in ipairs(row.lines) do assert(not string.find(line, pick("straight line", "straightLine"), 1, true), "the plain label is not said as well") end
        -- Closer than 140 tiles (the router's own constant, Route.DIRECT) is close by.
        eq(Route.DIRECT, 140)
        eq(row.explain[1], pick("This stop is closer than 140 m on foot, so the leg is drawn as a straight line and no road is looked for.", "whyCloseWhy(140 m)"))
        composedRow(row, dock)
        -- It opens from the row's menu, in front of the place's own actions, word for word.
        row.menu(row, 0, 0, dock.list)
        local menu = getPlayerContextMenu(0)
        assert(menu:isVisible(), "the menu is open")
        local said, count = {}, 0
        for _, option in ipairs(menu.options) do
            if words(table.concat(said, " ")) == row.explain[1] then break end
            said[#said + 1] = option.name
            count = count + 1
        end
        eq(words(table.concat(said, " ")), row.explain[1]) eq(count >= 1, true)
        assert(#menu.options > count, "the place's actions follow")
        menu:closeAll()
    end)

    test("a straight leg that is shorter on foot says so on a line of its own, with the constant the router uses in the sentence" .. what, function()
        mode()
        D.reset_all()
        font(size)
        local row, dock = stopRow("shorter on foot", 1400)
        eq(row.sub, nil)
        eq(row.lines[2], pick("straight: shorter on foot", "whyFoot()"))
        eq(row.explain[1], pick("On foot, the way by road is more than 2.2 times as long as the straight line, so the leg is drawn as a straight line.", "whyFootWhy(2.2)"))
        eq(Route.FOOT_WAY, 2.2)
        composedRow(row, dock)
    end)

    test("the other straight legs keep their own words on the subtitle and have no explanation of this kind" .. what, function()
        mode()
        D.reset_all()
        font(size)
        local row = stopRow("no road nearby", 330)
        assert(string.find(row.sub or row.lines[1], pick("straight line: no road nearby", "whyNoRoad()"), 1, true))
        eq(row.explain, nil)
        row = stopRow("roads not ready", 330)
        assert(string.find(row.sub or row.lines[1], pick("straight line", "straightLine()"), 1, true))
        eq(row.explain, nil)
    end)
end

-- 3. A facet given a value it does not take ------------------------------------------------------------------------------------
local function answer(text)
    local tree, problem, detail = Query.parse(text)
    eq(tree, nil, text)
    return problem, detail
end

-- The row the search field shows for a query that is wrong, as SearchBox:show makes it.
local function shown(text)
    local problem, detail = answer(text)
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local box = SearchBox:new(map)
    box:initialise()
    map:addChild(box)
    box.entry:setText(text)
    box:show(text, { problem = problem, detail = detail, results = {}, total = 0 }, 0)
    return box.list.rows[1]
end

for _, size in ipairs({ 7, 6 }) do
    local what = " (" .. size .. " px a character)"
    test("detour<100 says which values the detour field takes, in lines under a short title that fits the dock" .. what, function()
        mode()
        D.reset_all()
        font(size)
        eq(answer("detour<100"), "value")
        local row = shown("detour<100")
        local takes = pick("detour takes near, short, long or far", "searchBadValues(detour,searchValuesList(near, short, long,far))")
        eq(row.title, pick("detour<100 can't be searched for", "searchBadValue(detour<100)"))
        eq(row.lines[1], takes)
        composedRow(row)
        eq(shown("detour:nearby").lines[1], takes)
        eq(shown("DETOUR>=3").lines[1], takes)
    end)

    test("the field with the longest list says all of it, in lines, none cut" .. what, function()
        mode()
        D.reset_all()
        font(size)
        local row = shown("state:foo")
        eq(row.title, pick("state:foo can't be searched for", "searchBadValue(state:foo)"))
        local all = "free, learned, locked, shown, hidden, default, changed, world, session, ok, off, stale, older, quarantined, absent, error, incompatible"
        eq(row.lines[1], pick("state takes " .. all .. " or unapproved", "searchBadValues(state,searchValuesList(" .. all .. ",unapproved))"))
        assert(#row.lines[1] > 100, "longer than a row's title can be")
        composedRow(row)
    end)
end

test("any facet with a set of values says them, in the words the field has", function()
    mode()
    D.reset_all()
    eq(shown("is:bogus").lines[1], pick("is takes seen or saved", "searchBadValues(is,searchValuesList(seen,saved))"))
    eq(shown("access:ajar").lines[1], pick("access takes open or closed", "searchBadValues(access,searchValuesList(open,closed))"))
    eq(shown("fresh:never").lines[1], pick("fresh takes day, week or older", "searchBadValues(fresh,searchValuesList(day, week,older))"))
    eq(shown("evidence:rumour").lines[1], pick("evidence takes seen, likely, listed, saved, map or definition",
        "searchBadValues(evidence,searchValuesList(seen, likely, listed, saved, map,definition))"))
end)

test("a field that takes numbers or any text keeps the old message, with no lines", function()
    mode()
    D.reset_all()
    for _, text in ipairs({ "age:old", "cat<3", "has:in" }) do
        local row = shown(text)
        eq(row.title, pick(text .. " can't be searched for", "searchBadValue(" .. text .. ")")) eq(row.lines, nil)
    end
end)

test("the words a field takes are read from the field itself, and what the parser accepts is exactly that list", function()
    local field, list = Query.valuesOf("detour<100")
    eq(field, "detour") eq(table.concat(list, ","), "near,short,long,far")
    eq(Query.valuesOf("age:old"), nil) eq(Query.valuesOf("nonsense"), nil) eq(Query.valuesOf(nil), nil)
    for name, spec in pairs(Query.FIELDS) do
        eq(spec.values ~= nil, spec.order ~= nil, name .. ": a field with words lists them")
        if spec.order then
            local n = 0
            for _ in pairs(spec.values) do n = n + 1 end
            eq(n, #spec.order, name .. ": the same number of words")
            for _, v in ipairs(spec.order) do eq(spec.values[v], true, name .. ": " .. v) end
            -- The parser takes each of them and not the next word.
            for _, v in ipairs(spec.order) do assert(Query.parse(name .. ":" .. v), name .. ":" .. v) end
            eq(select(2, Query.parse(name .. ":zzzz")), "value", name)
        end
    end
end)

T.finish()
