-- Fixes for four UI defects of game test batch 9a (42.22.2, 960 by 540; UX-05, RSP-05, DAT-05, PRV-04):
--  1. A question asked from the answer of a text prompt ("A route of that name exists; replace it?" after "Save route as") can be
--     answered from the keyboard: Return is yes and Escape no, neither reaches the map under it, and the prompt's own answer runs once.
--     (The keys of a dialog, the entry's Return, the late press that entered a name and the keys 1 and 2 of a choice are the core's,
--     tests/core/ui/dialog.lua; what is checked here is the module's questions over them.)
--  2. The card's revisit row (the forecast, its score against a coin toss and its reliability bin) was cut at the dock's width; the
--     restock claim and the revisit progress line on the same card, the loot explanation and a saved place's note were broken at a
--     fixed 360 px, wider than its narrowest. Each is one row whose lines the list breaks to the room it has.
--  3. A source in a newer schema showed the raw key of its state chip; "incompatible" and "unapproved" had no text and were not in the
--     filter menu.
--  4. A source's retention line in its right-click menu was wider than the 960 px screen.
-- Expected values come from the request, from the game's code (the vanilla Lua of ISContextMenu) or are worked out by hand, never from
-- the code under test. What reads the mod's English file runs in plain Lua only; the rest is checked in the words' keys in both lanes.
--   lua5.1 tests/map/lab_b9a_ui.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
local game = T.installGame({})
local D = T.ui()
T.localPlayer()
getTimestamp = function() return 1700000000 end
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
getClimateManager = function() return nil end
getSandboxOptions = function() return { getOptionByName = function() return nil end } end
WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }

local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Query = require "SecondNature/Map/Query"
local Packs = require "SecondNature/Map/Packs"
local Revisit = require "SecondNature/Map/Revisit"
local Memory = require "SecondNature/Core/World/Memory"
local Why = require "SecondNature/Map/Why"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Actions = require "SecondNature/Map/UI/Actions"
local Dock = require "SecondNature/Map/UI/Dock"
local FilterMenu = require "SecondNature/Map/UI/FilterMenu"

-- The words a test reads in: the mod's English where the lane can read its file (plain Lua), else the keys with their arguments.
local E
local function mode() T.keyWords() E = T.englishWords() return E end
local function pick(english, keys) if E then return english end return keys end
local function normal(text) return (string.gsub(string.gsub(text, "%s+", " "), "^ ", "")) end
local function font(px) D.font(px, 12) Theme.forget() end
-- The question on the screen: the dialog on top of the UI manager (nil when what is on top is not a dialog).
local function dialog() local top = D.ui[#D.ui] local box = top and top.lua return box and box.lines and box or nil end

-- 1. A question asked from a text prompt's answer ----------------------------------------------------------------------------------
-- The world map under the question: it wants key events and takes the keys it acts on.
local mapGot
local function openMap()
    D.reset_all()
    mapGot = {}
    local map = ISPanel:new(0, 0, 400, 300)
    map:initialise() map:instantiate()
    map:setWantKeyEvents(true)
    map.onKeyPress = function(_, key) mapGot[#mapGot + 1] = "press:" .. key end
    map.onKeyRelease = function(_, key) mapGot[#mapGot + 1] = "release:" .. key end
    map.isKeyConsumed = function(_, key) return key == Keyboard.KEY_ESCAPE or key == Keyboard.KEY_RETURN end
    map:addToUIManager()
    return map
end

test("a question the answer of a text prompt asks is answered from the keyboard: Return yes, Escape no; the prompt's answer runs once", function()
    mode()
    for _, case in ipairs({ { key = Keyboard.KEY_RETURN, replaced = 1 }, { key = Keyboard.KEY_ESCAPE, replaced = 0 } }) do
        openMap()
        local asked, replaced, question = 0, 0, nil
        local prompt = Actions.ask.text("route.saveAs", "Save route as", "Home", function(name)
            asked = asked + 1
            question = Actions.ask.confirm("route.replace", "A route named " .. name .. " exists; replace it?", function() replaced = replaced + 1 end)
        end)
        eq(prompt.entry:isFocused(), true, "the prompt's entry has the keyboard")
        -- Return in the entry enters the name; the keystroke the game offers a frame later is eaten, and nothing else answers.
        D.eventKey = Keyboard.KEY_RETURN
        prompt.entry:onCommandEntered()
        eq(asked, 1, "the name was entered once")
        eq(prompt.entry:isFocused(), false, "the entry gave the keyboard back")
        assert(question and dialog() == question, "the question is up")
        D.key(case.key)
        eq(asked, 1, "the prompt's answer did not run again")
        eq(replaced, case.replaced)
        eq(dialog(), nil, "the question is answered")
        eq(#mapGot, 0, "the map saw neither key")
    end
end)

test("a prompt cancelled with Escape gives the keyboard back too", function()
    mode()
    openMap()
    local prompt = Actions.ask.text("route.saveAs", "Save route as", "Home", function() error("not entered") end)
    prompt.entry.onOtherKey(prompt.entry, Keyboard.KEY_ESCAPE)
    eq(prompt.entry:isFocused(), false)
    eq(dialog(), nil)
    D.key(Keyboard.KEY_RETURN)
    eq(table.concat(mapGot, ","), "press:28,release:28", "keys are the map's again")
end)

-- 2. The rows on the card, at the dock's narrowest width ---------------------------------------------------------------------------
-- The list on a 960 px screen, the one the defects were seen on: the dock is 0.34 of the map's width (Dock:layout, the world map
-- covering the screen), 326.4 px, and its list 2 px less, 324.4.
local DOCK = 324.4
local function drawnLines(row, size)
    D.reset()
    local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list:setWidth(DOCK) list:setHeight(600)
    list:setRows({ row })
    list:prerender()
    local lines = {}
    for _, e in ipairs(D.texts_of(list)) do lines[#lines + 1] = e.text end
    return lines, list
end
-- The whole of `said`, drawn in the row's own lines, none wider than the room and none cut.
local function brokenWhole(row, said, label)
    local lines, list = drawnLines(row)
    local room = list.layout[1].data.titleRoom
    eq(row.wrap, true, label .. ": the row's title wraps")
    -- (The English sentences are the long ones; the words' keys stand in for them in the game's Lua.)
    if E then
        assert(Theme.width(said) > room, label .. ": wider than one line: " .. said)
        assert(#lines >= 2, label .. ": on several lines")
    end
    for _, line in ipairs(lines) do
        assert(Theme.width(line) <= room, label .. ": a line wider than the room: " .. line)
        assert(not string.find(line, "...", 1, true), label .. ": a line cut: " .. line)
    end
    eq((string.gsub(table.concat(lines), "%s", "")), (string.gsub(said, "%s", "")), label .. ": every word drawn, in order")
    assert(list.layout[1].h >= #lines * Theme.metrics().smallH, label .. ": the row is as tall as its lines")
    return lines
end

local RECORD = { x = 10, y = 10, z = 0, at = 70, count = 0, looted = true, items = {}, key = "10,10,0:crate:0" }
local function cardRows(spec)
    local saved = { advice = Revisit.advice, reliability = Revisit.reliability, restock = Actions.restockText, revisit = Actions.revisitText }
    if spec.advice then Revisit.advice, Revisit.reliability = spec.advice, spec.reliability end
    if spec.restock then Actions.restockText = spec.restock end
    if spec.revisit then Actions.revisitText = spec.revisit end
    local ok, view = pcall(Dock.targetView, { target = { kind = "container", ref = RECORD, x = 10, y = 10, name = "Crate" } })
    Revisit.advice, Revisit.reliability, Actions.restockText, Actions.revisitText = saved.advice, saved.reliability, saved.restock, saved.revisit
    assert(ok, view)
    return view.rows
end

-- The values the batch 9a operator reported: new contents on 99 in 100 revisits like this, and of forecasts of 80 to 100 in 100, 120 of
-- 121 came true. The rest (121 comparable revisits, a score of 0.05 against a coin toss of 0.25) are of that size.
local SAID = "Likely worth revisiting, from 121 comparable revisits; contents not checked  -  new contents on 99 in 100 revisits like this  -  "
    .. "forecasts so far: 121, score 0.05 (a coin toss: 0.25; lower is better)  -  of forecasts of 80 to 100 in 100, 120 of 121 came true"

for _, size in ipairs({ 7, 6 }) do
    test("the revisit row is broken into lines at the dock's narrowest width at " .. size .. " px a character, the percentage, score and bin whole", function()
        mode()
        D.reset_all()
        font(size)
        local rows = cardRows({
            advice = function() return { text = "revisit_likely", n = 121, p = 99, raw = 0.99 } end,
            reliability = function() return { n = 121, brier = 0.05, base = 0.25, bins = { { from = 0.8, to = 1, n = 121, found = 120 / 121 } } } end,
            restock = function() return nil end })
        local row
        for _, r in ipairs(rows) do if string.find(r.title or "", pick("new contents on", "revisitPercent"), 1, true) then row = r end end
        assert(row, "a revisit row on the card")
        if E then eq(row.title, SAID, "the card says what the operator saw") end
        local lines = brokenWhole(row, row.title, "the revisit row")
        if E then
            local all = table.concat(lines, " ")
            for _, part in ipairs({ "99 in 100", "score 0.05 (a coin toss: 0.25; lower is better)", "80 to 100 in 100, 120 of 121 came true" }) do
                assert(string.find(normal(all), part, 1, true), "shown: " .. part)
            end
        end
    end)
end

-- The restock claim and the revisit progress line on the same card were broken at a fixed 360 px, wider than the room at the dock's
-- narrowest, so each line was cut again. The sentences as the English file says them (written out by hand).
local RESTOCK = "Restock rule not readable here; not enough revisits to say (4 of 10 needed so far)"
local PROGRESS = "No percentage yet: 12 of 100 revisits counted under these rules, in 12 of 20 buildings and on 3 of 5 days"
for _, size in ipairs({ 7, 6 }) do
    test("the restock claim and the revisit progress line are each broken at the dock's narrowest width at " .. size .. " px a character, none cut", function()
        mode()
        D.reset_all()
        font(size)
        local rows = cardRows({
            restock = function() return getText("UI_SecondNature_map_restockSparse", "4", "10"), { state = "unknown" } end,
            revisit = function() return getText("UI_SecondNature_map_revisit_likely", "12"), PROGRESS end,
            advice = function() return { text = "revisit_likely", n = 12 } end, reliability = function() return nil end })
        local want = { pick(RESTOCK, "restockSparse(4,10)"), PROGRESS }
        for _, said in ipairs(want) do
            local found
            for _, row in ipairs(rows) do if row.title == said then found = row end end
            assert(found, "on the card: " .. said)
            brokenWhole(found, said, said)
        end
    end)
end

-- The loot explanation (where the building's loot is not the tables') and a saved place's note were also broken at a fixed 360 px.
-- Each sentence written out by hand; the explanation's words are a stand-in for Why.loot, since only how it is laid out is checked here.
local LOOT = "Loot here is not the tables': the game spawns nothing in this building because it is all in a region with no name"
local NOTE = "Back door is barricaded from inside; the generator in the garage still had fuel on the third day, keys on the hook"
local function lootRows()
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
local function noteRows()
    return Dock.targetView({ target = { kind = "saved", ref = { x = 10, y = 10, z = 0, name = "Camp", note = NOTE }, x = 10, y = 10, name = "Camp" } }).rows
end
for _, size in ipairs({ 7, 6 }) do
    for what, case in pairs({ loot = { LOOT, lootRows }, note = { NOTE, noteRows } }) do
        test("the " .. what .. " line is broken at the dock's narrowest width at " .. size .. " px a character, none cut", function()
            mode()
            D.reset_all()
            font(size)
            local said, rows = case[1], case[2]()
            local found = 0
            for _, row in ipairs(rows) do
                if row.title and row.title ~= "" and string.find(said, row.title, 1, true) then
                    found = found + 1
                    brokenWhole(row, said, what)
                end
            end
            eq(found, 1, "one row on the card")
        end)
    end
end

test("a saved place with no note, or only spaces, has no empty note row", function()
    mode()
    for _, note in ipairs({ false, "", "   " }) do
        local view = Dock.targetView({ target = { kind = "saved", ref = { x = 10, y = 10, z = 0, name = "Camp", note = note or nil }, x = 10, y = 10, name = "Camp" } })
        for _, row in ipairs(view.rows) do
            assert(not (row.wrap and not string.find(row.title or "", "%S")), "an empty note row")
        end
    end
end)

-- 3. Every state a chip or the filter menu can show has its words --------------------------------------------------------------
test("every state the query language lists (the chip's and the menu's list) has its words in the English file", function()
    local strings = T.englishWords()
    if not strings then T.skip("the mod's English is read in plain Lua only") end
    local order = Query.FIELDS.state.order
    assert(#order > 0)
    for _, v in ipairs(order) do assert(strings["UI_SecondNature_map_facet_state_" .. v], "no text for state " .. v) end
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
    for _, state in ipairs(got) do assert(listed[state], state .. " is not in the state list") end
    local strings = T.englishWords()
    if strings then
        for _, state in ipairs(got) do assert(strings["UI_SecondNature_map_facet_state_" .. state], state .. " has no text") end
        eq(strings.UI_SecondNature_map_facet_state_incompatible, "Source: newer form")
        eq(strings.UI_SecondNature_map_facet_state_unapproved, "Source: not allowed yet")
    end
end)

test("the filter menu offers incompatible and unapproved with their words, and no state's label is a raw key", function()
    mode()
    local applied
    local rows = FilterMenu.add(Query.parse("x"), { facets = { state = { incompatible = 1, unapproved = 2 } }, none = {} }, function(tree) applied = tree end)
    local state
    for _, r in ipairs(rows) do if r.id == "state" then state = r end end
    assert(state, "a state facet")
    local labels = {}
    for _, child in ipairs(state.children()) do
        if E then assert(not string.find(child.label, "UI_SecondNature_", 1, true), "a raw key: " .. child.label) end
        labels[child.id] = child.label
    end
    eq(labels.stateincompatible, pick("Source: newer form  1", "facet_state_incompatible()  1"))
    eq(labels.stateunapproved, pick("Source: not allowed yet  2", "facet_state_unapproved()  2"))
    eq(labels.stateerror, pick("Source: not readable", "facet_state_error()"), "the others stay")
    -- Chosen, the state goes into the query as the words a player would type.
    for _, child in ipairs(state.children()) do if child.id == "stateincompatible" then child.run() end end
    assert(applied, "the choice put a changed query in the field")
    assert(string.find(Query.print(applied), "state:incompatible", 1, true), Query.print(applied))
    -- Typed, the same words are taken.
    assert(Query.parse("state:incompatible"), "state:incompatible is a query")
    assert(Query.parse("state:unapproved"), "state:unapproved is a query")
end)

-- 4. A source's menu fits a 960 px screen --------------------------------------------------------------------------------------
-- The width the game gives a context menu (ISContextMenu:calcWidth): the widest label, plus the icon column (itemHgt - 12 = the font's
-- height, plus 2 * 2 + 2), 24, the width of ">" and 4. The menu's font is the one the player chose (Medium by default).
local function menuWidth(label, font)
    local tm = getTextManager()
    local fontHgt = tm:getFontHeight(font)
    return (fontHgt + 2 * 2 + 2) + tm:MeasureStringX(font, label) + 24 + tm:MeasureStringX(font, ">") + 4
end
local function source(attribution)
    Packs.providers.survey = { id = "survey", state = "ok", cols = { n = 12345 }, manifest = { version = 7, schema = 1, retention = 30, access = "personal use in single player and on private servers",
        attribution = attribution or "The County Survey volunteers and contributors to the public map project", license = "CC BY-SA 4.0",
        lineage = "Hand-surveyed in 42.13 and checked against the game's own map", unsupported = {}, name = "Survey" } }
    Packs.ledger.survey = { mod = "SurveySnapshotPackOfKentucky", workshop = "3412345678", since = 1700000000 - 12 * 86400, read = 1700000000 - 3 * 86400,
        access = "personal use in single player and on private servers" }
end
local MENU_FONT = { Medium = "Medium", Large = "Large", Small = "Small" }
for _, option in ipairs({ "Medium", "Large", "Small" }) do
    test("every entry of a source's menu fits a 960 px screen with the " .. option .. " menu font, and the retention line says all it said", function()
        mode()
        D.reset_all()
        D.screen.width = 960
        D.options.menuFont = option
        font(7)
        source()
        local menuFont = UIFont[MENU_FONT[option]]
        local before = pick("Kept: a copy for 30 days after its pack was last read, as the provider allows; Forget what is kept lets it go at once",
            "source_keepStated(daysCount(30))")
        -- (In the Small menu font the sentence is under 960 px, as one entry: what the lines are broken to is the same.)
        if E and option ~= "Small" then assert(menuWidth(before, menuFont) > 960, "the line as one entry is wider than the screen (" .. menuWidth(before, menuFont) .. " px)") end
        local rows = Actions.sourceMenu("survey")
        local kept = {}
        for _, r in ipairs(rows) do
            local label = type(r.label) == "function" and r.label() or r.label
            assert(menuWidth(label, menuFont) <= 960, "wider than the screen: " .. label .. " (" .. menuWidth(label, menuFont) .. " px)")
            if r.info then kept[#kept + 1] = label end
        end
        assert(#kept > 0, "the source says what it is")
        local said = " " .. table.concat(kept, " ") .. " "
        -- Said whole, in order, whatever the lines were broken at (a word wider than the room is broken between characters).
        local flat = (string.gsub(said, "%s", ""))
        local function has(text) return string.find(flat, (string.gsub(text, "%s", "")), 1, true) ~= nil end
        assert(has(before), "the retention sentence is all there, in order")
        assert(has(pick("From the mod SurveySnapshotPackOfKentucky (Workshop item 3412345678); first seen 12 days ago, pack last read 3 days ago",
            "source_ledgerFrom(SurveySnapshotPackOfKentucky,3412345678,daysAgo(12),daysAgo(3))")), "where it came from")
        assert(has(pick("The County Survey volunteers and contributors to the public map project",
            "source_by(The County Survey volunteers and contributors to the public map project)")), "who it is by")
        D.options.menuFont = "Medium"
    end)
end

test("a source whose attribution is a long address with no space: every menu entry fits 960 px, at the Medium and the Large menu font", function()
    mode()
    local url = "https://county-survey.example.org/volunteers-and-contributors/public-map-project/attribution-and-thanks/2024-release"
    for _, option in ipairs({ "Medium", "Large" }) do
        D.reset_all()
        D.screen.width = 960
        D.options.menuFont = option
        font(7)
        source(url .. " volunteers")
        local rows = Actions.sourceMenu("survey")
        local by = {}
        for _, r in ipairs(rows) do
            local label = type(r.label) == "function" and r.label() or r.label
            assert(menuWidth(label, UIFont[option]) <= 960, option .. ": wider than the screen: " .. label .. " (" .. menuWidth(label, UIFont[option]) .. " px)")
            if string.find(r.id or "", "^by") then by[#by + 1] = label end
        end
        assert(#by >= 2, "the address is on more than one line")
        local text = table.concat(by, "")
        eq(string.find(text, url, 1, true) ~= nil or string.find((string.gsub(table.concat(by, " "), "%s", "")), url, 1, true) ~= nil, true, option .. ": the whole attribution, nothing cut")
    end
    D.options.menuFont = "Medium"
end)

-- The menu's font is the one the player chose for the game's menus: Large, Small, or Medium by default (ISContextMenu:setFontFromOption);
-- a sentence is broken to the room the menu has in that font, the widest line 560 px, and less on a screen narrower than 960 px.
test("a sentence in a menu is broken to the room the player's menu font gives it: at most 560 px, the screen less 400 where that is less", function()
    mode()
    local sentence = "The roads could not be read from the game, so searches wait for them and routes use the roads read before; they are read again by themselves a few times"
    local counts = {}
    for _, option in ipairs({ "Large", "Small", "Medium", "Other" }) do
        for _, screen in ipairs({ 1920, 960, 700 }) do
            D.reset_all()
            D.screen.width = screen
            D.options.menuFont = option
            font(7)
            local font_ = option == "Large" and UIFont.Large or (option == "Small" and UIFont.Small or UIFont.Medium)
            local lines = Actions.explainActions({ sentence })
            local joined = {}
            for _, line in ipairs(lines) do
                assert(Theme.width(line.label, font_) <= math.min(560, screen - 400), option .. " at " .. screen .. ": a line is too wide: " .. line.label)
                joined[#joined + 1] = line.label
            end
            eq(normal(table.concat(joined, " ")), sentence, "every word, in order")
            counts[option .. screen] = #lines
        end
    end
    -- A wider font takes more lines for the same sentence; an option the game does not know is Medium.
    assert(counts.Large960 >= counts.Medium960 and counts.Medium960 >= counts.Small960, "Large takes at least as many lines as Medium, Medium as Small")
    eq(counts.Other960, counts.Medium960)
    assert(counts.Medium700 > counts.Medium960 and counts.Medium960 >= counts.Medium1920, "a narrower screen takes more lines")
    D.options.menuFont = "Medium"
end)

T.finish()
