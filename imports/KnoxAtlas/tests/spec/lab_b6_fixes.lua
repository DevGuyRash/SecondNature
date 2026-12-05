-- Fixes for defects of game test batch 6 (docs: tools/trace.py rows NAV-04, NAV-14, QRY-01). Not checked in the game.
--  1. The area question's dialog was wider than the screen. In the game (1600x900, font size option 2, the Small font) the sentence
--     "This leaves the way to B without a road (the roads it needs are avoided; 1 leg(s) in all), drawn as a straight line. Never go
--     near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?" is 201 characters and 1143 px, and the dialog
--     was 1153 px wide (left 610, right 1763), so the sentence was cut after "200 m".
--  2. A straight leg that is "close" or "shorter on foot" showed only "straight line" on the stop's row.
--  3. detour<100 answered "detour<100 can't be searched for"; the field takes near, short, long or far.
-- Two fonts stand in for the game's Small font, since the game's widths were measured for that one sentence only: every character 7 px
-- (the stand-in of the other specs) and every character 1143 / 201 px, the proportion the game gave for the reported text. What is
-- checked is what is drawn: the text a dialog is given, split at its line breaks, measured line by line, and the size the game's own
-- ISModalDialog.CalcSize gives it (loaded from the game's media folder when the spec is given it, else a copy of its Lua).
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b6_fixes
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
T.quietLog()
T.installGame({})
T.installFonts()
local STAND, GAME = 7, 1143 / 201
local function useFont(px)
    getTextManager = function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * px end } end
end
package.preload["ISUI/ISPanelJoypad"] = function() return true end
package.preload["ISUI/ISButton"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
package.preload["ISUI/ISTextEntryBox"] = function() return true end
ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
ISPanel = ISPanelJoypad
getTexture = function() return {} end
isClient = function() return false end
T.loadKeepingEnv("KnoxAtlas/Game")
local Ask = require "KnoxAtlas/ui/Ask"
local Theme = require "KnoxAtlas/ui/Theme"
local Query = require "KnoxAtlas/Query"
local Route = require "KnoxAtlas/Route"
local Game = require "KnoxAtlas/Game"
local Actions = T.loadKeepingEnv("KnoxAtlas/ui/Actions")

local strings
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    strings = assert(Json.decode(f:read("*a")))
    f:close()
end
local function english(key, ...)
    local text = assert(strings[key], key)
    for i, v in ipairs({ ... }) do text = string.gsub(text, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
    return text
end

-- 1. The dialogs ------------------------------------------------------------------------------------------------------------
-- The game's ISModalDialog.CalcSize: from its Lua when the media folder is given, else a copy of it (UIFont.Small, 10 px of padding,
-- a button 100 px wide). The game's Lua calls String.split, which the stand-in does at line breaks (the regex "\n").
local calcSize, calcSource
do
    string.split = string.split or function(s, _)
        local out = {}
        for part in string.gmatch(s .. "\n", "(.-)\n") do out[#out + 1] = part end
        return out
    end
    local media = arg and arg[1]
    local chunk = media and media ~= "" and loadfile(media .. "/lua/client/ISUI/ISModalDialog.lua")
    if chunk then
        useFont(STAND)
        chunk()
        calcSize, calcSource = ISModalDialog.CalcSize, "the game's"
    else
        calcSource = "a copy of the game's"
        calcSize = function(width, height, text)
            local textWid = 0
            for line in string.gmatch(text .. "\n", "(.-)\n") do textWid = math.max(textWid, getTextManager():MeasureStringX(UIFont.Small, line)) end
            local need = math.max(textWid + 10, 100 * 2 + 10 * 3 + 2)
            if width < need then width = need end
            -- The game's height: 20 above, the text, 20, a button 25 high and 10 below (media/lua/client/ISUI/ISModalDialog.lua).
            local textHgt = 12 * #string.split(text, "\\n")
            if height < 20 + textHgt + 20 + 25 + 10 then height = 20 + textHgt + 20 + 25 + 10 end
            return width, height
        end
    end
end

local screenWidth = 1600
getCore = function() return { getScreenWidth = function() return screenWidth end, getScreenHeight = function() return 900 end, getOptionContextMenuFont = function() return "Medium" end } end
local made
-- ISModalDialog.initialise/onClick and inherited ISUIElement methods, verified in vanilla Lua.
-- Missing names stay nil, so an invented method cannot silently pass.
local modal = {}
function modal:initialise() self.initialised = true end
function modal:addToUIManager() assert(self.initialised, "initialise before addToUIManager") self.visible = true end
function modal:setAlwaysOnTop(value) self.alwaysOnTop = value end
function modal:setWantKeyEvents(value) self.wantKeyEvents = value end
function modal:isVisible() return self.visible == true end
function modal:onClick(button) self.visible = false if self.onclick then self.onclick(nil, button) end end
ISModalDialog = {
    CalcSize = calcSize,
    -- As the game's ISModalDialog:new: the size is CalcSize's of the text, and the position is the one given.
    new = function(_, x, y, w, h, text, yesno, target, onclick)
        local width, height = calcSize(w, h, (string.gsub(text, "\\n", "\n")))
        made = { text = text, x = x, y = y, width = width, height = height, yesno = yesno }
        return setmetatable({ onclick = onclick, yes = { internal = "YES" }, no = { internal = "NO" }, ok = { internal = "OK" } }, { __index = modal })
    end,
}
JoypadState = { players = {} }
-- The key codes the game's Keyboard class holds (LWJGL), which a question now reads for its keys (Ask.keys).
Keyboard = { KEY_ESCAPE = 1, KEY_1 = 2, KEY_2 = 3, KEY_RETURN = 28, KEY_NUMPADENTER = 156, isKeyDown = function() return false end }

local function linesOf(text)
    local out = {}
    for line in string.gmatch(text .. "\n", "(.-)\n") do out[#out + 1] = line end
    return out
end
local function words(text) return (string.gsub(string.gsub(text, "%s+", " "), "^ ", "")) end

-- The question as the code composes it for "Never go near here within 25 m" put over the only road of a leg to B: the warning that the
-- way is lost and then the question that comes after, from Actions.preview with a preview the router would give.
local function composed(adding, shown)
    local saved, savedDistance, savedGetText = Ask.confirm, Game.distance, getText
    local asked = {}
    Ask.confirm = function(_, text) asked[#asked + 1] = text end
    Game.distance = function(d) return string.format("%d m", math.floor(d + 0.5)) end
    getText = function(key, ...) return english(key, ...) end
    local preview = { length = 200, before = 330, timed = 100, turns = 0, beforeTimed = 100, beforeTurns = 0, shown = shown or 330,
        broke = { { why = "avoided roads", stop = "B" } } }
    local ok, why = pcall(Actions.preview, "Never go near here within 25 m", nil, adding, function(done) done(preview) return true end, {})
    Ask.confirm, Game.distance, getText = saved, savedDistance, savedGetText
    if not ok then error(why, 0) end
    eq(#asked, 1, "one question")
    return asked[1]
end

local REPORTED = composed(false)

test("the question is composed as the report had it, a line break between the warning and the question, 1 leg said as 1 leg", function()
    eq(REPORTED, "This leaves the way to B without a road (the roads it needs are avoided; 1 leg in all), drawn as a straight line.\n"
        .. "Never go near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?")
end)

for _, px in ipairs({ STAND, GAME }) do
    local what = " (" .. string.format("%.2f", px) .. " px a character)"
    test("the reported question is a dialog narrower than the screen, centred, and every line drawn fits it" .. what, function()
        useFont(px)
        screenWidth = 1600
        -- Not wrapped, as it was: one line of the sentence, wider than the 1600 px of the screen at the game's measure (1143 + 10 px).
        local unwrapped = calcSize(380, 120, words(REPORTED))
        assert(unwrapped > 1000, "the sentence on one line makes a dialog " .. unwrapped .. " px wide")
        Ask.confirm("test.ask", REPORTED, function() end)
        -- A line may take 40% of 1600 = 640 px, so the dialog is at most 650 px: inside the screen, not 1153 px wide.
        assert(made.width <= 650, "the dialog is " .. made.width .. " px wide")
        eq(made.x + made.width / 2, 800, "centred on the screen")
        eq(made.y + made.height / 2, 450, "centred on the screen, up and down")
        local lines = linesOf(made.text)
        for _, line in ipairs(lines) do assert(getTextManager():MeasureStringX(UIFont.Small, line) <= 640, "a line is " .. line) end
        assert(made.width >= getTextManager():MeasureStringX(UIFont.Small, lines[1]), "the dialog holds its longest line")
        eq(words(made.text), words(REPORTED), "every word is there, in order")
        eq(string.find(made.text, "...", 1, true), nil, "nothing was cut")
        -- The warning is a paragraph, then the question is a line of its own. The warning is 113 characters: over one line of 640 px at either
        -- measure (113 x 5.69 = 643 px; x 7 = 791 px) and under two, so it takes two lines, and the question (85 characters, 484 and 595 px) one.
        eq(#lines, 3)
        eq(lines[3], "Never go near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?")
    end)
end

test("the dialog's width is worked out by " .. calcSource .. " ISModalDialog.CalcSize", function()
    useFont(STAND)
    -- Three lines of 10 and 500 and 20 characters at 7 px: 3500 + 10 for the widest; the least is 2 x 100 + 3 x 10 + 2 = 232.
    eq(calcSize(380, 120, string.rep("x", 10) .. "\n" .. string.rep("x", 500) .. "\n" .. string.rep("x", 20)), 3510)
    eq(calcSize(380, 120, "Remove Bravo?"), 380)
    eq(calcSize(100, 120, "Remove Bravo?"), 232)
end)

test("a question of many lines is centred up and down on the height the game gives it, which is over 120 px", function()
    useFont(STAND)
    screenWidth = 1600
    -- Eight lines of 12 px: 20 + 96 + 20 + 25 + 10 = 171.
    Ask.confirm("test.ask", "a\nb\nc\nd\ne\nf\ng\nh", function() end)
    eq(made.height, 171)
    eq(made.y + made.height / 2, 450) eq(made.x + made.width / 2, 800)
end)

test("a short question stays the dialog's own 380 px, the text it logs is the one it was given, and it is centred", function()
    useFont(STAND)
    screenWidth = 1600
    Ask.confirm("test.ask", "Remove Bravo?", function() end)
    eq(made.text, "Remove Bravo?") eq(made.width, 380) eq(made.x + made.width / 2, 800)
end)

test("on a narrower screen a line is at most 370 px, and the least of 40% of the screen and the screen less 40", function()
    useFont(STAND)
    screenWidth = 800
    eq(Ask.maxTextWidth(), 370) -- 40% is 320, under the dialog's 380 less its padding
    Ask.confirm("test.ask", REPORTED, function() end)
    assert(made.width <= 380, "the dialog is " .. made.width)
    eq(made.x + made.width / 2, 400)
    screenWidth = 400
    eq(Ask.maxTextWidth(), 360)
    -- One word wider than any line is cut, not allowed to widen the dialog.
    for _, line in ipairs(linesOf(Ask.wrap("a " .. string.rep("x", 200) .. " b", 360))) do assert(getTextManager():MeasureStringX(UIFont.Small, line) <= 360, line) end
    screenWidth = 1600
end)

test("a text breaks only where it says so: not at a full stop inside a name, a blank line stays", function()
    useFont(STAND)
    screenWidth = 1600
    eq(Ask.wrap("Go to St. Mary's Church. Apply it?"), "Go to St. Mary's Church. Apply it?")
    eq(Ask.wrap("one\n\ntwo"), "one\n\ntwo")
    eq(Ask.wrap("one\\n\\ntwo"), "one\n\ntwo")
    eq(Ask.wrap("one\ntwo\n"), "one\ntwo")
    -- A name whose full stop would end a line is not cut off from the rest of it: a line breaks between words only.
    eq(Ask.wrap("Take the road by St. Mary's Church", 7 * 20), "Take the road by St.\nMary's Church")
end)

test("Ask.tell wraps its text and is centred, as Ask.confirm does", function()
    useFont(GAME)
    screenWidth = 1600
    Ask.tell("test.tell", REPORTED)
    assert(made.width <= 650, "the dialog is " .. made.width)
    eq(made.x + made.width / 2, 800)
    eq(words(made.text), words(REPORTED))
end)

-- Ask.choose draws its own panel and its own buttons, in the font the settings give (Theme.small), recorded here.
local function choose(label1, label2)
    local panel
    local realPanel, realButton = ISPanel, ISButton
    ISPanel = { new = function(_, x, y, w, h) panel = setmetatable({ x = x, y = y, width = w, height = h, buttons = {} }, { __index = { initialise = function() end, addChild = function() end,
        addToUIManager = function() end, setAlwaysOnTop = function() end, setWantKeyEvents = function() end } }) return panel end }
    ISButton = { new = function(_, x, y, w, h, label)
        local b = setmetatable({ x = x, y = y, bw = w, bh = h, label = label }, { __index = { initialise = function() end } })
        panel.buttons[#panel.buttons + 1] = b
        return b
    end }
    Theme.small = UIFont.Small
    -- The mod's own words in the mod's English (each answer's button says the key that gives it: Ask.choose); the game's (Cancel) by key.
    local realText = getText
    getText = function(key, ...) if string.find(key, "^UI_KnoxAtlas_") then return english(key, ...) end return key end
    local ok, why = pcall(Ask.choose, "test.choose", english("UI_KnoxAtlas_exportAsk", "5 places", "2 routes", "1 collection", "3 hidden places"), label1, function() end, label2, function() end)
    ISPanel, ISButton, getText = realPanel, realButton, realText
    if not ok then error(why, 0) end
    return panel
end

for _, px in ipairs({ STAND, GAME }) do
    for _, screen in ipairs({ 800, 1024, 1600 }) do
        test("the export question's buttons keep their whole labels and lie inside a panel that is inside the screen, at " .. screen .. " px" .. " (" .. string.format("%.2f", px) .. " px a character)", function()
            useFont(px)
            screenWidth = screen
            local panel = choose(english("UI_KnoxAtlas_exportPlain"), english("UI_KnoxAtlas_exportFull"))
            eq(panel.buttons[1].label, "1. Names and positions only") eq(panel.buttons[2].label, "2. Everything") eq(panel.buttons[3].label, "UI_Cancel", "the stand-in getText says the key")
            assert(panel.width <= screen - 40, "the panel is " .. panel.width .. " px")
            eq(panel.x + panel.width / 2, screen / 2, "centred")
            for _, b in ipairs(panel.buttons) do
                assert(b.x >= 0 and b.x + b.bw <= panel.width, "a button is outside the panel: " .. b.label)
                assert(getTextManager():MeasureStringX(UIFont.Small, b.label) + 24 <= b.bw, "a button is narrower than its label: " .. b.label)
                assert(b.y + b.bh <= panel.height, "a button is below the panel")
            end
            -- The question's own text is broken at its lines and to 40% of the screen, whatever the buttons need.
            screenWidth = 1600
        end)
    end
end

test("buttons that cannot be three in a row on the screen are stacked, whole, one under another", function()
    useFont(STAND)
    screenWidth = 400 -- "1. Names and positions only" is 189 + 24 = 213 px a button: three and 40 px of padding need 679 px, the screen less 40 has 360
    local panel = choose(english("UI_KnoxAtlas_exportPlain"), english("UI_KnoxAtlas_exportFull"))
    eq(panel.buttons[1].label, "1. Names and positions only")
    assert(panel.width <= 360, "the panel is " .. panel.width)
    for i, b in ipairs(panel.buttons) do
        assert(b.x >= 0 and b.x + b.bw <= panel.width, "a button is outside the panel")
        assert(b.y + b.bh <= panel.height, "a button is below the panel")
        if i > 1 then assert(b.y >= panel.buttons[i - 1].y + panel.buttons[i - 1].bh, "the buttons overlap") end
    end
    screenWidth = 1600
end)

test("a label is cut only when it cannot fit the screen at all", function()
    useFont(STAND)
    screenWidth = 400 -- one button can be 400 - 80 = 320 px, its label 296 px, which is 42 characters at 7 px: "1. " and 39
    local fits = string.rep("a", 39)
    eq(choose(fits, "Second").buttons[1].label, "1. " .. fits)
    local panel = choose(string.rep("a", 60), "Second")
    assert(string.find(panel.buttons[1].label, "...", 1, true), "cut")
    assert(panel.buttons[1].bw <= 320)
    screenWidth = 1600
end)

-- A stop added keeps where the comparison was made from, too (the length shown was from elsewhere than here).
test("a stop added keeps the sentence that says the route was measured from elsewhere", function()
    local text = composed(true, 500)
    local lines = linesOf(text)
    eq(lines[#lines], english("UI_KnoxAtlas_previewFromHere"))
    assert(string.find(text, "Add it as a stop%?"), text)
    eq(string.find(composed(true), english("UI_KnoxAtlas_previewFromHere"), 1, true), nil, "and not when the length shown is the one here")
end)

-- A stop added keeps the warning that a leg is left without a road.
test("a stop added is asked about with the warning that another leg is left without a road, first", function()
    local text = composed(true)
    eq(linesOf(text)[1], "This leaves the way to B without a road (the roads it needs are avoided; 1 leg in all), drawn as a straight line.")
    assert(string.find(text, "^This leaves the way to B without a road"), text)
    assert(string.find(text, "Add it as a stop%?$"), text)
    eq(#linesOf(text) >= 2, true)
end)

test("1 leg and 2 legs, in the singular and the plural", function()
    local one = english("UI_KnoxAtlas_brokeAsk", "B", "the roads it needs are avoided")
    local many = english("UI_KnoxAtlas_brokeAskMany", "B", "the roads it needs are avoided", "2")
    eq(one, "This leaves the way to B without a road (the roads it needs are avoided; 1 leg in all), drawn as a straight line.")
    eq(many, "This leaves the way to B without a road (the roads it needs are avoided; 2 legs in all), drawn as a straight line.")
    assert(not string.find(one .. many, "(s)", 1, true))
end)

-- 2. The stop's row ----------------------------------------------------------------------------------------------------------
local Dock = require "KnoxAtlas/ui/Dock"
local Rows = require "KnoxAtlas/ui/Rows"
local Menus = require "KnoxAtlas/ui/Menus"
local Dusk = require "KnoxAtlas/Dusk"

local function stopRow(why, length)
    Route.clear() Route.resetUndo()
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return false end
    Route.goTo({ name = "Far", x = length, y = 0 })
    local stop = Route.plan.stops[1]
    Route.legs = { { stop = stop, direct = true, why = why, length = length, startGap = 0, endGap = 0, roads = {}, pts = { 0, 0, length, 0 } } }
    local view = Dock.tripView()
    for _, row in ipairs(view.rows) do if row.number then return row end end
end

local function withEnglish(fn)
    local saved, savedDistance, savedTime, savedPlayer = getText, Game.distance, getGameTime, Game.player
    getText = function(key, ...) return english(key, ...) end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    Game.distance = function(d) return string.format("%d m", math.floor(d + 0.5)) end
    Game.player = function() return nil end
    local savedRead = Dusk.env.read
    Dusk.env.read = function() return { tod = 12, dawn = 6, dusk = 19, perSecond = 24 / 3600 } end
    local ok, why = pcall(fn)
    Dusk.env.read, Game.player = savedRead, savedPlayer
    getText, Game.distance, getGameTime = saved, savedDistance, savedTime
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end

local function has(list, text)
    for _, line in ipairs(list or {}) do if string.find(line, text, 1, true) then return line end end
end

-- The room of the stop's row at the dock's narrowest width (346 px), both text sizes and both fonts: its lines break between words,
-- none is wider than the room, none is cut, and every word of the row's lines is drawn.
local function composedRow(row)
    for _, large in ipairs({ false, true }) do
        Theme.apply(large, false)
        local x, right = Rows.textSpan(row, 346, Theme.row)
        local room = right - x
        Rows.layout(row, 346)
        assert(Theme.width(row.title) <= room, "the title is cut: " .. row.title)
        local said = {}
        for _, line in ipairs(row.wrapped) do
            assert(Theme.width(line) <= room, string.format("a line is %d px, the room is %d: %s", Theme.width(line), room, line))
            assert(not string.find(line, "...", 1, true), "a line is cut: " .. line)
            said[#said + 1] = line
        end
        local want = {}
        for _, line in ipairs(row.lines) do want[#want + 1] = line end
        eq(words(table.concat(said, " ")), words(table.concat(want, " ")), "every word, in order")
        Theme.apply(false, false)
    end
end

for _, px in ipairs({ STAND, GAME }) do
    local what = " (" .. string.format("%.2f", px) .. " px a character)"
    test("a straight leg that is close by says so on a line of its own, with the sentence in the stop's menu" .. what, function()
        useFont(px)
        withEnglish(function()
            local row = stopRow("close", 100)
            eq(row.sub, nil)
            eq(row.lines[1], "100 m  -  " .. row.lines[1]:match("%-  (.*)$"))
            eq(row.lines[2], "straight: close by")
            assert(not has(row.lines, "straight line"), "the plain label is not said as well")
            eq(row.explain[1], "This stop is closer than 140 m on foot, so the leg is drawn as a straight line and no road is looked for.")
            composedRow(row)
            -- It opens from the row's menu, in front of the place's own actions, word for word.
            local opened
            local realOpen = Menus.open
            Menus.open = function(actions) opened = actions end
            row.menu(nil, 0, 0, nil)
            Menus.open = realOpen
            local said = {}
            for _, action in ipairs(opened) do if action.info then said[#said + 1] = action.label end end
            eq(words(table.concat(said, " ")), row.explain[1]) eq(opened[1].info, true)
            assert(#opened > #said, "the place's actions follow")
        end)
    end)

    test("a straight leg that is shorter on foot says so on a line of its own, with the constant the router uses in the sentence" .. what, function()
        useFont(px)
        withEnglish(function()
            local row = stopRow("shorter on foot", 1400)
            eq(row.sub, nil)
            eq(row.lines[2], "straight: shorter on foot")
            eq(row.explain[1], "On foot, the way by road is more than 2.2 times as long as the straight line, so the leg is drawn as a straight line.")
            eq(Route.FOOT_WAY, 2.2)
            composedRow(row)
        end)
    end)

    test("the other straight legs keep their own words on the subtitle and have no explanation of this kind" .. what, function()
        useFont(px)
        withEnglish(function()
            local row = stopRow("no road nearby", 330)
            assert(string.find(row.sub or row.lines[1], "straight line: no road nearby", 1, true))
            eq(row.explain, nil)
            row = stopRow("roads not ready", 330)
            assert(string.find(row.sub or row.lines[1], "straight line", 1, true))
            eq(row.explain, nil)
        end)
    end)
end

-- 3. A facet given a value it does not take ------------------------------------------------------------------------------------
local SearchBox = require "KnoxAtlas/ui/SearchBox"

local function answer(text)
    local tree, problem, detail = Query.parse(text)
    eq(tree, nil, text)
    return problem, detail
end

-- The row the search field shows for a query that is wrong, as SearchBox:show makes it.
local function shown(text)
    local problem, detail = answer(text)
    local rows
    local box = setmetatable({
        entry = { getInternalText = function() return text end },
        list = { rows = {}, setRows = function(self, r) self.rows = r rows = r end },
        facetMemo = {}, showChips = function() end, syncBar = function() end,
    }, { __index = SearchBox })
    local real = getText
    getTimestampMs = getTimestampMs or function() return 0 end
    getText = function(key, ...) return english(key, ...) end
    local ok, why = pcall(SearchBox.show, box, text, { problem = problem, detail = detail, results = {}, total = 0 }, 0)
    getText = real
    if not ok then error(why, 0) end
    return rows[1]
end

for _, px in ipairs({ STAND, GAME }) do
    local what = " (" .. string.format("%.2f", px) .. " px a character)"
    test("detour<100 says which values the detour field takes, in lines under a short title that fits the dock" .. what, function()
        useFont(px)
        eq(answer("detour<100"), "value")
        local row = shown("detour<100")
        eq(row.title, "detour<100 can't be searched for")
        eq(row.lines[1], "detour takes near, short, long or far")
        composedRow(row)
        eq(shown("detour:nearby").lines[1], "detour takes near, short, long or far")
        eq(shown("DETOUR>=3").lines[1], "detour takes near, short, long or far")
    end)

    test("the field with the longest list says all of it, in lines, none cut" .. what, function()
        useFont(px)
        local row = shown("state:foo")
        eq(row.title, "state:foo can't be searched for")
        eq(row.lines[1], "state takes free, learned, locked, shown, hidden, default, changed, world, session, ok, off, stale, older, quarantined, absent, error, incompatible or unapproved")
        assert(#row.lines[1] > 100, "longer than a row's title can be")
        composedRow(row)
    end)
end

test("any facet with a set of values says them, in the words the field has", function()
    useFont(STAND)
    eq(shown("is:bogus").lines[1], "is takes seen or saved")
    eq(shown("access:ajar").lines[1], "access takes open or closed")
    eq(shown("fresh:never").lines[1], "fresh takes day, week or older")
    eq(shown("evidence:rumour").lines[1], "evidence takes seen, likely, listed, saved, map or definition")
end)

test("a field that takes numbers or any text keeps the old message, with no lines", function()
    useFont(STAND)
    for _, text in ipairs({ "age:old", "cat<3", "has:in" }) do
        local row = shown(text)
        eq(row.title, text .. " can't be searched for") eq(row.lines, nil)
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
