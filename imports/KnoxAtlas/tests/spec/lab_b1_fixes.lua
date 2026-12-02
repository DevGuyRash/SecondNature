-- Fixes found by game test batch 1 (docs: tools/trace.py rows UX-02). Self-contained: the stand-ins
-- for the game's panels are the ones the field is drawn with in legacy.lua (methods that do nothing,
-- and nil for anything else), and what is checked is what the field does frame after frame.
-- Expected values come from the request: a search on screen is asked again when the full atlas
-- (Options "unexplored") is switched on or off, as the player saw in the game (lab, 2.3.1: the
-- list kept "Pick all 7983 that match" after the switch went off).
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Log = require "KnoxAtlas/Log"
Log.sink = function() end
UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
getText = getText or function(k) return k end
isClient = isClient or function() return false end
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
for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox" }) do
    package.preload["ISUI/" .. name] = function() _G[name] = _G[name] or class() end
end
local Route, Trip = require "KnoxAtlas/Route", require "KnoxAtlas/Trip"
local routeEnv, tripEnv = Route.env, Trip.env
local SearchBox = require "KnoxAtlas/ui/SearchBox"
Route.env, Trip.env = routeEnv, tripEnv
local Game = require "KnoxAtlas/Game"
local Options = require "KnoxAtlas/Options"

local typed, focused = "axe", true
local function newBox()
    return setmetatable({
        x = 0, y = 10, width = 460, height = 30, getBottom = function() return 40 end,
        map = { width = 1200, height = 900 }, backgroundColor = { a = 1 }, pendingText = "axe", pendingAt = 0, lastText = "axe", shownFor = "axe",
        entry = stand({ "setHeight", "setWidth", "unfocus" }, { getInternalText = function() return typed end, isFocused = function() return focused end,
            setText = function(_, text) typed = text end }),
        list = stand({ "setY", "setWidth", "setHeight", "clamp" }, { rows = {}, total = 0, setRows = function(self, rows) self.rows = rows end }),
        chips = stand({ "setWidth" }, { all = {}, height = 20, setChips = function(self, chips) self.all = chips end }),
        panel = stand(PANEL, {}), bar = stand(PANEL, { height = 0, setChips = none }),
    }, { __index = SearchBox })
end

local saved = { ready = Game.ready, clock = getTimestampMs, texture = getTexture, panel = ISPanelJoypad.prerender, run = SearchBox.runSearch }
local function setUp()
    getTimestampMs, getTexture = function() return 1000 end, function() return nil end
    ISPanelJoypad.prerender = function() end
    Game.ready = true
    typed, focused = "axe", true
end
local function tearDown()
    Game.ready, getTimestampMs, getTexture, ISPanelJoypad.prerender, SearchBox.runSearch = saved.ready, saved.clock, saved.texture, saved.panel, saved.run
end

test("a search on show is asked again when the full atlas is switched on, and again when it is switched off", function()
    setUp()
    local asked = 0
    -- The answer itself is not what is tested: what asks for it is. The real runSearch notes the setting it was run under.
    local real = SearchBox.runSearch
    SearchBox.runSearch = function(self, text)
        asked = asked + 1
        self.indexEpoch = require("KnoxAtlas/Index").epoch
        self.packsSeen = require("KnoxAtlas/Packs").version
        self.revealSeen = Options.get("unexplored") == true
    end
    local box = newBox()
    box:runSearch("axe")
    eq(asked, 1, "the first answer")
    box:prerender() box:prerender()
    eq(asked, 1, "frames with nothing changed ask nothing")
    Options.world.unexplored = true
    box:prerender()
    eq(asked, 2, "switched on: asked again")
    box:prerender()
    eq(asked, 2, "and once")
    Options.world.unexplored = nil
    box:prerender()
    eq(asked, 3, "switched off: asked again")
    SearchBox.runSearch = real
    tearDown()
end)

test("the real runSearch notes the setting it ran under", function()
    setUp()
    local box = newBox()
    Options.world.unexplored = true
    -- Search.job answers "axe" with nothing indexed; Work.now needs the clock.
    local oldPlayer, oldTime = getSpecificPlayer, getGameTime
    getSpecificPlayer = function() return nil end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local ok, why = pcall(box.runSearch, box, "axe")
    getSpecificPlayer, getGameTime = oldPlayer, oldTime
    require("KnoxAtlas/Work").cancel("search")
    assert(ok, why)
    eq(box.revealSeen, true, "the box remembers the full atlas was on (ran=" .. tostring(ok) .. ")")
    Options.world.unexplored = nil
    tearDown()
end)

io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
