-- The search field while the index is being read. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] ui_search_field
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Search = require "KnoxAtlas/Search"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Log = T.quietLog()

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installFonts()
T.loadKeepingEnv("KnoxAtlas/Game")

-- The search field while the index is being read: drawn with stand-ins for the game's panels (the
-- ISUI base classes and the objects under the field). Each answers only the methods the field
-- calls, which do nothing, and nil for anything else, as a missing field is in the game; what is
-- checked is what the field puts in its list and its chips, frame after frame.
do
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    getText = getText or function(k) return k end
    local function none() return nil end
    -- An object with these methods doing nothing, and these fields.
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
        -- An earlier test may have loaded these with stand-ins of its own and cleared the globals.
        package.loaded["ISUI/" .. name] = nil
        package.preload["ISUI/" .. name] = function() _G[name] = _G[name] or class() end
    end
    local routeEnv, tripEnv = Route.env, Trip.env
    local SearchBox = require "KnoxAtlas/ui/SearchBox"
    Route.env, Trip.env = routeEnv, tripEnv
    local Game = require "KnoxAtlas/Game"
    local Menus = require "KnoxAtlas/ui/Menus"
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
    -- The answer for "axe", with its chips (+ Filter and what it can be narrowed to).
    local function answered(box)
        local job = Search.job("axe", 0, 0, 20, { now = 10 })
        while not job.step() do end
        box.shown = job.results
        box.list:setRows({ { title = "Axe", result = { title = "Axe" } } })
        box:showChips(job, "axe")
        eq(#box.chips.all > 1, true, "the answer has chips")
    end
    local saved = { ready = Game.ready, clock = getTimestampMs, texture = getTexture, panel = ISPanelJoypad.prerender, last = Menus.last,
        context = ISContextMenu, fill = Menus.fill, mx = getMouseX, my = getMouseY, joypad = JoypadState }
    -- The game's context menu: one object, filled again for every menu (ISContextMenu.get, which
    -- clears it: table.wipe of its options, every key). closeAll hides it with its submenus.
    local shared = { options = {}, visible = false, closed = 0 }
    function shared:isVisible() return self.visible end
    function shared:setVisible(v) self.visible = v end
    function shared:closeAll() self.closed, self.visible = self.closed + 1, false end
    local function get()
        for k in pairs(shared.options) do shared.options[k] = nil end
        shared.visible = true
        return shared
    end
    -- A menu the game itself opens, not through Menus.open (the map's own, an item's).
    local function gameMenu() get().options[1] = { name = "the game's" } end
    -- A chip clicked: + Filter's menu, through the field's own handler and Menus.open.
    local function chipMenu(box)
        for _, chip in ipairs(box.chips.all) do if chip.strong then chip.run() return end end
        error("no + Filter chip")
    end
    local faults = {}
    local function frame(box)
        local sink = Log.sink
        Log.sink = function(text) if string.find(text, '"ev":"fault"', 1, true) then faults[#faults + 1] = text end end
        box:prerender()
        Log.sink = sink
        eq(#faults, 0, faults[1])
    end
    local function setUp()
        getTimestampMs, getTexture = function() return 1000 end, function() return nil end
        ISPanelJoypad.prerender = function() end
        typed, focused, faults = "axe", true, {}
        ISContextMenu, JoypadState = { get = get }, { players = {} }
        getMouseX, getMouseY = function() return 100 end, function() return 100 end
        -- What goes in a menu is not looked at here (it reads the player for its log line).
        Menus.fill = function(menu) menu.options[1] = { name = "an entry" } return 1 end
        shared.visible, shared.closed = false, 0
    end
    local function tearDown()
        Game.ready, getTimestampMs, getTexture, ISPanelJoypad.prerender, Menus.last = saved.ready, saved.clock, saved.texture, saved.panel, saved.last
        ISContextMenu, Menus.fill, getMouseX, getMouseY, JoypadState = saved.context, saved.fill, saved.mx, saved.my, saved.joypad
    end
    local READING = getText("UI_KnoxAtlas_gettingReady")
    test("while the map is being read, nothing of the last answer stays under the field: no chips, no results, no menu of a chip", function()
        setUp()
        local box = newBox()
        answered(box)
        -- A chip's menu is open when the index is read again (a partition changed); the player types on.
        chipMenu(box)
        eq(shared.visible, true, "the chip's menu is open") eq(box.menuOpen ~= nil, true)
        Game.ready = false
        typed = "axe cat:tool"
        frame(box)
        eq(#box.list.rows, 1) eq(box.list.rows[1].title, READING)
        eq(#box.chips.all, 0, "no chips of the last answer") eq(box.shown, nil, "its results are not counted as shown")
        eq(box.shownFor, nil, "Enter waits for the answer to what the field says")
        eq(shared.visible, false, "the chip's menu is closed") eq(shared.closed, 1, "as the game closes one") eq(box.menuOpen, nil)
        -- Frames go by: still only that.
        frame(box) frame(box)
        eq(box.list.rows[1].title, READING) eq(#box.chips.all, 0)
        tearDown()
    end)
    test("while the map is being read, a field closed and typed in again, or emptied, shows what is true of it", function()
        setUp()
        local box = newBox()
        Game.ready = false
        frame(box)
        eq(box.list.rows[1].title, READING)
        -- Closed (Escape, a result taken), then typed in again: still being read.
        box:close()
        typed = "nails"
        frame(box)
        eq(#box.list.rows, 1) eq(box.list.rows[1].title, READING) eq(#box.chips.all, 0, "no chips made for the empty field")
        -- An answer on show, then the index read again and the field emptied before the next frame.
        box = newBox()
        Game.ready = true
        answered(box)
        Game.ready = false
        typed = ""
        frame(box)
        eq(box.list.rows[1].title, getText("UI_KnoxAtlas_searchStart"), "how to start, not the answer for axe")
        eq(#box.chips.all, 1, "+ Filter alone") eq(box.chips.all[1].text, getText("UI_KnoxAtlas_flt_add"))
        tearDown()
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
            typed = text
            shared.closed = 0
            frame(box)
            return box
        end
        -- Emptied while a chip's menu is open: how to start, and the menu closed.
        local box = waitingWith(nil, "")
        eq(box.list.rows[1].title, getText("UI_KnoxAtlas_searchStart")) eq(shared.visible, false) eq(shared.closed, 1)
        -- The game's own menu opened over it before a frame of the field: that one stays.
        box = waitingWith(gameMenu, "axe cat:tool")
        eq(box.list.rows[1].title, READING) eq(shared.visible, true, "the game's menu stays") eq(shared.closed, 0) eq(box.menuOpen, nil)
        -- Another of the mod's menus (the map's) opened over it: that one stays too.
        box = waitingWith(function() Menus.open({}, { surface = "map" }, 5, 5, nil) end, "axe cat:tool")
        eq(shared.visible, true, "the map's menu stays") eq(shared.closed, 0)
        tearDown()
    end)
    test("while the map is being read, a result's menu goes with the results, and only that menu", function()
        setUp()
        local function waitingWith(other)
            local box = newBox()
            Game.ready = true
            -- A saved place to find; what earlier tests left of the index has no axe.
            local places = Places.list
            Places.list = { { name = "Tool Shed", x = 5, y = 5, id = 901 } }
            local job = Search.job("shed", 0, 0, 20, { now = 10 })
            while not job.step() do end
            Places.list = places
            -- Distances are shown in the game's units (getCore): not what is looked at here.
            local distance = Game.distance
            Game.distance = function(d) return tostring(d) end
            box:show("shed", job, 0)
            Game.distance = distance
            -- The first result's right-click menu, as its row opens it.
            local row = nil
            for _, r in ipairs(box.list.rows) do if r.result and r.menu then row = r break end end
            assert(row, "a result with a menu: " .. #job.results .. " results")
            row.menu(row, 10, 10, box.list)
            eq(shared.visible, true, "the result's menu is open")
            if other then other() end
            Game.ready = false
            typed = "axe cat:tool"
            shared.closed = 0
            frame(box)
            return box
        end
        local box = waitingWith(nil)
        eq(box.list.rows[1].title, READING) eq(shared.visible, false, "the result's menu is closed") eq(shared.closed, 1)
        box = waitingWith(gameMenu)
        eq(shared.visible, true, "the game's menu opened since stays") eq(shared.closed, 0)
        tearDown()
    end)
    test("a menu opened with the mouse gives a controller's focus to nothing it kept from an earlier menu", function()
        setUp()
        JoypadState = { players = { {} } }
        local mouseLast = false
        wasMouseActiveMoreRecentlyThanJoypad = function() return mouseLast end
        local focus = {}
        setJoypadFocus = function() end
        Menus.open({}, { surface = "results", focus = focus }, 1, 1, nil)
        eq(shared.origin, focus, "a controller's menu goes back where it came from")
        mouseLast = true
        Menus.open({}, { surface = "map" }, 1, 1, nil)
        eq(shared.origin, nil, "opened with the mouse: no focus to give back")
        wasMouseActiveMoreRecentlyThanJoypad, setJoypadFocus = nil, nil
        tearDown()
    end)
    test("an Enter pressed while the map is being read is not taken for words typed after the field was emptied", function()
        setUp()
        local box = newBox()
        Game.ready = false
        frame(box)
        box:choose(1)
        eq(box.chooseWhenReady, true, "waits for the answer")
        typed = ""
        frame(box)
        eq(box.chooseWhenReady, false, "emptied: no longer waiting to take one")
        tearDown()
    end)
    -- Lab batch 8: the text size was changed (Options, then Theme.apply) with search results open, and the rows' heights and the chips' places were not worked out
    -- again until the text or the width changed. By hand: one frame lays the answer out again once for a new Theme.version, with the rows and chips it has, the scroll kept,
    -- and the next frames do not.
    test("a change of text size lays the open answer out again, once, and keeps what is on show", function()
        setUp()
        local Theme = require "KnoxAtlas/ui/Theme"
        isGamePaused = isGamePaused or function() return false end
        local box = newBox()
        answered(box)
        Game.ready = true
        local rows, chips = box.list.rows, box.chips.all
        local laid, chipped, kept = 0, 0, nil
        box.list.setRows = function(self, r, keep) laid = laid + 1 kept = keep eq(r, rows, "the same rows") end
        box.chips.setChips = function(self, c) chipped = chipped + 1 eq(c, chips, "the same chips") end
        frame(box)
        eq(laid, 1, "the first frame lays it out for the text size it has") eq(chipped, 1) eq(kept, true, "with the scroll kept")
        frame(box) frame(box)
        eq(laid, 1, "no change: not laid out again") eq(chipped, 1)
        Theme.apply(true, false)
        frame(box)
        eq(laid, 2, "the text size changed: laid out again") eq(chipped, 2) eq(kept, true)
        frame(box)
        eq(laid, 2) eq(chipped, 2)
        Theme.apply(false, false)
        frame(box)
        eq(laid, 3, "and again for the size before") eq(chipped, 3)
        tearDown()
    end)
end

T.finish()
