-- Fixes found by game test batch 1 (UX-02). The field is the real SearchBox over the core's UI doubles, and what is checked is what
-- it does frame after frame. Expected values come from the request: a search on screen is asked again when the full map (the option
-- "unexplored") is switched on or off, as the player saw in the game (seen in the game: the list kept "Pick all 7983 that match" after the
-- switch went off).
--   lua5.1 tests/map/lab_b1_fixes.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
local D = T.ui()
T.localPlayer()
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end

local Options = require "SecondNature/Map/Options"
local Work = require "SecondNature/Core/Runtime/Work"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local SearchBox = require "SecondNature/Map/UI/SearchBox"

local function newBox()
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local box = SearchBox:new(map)
    box:initialise()
    map:addChild(box)
    box.entry:setText("axe")
    box.entry:focus()
    box.pendingText, box.pendingAt, box.lastText, box.shownFor = "axe", 0, "axe", "axe"
    return box
end

test("a search on show is asked again when the full map is switched on, and again when it is switched off", function()
    D.reset_all()
    Game.ready = true
    local asked = 0
    -- The answer itself is not what is tested: what asks for it is. The real runSearch notes the setting it was run under.
    local real = SearchBox.runSearch
    SearchBox.runSearch = function(self, text)
        asked = asked + 1
        self.indexEpoch = require("SecondNature/Map/Index").epoch
        self.packsSeen = require("SecondNature/Map/Packs").version
        self.revealSeen = Options.get("unexplored") == true
    end
    local box = newBox()
    box:runSearch("axe")
    eq(asked, 1, "the first answer")
    box:prerender() box:prerender()
    eq(asked, 1, "frames with nothing changed ask nothing")
    eq(Options.set("unexplored", true, "session"), true)
    box:prerender()
    eq(asked, 2, "switched on: asked again")
    box:prerender()
    eq(asked, 2, "and once")
    Options.unsetSession("unexplored")
    box:prerender()
    eq(asked, 3, "switched off: asked again")
    SearchBox.runSearch = real
end)

test("the real runSearch notes the setting it ran under", function()
    D.reset_all()
    Game.ready = true
    local box = newBox()
    eq(Options.set("unexplored", true, "session"), true)
    -- Search.job answers "axe" with nothing indexed; Work.now needs the clock.
    local ok, why = pcall(box.runSearch, box, "axe")
    Work.cancel("search")
    Options.unsetSession("unexplored")
    assert(ok, why)
    eq(box.revealSeen, true, "the box remembers the full map was on")
end)

T.finish()
