-- A row that only explains itself (Rows `explain`) is reached from the keyboard in the search field and in a list: the field's own
-- callbacks (Down, Enter, the menu key, Shift+F10) and the list's (Rows.onKey, as the map's key hook calls it). The field is the real
-- SearchBox with the real Rows list, over stand-ins for the game's panels, each of which answers any method with nothing.
--   lua5.1 tests/run.lua [path to the game's media folder] explain_keys
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
T.installFonts()
-- A base class for the panels: new() gives a table with its place and size, and any method not defined does nothing.
local function none() return nil end
local root = setmetatable({}, { __index = function() return none end })
root.__index = root
function root.new(cls, x, y, w, h) return setmetatable({ x = x, y = y, width = w, height = h }, cls) end
function root.derive(cls, name)
    local d = setmetatable({ Type = name }, { __index = cls })
    d.__index = d
    return d
end
setmetatable(root, { __index = function() return none end })
for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox", "ISButton" }) do
    package.preload["ISUI/" .. name] = function() _G[name] = root:derive(name) end
end
getTexture = function() return {} end
Keyboard = { KEY_ESCAPE = 1, KEY_INSERT = 210, KEY_APPS = 221, KEY_F10 = 68, KEY_RETURN = 28, KEY_NUMPADENTER = 156, KEY_UP = 200, KEY_DOWN = 208, isKeyDown = function() return false end }
Joypad = { AButton = 1, BButton = 2, XButton = 3, YButton = 4 }
local shift = false
isShiftKeyDown = function() return shift end
isCtrlKeyDown = function() return false end
T.loadKeepingEnv("KnoxAtlas/Game")
local Menus = require "KnoxAtlas/ui/Menus"
local Rows = require "KnoxAtlas/ui/Rows"
local SearchBox = require "KnoxAtlas/ui/SearchBox"
local Dock = require "KnoxAtlas/ui/Dock"

local opened
Menus.open = function(actions, ctx) opened = { actions = actions, ctx = ctx } Menus.opened = (Menus.opened or 0) + 1 return true end
local SENTENCE = "The roads could not be read from the game, so searches wait for them and routes use the roads read before; they are read again by themselves a few times, and whenever the game's data changes (the log says why)"

local function said(menu)
    local out = {}
    for _, action in ipairs(menu.actions) do out[#out + 1] = action.label end
    return (string.gsub(table.concat(out, " "), "%s+", " "))
end

-- The field with its list, made as the game makes it, showing one row that has only an explanation.
local function field()
    local box = SearchBox:new(setmetatable({ width = 1200, height = 900 }, { __index = function() return none end }))
    box:createChildren()
    box.entry.getInternalText = function() return "axe" end
    box.shownFor = "axe"
    box.list.getAbsoluteX = function() return 0 end
    box.list.getAbsoluteY = function() return 0 end
    box.list:setRows({ { title = "Roads not read: search waits", explain = { SENTENCE } } })
    return box
end

test("in the search field Down lands on a notice and Enter opens what it explains", function()
    local box = field()
    opened = nil
    box.entry.onPressDown()
    eq(box.list.index, 1)
    box.entry.onCommandEntered()
    assert(opened, "Enter opened the explanation")
    eq(said(opened), SENTENCE) eq(opened.ctx.surface, "results")
end)

test("in the search field the menu key and Shift+F10 open the highlighted row's menu", function()
    local box = field()
    box.entry.onPressDown()
    opened = nil
    box.entry.onOtherKey(box.entry, Keyboard.KEY_APPS)
    assert(opened, "the menu key opened it")
    eq(said(opened), SENTENCE)
    opened, shift = nil, true
    box.entry.onOtherKey(box.entry, Keyboard.KEY_F10)
    shift = false
    assert(opened, "Shift+F10 opened it")
    -- F10 alone, and the menu key with nothing highlighted, do nothing.
    opened = nil
    box.entry.onOtherKey(box.entry, Keyboard.KEY_F10)
    box.list.index = 0
    box.entry.onOtherKey(box.entry, Keyboard.KEY_APPS)
    eq(opened, nil)
end)

test("in a list with the keyboard Enter and the A button open an explanation when the row has no click of its own", function()
    local list = Rows:new(1, 0, 100, 100)
    list.getAbsoluteX = function() return 0 end
    list.getAbsoluteY = function() return 0 end
    list.openActions = false -- a dock list opens its menus as they are; the stand-in answers every missing field
    list.isReallyVisible = function() return true end
    list:setRows({ { title = "Nothing remembered yet; look into a container", explain = { "Nothing remembered yet: containers you look into are remembered here." } },
        { title = "Has a click", run = function() end } })
    Rows.focused, list.index = list, 1
    opened = nil
    eq(Rows.onKey(Keyboard.KEY_RETURN), true)
    assert(opened, "Enter opened the explanation")
    eq(said(opened), "Nothing remembered yet: containers you look into are remembered here.")
    -- A click on it, the same.
    opened = nil
    list:onMouseDown(10, 10) list:onMouseUp(10, 10)
    assert(opened, "a click opened it")
    -- The controller's A button.
    opened = nil
    list:onJoypadDown(Joypad.AButton, {})
    assert(opened, "the A button opened it")
    Rows.focused = nil
end)

test("a row that has a click keeps it: Enter runs it and opens no explanation", function()
    local list = Rows:new(1, 0, 100, 100)
    local ran = 0
    list:setRows({ { title = "Both", run = function() ran = ran + 1 end, explain = { "x" } } })
    opened = nil
    list:activate(1)
    eq(ran, 1) eq(opened, nil)
end)

test("a dock list's menus are logged under the surface of its view", function()
    eq(Dock.surfaceOf({ trip = true }), "trip") eq(Dock.surfaceOf({ navigate = true }), "navigate")
    eq(Dock.surfaceOf({ picked = true }), "picked") eq(Dock.surfaceOf({ target = {} }), "card")
    local list = Rows:new(1, 0, 100, 100)
    list.getAbsoluteX = function() return 0 end
    list.getAbsoluteY = function() return 0 end
    list.openActions = false
    list.surface = Dock.surfaceOf({ trip = true })
    list:setRows({ { title = "x", explain = { "y" } } })
    opened = nil
    list:openMenu(1)
    eq(opened.ctx.surface, "trip")
end)

test("Enter on the notice that the roads could not be read opens its explanation and queues no choice", function()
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
    box:showWaiting("axe", false)
    box.list.index = 1
    opened = nil
    box.entry.onCommandEntered()
    eq(opened, nil) eq(rawget(box, "chooseWhenReady"), true)
end)

T.finish()
