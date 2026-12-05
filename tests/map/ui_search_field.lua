-- The search field while the index is being read. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test. The field is the real SearchBox over the core's UI doubles (the game's panels, text entry
-- and context menu as they behave): what is checked is what it puts in its list and its chips, and which menus it closes, frame
-- after frame.
--   lua5.1 tests/map/ui_search_field.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
local game = T.installGame({})
local D = T.ui()
T.localPlayer()

local Search = require "SecondNature/Map/Search"
local Places = require "SecondNature/Map/Places"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Theme = require "SecondNature/Core/UI/Theme"
local Menu = require "SecondNature/Core/UI/Menu"
local Actions = require "SecondNature/Map/UI/Actions"
local SearchBox = require "SecondNature/Map/UI/SearchBox"

-- The world map the field sits on: a panel of the map's size, for the first local player.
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
local function typed(box, text) box.entry:setText(text) end

-- The answer for "axe", with its chips (+ Filter and what it can be narrowed to).
local function answered(box)
    local job = Search.job("axe", 0, 0, 20, { now = 10 })
    while not job.step() do end
    box.shown = job.results
    box.list:setRows({ { title = "Axe", result = { title = "Axe" } } })
    box:showChips(job, "axe")
    eq(#box.chips.all > 1, true, "the answer has chips")
end

-- The game's one context menu of the player, counted when something closes it with its submenus (closeAll).
local closed = 0
do
    local real = ISContextMenu.closeAll
    function ISContextMenu:closeAll() closed = closed + 1 return real(self) end
end
local function menuVisible() return getPlayerContextMenu(0):isVisible() end

-- A menu the game itself opens, not through the module (the map's own, an item's).
local function gameMenu()
    local menu = ISContextMenu.get(0, 10, 10)
    menu:addOption("the game's", nil, function() end)
end
-- A chip clicked: + Filter's menu, through the field's own handler and the module's menu.
local function chipMenu(box)
    for _, chip in ipairs(box.chips.all) do if chip.strong then chip.run() return end end
    error("no + Filter chip")
end
local function faults()
    local out = {}
    for _, line in ipairs(game.console) do if string.find(line, "guard.fault", 1, true) then out[#out + 1] = line end end
    return out
end
local function frame(box)
    local before = #faults()
    box:prerender()
    eq(#faults(), before, faults()[before + 1])
end
local function setUp()
    D.reset_all()
    D.mouse.x, D.mouse.y = 100, 100
    game.console = {}
    Game.ready = true
    closed = 0
    Theme.apply("normal", "normal")
end
local READING = getText("UI_SecondNature_map_gettingReady")
local START = getText("UI_SecondNature_map_searchStart")

test("while the map is being read, nothing of the last answer stays under the field: no chips, no results, no menu of a chip", function()
    setUp()
    local box = newBox()
    answered(box)
    -- A chip's menu is open when the index is read again (a partition changed); the player types on.
    chipMenu(box)
    eq(menuVisible(), true, "the chip's menu is open") eq(box.menuOpen ~= nil, true)
    Game.ready = false
    typed(box, "axe cat:tool")
    closed = 0
    frame(box)
    eq(#box.list.rows, 1) eq(box.list.rows[1].title, READING)
    eq(#box.chips.all, 0, "no chips of the last answer") eq(box.shown, nil, "its results are not counted as shown")
    eq(box.shownFor, nil, "Enter waits for the answer to what the field says")
    eq(menuVisible(), false, "the chip's menu is closed") eq(closed, 1, "as the game closes one") eq(box.menuOpen, nil)
    -- Frames go by: still only that.
    frame(box) frame(box)
    eq(box.list.rows[1].title, READING) eq(#box.chips.all, 0)
    Game.ready = true
end)

test("while the map is being read, a field closed and typed in again, or emptied, shows what is true of it", function()
    setUp()
    local box = newBox()
    Game.ready = false
    frame(box)
    eq(box.list.rows[1].title, READING)
    -- Closed (Escape, a result taken), then typed in again: still being read.
    box:close()
    typed(box, "nails")
    frame(box)
    eq(#box.list.rows, 1) eq(box.list.rows[1].title, READING) eq(#box.chips.all, 0, "no chips made for the empty field")
    -- An answer on show, then the index read again and the field emptied before the next frame.
    box = newBox()
    Game.ready = true
    answered(box)
    Game.ready = false
    typed(box, "")
    frame(box)
    eq(box.list.rows[1].title, START, "how to start, not the answer for axe")
    eq(#box.chips.all, 1, "+ Filter alone") eq(box.chips.all[1].text, getText("UI_SecondNature_map_flt_add"))
    Game.ready = true
end)

test("while the map is being read, the menu of a chip goes with it, and only that menu", function()
    setUp()
    local function waitingWith(other, text)
        local box = newBox()
        Game.ready = true
        answered(box)
        chipMenu(box)
        if other then other() end
        Game.ready = false
        typed(box, text)
        closed = 0
        frame(box)
        return box
    end
    -- Emptied while a chip's menu is open: how to start, and the menu closed.
    local box = waitingWith(nil, "")
    eq(box.list.rows[1].title, START) eq(menuVisible(), false) eq(closed, 1)
    -- The game's own menu opened over it before a frame of the field: that one stays.
    box = waitingWith(gameMenu, "axe cat:tool")
    eq(box.list.rows[1].title, READING) eq(menuVisible(), true, "the game's menu stays") eq(closed, 0) eq(box.menuOpen, nil)
    -- Another of the module's menus (the map's) opened over it: that one stays too.
    box = waitingWith(function()
        Actions.open({ { id = "x", label = "An entry", icon = "map_star", run = function() end } }, { surface = "map" }, 5, 5, nil)
    end, "axe cat:tool")
    eq(menuVisible(), true, "the map's menu stays") eq(closed, 0)
    Game.ready = true
end)

test("while the map is being read, a result's menu goes with the results, and only that menu", function()
    setUp()
    local function waitingWith(other)
        local box = newBox()
        Game.ready = true
        -- A saved place to find; what earlier tests left of the index has no shed.
        local places = Places.list
        Places.list = { { name = "Tool Shed", x = 5, y = 5, id = 901 } }
        local job = Search.job("shed", 0, 0, 20, { now = 10 })
        while not job.step() do end
        Places.list = places
        box:show("shed", job, 0)
        -- The first result's right-click menu, as its row opens it.
        local row = nil
        for _, r in ipairs(box.list.rows) do if r.result and r.menu then row = r break end end
        assert(row, "a result with a menu: " .. #job.results .. " results")
        row.menu(row, 10, 10, box.list)
        eq(menuVisible(), true, "the result's menu is open")
        if other then other() end
        Game.ready = false
        typed(box, "axe cat:tool")
        closed = 0
        frame(box)
        return box
    end
    local box = waitingWith(nil)
    eq(box.list.rows[1].title, READING) eq(menuVisible(), false, "the result's menu is closed") eq(closed, 1)
    box = waitingWith(gameMenu)
    eq(menuVisible(), true, "the game's menu opened since stays") eq(closed, 0)
    Game.ready = true
end)

test("a menu opened with the mouse gives a controller's focus to nothing it kept from an earlier menu", function()
    setUp()
    D.controller(0)
    local focus = {}
    D.mouseActive = false
    local entries = { { id = "x", label = "An entry", icon = "map_star", run = function() end } }
    Actions.open(entries, { surface = "results", focus = focus, playerIndex = 0 }, 1, 1, nil)
    eq(getPlayerContextMenu(0).origin, focus, "a controller's menu goes back where it came from")
    D.mouseActive = true
    Actions.open(entries, { surface = "map", playerIndex = 0 }, 1, 1, nil)
    eq(getPlayerContextMenu(0).origin, nil, "opened with the mouse: no focus to give back")
    D.mouseActive = false
end)

test("an Enter pressed while the map is being read is not taken for words typed after the field was emptied", function()
    setUp()
    local box = newBox()
    Game.ready = false
    frame(box)
    box:choose(1)
    eq(box.chooseWhenReady, true, "waits for the answer")
    typed(box, "")
    frame(box)
    eq(box.chooseWhenReady, false, "emptied: no longer waiting to take one")
    Game.ready = true
end)

-- The text size was changed (Options, then Theme.apply) with search results open, and the rows' heights and the chips' places were
-- not worked out again until the text or the width changed. By hand: one frame lays the answer out again once for a new
-- Theme.version, with the rows and chips it has, the scroll kept, and the next frames do not.
test("a change of text size lays the open answer out again, once, and keeps what is on show", function()
    setUp()
    local box = newBox()
    answered(box)
    frame(box)
    local rows, chips = box.list.rows, box.chips.all
    local laid, chipped, kept = 0, 0, nil
    local setRows, setChips = box.list.setRows, box.chips.setChips
    box.list.setRows = function(self, r, keep) laid = laid + 1 kept = keep eq(r, rows, "the same rows") return setRows(self, r, keep) end
    box.chips.setChips = function(self, c) chipped = chipped + 1 eq(c, chips, "the same chips") return setChips(self, c) end
    frame(box) frame(box)
    eq(laid, 0, "no change: not laid out again") eq(chipped, 0)
    Theme.apply("large", "normal")
    frame(box)
    eq(laid, 1, "the text size changed: laid out again") eq(chipped, 1) eq(kept, true, "with the scroll kept")
    frame(box)
    eq(laid, 1) eq(chipped, 1)
    Theme.apply("normal", "normal")
    frame(box)
    eq(laid, 2, "and again for the size before") eq(chipped, 2)
    Game.ready = true
end)

T.finish()
