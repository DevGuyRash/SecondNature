-- A row that only explains itself (its `explain` sentences, opened as the information rows of a menu) is reached from the keyboard in
-- the search field and in a list: the field's own callbacks (Down, Enter, the menu key, Shift+F10) and the list's (Rows.onKey, as
-- the map's key hook calls it, and the controller's A button). The field is the real SearchBox with the core's row list, over the
-- core's UI doubles; what is read is the game's context menu that opens.
--   lua5.1 tests/map/explain_keys.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
local D = T.ui()
T.localPlayer()
Keyboard.KEY_INSERT = 210
local Rows = require "SecondNature/Core/UI/Kit/Rows"
local Kit = require "SecondNature/Core/UI/Kit"
local Menu = require "SecondNature/Core/UI/Menu"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local SearchBox = require "SecondNature/Map/UI/SearchBox"
local Dock = require "SecondNature/Map/UI/Dock"

local SENTENCE = "The roads could not be read from the game, so searches wait for them and routes use the roads read before; they are read again by themselves a few times, and whenever the game's data changes (the log says why)"

-- The menus the module opens, each noted with the context it was opened with (the surface it is logged under), then opened as before.
local opened
do
    local open = Menu.open
    function Menu.open(playerIndex, entries, ctx, x, y, above)
        local menu = open(playerIndex, entries, ctx, x, y, above)
        if menu then opened = { ctx = ctx, menu = menu } end
        return menu
    end
end
local function said()
    local out = {}
    for _, name in ipairs(D.optionNames(opened.menu)) do out[#out + 1] = name end
    return (string.gsub(table.concat(out, " "), "%s+", " "))
end
local function close() getPlayerContextMenu(0):closeAll() end
local function reset() D.reset_all() D.shift = false opened = nil close() Rows.focused = nil Game.ready = true end

-- The field with its list, made as the game makes it, showing one row that has only an explanation.
local function field()
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local box = SearchBox:new(map)
    box:initialise()
    map:addChild(box)
    box.entry:setText("axe")
    box.shownFor = "axe"
    box.list:setRows({ box:explained({ title = "Roads not read: search waits" }, { SENTENCE }) })
    return box
end
-- A list of the core's, as a dock has: its rows finished as the dock finishes them (a row's sentences are its menu).
local function dockList(rows, surface)
    local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list:setWidth(300) list:setHeight(200)
    list.surface = surface
    list:setRows(Dock.finish(rows))
    return list
end

test("in the search field Down lands on a notice and Enter opens what it explains", function()
    reset()
    local box = field()
    box.entry.onPressDown()
    eq(box.list.index, 1)
    box.entry.onCommandEntered()
    assert(opened, "Enter opened the explanation")
    eq(said(), SENTENCE) eq(opened.ctx.surface, "results")
end)

test("in the search field the menu key and Shift+F10 open the highlighted row's menu", function()
    reset()
    local box = field()
    box.entry.onPressDown()
    opened = nil
    box.entry.onOtherKey(box.entry, Keyboard.KEY_APPS)
    assert(opened, "the menu key opened it")
    eq(said(), SENTENCE)
    opened, D.shift = nil, true
    box.entry.onOtherKey(box.entry, Keyboard.KEY_F10)
    D.shift = false
    assert(opened, "Shift+F10 opened it")
    -- F10 alone, and the menu key with nothing highlighted, do nothing.
    opened = nil
    box.entry.onOtherKey(box.entry, Keyboard.KEY_F10)
    box.list:setIndex(0)
    box.entry.onOtherKey(box.entry, Keyboard.KEY_APPS)
    eq(opened, nil)
end)

test("in a list with the keyboard Enter and the A button open an explanation when the row has no click of its own", function()
    reset()
    local list = dockList({ { title = "Nothing remembered yet; look into a container", explain = { "Nothing remembered yet: containers you look into are remembered here." } },
        { title = "Has a click", run = function() end } }, "card")
    Rows.focused, list.index = list, 1
    opened = nil
    eq(Rows.onKey(Keyboard.KEY_RETURN), true)
    assert(opened, "Enter opened the explanation")
    eq(said(), "Nothing remembered yet: containers you look into are remembered here.")
    -- A click on it, the same.
    close() opened = nil
    D.click(list, 10, 20)
    assert(opened, "a click opened it")
    -- The controller's A button.
    close() opened = nil
    list:onJoypadDown(Joypad.AButton, {})
    assert(opened, "the A button opened it")
    Rows.focused = nil
end)

test("a row that has a click keeps it: Enter runs it and opens no explanation", function()
    reset()
    local ran = 0
    local list = dockList({ { title = "Both", run = function() ran = ran + 1 end, explain = { "x" } } }, "card")
    list:activate(1)
    eq(ran, 1) eq(opened, nil)
end)

test("a dock list's menus are logged under the surface of its view", function()
    reset()
    eq(Dock.surfaceOf({ trip = true }), "trip") eq(Dock.surfaceOf({ navigate = true }), "navigate")
    eq(Dock.surfaceOf({ picked = true }), "picked") eq(Dock.surfaceOf({ target = {} }), "card")
    local list = dockList({ { title = "x", explain = { "y" } } }, Dock.surfaceOf({ trip = true }))
    opened = nil
    list:openMenu(1)
    eq(opened.ctx.surface, "trip")
end)

test("Enter on the notice that the roads could not be read opens its explanation and queues no choice", function()
    reset()
    local box = field()
    box:showWaiting("axe", true)
    assert(box.shownFor ~= "axe", "waiting clears what was shown for")
    opened = nil
    box.entry.onPressDown()
    eq(box.list.index, 1)
    box.entry.onCommandEntered()
    assert(opened, "Enter opened the explanation")
    eq(rawget(box, "chooseWhenReady"), nil, "no result is chosen when the answer comes")
    -- Waiting for the map to be read has no explanation: Enter waits for the answer, as it did.
    close()
    box:showWaiting("axe", false)
    box.list:setIndex(1)
    opened = nil
    box.entry.onCommandEntered()
    eq(opened, nil) eq(rawget(box, "chooseWhenReady"), true)
end)

T.finish()
