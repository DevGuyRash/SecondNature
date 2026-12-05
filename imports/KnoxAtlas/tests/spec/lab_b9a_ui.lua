-- Fixes for four UI defects of game test batch 9a (42.22.2, 960 by 540; tools/trace.py rows UX-05, RSP-05, DAT-05, PRV-04). Not checked in the game.
--  1. An edit's preview question ("Avoid this stretch if possible ...", an Ask.confirm) could not be answered from the keyboard: Return,
--     Space and Escape did nothing. Return now answers yes and Escape no, and neither half of the key reaches the map or the game.
--     The same for the notice with only an OK (Return) and the choice of two and a cancel (1, 2, Escape).
--  2. The card's revisit row (the forecast, its score against a coin toss and its reliability bin) was cut at the dock's width; the
--     restock claim and the revisit progress line on the same card were broken at a fixed 360 px, wider than its narrowest.
--  3. A source in a newer schema showed the raw key UI_KnoxAtlas_facet_state_incompatible on its state chip; "incompatible" and
--     "unapproved" had no text and were not in the filter menu.
--  4. A source's retention line in its right-click menu was wider than the 960 px screen.
-- Expected values come from the request, from the game's code (javap of UIManager, UIElement and GameKeyboard; the vanilla Lua of
-- ISModalDialog and ISContextMenu) or are worked out by hand, never from the code under test. Widths use the game's measured widths for
-- one string (lab batch 3: "Listed place  -  age not known  -  landmark", 43 characters, 247 px at normal text and 385 px at large text),
-- every character taken as that over 43: a stand-in for strings that were not measured.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b9a_ui
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
T.quietLog()
T.installGame({})
T.installFonts()

local english
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    english = assert(Json.decode(f:read("*a")))
    f:close()
end
getText = function(key, ...)
    local text = english[key]
    if not text then return key end
    for i, v in ipairs({ ... }) do text = string.gsub(text, "%%" .. i, (string.gsub(tostring(v), "%%", "%%%%"))) end
    return text
end

-- The game's fonts: Small at normal text, Medium at large text (Theme.apply), and Medium for the game's context menu by default
-- (ISContextMenu:setFontFromOption). Widths a character as measured (above); 12 px high, as the other specs.
local PX = { [1] = 247 / 43, [2] = 385 / 43, [3] = 385 / 43 }
getTextManager = function()
    return { getFontHeight = function() return 12 end, MeasureStringX = function(_, font, x) return #x * (PX[font] or 7) end }
end

package.preload["ISUI/ISPanelJoypad"] = function() return true end
package.preload["ISUI/ISButton"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
package.preload["ISUI/ISTextEntryBox"] = function() return true end
ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
ISPanel = ISPanelJoypad
ISContextMenu = {}
getTexture = function() return {} end
local menuFontOption = "Medium"
getCore = function() return { getScreenWidth = function() return 960 end, getScreenHeight = function() return 540 end, getOptionMeasurementFormat = function() return "Metric" end,
    getOptionContextMenuFont = function() return menuFontOption end } end
JoypadState = { players = {} }
getSpecificPlayer = function() return nil end
getSandboxOptions = function() return { getOptionByName = function() return nil end } end
-- The LWJGL key codes the game's Keyboard class holds.
-- Keyboard.isKeyDown: the keys held now (the live state, org.lwjglx.input.Keyboard), as a test sets them.
local held, eventKey = {}, nil
Keyboard = { KEY_ESCAPE = 1, KEY_RETURN = 28, KEY_SPACE = 57, KEY_NUMPADENTER = 156, KEY_M = 50, KEY_UP = 200, KEY_DOWN = 208,
    isKeyDown = function(key) return held[key] == true end,
    -- The key of the event Core.updateKeyboard is handling (it passes Keyboard.getEventKey to the entry; javap), as a test sets it.
    getEventKey = function() return eventKey end }
-- GameKeyboard.eatKeyPress as GameKeyboard.update uses it (javap): an eaten key's press is passed to no one, and its release
-- clears the eating and is passed to no one either.
local eaten = {}
GameKeyboard = { eatKeyPress = function(key) eaten[key] = true end }

T.loadKeepingEnv("KnoxAtlas/Game")
local Ask = require "KnoxAtlas/ui/Ask"
local Theme = require "KnoxAtlas/ui/Theme"
local Query = require "KnoxAtlas/Query"
local Packs = require "KnoxAtlas/Packs"
local Log = require "KnoxAtlas/Log"
local Actions = T.loadKeepingEnv("KnoxAtlas/ui/Actions")

-- 1. The preview question from the keyboard ---------------------------------------------------------------------------------------
-- The game's UI manager as its bytecode has it: UIManager.onKeyPress(key) and onKeyRelease(key) go through the UI list from the last
-- element to the first; one that is visible and wants key events is called (UIElement.onConsumeKeyPress: its Lua onKeyPress, then its
-- Lua isKeyConsumed) and, when that is true, nothing else is asked. GameKeyboard.update fires the game's own OnKeyStartPressed (on the
-- press) and OnKeyPressed (on the release) only when the UI manager did not consume the key.
local UI, gameGot = {}, {}
local function dispatch(key, half)
    if eaten[key] then
        if half == "release" then eaten[key] = nil end
        return true
    end
    for i = #UI, 1, -1 do
        local e = UI[i]
        if e.visible and e.wantKeys then
            local fn = e[half == "press" and "onKeyPress" or "onKeyRelease"]
            if fn then fn(e, key) end
            if e.isKeyConsumed and e:isKeyConsumed(key) then return true end
        end
    end
    gameGot[#gameGot + 1] = half .. ":" .. key
    return false
end
local function press(key) dispatch(key, "press") dispatch(key, "release") end

-- The game's ISModalDialog as its Lua has it (media/lua/client/ISUI/ISModalDialog.lua): initialise makes a YES and a NO button (or an
-- OK); onClick destroys the dialog (hidden and taken out of the UI manager) and then calls onclick(target, button, param1, param2). It
-- has no key handling of its own.
local function element(fields)
    local e = fields or {}
    e.visible = true
    function e:setWantKeyEvents(want) self.wantKeys = want end
    function e:isVisible() return self.visible end
    function e:setVisible(v) self.visible = v end
    function e:addToUIManager() UI[#UI + 1] = self end
    function e:removeFromUIManager() for i = #UI, 1, -1 do if UI[i] == self then table.remove(UI, i) end end end
    function e:setAlwaysOnTop() end
    return e
end
ISModalDialog = {
    CalcSize = function(w, h) return w, h end,
    new = function(_, x, y, w, h, text, yesno, target, onclick, player)
        local o = element({ text = text, yesno = yesno, target = target, onclick = onclick, player = player })
        function o:initialise()
            if self.yesno then self.yes, self.no = { internal = "YES" }, { internal = "NO" } else self.ok = { internal = "OK" } end
        end
        function o:destroy() self:setVisible(false) self:removeFromUIManager() end
        function o:onClick(button)
            self:destroy()
            if self.onclick then button.player = self.player self.onclick(self.target, button) end
        end
        return o
    end,
}

-- The world map under the question: it wants key events and takes Escape (it closes on it) and the keys it acts on.
local mapGot
local function openMap()
    UI, gameGot, mapGot = {}, {}, {}
    local map = element({})
    map:setWantKeyEvents(true)
    map.onKeyPress = function(_, key) mapGot[#mapGot + 1] = "press:" .. key end
    map.onKeyRelease = function(_, key) mapGot[#mapGot + 1] = "release:" .. key end
    map.isKeyConsumed = function(_, key) return key == Keyboard.KEY_ESCAPE or key == Keyboard.KEY_RETURN end
    map:addToUIManager()
    return map
end

local outcomes = {}
local realFinish
do
    -- What each question's trace ended with: done (the answer ran) or cancelled.
    local trace = Log.begin("probe", {})
    local Trace = getmetatable(trace).__index
    realFinish = Trace.finish
    Trace.finish = function(self, ok, result, fields) outcomes[#outcomes + 1] = result return realFinish(self, ok, result, fields) end
end

local QUESTION = "Avoid this stretch if possible: the route becomes 1.2 km (it is 1.0 km now). Apply it?"

test("Return answers the preview question yes: the edit is applied once, and neither half of the key reaches the map or the game", function()
    openMap()
    outcomes = {}
    local applied = 0
    local box = Ask.confirm("route.preview", QUESTION, function() applied = applied + 1 end)
    eq(UI[#UI], box, "the question is on top of the map")
    press(Keyboard.KEY_RETURN)
    eq(applied, 1, "answered yes")
    eq(outcomes[#outcomes], "done")
    eq(box.visible, false, "the question is gone")
    eq(#mapGot, 0, "the map saw neither the press nor the release")
    eq(#gameGot, 0, "nor did the game")
    -- Gone: the next Return is the map's again.
    press(Keyboard.KEY_RETURN)
    eq(applied, 1)
    eq(table.concat(mapGot, ","), "press:28,release:28")
end)

test("the keypad's Enter answers yes too", function()
    openMap()
    local applied = 0
    Ask.confirm("route.preview", QUESTION, function() applied = applied + 1 end)
    press(Keyboard.KEY_NUMPADENTER)
    eq(applied, 1)
    eq(#gameGot, 0)
end)

test("Escape answers no: nothing is applied, the trace says cancelled, and the map is not closed by the same key", function()
    openMap()
    outcomes = {}
    local applied = 0
    local box = Ask.confirm("route.preview", QUESTION, function() applied = applied + 1 end)
    press(Keyboard.KEY_ESCAPE)
    eq(applied, 0)
    eq(outcomes[#outcomes], "cancelled")
    eq(box.visible, false)
    eq(#mapGot, 0, "the map did not see the Escape that answered the question (it would have closed)")
    eq(#gameGot, 0, "nor did the game (its pause menu)")
end)

test("the release of the key that asked the question does not answer it; a whole press then does", function()
    openMap()
    local applied = 0
    local box = Ask.confirm("route.preview", QUESTION, function() applied = applied + 1 end)
    -- The Return that chose the edit was pressed before the question was up; only its release comes now.
    dispatch(Keyboard.KEY_RETURN, "release")
    eq(applied, 0, "not answered by half a key")
    eq(box.visible, true)
    eq(#mapGot, 0, "and that release is not taken for the map's either")
    press(Keyboard.KEY_RETURN)
    eq(applied, 1)
end)

test("other keys are left to the map and the game while the question is up", function()
    openMap()
    local box = Ask.confirm("route.preview", QUESTION, function() end)
    press(Keyboard.KEY_M)
    eq(box.visible, true)
    eq(table.concat(mapGot, ","), "press:50,release:50")
    eq(table.concat(gameGot, ","), "press:50,release:50")
end)

test("a mouse answer still works as the game's dialog does, and a key after it is not taken for the question", function()
    openMap()
    local applied = 0
    local box = Ask.confirm("route.preview", QUESTION, function() applied = applied + 1 end)
    dispatch(Keyboard.KEY_RETURN, "press")
    box:onClick(box.no)
    dispatch(Keyboard.KEY_RETURN, "release")
    eq(applied, 0, "the click said no; the Return released after it is the map's")
end)

-- The notice with only an OK (Ask.tell): Return or Enter is OK; Escape is not one of its keys and stays the map's.
test("a notice is closed with Return, and Escape is left to the map", function()
    openMap()
    local box = Ask.tell("places.import", "Nothing to import: the file holds no places this version can read.")
    eq(box.yesno, false, "an OK-only dialog of the game's")
    press(Keyboard.KEY_ESCAPE)
    eq(box.visible, true, "Escape does not close it")
    eq(table.concat(mapGot, ","), "press:1,release:1", "Escape went to the map")
    mapGot = {}
    press(Keyboard.KEY_RETURN)
    eq(box.visible, false, "Return is OK")
    eq(#mapGot, 0) eq(#gameGot, 0)
    openMap()
    box = Ask.tell("places.import", "x")
    press(Keyboard.KEY_NUMPADENTER)
    eq(box.visible, false, "the keypad's Enter is OK too")
end)

-- The choice of two and a cancel (Ask.choose): a panel of three ISButtons. The game's seat window (ISVehicleSeatUI) takes the keys
-- 1 to N on their release for its N seats (Keyboard.KEY_1 + i) and draws each seat's number on it; the choice does the same for its two
-- answers, and Escape cancels. LWJGL's KEY_1 is 2 and KEY_2 is 3.
Keyboard.KEY_1, Keyboard.KEY_2, Keyboard.KEY_3 = 2, 3, 4
local choicePanel = { new = function(_, x, y, w, h)
    local o = element({ x = x, y = y, width = w, height = h, children = {} })
    function o:initialise() end
    function o:addChild(c) self.children[#self.children + 1] = c end
    return o
end }
local choiceButton = { new = function(_, x, y, w, h, label, target, onclick) return { label = label, target = target, onclick = onclick, initialise = function() end } end }
local function choice()
    openMap()
    outcomes = {}
    local got = {}
    -- The panel and buttons only for the call (the other ui modules derive their classes from the toolkit stand-ins).
    local savedPanel, savedButton = ISPanel, ISButton
    ISPanel, ISButton = choicePanel, choiceButton
    local panel = Ask.choose("places.export", "Export 3 places?", "Names and positions", function() got[#got + 1] = "first" end, "Everything", function() got[#got + 1] = "second" end)
    ISPanel, ISButton = savedPanel, savedButton
    return panel, got
end

test("each answer of a choice says the key that gives it, and Cancel is the game's own word", function()
    local panel = choice()
    eq(panel.children[1].label, "1. Names and positions")
    eq(panel.children[2].label, "2. Everything")
    eq(panel.children[3].label, "UI_Cancel", "the game's text for Cancel (its key, here, where only the mod's English is loaded)")
end)

test("1 and 2 give the two answers of a choice, and neither half of the key reaches the map or the game", function()
    local panel, got = choice()
    press(Keyboard.KEY_1)
    eq(table.concat(got, ","), "first")
    eq(outcomes[#outcomes], "first")
    eq(panel.visible, false)
    eq(#mapGot, 0) eq(#gameGot, 0)
    panel, got = choice()
    press(Keyboard.KEY_2)
    eq(table.concat(got, ","), "second")
    eq(outcomes[#outcomes], "second")
end)

test("Escape cancels a choice; 3 and Return are not its keys; half a key does not answer it", function()
    local panel, got = choice()
    dispatch(Keyboard.KEY_1, "release")
    eq(#got, 0, "the release of a 1 pressed before the choice was up")
    press(Keyboard.KEY_3)
    press(Keyboard.KEY_RETURN)
    eq(panel.visible, true)
    eq(table.concat(mapGot, ","), "press:4,release:4,press:28,release:28", "left to the map")
    mapGot = {}
    press(Keyboard.KEY_ESCAPE)
    eq(#got, 0)
    eq(outcomes[#outcomes], "cancelled")
    eq(panel.visible, false)
    eq(#mapGot, 0, "the map did not see the Escape (it would have closed)")
end)

-- 2. The revisit row on the card --------------------------------------------------------------------------------------------------
-- The values the batch 9a operator reported: new contents on 99 in 100 revisits like this, and of forecasts of 80 to 100 in 100, 120 of
-- 121 came true. The rest (121 comparable revisits, a score of 0.05 against a coin toss of 0.25) are of that size.
local Revisit = require "KnoxAtlas/Revisit"
local Restock = require "KnoxAtlas/Restock"
local Memory = require "KnoxAtlas/Memory"
local Dock = require "KnoxAtlas/ui/Dock"
local Rows = require "KnoxAtlas/ui/Rows"

-- The list on a 960 px screen, the one the defects were seen on: the dock is 0.34 of the map's width (Dock:layout, the world map
-- covering the screen), 326.4 px, and its list 2 px less, 324.4. The room a title has beside nothing is the list less the padding on
-- both sides and 4 (Rows.textSpan): 324.4 - 2 * 8 - 4 = 304.4 at normal text, 324.4 - 2 * 10 - 4 = 300.4 at large text.
local DOCK, ROOM = 324.4, { normal = 304.4, large = 300.4 }

local function revisitRows(large)
    Theme.apply(large, false)
    local saved = { advice = Revisit.advice, reliability = Revisit.reliability, restock = Actions.restockText, gt = getGameTime }
    Revisit.advice = function() return { text = "revisit_likely", n = 121, p = 99, raw = 0.99 } end
    Revisit.reliability = function() return { n = 121, brier = 0.05, base = 0.25, bins = { { from = 0.8, to = 1, n = 121, found = 120 / 121 } } } end
    Actions.restockText = function() return nil end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local record = { x = 10, y = 10, z = 0, at = 70, count = 0, looted = true, items = {}, key = "10,10,0:crate:0" }
    local view = Dock.targetView({ target = { kind = "container", ref = record, x = 10, y = 10, name = "Crate" } })
    Revisit.advice, Revisit.reliability, Actions.restockText, getGameTime = saved.advice, saved.reliability, saved.restock, saved.gt
    for _, row in ipairs(view.rows) do
        if string.find(row.title or "", "new contents on", 1, true) then return row end
    end
    error("no revisit row on the card")
end

-- The row as drawn in a list DOCK px wide: every piece of text it draws.
local function drawn(row)
    local list = setmetatable({ width = DOCK, index = 0 }, { __index = function(_, k)
        if k == "drawText" then return function(self, text) self.out[#self.out + 1] = text end end
        return function() end
    end })
    list.out = {}
    row.height = Rows.layout(row, DOCK)
    Rows.drawRow(list, 1, row, 0)
    return list.out
end

local SAID = "Likely worth revisiting, from 121 comparable revisits; contents not checked  -  new contents on 99 in 100 revisits like this  -  "
    .. "forecasts so far: 121, score 0.05 (a coin toss: 0.25; lower is better)  -  of forecasts of 80 to 100 in 100, 120 of 121 came true"

for _, size in ipairs({ "normal", "large" }) do
    test("the revisit row is broken into lines at the dock's narrowest width at " .. size .. " text, the percentage, score and bin whole", function()
        local row = revisitRows(size == "large")
        eq(row.title, SAID, "the card says what the operator saw")
        assert(Theme.width(SAID) > ROOM[size], "the sentence is wider than one line, so one line would cut it")
        local lines = drawn(row)
        assert(#lines >= 2, "on several lines")
        for _, line in ipairs(lines) do
            assert(Theme.width(line) <= ROOM[size], "a line wider than the room: " .. line)
            assert(not string.find(line, "...", 1, true), "a line cut: " .. line)
        end
        local all = table.concat(lines, " ")
        eq((string.gsub(all, "%s+", " ")), (string.gsub(SAID, "%s+", " ")), "every word drawn, in order")
        for _, part in ipairs({ "99 in 100", "score 0.05 (a coin toss: 0.25; lower is better)", "80 to 100 in 100, 120 of 121 came true" }) do
            assert(string.find(all, part, 1, true), "shown: " .. part)
        end
        assert(row.height >= #lines * Theme.smallH, "the row is as tall as its lines")
    end)
end

-- The restock claim and the revisit progress line on the same card were broken at a fixed 360 px, wider than the 326 and 322 px of
-- room at the dock's narrowest, so each line was cut again. The sentences as the English file says them (written out by hand).
local RESTOCK = "Restock rule not readable here; not enough revisits to say (4 of 10 needed so far)"
local PROGRESS = "No percentage yet: 12 of 100 revisits counted under these rules, in 12 of 20 buildings and on 3 of 5 days"
local function cardRows(large)
    Theme.apply(large, false)
    local saved = { restock = Actions.restockText, revisit = Actions.revisitText, gt = getGameTime }
    Actions.restockText = function() return getText("UI_KnoxAtlas_restockSparse", "4", "10"), { state = "unknown" } end
    Actions.revisitText = function() return getText("UI_KnoxAtlas_revisit_likely", "12"), PROGRESS end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local record = { x = 10, y = 10, z = 0, at = 70, count = 0, looted = true, items = {}, key = "10,10,0:crate:0" }
    local view = Dock.targetView({ target = { kind = "container", ref = record, x = 10, y = 10, name = "Crate" } })
    Actions.restockText, Actions.revisitText, getGameTime = saved.restock, saved.revisit, saved.gt
    return view.rows
end

for _, size in ipairs({ "normal", "large" }) do
    test("the restock claim and the revisit progress line are each broken at the dock's narrowest width at " .. size .. " text, none cut", function()
        local rows = cardRows(size == "large")
        for _, said in ipairs({ RESTOCK, PROGRESS }) do
            assert(Theme.width(said) > ROOM[size], "wider than one line: " .. said)
            local found = 0
            local lines = {}
            for _, row in ipairs(rows) do
                -- The sentence is one row, or (as before) its pieces in rows one after another: what is drawn is what counts.
                if string.find(said, row.title or "\0", 1, true) then
                    found = found + 1
                    for _, line in ipairs(drawn(row)) do lines[#lines + 1] = line end
                end
            end
            assert(found > 0, "on the card: " .. said)
            for _, line in ipairs(lines) do
                assert(Theme.width(line) <= ROOM[size], "a line wider than the room: " .. line)
                assert(not string.find(line, "...", 1, true), "a line cut: " .. line)
            end
            eq((string.gsub(table.concat(lines, " "), "%s+", " ")), said, "every word drawn, in order")
        end
    end)
end
-- The loot explanation (where the building's loot is not the tables') and a saved place's note were also broken at a fixed 360 px.
-- Each sentence written out by hand; the explanation's words are a stand-in for Why.loot, since only how it is laid out is checked here.
local LOOT = "Loot here is not the tables': the game spawns nothing in this building because it is all in a region with no name"
local NOTE = "Back door is barricaded from inside; the generator in the garage still had fuel on the third day, keys on the hook"
local function lootRows(large)
    Theme.apply(large, false)
    local Why = require "KnoxAtlas/Why"
    local saved = { loot = Why.loot, tag = Why.lootTag, building = Memory.building, progress = Memory.progress, inb = Memory.inBuilding }
    Why.loot = function() return LOOT end
    Why.lootTag = function() return nil end
    Memory.building = function() return {} end
    Memory.progress = function() return nil end
    Memory.inBuilding = function() return {} end
    local ok, view = pcall(Dock.targetView, { target = { kind = "building", ref = { id = 1, x = 0, y = 0, x2 = 9, y2 = 9 }, x = 5, y = 5, name = "House" },
        contents = { loot = { zone = "empty" } } })
    Why.loot, Why.lootTag, Memory.building, Memory.progress, Memory.inBuilding = saved.loot, saved.tag, saved.building, saved.progress, saved.inb
    assert(ok, view)
    return view.rows
end
local function noteRows(large)
    Theme.apply(large, false)
    return Dock.targetView({ target = { kind = "saved", ref = { x = 10, y = 10, z = 0, name = "Camp", note = NOTE }, x = 10, y = 10, name = "Camp" } }).rows
end

for _, size in ipairs({ "normal", "large" }) do
    for what, case in pairs({ loot = { LOOT, lootRows }, note = { NOTE, noteRows } }) do
        test("the " .. what .. " line is broken at the dock's narrowest width at " .. size .. " text, none cut", function()
            local said, rows = case[1], case[2](size == "large")
            assert(Theme.width(said) > ROOM[size], "wider than one line: " .. said)
            local lines, found = {}, 0
            for _, row in ipairs(rows) do
                if row.title and row.title ~= "" and string.find(said, row.title, 1, true) then
                    found = found + 1
                    for _, line in ipairs(drawn(row)) do lines[#lines + 1] = line end
                end
            end
            eq(found, 1, "one row on the card")
            assert(#lines >= 2, "on several lines")
            for _, line in ipairs(lines) do
                assert(Theme.width(line) <= ROOM[size], "a line wider than the room: " .. line)
                assert(not string.find(line, "...", 1, true), "a line cut: " .. line)
            end
            eq((string.gsub(table.concat(lines, " "), "%s+", " ")), said, "every word drawn, in order")
        end)
    end
end

test("a saved place with no note, or only spaces, has no empty note row", function()
    for _, note in ipairs({ false, "", "   " }) do
        Theme.apply(false, false)
        local view = Dock.targetView({ target = { kind = "saved", ref = { x = 10, y = 10, z = 0, name = "Camp", note = note or nil }, x = 10, y = 10, name = "Camp" } })
        for _, row in ipairs(view.rows) do
            assert(not (row.wrap and not string.find(row.title or "", "%S")), "an empty note row")
        end
    end
end)
Theme.apply(false, false)

-- 3. Every state a chip or the filter menu can show has its words --------------------------------------------------------------
local function facetText(v) return english["UI_KnoxAtlas_facet_state_" .. v] end

test("every state the query language lists (the chip's and the menu's list) has its words in the English file", function()
    local order = Query.FIELDS.state.order
    assert(#order > 0)
    for _, v in ipairs(order) do assert(facetText(v), "no text for state " .. v .. " (UI_KnoxAtlas_facet_state_" .. v .. ")") end
end)

test("every state Packs can give a source is in that list: ok, stale, older, quarantined, absent, error, incompatible, unapproved, and off", function()
    -- Each case made by hand to give one state (Packs.decide's and Packs.refuse's rules as the request and their comments state them).
    local fits = function() return nil end
    local wrongBuild = function() return "build" end
    local function m(version, fields)
        local o = { version = version, schema = 1, access = "personal use" }
        for k, v in pairs(fields or {}) do o[k] = v end
        return o
    end
    local got = {}
    local function add(state) got[#got + 1] = state end
    add(select(2, Packs.decide({ cols = {}, manifest = m(2) }, nil, fits)))                                   -- a good pack: ok
    add(select(2, Packs.decide({ cols = {}, manifest = m(2) }, { manifest = m(3) }, fits)))                   -- older than its kept copy
    add(select(2, Packs.decide({ problem = "bad row", line = 4 }, { manifest = m(2) }, fits)))                -- broken, a copy kept: stale
    add(select(2, Packs.decide({ problem = "bad row", line = 4 }, nil, fits)))                                -- broken, no copy: error
    add(select(2, Packs.decide(nil, { manifest = m(2) }, fits)))                                              -- gone: absent
    add(select(2, Packs.decide({ cols = {}, manifest = m(2) }, nil, wrongBuild)))                             -- for another build
    add((Packs.refuse(m(2, { schema = Packs.SCHEMA + 1 }), nil)))                                              -- a newer schema
    add((Packs.refuse(m(2, { access = false }), nil)))                                                        -- use not stated
    add("off")                                                                                                -- turned off (Search)
    eq(table.concat(got, ","), "ok,older,stale,error,absent,quarantined,incompatible,unapproved,off")
    local listed = {}
    for _, v in ipairs(Query.FIELDS.state.order) do listed[v] = true end
    for _, state in ipairs(got) do
        assert(listed[state], state .. " is not in the state list")
        assert(facetText(state), state .. " has no text")
    end
    eq(facetText("incompatible"), "Source: newer form")
    eq(facetText("unapproved"), "Source: not allowed yet")
end)

test("the filter menu offers incompatible and unapproved with their words, and no state's label is a raw key", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local rows = FilterMenu.add(Query.parse("x"), { facets = { state = { incompatible = 1, unapproved = 2 } }, none = {} }, function() end)
    local state
    for _, r in ipairs(rows) do if r.id == "state" then state = r end end
    assert(state, "a state facet")
    local labels = {}
    for _, child in ipairs(state.children()) do
        assert(not string.find(child.label, "UI_KnoxAtlas_", 1, true), "a raw key: " .. child.label)
        labels[child.id] = child.label
    end
    eq(labels.stateincompatible, "Source: newer form  1")
    eq(labels.stateunapproved, "Source: not allowed yet  2")
    eq(labels.stateerror, "Source: not readable", "the others stay")
    -- Typed, the same words are taken.
    assert(Query.parse("state:incompatible"), "state:incompatible is a query")
    assert(Query.parse("state:unapproved"), "state:unapproved is a query")
end)

-- 4. A source's menu fits a 960 px screen --------------------------------------------------------------------------------------
-- The width the game gives a context menu (ISContextMenu:calcWidth): the widest label, plus the icon column (itemHgt - 12 = the font's
-- height, plus 2 * 2 + 2), 24, the width of ">" and 4. The menu's font is Medium (setFontFromOption's default).
local function menuWidth(label, font)
    font = font or UIFont.Medium
    local tm = getTextManager()
    local fontHgt = tm:getFontHeight(font)
    return (fontHgt + 2 * 2 + 2) + tm:MeasureStringX(font, label) + 24 + tm:MeasureStringX(font, ">") + 4
end

local function source()
    Packs.providers.atlas = { id = "atlas", state = "ok", cols = { n = 12345 }, manifest = { version = 7, schema = 1, retention = 30, access = "personal use in single player and on private servers",
        attribution = "The Knox County Survey volunteers and contributors to the public map project", license = "CC BY-SA 4.0", lineage = "Hand-surveyed in 42.13 and checked against the game's own map",
        unsupported = {}, name = "Atlas" } }
    Packs.ledger.atlas = { mod = "KnoxAtlasSnapshotPackOfKentucky", workshop = "3412345678", since = 1700000000 - 12 * 86400, read = 1700000000 - 3 * 86400,
        access = "personal use in single player and on private servers" }
    getTimestamp = function() return 1700000000 end
end

for _, size in ipairs({ "normal", "large" }) do
    test("every entry of a source's menu fits a 960 px screen at " .. size .. " text, and the retention line says all it said", function()
        Theme.apply(size == "large", false)
        source()
        local before = getText("UI_KnoxAtlas_source_keepStated", getText("UI_KnoxAtlas_daysCount", "30"))
        eq(before, "Kept: a copy for 30 days after its pack was last read, as the provider allows; Forget what is kept lets it go at once")
        assert(menuWidth(before) > 960, "the line as one entry is wider than the screen (" .. menuWidth(before) .. " px)")
        local rows = Actions.sourceMenu("atlas")
        local widest = 0
        local kept = {}
        for _, r in ipairs(rows) do
            local label = type(r.label) == "function" and r.label() or r.label
            widest = math.max(widest, menuWidth(label))
            assert(menuWidth(label) <= 960, "wider than the screen: " .. label .. " (" .. menuWidth(label) .. " px)")
            if r.info then kept[#kept + 1] = label end
        end
        assert(widest > 0)
        local said = " " .. table.concat(kept, " ") .. " "
        assert(string.find(said, " " .. before .. " ", 1, true), "the retention sentence is all there, in order")
        assert(string.find(said, "From the mod KnoxAtlasSnapshotPackOfKentucky (Workshop item 3412345678); first seen 12 days ago, pack last read 3 days ago", 1, true))
        assert(string.find(said, "By: The Knox County Survey volunteers", 1, true) or string.find(said, "The Knox County Survey volunteers and contributors to the public map project", 1, true))
        Theme.apply(false, false)
    end)
end


-- Review findings ------------------------------------------------------------------------------------------------------------------
-- A question asked from a text prompt's answer ("A route of that name exists; replace it?" after "Save route as"). While a text entry
-- has the keyboard (Core.currentTextEntryBox, doingTextEntry), GameKeyboard.update offers no key to the UI manager and Core.updateKeyboard
-- gives Return and the keypad's Enter to the entry's onCommandEntered and any other key to its onOtherKey (javap); removing the box does not take the keyboard
-- from its entry (only a left click does, Core.UnfocusActiveTextEntryBox). ISTextBox:onClick runs its onclick, then destroys the box
-- (its Lua). The entry as ISTextEntryBox has it: focus and unfocus (its Lua).
local focused
local function typed(key)
    eventKey = key
    if focused then
        -- Core.updateKeyboardAux: Return (28) and the keypad's Enter (156) are onKeyEnter, the entry's onCommandEntered (javap).
        if key == Keyboard.KEY_RETURN or key == Keyboard.KEY_NUMPADENTER then focused.onCommandEntered(focused) else focused.onOtherKey(focused, key) end
        return
    end
    press(key)
end
ISTextBox = {
    new = function(_, x, y, w, h, title, default, target, onclick, player)
        local o = element({ title = title, target = target, onclick = onclick, player = player })
        function o:initialise()
            self.entry = { text = default, getText = function(e) return e.text end, setMaxTextLength = function() end, selectAll = function() end,
                focus = function(e) focused = e end, unfocus = function(e) if focused == e then focused = nil end end }
            self.yes = { internal = "OK", enable = true, parent = self }
            self.no = { internal = "CANCEL", parent = self }
        end
        function o:destroy() self:setVisible(false) self:removeFromUIManager() end
        function o:onClick(button)
            if self.onclick then self.onclick(self.target, button) end
            self:destroy()
        end
        return o
    end,
}

test("a question the answer of a text prompt asks is answered from the keyboard: Return yes, Escape no; the prompt's answer runs once", function()
    for _, case in ipairs({ { key = Keyboard.KEY_RETURN, replaced = 1, result = "done" }, { key = Keyboard.KEY_ESCAPE, replaced = 0, result = "cancelled" } }) do
        openMap()
        focused, outcomes = nil, {}
        local asked, replaced, question = 0, 0, nil
        Ask.text("route.saveAs", "Save route as", "Home", function(name)
            asked = asked + 1
            question = Ask.confirm("route.replace", "A route named " .. name .. " exists; replace it?", function() replaced = replaced + 1 end)
        end)
        eq(focused ~= nil, true, "the prompt's entry has the keyboard")
        typed(Keyboard.KEY_RETURN)
        -- GameKeyboard sees the same keystroke a frame later (below): eaten.
        dispatch(Keyboard.KEY_RETURN, "press") dispatch(Keyboard.KEY_RETURN, "release")
        eq(asked, 1, "the name was entered once")
        eq(focused, nil, "the entry gave the keyboard back")
        eq(question.visible, true, "the question is up")
        typed(case.key)
        eq(asked, 1, "the prompt's answer did not run again")
        eq(replaced, case.replaced)
        eq(question.visible, false, "the question is answered")
        eq(outcomes[#outcomes], case.result)
        eq(#mapGot, 0, "the map saw neither key")
        eq(#gameGot, 0)
    end
end)

test("a prompt cancelled with Escape gives the keyboard back too", function()
    openMap()
    focused = nil
    local box = Ask.text("route.saveAs", "Save route as", "Home", function() error("not entered") end)
    typed(Keyboard.KEY_ESCAPE)
    eq(focused, nil)
    eq(box.visible, false)
    press(Keyboard.KEY_M)
    eq(table.concat(mapGot, ","), "press:50,release:50", "keys are the map's again")
end)

-- A word wider than the width alone: broken into pieces that fit, none cut or dropped, at the end of the text and in its middle.
-- 7 px a character (the font 99, not one of the measured ones), a width of 70: 10 characters a line.
test("a word wider than the line is broken where it must, nothing cut, at the end and in the middle", function()
    local long = "https://example.org/knox/survey/volunteers/contributors/map"   -- 59 characters
    eq(#long, 59)
    local lines = Theme.wrap("by " .. long, 70, 99)
    eq(table.concat(lines, "|"), "by|https://ex|ample.org/|knox/surve|y/voluntee|rs/contrib|utors/map")
    lines = Theme.wrap("by " .. long .. " volunteers", 70, 99)
    eq(table.concat(lines, "|"), "by|https://ex|ample.org/|knox/surve|y/voluntee|rs/contrib|utors/map|volunteers")
    for _, line in ipairs(lines) do assert(#line * 7 <= 70, "wider than the line: " .. line) end
    -- Words that fit are not touched.
    eq(table.concat(Theme.wrap("a bb ccc dddd", 70, 99), "|"), "a bb ccc|dddd")
end)

test("a source whose attribution is a long address with no space: every menu entry fits 960 px, at the Medium and the Large menu font", function()
    local url = "https://knox-county-survey.example.org/volunteers-and-contributors/public-map-project/attribution-and-thanks/2024-release"
    for _, option in ipairs({ { "Medium", UIFont.Medium }, { "Large", UIFont.Large } }) do
        menuFontOption = option[1]
        source()
        Packs.providers.atlas.manifest.attribution = url .. " volunteers"
        local rows = Actions.sourceMenu("atlas")
        local by = {}
        for _, r in ipairs(rows) do
            local label = type(r.label) == "function" and r.label() or r.label
            assert(menuWidth(label, option[2]) <= 960, option[1] .. ": wider than the screen: " .. label .. " (" .. menuWidth(label, option[2]) .. " px)")
            if string.find(r.id or "", "^by") then by[#by + 1] = label end
        end
        assert(#by >= 2, "the address is on more than one line")
        eq(table.concat(by, ""), url .. "volunteers", option[1] .. ": the whole attribution, nothing cut")
    end
    menuFontOption = "Medium"
end)


-- Second review: the press of the Enter that entered a name reaches GameKeyboard.update a frame after the entry heard it (the entry reads the
-- event queue at the end of the frame, GameKeyboard a snapshot swapped once a frame; javap). Once the entry has let the keyboard go, that
-- late press and its release must not answer the question the answer asked, nor reach the map or the game.
test("the late press of the Return that entered a name is eaten: the replace question stays up, unanswered, and a fresh Return answers it", function()
    openMap()
    focused, outcomes, eaten, held = nil, {}, {}, {}
    local replaced, question = 0, nil
    Ask.text("route.saveAs", "Save route as", "Home", function(name)
        question = Ask.confirm("route.replace", "A route named " .. name .. " exists; replace it?", function() replaced = replaced + 1 end)
    end)
    held[Keyboard.KEY_RETURN] = true
    typed(Keyboard.KEY_RETURN)                       -- the entry hears the press from the event queue
    eq(eaten[Keyboard.KEY_RETURN], true, "the entering Return is eaten, as the game's spawn screen does")
    dispatch(Keyboard.KEY_RETURN, "press")           -- GameKeyboard sees the same press a frame later
    held[Keyboard.KEY_RETURN] = nil
    dispatch(Keyboard.KEY_RETURN, "release")
    question:update()                                -- a UI tick: the UI manager calls each element's update (at most every 100 ms)
    eq(replaced, 0, "not answered by the key that entered the name")
    eq(question.visible, true)
    eq(#mapGot, 0) eq(#gameGot, 0)
    eq(eaten[Keyboard.KEY_RETURN], nil, "the release cleared the eating")
    press(Keyboard.KEY_RETURN)
    eq(replaced, 1, "a fresh Return answers yes")
end)

test("the keypad's Enter that entered a name is the key eaten, not Return, though it was let go before its event was handled", function()
    openMap()
    focused, eaten, held, outcomes = nil, {}, {}, {}
    local replaced, question = 0, nil
    Ask.text("route.saveAs", "Save route as", "Home", function(name)
        question = Ask.confirm("route.replace", "A route named " .. name .. " exists; replace it?", function() replaced = replaced + 1 end)
    end)
    typed(Keyboard.KEY_NUMPADENTER)                  -- its event handled; no key held any more
    eq(eaten[Keyboard.KEY_NUMPADENTER], true)
    eq(eaten[Keyboard.KEY_RETURN], nil, "Return is not eaten: its next press would be lost")
    dispatch(Keyboard.KEY_NUMPADENTER, "press") dispatch(Keyboard.KEY_NUMPADENTER, "release")   -- the late press and release
    question:update()
    eq(replaced, 0, "the keypad's Enter that entered the name did not answer the question")
    eq(question.visible, true)
    press(Keyboard.KEY_RETURN)
    eq(replaced, 1, "the next Return is not swallowed: it answers yes")
end)

test("a key held down when a question opens does not answer it until it has been let go and pressed again", function()
    openMap()
    eaten, held = {}, { [Keyboard.KEY_RETURN] = true }
    local applied = 0
    local box = Ask.confirm("route.preview", QUESTION, function() applied = applied + 1 end)
    box:update()                                     -- a frame with the key still held changes nothing
    press(Keyboard.KEY_RETURN)                       -- the held key's late press, then its release
    held = {}
    box:update()                                     -- the next frame finds it let go
    eq(applied, 0)
    eq(box.visible, true)
    press(Keyboard.KEY_RETURN)
    eq(applied, 1)
end)

-- Kahlua's string.byte gives a UTF-16 unit (StringLib.stringByte: String.charAt), and an emoji is two units, the second 0xDC00 to 0xDFFF.
-- lua5.1's strings are bytes, so "~" stands for that second unit here, through a string.byte that says so.
test("a long word is never broken between the two halves of a character outside the basic plane", function()
    local realByte = string.byte
    string.byte = function(s, i, j)
        if j == nil and realByte(s, i or 1) == 126 then return 0xDC00 end
        return realByte(s, i, j)
    end
    local ok, err = pcall(function()
        -- 7 px a unit, 28 px: 4 units a line. "^~" is one character of two units.
        eq(table.concat(Theme.wrap("aaa^~bbbcccc", 28, 99), "|"), "aaa|^~bb|bccc|c")
        -- A line that can hold only the first half takes both.
        eq(table.concat(Theme.wrap("^~^~", 7, 99), "|"), "^~|^~")
        -- Units 0x80 to 0xFF are characters of their own (é is one unit in the game): broken like any other.
        eq(table.concat(Theme.wrap("\233\233\233\233\233\233", 28, 99), "|"), "\233\233\233\233|\233\233")
    end)
    string.byte = realByte
    assert(ok, err)
end)

test("the menu's font is the one the player chose for the game's menus: Large, Small, or Medium by default (ISContextMenu:setFontFromOption)", function()
    for option, font in pairs({ Large = UIFont.Large, Small = UIFont.Small, Medium = UIFont.Medium, Other = UIFont.Medium }) do
        menuFontOption = option
        eq(Theme.menuFont(), font, option)
    end
    menuFontOption = "Medium"
    eq(Theme.menuLine(), 560, "at 960 px")
end)

T.finish()
