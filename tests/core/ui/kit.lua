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
local failing = Kit.button(host, "Bad", function() error("boom") end, { id = "bad" })
check(pcall(function() D.click(failing, 3, 3) end), "a failing click is caught")
check(#Log.module("core"):recent(50, "site=core.kit:bad") >= 1, "and logged against the button")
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
        build = function(window, body) built = built + 1; listBody = Kit.rows(body, { player = 0 }); listBody:setRows({ { title = "A", run = function() end }, { title = "B", run = function() end } }) end,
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
-- Keys: Down belongs to a list that has the keyboard, Escape closes the window.
listBody:focus()
check(window:isKeyConsumed(Keyboard.KEY_DOWN), "a key the focused list uses is the window's to keep")
check(not window:isKeyConsumed(65), "other keys are not")
D.key(Keyboard.KEY_DOWN)
eq(listBody.index, 2, "Down moves the list, it does not close anything")
eq(closed, 0, "the window is open")
D.key(Keyboard.KEY_ESCAPE)
eq(Rows.focused, nil, "the first Escape lets the list go")
eq(closed, 0, "and the window stays")
D.key(Keyboard.KEY_ESCAPE)
eq(closed, 1, "the next Escape closes the window")
eq(window:getIsVisible(), false, "it is hidden") eq(#D.ui, 0, "and out of the UI manager")
window:close()
eq(closed, 1, "closing twice tells the module once")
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
