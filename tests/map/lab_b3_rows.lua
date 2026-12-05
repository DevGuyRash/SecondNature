-- The subtitle of a search result keeps its states whole (the wording pattern), for every kind of row that has one: the evidence of an
-- item, a place and a together-result, the evidence class and age of a listed place, a source's state, a setting's scope, and what is
-- not known. A subtitle is the states in one sentence, in the order of the request (what the result is, what matched, then the states);
-- the core's list breaks it between words to the room the row has, so nothing is cut or dropped and no state is left out for want of
-- room (the earlier shortening of a state to fewer words is not carried over: the list wraps instead). Expected values are worked out
-- by hand from the request and from the mod's English file. What is read from the English file runs in plain Lua only.
--   lua5.1 tests/map/lab_b3_rows.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
local D = T.ui()
T.localPlayer()
getTimestamp = function() return 1700000000 end
getGameTime = function() return { getWorldAgeHours = function() return 10 end } end

local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Options = require "SecondNature/Map/Options"
local Packs = require "SecondNature/Map/Packs"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Actions = require "SecondNature/Map/UI/Actions"
local SearchBox = require "SecondNature/Map/UI/SearchBox"

local SEP = "  -  "
local function normal(text) return (string.gsub(text, "%s+", " ")) end
local function box()
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local b = SearchBox:new(map)
    b:initialise()
    map:addChild(b)
    return b
end
-- The row a result is shown as.
local function rowOf(result)
    local b = box()
    b:show("x", { results = { result }, total = 1, facets = {} }, 0)
    for _, r in ipairs(b.list.rows) do if r.result == result then return r end end
    error("no row for the result")
end
-- What is drawn of a row's subtitle in a list `width` wide at a text size, as the list lays the row out and draws it: every text but
-- the title and what is at the right.
local function drawn(row, width, px, large)
    D.font(px, 12)
    Theme.forget()
    Theme.apply(large and "large" or "normal", "normal")
    D.reset()
    local list = Kit.rows(nil, { id = "map.search", module = "map", player = 0 })
    list:setWidth(width) list:setHeight(600)
    list:setRows({ row })
    list:prerender()
    local out = {}
    for _, e in ipairs(D.texts_of(list)) do if e.text ~= row.title and e.text ~= row.right and e.text ~= ">" then out[#out + 1] = e.text end end
    Theme.apply("normal", "normal")
    return out
end
-- At the dock's narrowest and at the search list's width; with a font of 6 and one of 8 px a character (the larger text size is one wider).
local CASES = { { 346, 6, false }, { 346, 8, true }, { 460, 6, false }, { 460, 8, true } }
-- The row's subtitle is one sentence, and every case draws it whole: none cut, every word in order.
local function whole(row, sentence)
    eq(row.lines and row.lines[1], sentence, "the subtitle says every state")
    for _, case in ipairs(CASES) do
        local lines = drawn(row, case[1], case[2], case[3])
        local what = string.format("at %d px, %d px a character: %s", case[1], case[2], table.concat(lines, " / "))
        eq(string.find(table.concat(lines, " "), "...", 1, true), nil, "nothing cut " .. what)
        -- Every character, in order (a word wider than the room is broken between characters, which spaces would show).
        eq((string.gsub(table.concat(lines), "%s", "")), (string.gsub(sentence, "%s", "")), "every word, in order " .. what)
    end
end
local function inOrder(text, parts)
    local from = 1
    for _, part in ipairs(parts) do
        local at = string.find(text, part, from, true)
        assert(at, "'" .. part .. "' is missing, or out of order, in: " .. text)
        from = at + #part
    end
end
-- The words a test reads in: the mod's English where the lane can read its file (plain Lua), else the keys with their arguments.
local E
local function mode() T.keyWords() E = T.englishWords() return E end
local function pick(english, keys) if E then return english end return keys end

test("a listed place: the kind, the age and the category, whole, said in the words of the request", function()
    mode()
    local v = { sources = { "a" }, dates = {}, cat = "landmark" }
    local result = { kind = "listed", title = "Lookout Tree", listed = v, d = 120, why = {}, evidence = { "listed" } }
    whole(rowOf(result), pick("Listed place" .. SEP .. "age not known" .. SEP .. "landmark", "kind_listed()" .. SEP .. "listedAgeNone()" .. SEP .. "landmark"))
    -- A tag with a number: 1,413 days from 2020-01-01 to the test's clock, 2023-11-14, as `date -u` counts them.
    v.dates = { a = "2020-01-01" }
    whole(rowOf(result), pick("Listed place" .. SEP .. "data 1413 d old" .. SEP .. "landmark", "kind_listed()" .. SEP .. "listedAge(listedDays(1413))" .. SEP .. "landmark"))
end)

test("an item: what it is, what matched, the age and the evidence, whole, in that order", function()
    mode()
    local group = { name = "Claw Hammer", category = "Tool", types = { "Base.Hammer" }, lower = "claw hammer", script = {} }
    local result = { kind = "item", title = "Claw Hammer", group = group, seen = 3, newest = 8, why = { "name=claw hammer", "unknown=age" }, evidence = { "seen", "likely" } }
    -- The world is 10 hours old and it was last seen at 8: 2 h ago.
    whole(rowOf(result), pick("Tool" .. SEP .. "name has claw hammer" .. SEP .. "no known age" .. SEP .. "Seen 2 h ago (may have changed)" .. SEP .. "In loot tables (not a promise)",
        "Tool" .. SEP .. "why_name(claw hammer)" .. SEP .. "why_unknown(age)" .. SEP .. "ev_seen(hoursAgo(2))" .. SEP .. "ev_likely()"))
    -- Where the age is known there is only the evidence to keep.
    whole(rowOf({ kind = "item", title = "Claw Hammer", group = group, seen = 3, newest = 8, why = { "name=claw hammer" }, evidence = { "seen" } }),
        pick("Tool" .. SEP .. "name has claw hammer" .. SEP .. "Seen 2 h ago (may have changed)", "Tool" .. SEP .. "why_name(claw hammer)" .. SEP .. "ev_seen(hoursAgo(2))"))
end)

test("a kind of place: the evidence stays; a together-result: what is together and the evidence stay", function()
    mode()
    whole(rowOf({ kind = "place", title = "Kitchen", room = "kitchen", count = 4, why = { "name=kitchen" }, evidence = { "map" } }),
        pick("Kind of place" .. SEP .. "name has kitchen" .. SEP .. "On the map", "kind_place()" .. SEP .. "why_name(kitchen)" .. SEP .. "ev_map()"))
    -- The chance 0.5 is Common.
    whole(rowOf({ kind = "building", title = "Hardware", building = { id = "b1" }, parts = { "Hammer", "Nails" }, chance = 0.5, seenHere = false, seenParts = 1, why = {},
        evidence = { "likely" }, d = 40 }),
        pick("Common together" .. SEP .. "Hammer, Nails" .. SEP .. "1 of 2 seen there" .. SEP .. "In loot tables (not a promise)",
            "couldTogether(chanceCommon())" .. SEP .. "Hammer, Nails" .. SEP .. "seenOfParts(1,2)" .. SEP .. "ev_likely()"))
end)

test("a setting: the world or the session it is for stays; a source: its state stays", function()
    mode()
    local id
    for _, spec in ipairs(Options.schema) do if not spec.everywhere then id = spec.id break end end
    assert(id, "a setting that can be kept for a world")
    -- Kept for this world only (the world's own layer), then for this session only.
    Options.world[id] = Options.get(id)
    local row = rowOf({ kind = "setting", title = "A setting", setting = id, why = { "name=a" }, evidence = {} })
    inOrder(row.lines[1], { pick("Setting", "kind_setting()"), pick("this world only", "settingThisWorld()") })
    local lines = drawn(row, 346, 6, false)
    eq(string.find(table.concat(lines, " "), "...", 1, true), nil)
    Options.world[id] = nil
    eq(Options.set(id, Options.get(id), "session"), true)
    row = rowOf({ kind = "setting", title = "A setting", setting = id, why = { "name=a" }, evidence = {} })
    inOrder(row.lines[1], { pick("Setting", "kind_setting()"), pick("this session only", "settingThisSession()") })
    Options.unsetSession(id)
    -- A source: "Not used: its pack is not installed" whole, where it is a state of its own.
    Packs.providers["p1"] = { state = "absent" }
    whole(rowOf({ kind = "source", title = "Alpha", source = "p1", why = {}, evidence = {} }), pick("Source" .. SEP .. "Not used: its pack is not installed", "kind_source()" .. SEP .. "source_absent()"))
    Packs.providers["p1"] = nil
end)

test("a source's state says the copy that could not be kept, and what a quarantine is for", function()
    if not mode() then T.skip("the mod's English is read in plain Lua only") end
    Packs.settings = Packs.settings or { off = {} }
    Packs.settings.off = Packs.settings.off or {}
    Packs.providers = Packs.providers or {}
    Packs.providers["p2"] = { state = "ok", keptFailed = true, cols = { n = 3 }, manifest = { version = 1 } }
    eq(Actions.sourceState("p2"):find("its copy could not be kept", 1, true) ~= nil, true)
    Packs.providers["p2"].keptFailed = nil
    eq(Actions.sourceState("p2"), "In use: 3 places, version 1")
    for _, why in ipairs({ "build", "map" }) do
        Packs.providers["p2"] = { state = "quarantined", why = why }
        eq(Actions.sourceState("p2"), "Not used: made for another " .. why)
    end
    Packs.providers["p2"] = nil
end)

T.finish()
