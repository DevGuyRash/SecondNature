-- Kit's widgets and window shell over the ISUI doubles. Sizes are worked by hand at the stand-in font (7 pixels a character,
-- 16 a line): a button is its text plus two pads of 9, a tab its text plus a line, the title bar 17, the resize handle 13.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(100000)
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
local Rows = S.fresh "SecondNature/Core/UI/Kit/Rows"
local Kit = S.fresh "SecondNature/Core/UI/Kit"
S.fresh "SecondNature/Core/UI/Kit/Window"

local function reset()
    D.reset_all()
    Theme.forget()
    Theme.apply("normal", "normal")
    Rows.focused = nil
    D.speedTouched = nil
end
local function near(a, b) return math.abs(a - b) < 1e-6 end
local function parent() local p = ISPanel:new(0, 0, 600, 400); p:initialise(); return p end

-- Buttons -----------------------------------------------------------------------------------------------------------------------
reset()
local host, clicks = parent(), {}
local button = Kit.button(host, "Go", function(b) clicks[#clicks + 1] = b end, { tone = "primary", tooltip = "Does it", id = "go" })
eq(button.title, "Go", "title") eq(button.width, 14 + 18, "two characters at seven pixels and two pads of nine")
eq(button.height, 24, "a line and eight")
eq(button.tooltip, "Does it", "tooltip")
eq(button.parent, host, "added to its parent")
D.click(button, 3, 3)
eq(#clicks, 1, "a click runs it") eq(clicks[1], button, "with the button")
button:setEnable(false)
D.click(button, 3, 3)
eq(#clicks, 1, "a disabled button does nothing")
check(near(button.backgroundColor.a, 0.20 * 0.4), "disabled: the fill is a fifth, fading by 0.4")
button:setEnable(true)
check(near(button.backgroundColor.a, 0.20) and near(button.backgroundColor.r, Theme.colors.accent.r), "enabled: the primary tone's accent")
button:setTone("danger")
check(near(button.backgroundColor.r, Theme.colors.bad.r) and near(button.textColor.r, Theme.colors.bad.r), "a tone change repaints")
-- The palette changes under an open window.
Theme.apply("normal", "high")
button:prerender()
check(near(button.backgroundColor.r, Theme.colors.bad.r) and Theme.colors.bad.g > 0.4, "a contrast change reaches a button that is already open")
Theme.apply("normal", "normal")
button:setText("A much longer caption")
eq(button.width, 21 * 7 + 18, "a new caption resizes it")
Log.module("logistics") -- a module that has used its logger: its faults are written there
local failing = Kit.button(host, "Bad", function() error("boom") end, { id = "logistics.pane" })
check(pcall(function() D.click(failing, 3, 3) end), "a failing click is caught")
check(#Log.module("logistics"):recent(50, "site=logistics.pane:kit.button") >= 1, "and logged to the module the id names, against that button")
local icon = Kit.icon(host, "Item_Pan", 30, function() clicks[#clicks + 1] = "icon" end, { tooltip = "Pan" })
eq(icon.width, 30, "square") eq(icon.height, 30, "square") eq(icon.image.name, "Item_Pan", "the picture") eq(icon.forcedWidthImage, 18, "drawn at 62% of its box")
D.click(icon, 3, 3)
eq(clicks[#clicks], "icon", "an icon button clicks")

-- Toggle
local changes = {}
local toggle = Kit.toggle(host, "Collect nearby", false, function(on, widget) changes[#changes + 1] = on end, { id = "t" })
D.click(toggle, 3, 3)
D.click(toggle, 3, 3)
eq(changes[1], true, "the first click turns it on") eq(changes[2], false, "the second off")
toggle:set(true)
check(toggle.on, "set")

-- Tabs ---------------------------------------------------------------------------------------------------------------------------
local tabs, chosen = nil, {}
tabs = Kit.tabs(host, { { id = "now", title = "Now" }, { id = "log", title = "Log" }, { id = "settings", title = "Settings", right = true } },
    function(id) chosen[#chosen + 1] = id end, { current = "now" })
tabs:setWidth(400)
tabs:arrange()
eq(tabs.slots[1].x, 6, "the first tab starts at six") eq(tabs.slots[1].w, 3 * 7 + 16, "a tab is its text and a line")
eq(tabs.slots[2].x, 6 + 37 + 2, "the next after a gap of two")
eq(tabs.slots[3].x, 400 - (8 * 7 + 16) - 6, "a right tab sits at the right edge")
eq(tabs:minWidth(), 6 + (37 + 2) + (37 + 2) + (8 * 7 + 16 + 2) + 4, "the width every tab needs (each with its gap), the right one beside the others")
D.pointAt(tabs, 6 + 37 + 2 + 5, 5)
tabs.pointer = true
check(tabs:onMouseDown(), "a click on a tab is taken")
eq(chosen[1], "log", "and chooses it") eq(tabs.current, "log", "it is current")
D.pointAt(tabs, 6 + 37 + 2 + 5, 5)
tabs:onMouseDown()
eq(#chosen, 1, "choosing the current tab again tells nobody")
D.pointAt(tabs, 399, 5)
tabs:select("settings")
eq(tabs.current, "settings", "select by id")
-- Every tab fits and its text stays inside, at every font size and both text sizes.
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        D.font(size[1], size[2]); Theme.forget(); Theme.apply(mode, "normal")
        local t = Kit.tabs(parent(), { { id = "a", title = "Overview" }, { id = "b", title = "Supplies", badge = "12" }, { id = "c", title = "Settings", right = true } }, nil, { current = "b" })
        t:setWidth(t:minWidth())
        t:arrange()
        local last = t.slots[#t.slots]
        check(last.x + last.w <= t.width, "every tab fits at font " .. size[2] .. " " .. mode .. ": " .. (last.x + last.w) .. " of " .. t.width)
        D.reset(); t:prerender()
        check(D.insideBoxes(t, "tabs at " .. size[2] .. " " .. mode) >= 4, "tab text drawn inside the strip")
    end
end
reset()

-- Cards, labels, text, rich, entry, place --------------------------------------------------------------------------------------------
host = parent()
local card = Kit.card(host, "Supply range", function() end, { tooltip = "Pick one" })
card:set("Within the room and everything else besides", "a long explanation of what this choice does for the player", "good")
card:setWidth(160)
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    D.font(size[1], size[2]); Theme.forget()
    D.reset(); card:render()
    check(D.insideBoxes(card, "card at " .. size[2]) >= 4, "caption, arrow, value and detail all inside the card")
end
reset()
local label = Kit.label(host, "Hello", "dim")
label:setX(40)
label:set("A new text")
eq(label.x, 40, "setting a label's text puts it back where it was made")
eq(label.name, "A new text", "name") label:set("A new text", "bad")
check(near(label.r, Theme.colors.bad.r), "a new tone")
local text = Kit.text(host, "one two three four five six seven eight nine ten eleven twelve", "dim")
text:setWidth(7 * 20)
eq(text:measure(7 * 20), 4 * 16, "text wrapped to 20 characters: 62 characters in four lines at 16 pixels")
text:setHeight(2 * 16)
D.reset(); text:prerender()
local rendered = D.texts_of(text)
eq(#rendered, 2, "only the lines that fit")
check(rendered[2].text:sub(-3) == "...", "the last of them ends in dots: " .. rendered[2].text)
check(D.insideBoxes(text, "text") == 2, "and inside the box")
local rich = Kit.rich(host)
rich:set("<RGB:1,1,1> a")
eq(rich.paginated, 1, "set paginates") rich:set("<RGB:1,1,1> a") eq(rich.paginated, 1, "the same text again does not") rich:set("b") eq(rich.paginated, 2, "a new text does")
-- Place touches only what changed.
local sets = 0
local spy = Kit.button(nil, "x", function() end)
local setX = spy.setX
spy.setX = function(self, v) sets = sets + 1; return setX(self, v) end
Kit.place(spy, 10, nil, nil, nil)
Kit.place(spy, 10, nil, nil, nil)
eq(sets, 1, "the same position is not set twice")
-- Entry: onChange after the player stops typing.
local win = parent()
local panel = ISPanel:new(0, 0, 100, 100); panel:initialise(); win:addChild(panel)
local typed = {}
local entry = Kit.entry(panel, "Search", function(t) typed[#typed + 1] = t end)
eq(entry.placeholder, "Search", "placeholder")
entry:type("ab")
clock.ms = clock.ms + 50
entry:prerender()
eq(#typed, 0, "not yet: the player is still typing")
entry:type("abc")
clock.ms = clock.ms + 119
entry:prerender()
eq(#typed, 0, "119 ms after the last key is still too soon")
clock.ms = clock.ms + 1
entry:prerender()
eq(typed[1], "abc", "120 ms after it, once, with the text")
entry:prerender()
eq(#typed, 1, "and not again")
entry:focus()
Kit.unfocus(win)
eq(entry:isFocused(), false, "a window lets the keyboard go of its entries")
S.pass("kit: buttons, toggle, tabs, card, label, text, rich, entry")

-- The window ------------------------------------------------------------------------------------------------------------------------
reset()
local saves, built, layouts, tabsChosen, closed = {}, 0, {}, {}, 0
local store = { x = 100, y = 50, width = 700, height = 500 }
local listBody
local function make(extra)
    local o = {
        id = "test.window", title = "Test window", width = 520, height = 380, minWidth = 400, minHeight = 240, player = 0,
        tabs = { { id = "now", title = "Now" }, { id = "settings", title = "Settings", right = true } },
        geometry = { load = function(id) return store end, save = function(id, g) saves[#saves + 1] = { id = id, g = g } end },
        build = function(window, body) built = built + 1; listBody = Kit.rows(body, { player = 0 }); window:setList(listBody); listBody:setRows({ { title = "A", run = function() end }, { title = "B", run = function() end } }) end,
        layout = function(window, body, w, h) layouts[#layouts + 1] = { w = w, h = h }; if listBody then Kit.place(listBody, 0, 0, w, h) end end,
        onTab = function(id) tabsChosen[#tabsChosen + 1] = id end,
        onClose = function() closed = closed + 1 end,
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return Kit.window(o)
end
local window = make()
eq(window.x, 100, "the saved place") eq(window.y, 50, "both") eq(window.width, 700, "the saved size") eq(window.height, 500, "both")
window:show()
eq(built, 1, "the module builds its widgets once")
check(#layouts >= 1, "and is told the size of its body")
local lastLayout = layouts[#layouts]
eq(lastLayout.w, 700, "the body is as wide as the window")
eq(lastLayout.h, 500 - 17 - 26 - 13, "and as tall as what is left below the title bar (17) and the tabs (26) above the handle (13)")
eq(window.body.y, 17 + 26, "the body sits under the tabs")
eq(listBody.parent, window.body, "the module's widgets are the body's children")
eq(#saves, 0, "showing it writes nothing")
D.tick()
eq(#saves, 0, "nor does a quiet tick")
check(window.collapseButton:getIsVisible() == false and window.pinButton:getIsVisible() == false, "the game's collapse and pin buttons are hidden unless asked for")
eq(window.title, "Test window", "the title") eq(window.pin, true, "pinned: it never folds away when the pointer leaves")
-- Moving it: nothing while the mouse is down, one save when it is up.
window:setX(300)
D.mouse.down[0] = true
D.tick()
eq(#saves, 0, "while the player has hold of it nothing is saved")
D.mouse.down[0] = nil
D.tick()
eq(#saves, 1, "once the mouse is up, one save") eq(saves[1].id, "test.window", "under its id")
eq(saves[1].g.x, 300, "with where it is now") eq(saves[1].g.width, 700, "and its size")
D.tick()
eq(#saves, 1, "and not again")
-- Resizing through the game's own resize widget: kept to the minimum, laid out again.
local before = #layouts
window.resizeWidget:resize(-5000, -5000)
eq(window.width, window.minimumWidth, "a drag cannot make it narrower than its minimum") eq(window.height, window.minimumHeight, "or lower")
check(#layouts > before, "the body is laid out again")
eq(layouts[#layouts].w, window.minimumWidth, "for the new size")
eq(window.resizeWidget.x, window.width - window:resizeWidgetHeight(), "the handles follow the corner")
D.tick()
eq(#saves, 2, "the new size is saved once the mouse is up")
window.resizeWidget:resize(100000, 100000)
check(window.width <= D.screen.width and window.height <= D.screen.height, "nor larger than the screen")
-- Tabs.
before = #layouts
window:select("settings")
eq(tabsChosen[1], "settings", "choosing a tab tells the module") eq(window:current(), "settings", "it is current")
check(#layouts > before, "and lays the body out again")
-- Keys, as Build 42's UI manager delivers them (onKeyRelease, then isKeyConsumed; true from D.key means the game never saw
-- the stroke). A window that nothing in asked for the keyboard takes none: Escape still cancels the player's action.
Rows.focused = nil
D.mouse.x, D.mouse.y = 5000, 5000
eq(D.key(Keyboard.KEY_ESCAPE), false, "Escape with the pointer elsewhere and no list in use goes to the game (cancel action, main menu)")
eq(closed, 0, "and the window stays open")
eq(D.key(Keyboard.KEY_DOWN), false, "Down is the game's when no list has the keyboard")
eq(D.key(Keyboard.KEY_RETURN), false, "and so is Return (it toggles the chat)")
eq(D.key(Keyboard.KEY_F10), false, "and F10")
-- A list that was used has the keyboard.
listBody:focus()
check(D.key(Keyboard.KEY_DOWN), "Down is the focused list's, kept from the game")
eq(listBody.index, 2, "Down moves the list, it does not close anything")
eq(D.key(Keyboard.KEY_F10), false, "plain F10 is never taken (it is the screenshot key); only Shift+F10 is the menu key")
D.shift = true
check(D.key(Keyboard.KEY_F10), "Shift+F10 is the list's")
D.shift = false
eq(closed, 0, "the window is open")
check(D.key(Keyboard.KEY_ESCAPE), "the first Escape lets the list go, and is kept from the game")
eq(Rows.focused, nil, "the list has let go")
eq(closed, 0, "and the window stays")
eq(D.key(Keyboard.KEY_ESCAPE), false, "the next Escape, with the pointer elsewhere, is the game's again")
-- Pointer over the window: Escape closes it, and the release that closes it is still the window's.
D.pointAt(window, 50, 50)
local pressed = D.pressKey(Keyboard.KEY_ESCAPE)
check(pressed, "Escape over the window is taken on its press")
local released = D.releaseKey(Keyboard.KEY_ESCAPE)
eq(closed, 1, "and closes it")
check(released, "and the release that hid the window is consumed too: it never reaches the pause handler")
eq(window:getIsVisible(), false, "it is hidden") eq(#D.ui, 0, "and out of the UI manager")
eq(D.key(Keyboard.KEY_ESCAPE), false, "afterwards Escape is the game's: nothing is left of the window's claim")
-- A click outside the list lets the keyboard go.
window = make({ geometry = { load = function() return nil end, save = function() end } })
window:show()
check(Rows.focused == listBody, "the list has the keyboard when the window opens")
D.mouse.x, D.mouse.y = 5000, 5000
D.mouse.down[0] = true
listBody:prerender()
D.mouse.down[0] = nil
eq(Rows.focused, nil, "a click away from the list releases the keyboard")
eq(D.key(Keyboard.KEY_DOWN), false, "so Down is the game's again")
listBody:focus()
D.pointAt(listBody, 20, 20)
D.mouse.down[0] = true
listBody:prerender()
D.mouse.down[0] = nil
eq(Rows.focused, listBody, "a click on the list keeps it")
window:close()
eq(closed, 2, "closing tells the module")
window:close()
eq(closed, 2, "closing twice tells it once")
-- Close saves a change that was not saved yet.
window = make({ geometry = { load = function() return nil end, save = function(id, g) saves[#saves + 1] = { id = id, g = g } end } })
window:show()
local n = #saves
window:setX(window.x + 20)
window:close()
eq(#saves, n + 1, "closing saves a move that no tick had seen")
-- The first time: centred, at the design size.
reset()
window = make({ geometry = { load = function() return nil end, save = function() end } })
eq(window.width, 520, "the design size") eq(window.height, 380, "both")
eq(window.x, (1920 - 520) / 2, "centred") eq(window.y, (1036 - 380) / 2, "both ways")
-- Larger text, larger window.
reset(); D.font(14, 30); Theme.forget()
window = make({ geometry = { load = function() return nil end, save = function() end } })
eq(window.width, math.floor(520 * 30 / 18), "the design size grows with the font: 30 / 18 of it")
-- A saved place from a bigger screen is brought back onto this one; a size below the minimum is raised.
reset()
window = make({ geometry = { load = function() return { x = 5000, y = 5000, width = 99999, height = 10 } end, save = function() end } })
check(window.width <= D.screen.width - 20, "never wider than the screen")
eq(window.height, window.minimumHeight, "a saved size below the minimum is the minimum")
check(window.x >= 0 and window.x + window.width <= D.screen.width and window.y + window.height <= D.screen.height, "and it is on the screen")
-- A geometry store that throws or returns rubbish does not stop the window.
window = make({ geometry = { load = function() error("no store") end, save = function() error("no store") end } })
eq(window.width, 520, "a failing load is the design size")
window:show(); window:setX(window.x + 10); D.tick()
check(window:getIsVisible(), "a failing save does not stop it")
window:close()
window = make({ geometry = { load = function() return { x = "left", width = "wide" } end, save = function() end } })
eq(window.width, 520, "rubbish is ignored")
-- No tabs: the body starts under the title bar.
window = make({ tabs = false, geometry = { load = function() return nil end, save = function() end } })
window:show()
eq(window.body.y, 17, "no tab strip: the body is under the title bar")
-- The window with no collapsing asks for the game's own.
window = make({ collapsible = true, geometry = { load = function() return nil end, save = function() end } })
window:show()
check(window.collapseButton:getIsVisible(), "a window that asks for collapsing keeps the game's button")
-- The title is cut to the room between the buttons.
reset()
window = make({ title = "An extremely long window title that can never fit between its two buttons", geometry = { load = function() return { width = 400 } end, save = function() end } })
window:show()
check(Theme.width(window.title) <= window.width - 2 * (window:titleBarHeight() + 8), "the title fits: " .. window.title)
-- Text stays inside at every font size.
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        reset(); D.font(size[1], size[2]); Theme.apply(mode, "normal")
        window = make({ geometry = { load = function() return nil end, save = function() end } })
        window:show()
        D.reset()
        window:prerender()
        window.tabs:prerender()
        listBody.pointer = nil
        listBody:prerender()
        check(D.insideBoxes(nil, "window at " .. size[2] .. " " .. mode) >= 3, "title, tabs and rows drawn inside their boxes")
        local last = window.tabs.slots[#window.tabs.slots]
        check(last.x + last.w <= window.width, "every tab fits the window at font " .. size[2] .. " " .. mode)
        check(window.width >= window.tabs:minWidth(), "the window is never narrower than its tabs")
    end
end
check(not D.speedTouched, "no window or dialog ever touched the game's speed")
S.pass("kit: window shell, remembered geometry, tabs, keys, fonts")

-- Nothing in the UI core pauses the game or changes its speed (the lane with a file system only).
if io and io.open then
    local banned = { "SetCurrentGameSpeed", "setShowPausedMessage", "isGamePaused", "setPaused", "getSpeedControls", "ISModalDialog", "ISTextBox", "getGameTime():" }
    for _, name in ipairs({ "Theme", "Kit", "Menu", "Toast", "Kit/Rows", "Kit/Dialog", "Kit/Window" }) do
        local f = assert(io.open("mods/SecondNature/common/media/lua/client/SecondNature/Core/UI/" .. name .. ".lua", "r"))
        local source = f:read("*a")
        f:close()
        for _, word in ipairs(banned) do
            local code = source:gsub("%-%-[^\n]*", "")
            check(not code:find(word, 1, true), name .. " must not use " .. word .. ": no UI element is a cause for pause")
        end
    end
    S.pass("kit: no UI file pauses or changes the speed")
end

-- Build before layout ------------------------------------------------------------------------------------------------------------------
do
    reset()
    local order, widget = {}, nil
    local w = Kit.window({ id = "test.order", width = 500, height = 300, tabs = { { id = "a", title = "A" } },
        geometry = { load = function() return nil end, save = function() end },
        build = function(win, body) order[#order + 1] = "build"; widget = Kit.label(body, "made in build") end,
        -- A module's layout touches what its build made, unguarded, as every module does.
        layout = function(win, body, width, height) order[#order + 1] = "layout"; widget:setX(3); Kit.place(widget, 3, 3, width - 6) end })
    w:show()
    eq(order[1], "build", "the module builds before it is ever laid out")
    check(#order >= 2 and order[2] == "layout", "and is laid out after")
    check(#Log.module("core"):recent(200, "site=test.order:window.layout") == 0, "with no fault from a layout that ran too early")
end

-- Right click on the window, its tabs, its body and the empty part of its list ----------------------------------------------------------------
do
    reset()
    local clicks, list = {}, nil
    local w = Kit.window({ id = "test.menu", width = 500, height = 300, tabs = { { id = "a", title = "A" } },
        geometry = { load = function() return nil end, save = function() end },
        onRightClick = function(win, x, y) clicks[#clicks + 1] = "menu" end,
        build = function(win, body) list = Kit.rows(body, {}); win:setList(list); list:setRows({ { title = "Only row", run = function() end } }) end,
        layout = function(win, body, width, height) Kit.place(list, 0, 0, width, height) end })
    w:show()
    check(w:onRightMouseUp(5, 5), "the window's own right click is taken when the module has a menu")
    w.tabs:onRightMouseUp(5, 5)
    w.body:onRightMouseUp(5, 5)
    eq(#clicks, 3, "so are the tabs' and the body's")
    local emptyY = list.layout[1].y + list.layout[1].h + 40
    D.pointAt(list, 100, emptyY)
    check(list:onRightMouseUp(100, emptyY), "the empty part of a list passes the click up to the window")
    eq(#clicks, 4, "and the module's menu is asked")
    D.pointAt(list, 100, list.layout[1].y + 5)
    list:onRightMouseUp(100, list.layout[1].y + 5)
    eq(#clicks, 4, "a row without a menu of its own does not")
    local plain = Kit.window({ id = "test.plain", geometry = { load = function() return nil end, save = function() end } })
    plain:show()
    eq(plain:onRightMouseUp(1, 1), false, "a window with no menu leaves the click to the game")
end

-- Mini strip, fit to content, double click on a handle, close on death ------------------------------------------------------------------------
do
    reset()
    local ml, saved2, resets = {}, {}, {}
    local dead = false
    local survivor = players and nil
    local function me() return { isDead = function() return dead end, getPlayerNum = function() return 0 end } end
    local me0 = me()
    function getSpecificPlayer(i) return i == 0 and me0 or nil end
    local w = Kit.window({ id = "test.mini", width = 520, height = 380, player = 0, closeOnDeath = true,
        tabs = { { id = "a", title = "A" } },
        geometry = { load = function() return nil end, save = function(id, g) saved2[#saved2 + 1] = g end },
        onResetSize = function(win, corner) resets[#resets + 1] = corner end,
        mini = { height = 24, width = 300, build = function(win, strip) ml[#ml + 1] = "build" end,
            layout = function(win, strip, width, height) ml[#ml + 1] = width .. "x" .. height end } })
    w:show()
    eq(ml[1], "build", "the mini strip is built once")
    local full = { w.width, w.height }
    w:setMini(true)
    eq(w.width, 300, "mini: the width the module asked for") eq(w.height, 17 + 24, "and the title bar and the strip's height")
    check(w.strip:getIsVisible() and not w.body:getIsVisible() and not w.tabs:getIsVisible(), "the strip shows, the body and tabs do not")
    check(not w.resizeWidget:getIsVisible(), "and no resize handle")
    eq(ml[#ml], "300x24", "the strip is laid out at its size")
    local n = #saved2
    D.tick(); D.tick()
    eq(#saved2, n, "the mini size is never saved as the window's size")
    w:setMini(false)
    eq(w.width, full[1], "back: the size it had") eq(w.height, full[2], "both")
    check(w.body:getIsVisible() and w.tabs:getIsVisible() and not w.strip:getIsVisible(), "the body and tabs are back")
    -- Fit to content: grows only, until the player has chosen a size.
    reset()
    D.options.fontSize = 2
    local f = Kit.window({ id = "test.fit", width = 520, height = 380, minHeight = 240, tabs = { { id = "a", title = "A" } },
        geometry = { load = function() return nil end, save = function() end }, onResetSize = function(win, corner) resets[#resets + 1] = "reset:" .. tostring(corner) end })
    f:show()
    f:fit(150, true)
    eq(f.height, 240, "short content: not below the minimum height")
    f:fit(300)
    eq(f.height, 17 + 26 + 300 + 13, "content of 300: the title bar, the tabs, the content and the handle")
    f:fit(100)
    eq(f.height, 17 + 26 + 300 + 13, "less content: the window does not shrink within a view")
    f:fit(100, true)
    eq(f.height, 240, "a new view lets it shrink")
    f:fit(100000)
    eq(f.height, math.floor(1036 * 0.82), "never more than 82% of the viewport")
    f.resizeWidget:resize(0, -50)
    local fixed = f.height
    check(f.userSized, "a size the player chose")
    f:fit(100, true)
    eq(f.height, fixed, "is left alone")
    f.resizeWidget.onMouseDoubleClick()
    eq(resets[#resets], "reset:true", "a double click on the corner handle asks the module to fit again (corner)")
    eq(f.userSized, false, "and the player's size is forgotten")
    f.resizeWidget2.onMouseDoubleClick()
    eq(resets[#resets], "reset:false", "the bottom handle (height only)")
    f:fit(100, true)
    eq(f.height, 240, "fit works again")
    -- Close on death.
    w:show()
    check(w:getIsVisible(), "open")
    dead = true
    D.tick()
    eq(w:getIsVisible(), false, "a window closes when its player dies")
    local keep = Kit.window({ id = "test.alive", player = 0, geometry = { load = function() return nil end, save = function() end } })
    keep:show()
    D.tick()
    check(keep:getIsVisible(), "and not otherwise (closeOnDeath is for the module to ask)")
end

-- A vertical navigation rail --------------------------------------------------------------------------------------------------------------------
do
    reset()
    local layouts2 = {}
    local picked
    local w = Kit.window({ id = "test.rail", width = 600, height = 400, tabsPosition = "left",
        tabs = { { id = "one", title = "One" }, { id = "two", title = "A longer name" }, { id = "three", title = "Three", badge = "7" } }, current = "one",
        geometry = { load = function() return nil end, save = function() end }, onTab = function(id) picked = id end,
        layout = function(win, body, width, height) layouts2[#layouts2 + 1] = { x = body.x, y = body.y, w = width, h = height } end })
    w:show()
    local m = Theme.metrics()
    local rail = w.tabs:minWidth()
    eq(rail, Theme.width("A longer name") + 2 * m.pad, "the rail is as wide as its longest name and two pads")
    eq(w.tabs.width, rail, "and set to that")
    eq(w.body.x, rail, "the body is right of the rail")
    eq(w.body.width, w.width - rail, "and as wide as what is left")
    eq(w.body.y, 17, "under the title bar, not under a strip")
    eq(w.tabs.slots[2].y, m.row, "tabs stack, a row each")
    D.pointAt(w.tabs, 5, m.row + 3)
    w.tabs.pointer = true
    w.tabs:onMouseDown()
    eq(picked, "two", "a click on a row of the rail chooses it")
    D.reset(); w.tabs:prerender()
    check(D.insideBoxes(w.tabs, "rail") >= 3, "the rail's text is inside it")
    local bar
    for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.w == 3 and e.owner == w.tabs then bar = e end end
    check(bar and bar.y == m.row, "the current tab has the accent bar")
    check(w.minimumWidth >= rail + 160, "the window is never narrower than its rail and some body")
end

-- The title fits the title bar at the large text size -----------------------------------------------------------------------------------------------
do
    reset(); D.font(14, 30); Theme.forget(); Theme.apply("large", "normal")
    local w = Kit.window({ id = "test.title", title = "A fairly long title for a window", width = 500, height = 300, geometry = { load = function() return nil end, save = function() end } })
    w:show()
    local m = Theme.metrics()
    eq(w.titleFontHgt, m.smallH, "the title bar is sized from the font the title is drawn in")
    check(w:titleBarHeight() >= m.smallH + 1, "so it is as tall as the title")
    D.reset(); w:prerender()
    local t
    for _, e in ipairs(D.drawn) do if e.kind == "text" and e.owner == w and e.y < w:titleBarHeight() then t = e end end
    check(t and t.y + t.h <= w:titleBarHeight() + 1, "the title is drawn inside the bar (" .. tostring(t and (t.y + t.h)) .. " of " .. w:titleBarHeight() .. ")")
    reset()
end

-- Split screen: a window is centred in, and kept inside, its own player's viewport ---------------------------------------------------------------------
do
    reset()
    D.split(1, 960, 0, 960, 1036)
    local function geo(g) return { load = function() return g end, save = function() end } end
    local w = Kit.window({ id = "test.split", player = 1, width = 520, height = 380, geometry = geo(nil) })
    eq(w.x, 960 + (960 - 520) / 2, "centred in player 1's half, not on the whole screen")
    local s = Kit.window({ id = "test.split2", player = 1, width = 520, height = 380, geometry = geo({ x = 10, y = 10, width = 700, height = 400 }) })
    eq(s.x, 960, "a saved place left of the viewport is brought into it")
    local t = Kit.window({ id = "test.split3", player = 1, width = 520, height = 380, geometry = geo({ x = 1800, y = 10, width = 700, height = 400 }) })
    check(t.x + t.width <= 1920, "and one that would overhang its right edge is moved in")
    check(t.width <= 960 - 20, "a size wider than the viewport is cut to it")
    w:show()
    w.resizeWidget:resize(5000, 5000)
    check(w.width <= 960, "a drag cannot make it wider than the viewport")
    local z = Kit.window({ id = "test.split4", player = 0, width = 520, height = 380, geometry = geo(nil) })
    eq(z.x, (1920 - 520) / 2, "a window of a player with the whole screen is centred on it")
end

-- The controller ----------------------------------------------------------------------------------------------------------------------------------
do
    reset()
    D.controller(0)
    local list2, ran2, tabs2 = nil, {}, {}
    local make2 = function() return Kit.window({ id = "test.pad", player = 0, width = 520, height = 380,
        tabs = { { id = "a", title = "A" }, { id = "b", title = "B" } }, onTab = function(id) tabs2[#tabs2 + 1] = id end,
        geometry = { load = function() return nil end, save = function() end },
        build = function(win, body)
            list2 = Kit.rows(body, { player = 0 }); win:setList(list2)
            list2:setRows({ { title = "One", run = function() ran2[#ran2 + 1] = "one" end }, { title = "Two", run = function() ran2[#ran2 + 1] = "two" end } })
        end,
        layout = function(win, body, w, h) Kit.place(list2, 0, 0, w, h) end }) end
    local before = { name = "what had the controller" }
    JoypadState.players[1].focus = before
    local w = make2()
    w:show()
    eq(JoypadState.players[1].focus, w, "a window opened for a controller player takes the controller")
    eq(list2.index, 1, "and its list has a highlighted row, so it is usable without a mouse")
    w:onJoypadDirDown(JoypadState.players[1])
    eq(list2.index, 2, "the D-pad moves the list")
    w:onJoypadDown(Joypad.AButton, JoypadState.players[1])
    eq(ran2[1], "two", "A runs the highlighted row")
    w:onJoypadDown(Joypad.RBumper, JoypadState.players[1])
    eq(tabs2[1], "b", "the right bumper goes to the next tab")
    w:onJoypadDown(Joypad.LBumper, JoypadState.players[1])
    eq(tabs2[2], "a", "the left bumper to the one before")
    w:onJoypadDown(Joypad.BButton, JoypadState.players[1])
    eq(w:getIsVisible(), false, "B closes it")
    eq(JoypadState.players[1].focus, before, "and the controller goes back to what had it")
    -- A player with no controller is not given one.
    reset()
    local w2 = Kit.window({ id = "test.nopad", player = 0, geometry = { load = function() return nil end, save = function() end } })
    w2:show()
    local slots = 0
    for _ in pairs(JoypadState.players) do slots = slots + 1 end
    eq(slots, 0, "no controller slot is invented for a keyboard player")
end

-- Split screen: the keyboard is one player's ---------------------------------------------------------------------------------------------------------
do
    reset()
    local Body = require "SecondNature/Core/Body/Body"
    Body.clear()
    local function survivor(i) return { isDead = function() return false end, getPlayerNum = function() return i end, isLocalPlayer = function() return true end } end
    local people = { [0] = survivor(0), [1] = survivor(1) }
    local savedSpecific, savedActive = getSpecificPlayer, getNumActivePlayers
    function getSpecificPlayer(i) return people[i] end
    function getNumActivePlayers() return 2 end
    D.controller(1)     -- player 2 is on a controller; player 1 has the keyboard and the mouse
    local function make(num, id, ran)
        local list
        local w = Kit.window({ id = id, player = num, width = 520, height = 380, geometry = { load = function() return nil end, save = function() end },
            build = function(win, body) list = Kit.rows(body, { player = num }); win:setList(list)
                list:setRows({ { title = "Approve", run = function() ran[#ran + 1] = num end } }) end,
            layout = function(win, body, w2, h) Kit.place(list, 0, 0, w2, h) end })
        return w, function() return list end
    end
    local ran = {}
    local pad = make(1, "test.splitpad", ran)
    pad:show()
    eq(Rows.focused, nil, "a window of a controller player does not take the keyboard")
    check(JoypadState.players[2].focus == pad, "it takes that player's controller")
    -- The keyboard player's Return is not the controller player's.
    Rows.focused = pad.list
    eq(D.key(Keyboard.KEY_RETURN), false, "Return from the keyboard is not taken by another player's window")
    eq(#ran, 0, "and approves nothing in it")
    eq(pad:attended(), false, "such a window is not attended by the keyboard")
    pad:close()
    local own = make(0, "test.splitown", ran)
    own:show()
    check(Rows.focused == own.list, "a window of the keyboard's player takes it")
    check(D.key(Keyboard.KEY_RETURN), "and Return is its own")
    eq(ran[1], 0, "so the keyboard player's Return runs their own row")
    own:close()
    getSpecificPlayer, getNumActivePlayers = savedSpecific, savedActive
    Body.clear()
    JoypadState.players = {}
end

-- Per-window guard sites ---------------------------------------------------------------------------------------------------------------------------
do
    reset()
    Log.module("alpha"); Log.module("beta")
    local betaLaid = 0
    local function win(id, layout) return Kit.window({ id = id, width = 500, height = 300, geometry = { load = function() return nil end, save = function() end }, layout = layout }) end
    local a = win("alpha.w", function() error("boom") end)
    a:show()
    for _ = 1, 10 do a:layoutBody() end
    check(Log.resting("alpha.w:window.layout"), "alpha's layout has failed enough to rest")
    local b = win("beta.w", function() betaLaid = betaLaid + 1 end)
    b:show()
    local was = betaLaid
    b:layoutBody()
    eq(betaLaid, was + 1, "beta's window is still laid out")
    check(#Log.module("alpha"):recent(100, "site=alpha.w:window.layout") >= 1, "alpha's faults are in alpha's log")
end
S.pass("kit: build before layout, right click, mini, fit, rail, title, split screen, controller, per-window sites")
