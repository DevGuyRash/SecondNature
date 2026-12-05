-- Kit's one scrolling list over the ISUI doubles: row heights worked out by hand at the stand-in font (16 pixels a line: a
-- one-line row is 16 + 12 = 28, a row with a sub line 16 * 2 + 12 = 44, a heading 16 + the 9 pixel pad = 25), then
-- measure, draw (only what is visible, never outside its box at the game's font sizes), click, wheel, keyboard,
-- controller, per-row menus, reorder and tooltips.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(100000)
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
S.fresh "SecondNature/Core/UI/Menu"
local Rows = S.fresh "SecondNature/Core/UI/Kit/Rows"
local Kit = S.fresh "SecondNature/Core/UI/Kit"

local function survivor(index) return { index = index, getPlayerNum = function(self) return self.index end } end
local players = { [0] = survivor(0), [1] = survivor(1) }
function getSpecificPlayer(index) return players[index] end

local function fresh(w, h, opts)
    D.reset_all()
    Theme.forget()
    Theme.apply("normal", "normal")
    Rows.focused = nil
    local list = Kit.rows(nil, opts or {})
    list:setWidth(w or 300)
    list:setHeight(h or 200)
    return list
end
local function draw(list) D.reset(); list.pointer = list.pointer; list:prerender() end

-- Heights ---------------------------------------------------------------------------------------------------------------------
local list = fresh()
list:setRows({
    { kind = "head", text = "Heading" },
    { title = "One line" },
    { title = "Two lines", sub = "under the title" },
    { kind = "gap", height = 10 },
})
eq(list.layout[1].h, 25, "heading: a line and the pad")
eq(list.layout[2].h, 28, "a one-line row: a line and twelve")
eq(list.layout[3].h, 44, "a row with a sub line: two lines and twelve")
eq(list.layout[4].h, 10, "a gap is its own height")
eq(list.layout[1].y, 9, "the first row starts after the pad")
eq(list.layout[2].y, 9 + 25, "and each starts where the one before ends")
eq(list.contentHeight, 9 + 25 + 28 + 44 + 10 + 9, "content: pad, rows, pad")
eq(list:innerWidth(), 300 - 18, "the width inside the pads, with no scroll indicator when it all fits")
list:setRows({ { title = "Wrapped title of some length here", wrap = true } })
-- 282 wide minus nothing at the left: 282 / 7 = 40 characters; the title is 33 characters: one line.
eq(list.layout[1].h, 28, "a title that fits stays on one line")
list:setWidth(120)
check(list.layout[1].h > 28, "narrower, the same title wraps and the row grows: " .. list.layout[1].h)
eq(list.layout[1].h, 16 * #list.layout[1].data.titleLines + 12, "by whole lines")
list:setWidth(300)
list:setRows({ { title = "Bar", fraction = 0.5 } })
eq(list.layout[1].h, 28 + 6, "a bar under the line adds six")
list:setRows({ { title = "Lines", lines = { "first long sentence that wraps a bit more than the room allows here ok", "second" } } })
check(#list.layout[1].data.sub >= 3, "each line wraps under the title")
eq(list.layout[1].h, 16 * (1 + #list.layout[1].data.sub) + 12, "the row is as tall as the lines")
list:setRows({ { kind = "text", text = "a b c" } })
eq(list.layout[1].h, 16 + 3, "wrapped text: lines and three")
list:setRows({ { kind = "no-such-kind", title = "x" }, { title = "after" } })
eq(list.layout[1].h, 0, "a kind nobody registered takes no room, and is not an error")
eq(list.layout[2].y, 9, "and the rows after it are placed")
S.pass("rows: heights")

-- Scrolling, rowAt --------------------------------------------------------------------------------------------------------------
local many = {}
for i = 1, 500 do many[i] = { title = "Row " .. i, run = function() end } end
list = fresh()
list:setRows(many)
eq(list.contentHeight, 9 + 500 * 28 + 9, "500 rows")
eq(list:innerWidth(), 300 - 18 - 6, "the scroll indicator takes room once there is something to scroll")
eq(list:rowAt(9), 1, "the first row") eq(select(1, list:rowAt(9 + 28)), 2, "the second") eq(list:rowAt(8), nil, "the padding is no row")
-- The binary search agrees with a straight count at every pixel of a scrolled view.
list.scroll = 1234
for y = 0, 199, 7 do
    local want
    local at = y + list.scroll
    for i, e in ipairs(list.layout) do if at >= e.y and at < e.y + e.h then want = i break end end
    eq((list:rowAt(y)), want, "rowAt(" .. y .. ") at scroll 1234")
end
list.scroll = 0
check(list:onMouseWheel(3), "the wheel is taken when there is something to scroll")
eq(list.scroll, 3 * 28, "three notches: three rows (28 pixels each)")
list:onMouseWheel(-100)
eq(list.scroll, 0, "never above the top")
list:onMouseWheel(100000)
eq(list.scroll, list.contentHeight - 200, "never below the bottom")
list:setRows({ { title = "one" } })
eq(list:onMouseWheel(1), false, "a list that fits leaves the wheel to the window")
eq(list.scroll, 0, "and is at the top")
-- Only what is visible is drawn.
list:setRows(many)
D.mouse.x, D.mouse.y = -50, -50
draw(list)
local shown = 0
for _, e in ipairs(D.drawn) do if e.kind == "text" then shown = shown + 1 end end
check(shown >= 7 and shown <= 9, "a 200 pixel view of 28 pixel rows draws about seven rows of text, not 500: " .. shown)
list.scroll = 28 * 100
draw(list)
check(D.find("Row 101") or D.find("Row 102"), "scrolled, the rows in view are drawn")
check(not D.find("Row 1"), "and the first is not")
S.pass("rows: scroll and rowAt")

-- Text stays inside the list at every font size, in both text sizes -------------------------------------------------------------
local texture = getTexture("Item_Pan")
local mixed = {
    { kind = "head", text = "A heading with a long right side", right = "and a long right hand note" },
    { title = "A row with a very long title that has to be cut to the room it has left", sub = "and a sub line that is even longer than the title and must be cut", right = "right value", icon = texture, check = true, flip = function() end },
    { title = "supercalifragilisticexpialidocious_with_no_spaces_at_all_so_it_cannot_wrap", wrap = true, number = "12", right = "r", run = function() end },
    { title = "Spans", subSpans = { { "coloured " }, { "words", Theme.colors.good }, { " that wrap at the room that there is for them in this row" } },
        rightSpans = { { "a " }, { "span", Theme.colors.warn } }, indent = 2 },
    { kind = "text", text = "A paragraph of plain text that wraps over several lines in a narrow list at a large font", bullet = true, indent = 4 },
    { kind = "text", spans = { { "span " }, { "text", Theme.colors.bad }, { " " .. string.rep("long ", 12) } } },
    { kind = "fact", label = "A long label that is cut", value = "a long value that is cut too", note = "a note under it that wraps because it is long" },
    { kind = "bar", label = "A bar label that is long enough to be cut", right = "50%", gain = "+5", fraction = 0.5 },
    { kind = "buttons", buttons = { { text = "First button label" }, { text = "Second", menu = true }, { text = "Third one is long", disabled = true } } },
    { title = "With menu", menu = function() end },
    { title = "Lines", lines = { "a sentence that wraps because it is long, under the title of this row", "short" }, fraction = 0.3, accent = Theme.colors.good },
}
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        for _, width in ipairs({ 140, 300, 520 }) do
            D.font(size[1], size[2])
            Theme.forget()
            Theme.apply(mode, "normal")
            local l = Kit.rows(nil, {})
            l:setWidth(width)
            l:setHeight(260)
            l:setRows(mixed)
            l.pointer = nil
            D.reset()
            l:prerender()
            -- The boxes are the list's own: text inside [0, width], and drawn rows tall enough for what they hold.
            local n = D.insideBoxes(l, "font " .. size[2] .. " " .. mode .. " width " .. width)
            check(n > 5, "something was drawn")
            for _, e in ipairs(l.layout) do check(e.h > 0 or e.name == "gap", "every row has a height") end
        end
    end
end
D.font(7, 16)
Theme.forget()
Theme.apply("normal", "normal")
S.pass("rows: text stays inside the list at every font size and both text sizes")

-- Clicks ------------------------------------------------------------------------------------------------------------------------
local log = {}
list = fresh()
list:setRows({
    { title = "Plain", run = function(row, l) log[#log + 1] = "run:" .. row.title; eq(l, list, "the list is passed") end },
    { title = "Ticked", check = false, flip = function(row) row.check = not row.check; log[#log + 1] = "flip" end },
    { title = "Both", check = true, flip = function() log[#log + 1] = "flip2" end, run = function() log[#log + 1] = "run2" end },
    { title = "Nothing here" },
    { title = "Menu only", menu = function(row, sx, sy, l) log[#log + 1] = "menu:" .. math.floor(sx) .. "," .. math.floor(sy) end },
})
local y1 = list.layout[1].y + 5
D.click(list, 100, y1)
eq(log[1], "run:Plain", "a click on a row runs it")
eq(D.sounds[#D.sounds], "UIActivateButton", "with the game's click sound")
eq(Rows.focused, list, "and gives the list the keyboard")
eq(list.index, 1, "and the highlight")
D.click(list, 100, list.layout[4].y + 5)
eq(#log, 1, "a row with nothing to do does nothing")
-- Press on one row and release on another: nothing.
D.pointAt(list, 100, y1); list:onMouseDown(100, y1)
D.pointAt(list, 100, list.layout[2].y + 5); list:onMouseUp(100, list.layout[2].y + 5)
eq(#log, 1, "a press and release on different rows is no click")
-- The tick box flips; the rest of the row runs.
local ty = list.layout[2].y + 5
D.click(list, 9 + 2, ty)
eq(log[2], "flip", "a click on the box flips it")
eq(list.layout[2].row.check, true, "and the row says so")
D.click(list, 100, ty)
eq(log[3], "flip", "a row with a tick and no run flips from anywhere on it")
D.click(list, 9 + 2, list.layout[3].y + 5)
eq(log[4], "flip2", "box of a row that also runs: flips")
D.click(list, 150, list.layout[3].y + 5)
eq(log[5], "run2", "and the rest of it runs")
-- Right click opens the row's menu where the list is.
list.x, list.y = 40, 60
D.pointAt(list, 100, list.layout[5].y + 5)
list:onRightMouseUp(100, list.layout[5].y + 5)
eq(log[6], "menu:" .. (40 + 100) .. "," .. (60 + list.layout[5].y + 5), "right click: the menu opens where the pointer is")
D.pointAt(list, 100, list.layout[4].y + 5)
list:onRightMouseUp(100, list.layout[4].y + 5)
eq(#log, 6, "a row with no menu opens none")
-- A failing action never reaches the game.
list:setRows({ { title = "Bad", run = function() error("boom") end } })
local ok = pcall(function() D.click(list, 100, list.layout[1].y + 5) end)
check(ok, "a row that throws is caught")
S.pass("rows: clicks, ticks, right click, failing rows")

-- A list-level handler for rows with no run of their own (the former Logistics' list).
local chosen
list = fresh(300, 200, { onRun = function(row) chosen = row.title end })
list:setRows({ { title = "Row A" }, { kind = "head", text = "H" }, { title = "Row B", run = function() chosen = "own" end } })
D.click(list, 100, list.layout[1].y + 5)
eq(chosen, "Row A", "the list's handler takes a row with no run")
D.click(list, 100, list.layout[3].y + 5)
eq(chosen, "own", "a row's own run wins")
D.click(list, 100, list.layout[2].y + 5)
eq(chosen, "own", "a heading is never clicked")

-- Menus from rows: UI/Menu entries for the list's player, never player 0 by default ----------------------------------------------------
local opened
list = fresh(300, 200, { player = 1 })
list:setRows({ { title = "Item", menu = { { id = "a", label = "Do it", icon = "info", run = function(ctx) opened = ctx.row.title .. ":" .. ctx.player:getPlayerNum() end } } } })
D.pointAt(list, 100, list.layout[1].y + 5)
list:onRightMouseUp(100, list.layout[1].y + 5)
local menu = getPlayerContextMenu(1)
eq(menu.options[1].name, "Do it", "a menu given as entries opens as a context menu")
menu:select(menu.options[1])
eq(opened, "Item:1", "for the list's player, with the row in the context")
-- A window's player is used when the list has none.
local host = ISPanel:new(0, 0, 400, 300)
host:initialise()
host.player = 1
list = fresh()
host:addChild(list)
list:setRows({ { title = "Item", menu = { { id = "a", label = "Again", icon = "info", run = function() end } } } })
D.pointAt(list, 100, list.layout[1].y + 5)
list:onRightMouseUp(100, list.layout[1].y + 5)
eq(getPlayerContextMenu(1).options[1].name, "Again", "the parent window's player")
-- No player known: no menu, no guess.
list = fresh()
list:setRows({ { title = "Item", menu = { { id = "a", label = "Orphan", icon = "info", run = function() end } } } })
getPlayerContextMenu(0):clear()
D.pointAt(list, 100, list.layout[1].y + 5)
list:onRightMouseUp(100, list.layout[1].y + 5)
eq(#getPlayerContextMenu(0).options, 0, "a list that cannot say whose menu it is does not open it for player 0")
S.pass("rows: per-row menus open for the right player")

-- The keyboard ------------------------------------------------------------------------------------------------------------------
local order = {}
list = fresh()
list:setRows({
    { kind = "head", text = "Head" },
    { title = "A", run = function() order[#order + 1] = "A" end },
    { title = "B (nothing)" },
    { title = "C", run = function() order[#order + 1] = "C" end, menu = function() order[#order + 1] = "menuC" end },
    { title = "D", run = function() order[#order + 1] = "D" end },
})
list:focus()
eq(Rows.focused, list, "the list has the keyboard") eq(list.index, 2, "the first row that can be chosen is highlighted")
check(Rows.takes(Keyboard.KEY_DOWN) and Rows.takes(Keyboard.KEY_RETURN) and Rows.takes(Keyboard.KEY_ESCAPE), "it takes the keys it uses")
check(not Rows.takes(65), "and no others")
check(Rows.onKey(Keyboard.KEY_DOWN), "Down is the list's")
eq(list.index, 4, "Down skips what cannot be chosen")
Rows.onKey(Keyboard.KEY_DOWN) eq(list.index, 5, "next")
Rows.onKey(Keyboard.KEY_DOWN) eq(list.index, 5, "and stays on the last")
Rows.onKey(Keyboard.KEY_UP) eq(list.index, 4, "Up")
Rows.onKey(Keyboard.KEY_RETURN)
eq(order[#order], "C", "Return does what a click does")
D.shift = true
Rows.onKey(Keyboard.KEY_F10)
eq(order[#order], "menuC", "Shift+F10 opens the row's menu")
D.shift = false
order[#order] = nil
Rows.onKey(Keyboard.KEY_F10)
eq(#order, 1, "F10 alone is not the menu key")
Rows.onKey(Keyboard.KEY_APPS)
eq(order[#order], "menuC", "the menu key opens it")
check(Rows.onKey(Keyboard.KEY_ESCAPE), "Escape is taken")
eq(Rows.focused, nil, "and gives the keyboard back")
check(not Rows.takes(Keyboard.KEY_DOWN), "after which the list takes nothing")
eq(Rows.onKey(Keyboard.KEY_DOWN), false, "and the key is left to the window and the game")
-- A list that is not on screen does not keep the keyboard.
list:focus()
list:setVisible(false)
eq(Rows.onKey(Keyboard.KEY_DOWN), false, "a hidden list does not take keys")
eq(Rows.focused, nil, "and lets go")

-- Reorder by keyboard and by dragging --------------------------------------------------------------------------------------------------
local moves = {}
list = fresh(300, 200, { onReorder = function(row, to) moves[#moves + 1] = row.key .. ">" .. to end })
list:setRows({
    { kind = "head", text = "Stops" },
    { title = "One", key = "one", movable = true, run = function() end },
    { title = "Two", key = "two", movable = true, run = function() end },
    { title = "Three", key = "three", movable = true, run = function() end },
})
list:focus()
eq(list.index, 2, "on the first stop")
D.ctrl = true
Rows.onKey(Keyboard.KEY_DOWN)
eq(moves[1], "one>3", "Ctrl+Down asks for the stop to move to the next stop's place")
eq(list.index, 3, "and the highlight goes with it")
D.ctrl = false
list:setRows({
    { kind = "head", text = "Stops" },
    { title = "Two", key = "two", movable = true, run = function() end },
    { title = "One", key = "one", movable = true, run = function() end },
    { title = "Three", key = "three", movable = true, run = function() end },
}, true)
eq(list.index, 3, "rebuilt in the new order, the highlight stays on the moved row")
D.ctrl = true
list.index = 2
Rows.onKey(Keyboard.KEY_UP)
eq(#moves, 1, "the first stop cannot move up")
D.ctrl = false
-- Dragging.
list = fresh(300, 200, { onReorder = function(row, to) moves[#moves + 1] = row.key .. ">" .. to end })
list:setRows({
    { kind = "head", text = "Stops" },
    { title = "One", key = "one", movable = true, run = function() end },
    { title = "Two", key = "two", movable = true, run = function() end },
    { title = "Three", key = "three", movable = true, run = function() end },
})
local first = list.layout[2].y + 5
D.pointAt(list, 100, first); list:onMouseDown(100, first)
D.mouse.down[0] = true
local last = list.layout[4].y + 25
D.pointAt(list, 100, last)
list:onMouseMove(0, 20)
check(list.drag and list.drag.dropAt, "dragging a movable row shows where it would drop")
list:onMouseUp(100, last)
D.mouse.down[0] = nil
eq(moves[#moves], "one>4", "dropped past the last row: it is the last")
-- A short move is a click, not a drag.
D.pointAt(list, 100, first); list:onMouseDown(100, first)
D.mouse.down[0] = true
D.pointAt(list, 100, first + 3)
list:onMouseMove(0, 3)
eq(list.drag, nil, "a few pixels is no drag")
D.mouse.down[0] = nil
list:onMouseUp(100, first + 3)
S.pass("rows: keyboard, reorder by key and by drag")

-- The controller ------------------------------------------------------------------------------------------------------------------
local pad = {}
list = fresh(300, 200, { onBack = function() pad[#pad + 1] = "back" end })
list:setRows({
    { title = "A", run = function() pad[#pad + 1] = "A" end },
    { title = "T", check = false, flip = function() pad[#pad + 1] = "flip" end },
    { title = "M", menu = function() pad[#pad + 1] = "menu" end },
})
list:onGainJoypadFocus({})
eq(list.index, 1, "gaining the controller highlights the first row that can be chosen")
list:onJoypadDown(Joypad.AButton, {}) eq(pad[#pad], "A", "A chooses")
list:onJoypadDirDown() eq(list.index, 2, "down")
list:onJoypadDown(Joypad.XButton, {}) eq(pad[#pad], "flip", "X flips a ticked row")
list:onJoypadDirDown()
list:onJoypadDown(Joypad.XButton, {}) eq(pad[#pad], "menu", "X opens the menu of a row with one")
pad[#pad] = nil
list:onJoypadDown(Joypad.YButton, {}) eq(pad[#pad], "menu", "Y opens the menu")
list:onJoypadDown(Joypad.BButton, {}) eq(pad[#pad], "back", "B goes back")
list:onJoypadDirUp() eq(list.index, 2, "up")
S.pass("rows: controller")

-- Zones, custom kinds, tooltips, empty text ---------------------------------------------------------------------------------------------
local hits = {}
list = fresh()
Rows.kind("test-meter", {
    measure = function(row, w) return 20, { w = w } end,
    draw = function(self, row, x, y, w, h, hovered, data) self:text("meter " .. row.value .. " of " .. data.w, x, y, Theme.colors.text) end,
})
Rows.kind("test-clickable", { click = true, measure = function() return 20 end, draw = function(self, row, x, y) self:text("click me", x, y, Theme.colors.text) end })
list:setRows({
    { kind = "test-meter", value = 7 },
    { kind = "test-clickable", run = function() hits[#hits + 1] = "custom row" end },
    { kind = "buttons", buttons = { { text = "One", onClick = function(b) hits[#hits + 1] = b.text end }, { text = "Two", onClick = function(b) hits[#hits + 1] = b.text end },
        { text = "Off", disabled = true, onClick = function(b) hits[#hits + 1] = "never" end } } },
})
draw(list)
check(D.find("meter 7 of 282"), "a module's kind is measured and drawn, with the room it has")
D.click(list, 100, list.layout[2].y + 3)
eq(hits[1], "custom row", "a kind that says click is clickable")
local zone = list.layout[3].zones
eq(#zone, 3, "a kind's hit boxes")
D.click(list, zone[2].x + 4, zone[2].y + 4)
eq(hits[2], "Two", "a click on a button of a row goes to that button")
D.click(list, zone[3].x + 4, zone[3].y + 4)
eq(#hits, 2, "a disabled button does not run")
-- Scrolled, the hit boxes move with the rows.
list:setRows(many)
local custom = { kind = "buttons", buttons = { { text = "X", onClick = function(b) hits[#hits + 1] = "scrolled" end } } }
local rows2 = {}
for i = 1, 30 do rows2[i] = { title = "r" .. i } end
rows2[31] = custom
list:setRows(rows2)
list.scroll = list.layout[31].y - 50
local z = list.layout[31].zones[1]
D.click(list, z.x + 4, z.y - list.scroll + 4)
eq(hits[#hits], "scrolled", "a hit box is found where the scrolled row is drawn")

-- Tooltips follow the row under the pointer and go when it leaves.
list = fresh()
list:setRows({ { title = "Tip", run = function() end, tooltip = "plain <b> text" }, { title = "Rich", run = function() end, tipRich = " <RGB:1,0,0> red" }, { title = "None", run = function() end } })
D.pointAt(list, 100, list.layout[1].y + 5)
list:onMouseMove(1, 1)
draw(list)
check(list.tipUI and list.tipUI:getIsVisible(), "a tooltip shows while the pointer is on a row that has one")
eq(list.tipUI.description, "plain &lt;b&gt; text", "plain text is escaped for the rich-text panel")
D.pointAt(list, 100, list.layout[2].y + 5)
draw(list)
eq(list.tipUI.description, " <RGB:1,0,0> red", "rich text is passed as it is")
D.pointAt(list, 100, list.layout[3].y + 5)
draw(list)
check(not list.tipUI:getIsVisible(), "and it is gone on a row without one")
-- No hover without a pointer (another window in front gets the moves).
list:onMouseMoveOutside(0, 0)
D.pointAt(list, 100, list.layout[1].y + 5)
draw(list)
eq(list.hover, nil, "a window in front of the list leaves it unhovered")

-- Empty text.
list = fresh(300, 200, { emptyText = "Nothing here yet." })
list:setRows({})
draw(list)
check(D.find("Nothing here yet."), "an empty list says why")
list:setRows({ { title = "x" } })
draw(list)
check(not D.find("Nothing here yet."), "and says nothing when it has rows")
-- Setting rows again keeps the highlight in range and the scroll when asked.
list = fresh()
list:setRows(many)
list.scroll = 500
list.index = 400
list:setRows({ { title = "a", run = function() end } }, true)
eq(list.index, 0, "a highlight past the new rows is dropped")
eq(list.scroll, 0, "and the scroll is within them")
S.pass("rows: zones, custom kinds, tooltips, empty text")

-- Rows are acted on by identity, not by place: a view rebuilds them twice a second -------------------------------------------------------
do
    local ran = {}
    local function make(withNew, tag)
        local rows = {}
        if withNew then rows[#rows + 1] = { key = "new", title = "Newcomer", run = function() ran[#ran + 1] = "new:" .. tag end } end
        for _, k in ipairs({ "a", "b", "c" }) do
            rows[#rows + 1] = { key = k, title = "Row " .. k, run = function() ran[#ran + 1] = k .. ":" .. tag end }
        end
        return rows
    end
    local l = fresh()
    l:setRows(make(false, "old"))
    local yB = l.layout[2].y + 5
    -- Press on b, the view rebuilds with new tables (nothing moved), release: b runs, the NEW b.
    D.pointAt(l, 100, yB); l:onMouseDown(100, yB)
    l:setRows(make(false, "rebuilt"), true)
    l:onMouseUp(100, yB)
    eq(ran[1], "b:rebuilt", "a rebuild between press and release: the row pressed runs, as the view now has it")
    -- Press on b, a row appears above it so the pointer is now over another row: no click on that other row.
    l:setRows(make(false, "old"))
    D.pointAt(l, 100, yB); l:onMouseDown(100, yB)
    l:setRows(make(true, "shifted"), true)
    l:onMouseUp(100, yB)
    eq(#ran, 1, "a row that took the pressed row's place is not clicked")
    -- A row with nothing to name it is its place.
    l:setRows({ { title = nil, run = function() ran[#ran + 1] = "anon" end } })
    D.click(l, 100, l.layout[1].y + 5)
    eq(ran[#ran], "anon", "an unnamed row still clicks")
    -- The highlight stays on its row through rebuilds, and Return runs that row.
    l = fresh()
    l:setRows(make(false, "old"))
    l:focus()
    Rows.onKey(Keyboard.KEY_DOWN)
    eq(l.index, 2, "b is highlighted")
    l:setRows(make(true, "kept"), true)
    eq(l.index, 3, "a row inserted above: the highlight is still on b")
    Rows.onKey(Keyboard.KEY_RETURN)
    eq(ran[#ran], "b:kept", "Return runs the row that was highlighted, not whichever is now at its old place")
    l:setRows({ { key = "other", title = "Other", run = function() end } }, true)
    eq(l.index, 0, "a highlighted row that is gone drops the highlight")
    -- A zone (a button in a row) too.
    local got = {}
    local function zrows(tag) return { { kind = "buttons", key = "bs", buttons = { { text = "One", onClick = function() got[#got + 1] = "one:" .. tag end }, { text = "Two", onClick = function() got[#got + 1] = "two:" .. tag end } } } } end
    l = fresh()
    l:setRows(zrows("old"))
    local z = l.layout[1].zones[2]
    D.pointAt(l, z.x + 3, z.y + 3); l:onMouseDown(z.x + 3, z.y + 3)
    l:setRows(zrows("new"), true)
    l:onMouseUp(z.x + 3, z.y + 3)
    eq(got[1], "two:new", "a button pressed is the button released on, after a rebuild")
end

-- A coloured right-hand value never takes more than the room set aside for it ---------------------------------------------------------------
do
    for _, mode in ipairs({ "normal", "large" }) do
        D.font(7, 16); Theme.forget(); Theme.apply(mode, "normal")
        local l = Kit.rows(nil, {})
        l:setWidth(140); l:setHeight(200)
        l:setRows({
            { title = "Hi", rightSpans = { { "a very long " }, { "coloured value", Theme.colors.good }, { " with more words" } }, run = function() end },
            { kind = "bar", label = "Bar label", rightSpans = { { "also a very long right side " }, { "in two colours", Theme.colors.warn } }, fraction = 0.5 },
            { kind = "fact", label = "Fact", valueSpans = { { "a long " }, { "value in spans", Theme.colors.bad } } },
        })
        l.pointer = nil
        D.reset(); l:prerender()
        D.insideBoxes(l, "right spans " .. mode)
        local title, right
        for _, e in ipairs(D.drawn) do if e.kind == "text" and e.text == "Hi" then title = e end end
        for _, e in ipairs(D.drawn) do
            if e.kind == "text" and title and e.y == title.y and e ~= title then right = right or e end
        end
        check(title and right and right.x >= title.x + title.w, "the right-hand text starts after the title ends (" .. mode .. ")")
    end
    D.font(7, 16); Theme.forget(); Theme.apply("normal", "normal")
end
S.pass("rows: identity across rebuilds, right-hand spans within their room")

-- The scroll bar can be dragged and clicked ------------------------------------------------------------------------------------------------
do
    local l = fresh()
    l:setRows(many)
    -- 500 rows of 28 and two pads of 9: 14018 high in a view 200 high. The thumb is 8 pixels (the least) in a track of 192.
    local top, span = l:thumb()
    eq(top, 0, "at the top") eq(span, 8, "the smallest thumb")
    D.pointAt(l, 295, 3); l:onMouseDown(295, 3)
    check(l.barDrag, "pressing on the thumb takes hold of it")
    D.mouse.down[0] = true
    D.pointAt(l, 295, 3 + 96)
    l:onMouseMove(0, 96)
    eq(l.scroll, 96 / 192 * (14018 - 200), "dragged half the track: half the scroll (14018 - 200 = 13818 of room)")
    D.pointAt(l, 295, 5000)
    l:onMouseMoveOutside(0, 0)
    eq(l.scroll, 14018 - 200, "dragged far past the end: the bottom")
    D.mouse.down[0] = nil
    l:onMouseUp(295, 5000)
    eq(l.barDrag, nil, "let go")
    eq(select(1, l:rowAt(100)) ~= nil, true, "the list still works")
    -- A click on the track away from the thumb jumps there (thumb centred on the click).
    l.scroll = 0
    D.pointAt(l, 295, 100); l:onMouseDown(295, 100)
    eq(l.scroll, (100 - 4) / 192 * (14018 - 200), "a click on the track centres the thumb on it")
    l:onMouseUp(295, 100)
    -- A click not at the right edge is a row's.
    l.scroll = 0
    D.pointAt(l, 100, 100); l:onMouseDown(100, 100)
    check(l.pressed ~= nil and not l.barDrag, "elsewhere it is a row")
    -- A list that fits has no bar to take.
    l:setRows({ { title = "one" } })
    D.pointAt(l, 295, 3); l:onMouseDown(295, 3)
    eq(l.barDrag, nil, "nothing to grab when everything is in view")
end

-- A click outside lets the keyboard go; plain F10 is not the list's; a context menu holds off hover -------------------------------------------------
do
    local l = fresh(300, 200, { player = 0 })
    l:setRows({ { title = "A", run = function() end, tooltip = "tip" } })
    l:focus()
    check(not (function() D.shift = false; return Rows.takes(Keyboard.KEY_F10) end)(), "plain F10 is not taken")
    D.shift = true; check(Rows.takes(Keyboard.KEY_F10), "Shift+F10 is"); D.shift = false
    D.mouse.x, D.mouse.y = 4000, 4000
    D.mouse.down[0] = true
    l:prerender()
    D.mouse.down[0] = nil
    eq(Rows.focused, nil, "a click anywhere else lets the keyboard go")
    -- Hover is held off while a context menu is open for the list's player.
    D.pointAt(l, 100, l.layout[1].y + 5)
    l:onMouseMove(1, 1)
    D.reset(); l:prerender()
    eq(l.hover, 1, "hovered with no menu open")
    ISContextMenu.get(0, 10, 10)
    D.reset(); l:prerender()
    eq(l.hover, nil, "not hovered while a context menu is open for this player (the game keeps no ISContextMenu.instance)")
    check(not l.tipUI:getIsVisible(), "and the tooltip is gone")
    getPlayerContextMenu(0):hideAndChildren()
    D.reset(); l:prerender()
    eq(l.hover, 1, "hovered again once it is closed")
end

-- Keyboard and controller menus open under the row; right click at the pointer (checked above) ------------------------------------------------------
do
    local where
    local l = fresh()
    l.x, l.y = 30, 40
    l:setRows({ { title = "A", run = function() end, menu = function(row, sx, sy) where = sx .. "," .. sy end } })
    l:focus()
    D.shift = true
    Rows.onKey(Keyboard.KEY_F10)
    D.shift = false
    eq(where, (30 + 40) .. "," .. (40 + l.layout[1].y + l.layout[1].h), "Shift+F10 opens it under the row")
end

-- A failing row never silences another list's: sites belong to the list's id -----------------------------------------------------------------------
do
    Log.module("alpha"); Log.module("beta")
    local good = 0
    local la, lb = fresh(300, 200, { id = "alpha.pane" }), nil
    la:setRows({ { title = "Bad", run = function() error("boom") end } })
    for _ = 1, 10 do D.click(la, 100, la.layout[1].y + 5) end
    check(Log.resting("alpha.pane:rows.run"), "alpha's list has failed enough to rest its run site")
    lb = Kit.rows(nil, { id = "beta.pane" }); lb:setWidth(300); lb:setHeight(200)
    lb:setRows({ { title = "Good", run = function() good = good + 1 end } })
    D.click(lb, 100, lb.layout[1].y + 5)
    eq(good, 1, "beta's list still runs its rows")
    check(#Log.module("alpha"):recent(100, "site=alpha.pane:rows.run") >= 1, "and alpha's faults are in alpha's log")
end
S.pass("rows: scroll bar drag, keyboard release, menus, per-list guard sites")
