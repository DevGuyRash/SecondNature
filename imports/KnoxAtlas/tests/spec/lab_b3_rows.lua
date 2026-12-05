-- The subtitle of a search result keeps its states whole (Wording, docs/developing.md), for every kind of row that has one: the evidence of an
-- item, a place and a together-result, the evidence class and age of a listed place, a source's state, a setting's scope, and what is not known.
-- What goes first when the line does not fit is what is not a state (the kind, what matched); then the states are said in fewer words; never a
-- state dropped or cut in two. Expected values are worked out by hand from the game's measured widths: in lab batch 3 "Listed place  -  age
-- not known  -  landmark" (43 characters) is 247 px at normal text and 385 px at large text; every character is taken as that over 43, a
-- stand-in for the widths of the other strings, which were not measured. The room is the dock's narrowest: 346 px, with an icon.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b3_rows
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
T.quietLog()
local routeEnv, tripEnv = Route.env, Trip.env
T.installGame({})
T.installFonts()
-- The mod's own English, so that what is said is what the player reads.
local english
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    english = assert(Json.decode(f:read("*a")))
    f:close()
end
getText = function(key, ...)
    local text = english[key]
    if not text then return key end
    local args = { ... }
    return (string.gsub(text, "%%(%d)", function(n) return args[tonumber(n)] end))
end
local function none() return nil end
local function stand(methods, fields)
    local o = fields or {}
    for _, name in ipairs(methods) do if o[name] == nil then o[name] = none end end
    return o
end
local PANEL = { "setWidth", "setX", "setY", "setHeight", "setVisible", "isVisible", "isMouseOver", "bringToTop", "drawTextureScaledAspect" }
local function class()
    local c = stand(PANEL, {})
    c.__index = c
    function c:derive(name) local d = setmetatable({ Type = name }, { __index = self }) d.__index = d return d end
    return c
end
for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox", "ISButton" }) do
    package.preload["ISUI/" .. name] = function() _G[name] = _G[name] or class() end
end
getTexture = function() return nil end
getTimestampMs = function() return 1000 end
getGameTime = function() return { getWorldAgeHours = function() return 10 end } end
local Game = T.loadKeepingEnv("KnoxAtlas/Game")
local SearchBox = require "KnoxAtlas/ui/SearchBox"
Route.env, Trip.env = routeEnv, tripEnv
local Rows = require "KnoxAtlas/ui/Rows"
local Theme = require "KnoxAtlas/ui/Theme"
local Packs = require "KnoxAtlas/Packs"

local SIZES = { normal = 247 / 43, large = 385 / 43 }
local function font(size)
    local px = SIZES[size]
    getTextManager = function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * px end } end
end
-- The room a subtitle has at the narrowest dock, with an icon: 292 px, and 288 with large text (wording.lua).
local WIDTH = { normal = 346, large = 342 }

local function box()
    local list = stand({ "setY", "setWidth", "setHeight", "clamp" }, { rows = {}, total = 0, setRows = function(self, rows) self.rows = rows end })
    return setmetatable({
        x = 0, y = 10, width = 460, height = 30, map = { width = 1200, height = 900 }, backgroundColor = { a = 1 }, pendingText = "x", pendingAt = 0, lastText = "x",
        entry = stand({ "setHeight", "setWidth", "unfocus" }, { getInternalText = function() return "x" end, isFocused = function() return true end, setText = none }),
        list = list, chips = stand({ "setWidth" }, { all = {}, height = 20, setChips = none }), panel = stand(PANEL, {}), bar = stand(PANEL, { height = 0, setChips = none }),
    }, { __index = SearchBox })
end
-- The row a result is shown as.
local function rowOf(result)
    local b = box()
    local distance = Game.distance
    Game.distance = function(d) return tostring(d) .. " m" end
    b:show("x", { results = { result }, total = 1, facets = {} }, 0)
    Game.distance = distance
    for _, r in ipairs(b.list.rows) do if r.result == result then return r end end
    error("no row for the result")
end
-- What is drawn of a row's subtitle, in `size` text, as the list lays the row out and draws it: the lines under the title.
local function lines(row, size)
    font(size)
    local texts = {}
    local self = setmetatable({ width = WIDTH[size], drawRect = none, drawRectBorder = none, drawTextureScaledAspect = none, drawScriptItemIcon = none, drawScriptItemIcon = none,
        drawText = function(_, text) texts[#texts + 1] = text end, drawTextRight = none }, { __index = Rows })
    row.height = Rows.layout(row, self.width)
    Rows.drawRow(self, 1, row, 0)
    -- The title, then the lines of the subtitle.
    table.remove(texts, 1)
    return texts
end
local function drawn(row, size)
    local out = lines(row, size)
    return table.concat(out, " / ")
end
local function say(key, ...) return getText("UI_KnoxAtlas_" .. key, ...) end

-- The room a row's subtitle has in `size` text: the dock's narrowest, less what is drawn before it (a tick box, an icon).
local function room(row, size)
    local x, right = Rows.textSpan(row, WIDTH[size], Theme.row)
    return right - x
end

test("a listed place: the category goes first, then the kind is said short, then the age; no state cut", function()
    local v = { sources = { "a" }, dates = {}, cat = "landmark" }
    local result = { kind = "listed", title = "Lookout Tree", listed = v, d = 120, why = {}, evidence = { "listed" } }
    -- The defect: at large text "Listed place  -  age not known  -  landmark" is 385 px and was cut to "...landma...".
    font("large")
    eq(Theme.width("Listed place  -  age not known  -  landmark"), 385)
    local row = rowOf(result)
    eq(row.sub, "Listed place  -  age not known  -  landmark")
    eq(row.subState[1], true) eq(row.subState[2], true) eq(row.subState[3], nil)
    -- The row has a tick box (a listed place can be picked) and an icon: 20 px less than the 292 and 288 px of an icon alone.
    eq(room(row, "normal"), 272) eq(room(row, "large"), 268)
    eq((drawn(row, "normal")), "Listed place  -  age not known  -  landmark", "at normal text the whole is 247 px of 272")
    -- Large text: without the category "Listed place  -  age not known" is 30 characters, 268.6 px: 0.6 over 268. The kind is said short:
    -- "Listed  -  age not known" is 24 characters, 214.9 px. The age is whole, and nothing is cut.
    eq((drawn(row, "large")), "Listed  -  age not known")
    -- A tag with a number: "Listed place  -  data 1413 d old" is 32 characters (1,413 days from 2020-01-01 to the test's clock, in the weeks after
    -- 2023-11-14), 286.5 px at large text: over 268. The kind short, "Listed  -  data 1413 d old" is 26 characters, 232.8 px.
    v.dates = { a = "2020-01-01" }
    row = rowOf(result)
    font("large")
    local tag = row.subParts[2]
    eq(tag:match("^data %d+ d old$") ~= nil, true, tag)
    eq(#tag, 15, "four digits")
    eq((drawn(row, "large")), "Listed  -  " .. tag)
    eq((drawn(row, "normal")), "Listed place  -  " .. tag .. "  -  landmark", "at normal text 45 characters, 258.5 px of 272")
end)

test("an item: what it matched and its category go first, then the states are said short; the age and the evidence are never dropped or cut", function()
    local group = { name = "Claw Hammer", category = "Tool", types = { "Base.Hammer" }, lower = "claw hammer", script = {} }
    local result = { kind = "item", title = "Claw Hammer", group = group, seen = 3, newest = 8, why = { "name=claw hammer", "unknown=age" }, evidence = { "seen", "likely" } }
    local row = rowOf(result)
    -- The parts: the category, what matched, no known age, and the evidence one class at a time (so that a line is never broken inside one).
    eq(#row.subParts, 5)
    eq(row.subParts[3], "no known age") eq(row.subShort[3], "age ?")
    eq(row.subParts[4], "Seen 2 h ago (may have changed)") eq(row.subShort[4], "Seen 2 h ago, may differ")
    eq(row.subParts[5], "In loot tables (not a promise)") eq(row.subShort[5], "In tables")
    eq(row.subState[1], nil) eq(row.subState[2], nil) eq(row.subState[3], true) eq(row.subState[4], true) eq(row.subState[5], true)
    eq(room(row, "normal"), 272) eq(room(row, "large"), 268)
    -- 272 px at normal text (5.74 px a character): the states in full are 12 + 5 + 31 + 5 + 30 = 83 characters, 477 px; said short, "age ?  -  Seen 2 h
    -- ago, may differ  -  In tables" is 5 + 5 + 24 + 5 + 9 = 48 characters, 275.7 px: over 272, so the parts closer together: 44 characters, 252.7 px.
    eq((drawn(row, "normal")), "age ? - Seen 2 h ago, may differ - In tables")
    -- At large text (8.95 px a character, 268): that is 394 px, so it goes on lines, broken between parts only: "age ?" with the next part is 32 characters, 286.5 px.
    local out = lines(row, "large")
    eq(table.concat(out, "/"), "age ?/Seen 2 h ago, may differ/In tables")
    -- Where the age is known there is only the evidence to keep: with the category where it fits ("Tool  -  Seen 2 h ago (may have changed)" is 40
    -- characters, 230 px at normal text), alone and whole where that does not fit, short where it does not fit either (31 characters, 277.5 px at
    -- large text: over 268).
    row = rowOf({ kind = "item", title = "Claw Hammer", group = group, seen = 3, newest = 8, why = { "name=claw hammer" }, evidence = { "seen" } })
    eq((drawn(row, "normal")), "Tool  -  Seen 2 h ago (may have changed)")
    eq((drawn(row, "large")), "Seen 2 h ago, may differ", "short: 24 characters, 214.9 px (31 is 277.5, over 268)")
end)

test("a kind of place: the evidence stays; a together-result: what is together and the evidence stay", function()
    local place = { kind = "place", title = "Kitchen", room = "kitchen", count = 4, why = { "name=kitchen" }, evidence = { "map" } }
    local row = rowOf(place)
    eq(row.subState[#row.subParts], true)
    -- "Kind of place  -  name has kitchen  -  On the map" is 49 characters at normal text 281 px of 272: what matched goes first, then the kind
    -- stays ("Kind of place  -  On the map" is 28 characters, 161 px).
    eq((drawn(row, "normal")), "Kind of place  -  On the map")
    eq((drawn(row, "large")), "Kind of place  -  On the map", "250.7 px of 268")
    local together = { kind = "building", title = "Hardware", building = { id = "b1" }, parts = { "Hammer", "Nails" }, chance = 0.5, seenHere = false, seenParts = 1, why = {},
        evidence = { "likely" }, d = 40 }
    row = rowOf(together)
    eq(row.subState[1], true, "whether they could be together") eq(row.subState[3], true, "how many were seen") eq(row.subState[#row.subParts], true, "the evidence")
    eq(row.subState[2], nil, "which they are is what goes first")
    -- "Common together  -  Hammer, Nails  -  1 of 2 seen there  -  In loot tables (not a promise)" (the chance 0.5 is Common): 15 + 5 + 14 + 5 + 17 + 5 + 30
    -- = 91 characters. Without the names and with the evidence short: 15 + 5 + 17 + 5 + 9 = 51 characters, 292.9 px at normal text: over 272, so closer: 47
    -- characters, 270 px. At large text 420 px: over 268: lines, broken between parts: "Common together - 1 of 2 seen there" is 35 characters, 313 px, so
    -- the first part is a line, and the next two, 17 + 3 + 9 = 29 characters, 259.6 px, go together.
    eq((drawn(row, "normal")), "Common together - 1 of 2 seen there - In tables")
    local two = lines(row, "large")
    eq(table.concat(two, "/"), "Common together/1 of 2 seen there - In tables")
    for _, line in ipairs(two) do eq(Theme.width(line) <= 268, true, line) end
    eq(row.height > Theme.row, true, "the row is taller")
end)

test("a setting: the world it is for stays; a source: its state stays, said short where the sentence does not fit", function()
    local Options = require "KnoxAtlas/Options"
    local id
    for k in pairs(Options.byId) do if Options.source(k) == "world" then id = k break end end
    if id then
        local row = rowOf({ kind = "setting", title = "A setting", setting = id, why = { "name=a" }, evidence = {} })
        local scope = row.subParts[#row.subParts]
        eq(scope, "this world only") eq(row.subState[#row.subParts], true)
        for _, size in ipairs({ "normal", "large" }) do
            local text = drawn(row, size)
            eq(text:find(scope, 1, true) ~= nil, true, size .. ": " .. text)
            eq(text:find("...", 1, true), nil, text)
        end
    end
    Packs.providers = Packs.providers or {}
    Packs.providers["p1"] = { state = "absent" }
    local row = rowOf({ kind = "source", title = "Alpha", source = "p1", why = {}, evidence = {} })
    eq(row.subState[2], true, "the state of the source")
    eq(row.subParts[2], "Not used: its pack is not installed") eq(row.subShort[2], "Not used: no pack")
    -- 35 characters, 313.3 px at large text: whole where there is room for it, short where not; never cut.
    local text = drawn(row, "large")
    eq(text:find("...", 1, true), nil, text)
    eq(text == (room(row, "large") >= 313.4 and "Not used: its pack is not installed" or "Not used: no pack"), true, text .. " in " .. room(row, "large"))
    text = drawn(row, "normal")
    eq(text:find("...", 1, true), nil, text)
    Packs.providers["p1"] = nil
end)

test("a source's short state keeps what the sentence says: the copy that could not be kept, and what a quarantine is for", function()
    local Actions = require "KnoxAtlas/ui/Actions"
    Packs.settings = Packs.settings or { off = {} }
    Packs.settings.off = Packs.settings.off or {}
    Packs.providers = Packs.providers or {}
    Packs.providers["p2"] = { state = "ok", keptFailed = true, cols = { n = 3 }, manifest = { version = 1 } }
    eq(Actions.sourceState("p2", true), "In use, copy not kept") eq(Actions.sourceState("p2"):find("its copy could not be kept", 1, true) ~= nil, true)
    Packs.providers["p2"].keptFailed = nil
    eq(Actions.sourceState("p2", true), "In use")
    for _, why in ipairs({ "build", "map" }) do
        Packs.providers["p2"] = { state = "quarantined", why = why }
        eq(Actions.sourceState("p2", true), "Not used: other " .. why) eq(Actions.sourceState("p2"), "Not used: made for another " .. why)
    end
    Packs.providers["p2"] = nil
end)

T.finish()
