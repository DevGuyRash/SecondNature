-- A scrolling list used for search results, places, contents and stops. Rows:
--   { title, sub?, right?, icon? | script?, color?, header?, run?, menu?, stop?,
--     tick? = { on = function, flip = function } for a tick box in front,
--     lines? = { text, ... } said in full under the title, each broken into as many lines as
--     the row's width needs (instead of `sub`, which is one line cut to fit),
--     wrap? = true: the title itself is broken into as many lines as the row's width needs, in the
--     row's colour, instead of one line cut to fit (a sentence on a card, such as the revisit forecast),
--     subParts? = { text, ... } with subState? = { [i] = true for a state } and subShort? = { [i] = the state in fewer words }: `sub` is the
--     parts joined (Rows.SUB_SEP) and is what is shown where it fits; where it does not, what is not a state goes from the last and then the
--     states are said short (Rows.subText), never a state dropped or cut in two,
--     explain? = { sentence, ... } the full sentences behind the row's short tag, opened as a
--     menu of information rows by the row's menu key, right click or controller (a row with a
--     `menu` of its own keeps that),
--     openOnActivate? = true: a row with no `run` whose `menu` is what it is for: a click, Enter and the A button open
--     that menu too (Navigate.unreadableRow) }
-- Mouse, wheel, keyboard and controller all work; `reorder` turns on dragging. A list
-- clicked takes the keyboard (Rows.focused) until Escape, a click on the map or another
-- list: Up and Down move the highlight, Enter does what a click does, Shift+F10 or the
-- menu key opens the row's menu, and in a list that can be reordered Ctrl+Up and
-- Ctrl+Down move a stop one place (Rows.onKey, called by the map's key hook).
require "ISUI/ISPanelJoypad"
local Theme = require "KnoxAtlas/ui/Theme"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"

local Rows = ISPanelJoypad:derive("KnoxAtlasRows")
-- Keys a list acted on when pressed, so their release is not taken for the map's (Install).
Rows.held = {}
local TICK = 18

function Rows:new(x, y, w, h)
    local o = ISPanelJoypad.new(self, x, y, w, h)
    o:noBackground()
    o.rows, o.scroll, o.hover, o.index = {}, 0, nil, 0
    return o
end

-- Where a row's text starts and ends in a list `width` wide, for a row `height` tall: after the
-- tick box, the icon and the number, as drawRow puts them, to the right edge less the padding.
function Rows.textSpan(row, width, height)
    local x = Theme.pad
    if row.tick then x = x + TICK + 2 end
    if row.script or row.icon then x = x + math.min(height - 8, 28) + 6 end
    if row.number then x = x + 24 end
    return x, width - Theme.pad - 4
end

-- Between the parts of a subtitle.
Rows.SUB_SEP = "  -  "
Rows.SUB_SEP_SHORT = " - "

-- The subtitle of a row in `width`. A row with parts (`subParts`, joined by SUB_SEP) says which of them are states (`subState[i]`: its
-- evidence, its age, a value not known, a scope) and, for some, a shorter wording (`subShort[i]`, the same state in fewer words: the Wording
-- rule). Where the whole does not fit, the parts that are not states go from the last, and then the states are said in their short wording
-- from the first, and last of all with the parts closer together (Rows.SUB_SEP_SHORT): no state is dropped and none is cut in two. A row with
-- no parts shows `sub` as it is. (If even that is too wide, Rows.layout breaks it into lines between the parts, Rows.subLines, and the row is taller.)
local subTextOf
function Rows.subText(row, width)
    local parts = row.subParts
    if not parts then return row.sub end
    -- Kept on the row for the width and text size it was made for: a list draws its rows every frame. The parts are
    -- given whole when a row is made (a new table for new parts), so the table they are in says which they are.
    local kept = row.subKept
    if not (kept and kept.width == width and kept.parts == parts and kept.version == Theme.version and kept.sep == Rows.SUB_SEP) then
        local text, pieces = subTextOf(row, parts, width)
        kept = { width = width, parts = parts, version = Theme.version, sep = Rows.SUB_SEP, text = text, pieces = pieces }
        row.subKept = kept
    end
    -- One value where the text fitted, two (the text and its pieces) where it did not, as it was made.
    if kept.pieces then return kept.text, kept.pieces end
    return kept.text
end

subTextOf = function(row, parts, width)
    local state, short = row.subState or {}, row.subShort or {}
    local n = #parts
    local kept, shortened = {}, {}
    for i = 1, n do kept[i] = true end
    local sep = Rows.SUB_SEP
    local function pieces()
        local out = {}
        for i = 1, n do
            if kept[i] then out[#out + 1] = shortened[i] and short[i] or parts[i] end
        end
        return out
    end
    local function text() return table.concat(pieces(), sep) end
    local current = text()
    if Theme.width(current) <= width then return current end
    for i = n, 1, -1 do
        if not state[i] then
            kept[i] = false
            current = text()
            if Theme.width(current) <= width then return current end
        end
    end
    for i = 1, n do
        if state[i] and short[i] then
            shortened[i] = true
            current = text()
            if Theme.width(current) <= width then return current end
        end
    end
    sep = Rows.SUB_SEP_SHORT
    return text(), pieces()
end

-- The subtitle in lines, broken between parts: the parts that fit a line go together, closer; a single part wider than the line (a state
-- too) is broken at its spaces, as a last resort, so a state's words are split across lines only then.
function Rows.subLines(row, width)
    local text, pieces = Rows.subText(row, width)
    if Theme.width(text) <= width or not pieces then return { text } end
    local lines, line = {}, nil
    for _, piece in ipairs(pieces) do
        local try = line and (line .. Rows.SUB_SEP_SHORT .. piece) or piece
        if line and Theme.width(try) > width then
            lines[#lines + 1] = line
            line = piece
        else line = try end
    end
    if line then lines[#lines + 1] = line end
    local out = {}
    for _, l in ipairs(lines) do
        if Theme.width(l) <= width then out[#out + 1] = l
        else for _, w in ipairs(Theme.wrap(l, width)) do out[#out + 1] = w end end
    end
    return out
end

-- A row's height in a list `width` wide. A row with `lines` has them broken to fit now
-- (row.wrapped), one line of text under the title for each.
function Rows.layout(row, width)
    if row.header then return Theme.smallH + 10 end
    -- A title that is a sentence: broken to the room it has now (the text size and the dock's width), none of it cut.
    if row.wrap then
        local x, right = Rows.textSpan(row, width, Theme.row)
        if row.right then right = right - Theme.width(row.right) - 8 end
        row.wrapped = Theme.wrap(row.title or "", right - x)
        return math.max(Theme.smallH + 12, 8 + Theme.smallH * #row.wrapped)
    end
    -- A subtitle of parts whose states do not fit one line even in their short wording goes on a second line, whole, not cut (Rows.subText).
    if row.subParts then
        local x, right = Rows.textSpan(row, width, Theme.row)
        local text = Rows.subText(row, right - x)
        if Theme.width(text) > right - x then
            row.wrapped = Rows.subLines(row, right - x)
            return math.max(Theme.row, 8 + Theme.smallH * (1 + #row.wrapped))
        end
        row.wrapped = nil
    end
    if row.lines then
        local x, right = Rows.textSpan(row, width, Theme.row)
        local wrapped = {}
        for _, line in ipairs(row.lines) do
            for _, part in ipairs(Theme.wrap(line, right - x)) do wrapped[#wrapped + 1] = part end
        end
        row.wrapped = wrapped
        return math.max(Theme.row, 8 + Theme.smallH * (1 + #wrapped))
    end
    return row.sub and Theme.row or Theme.smallH + 12
end

function Rows:setRows(rows, keep)
    self.rows = rows
    self.total = 0
    for _, row in ipairs(rows) do
        row.top = self.total
        row.height = Rows.layout(row, self.width)
        self.total = self.total + row.height
    end
    if not keep then self.scroll, self.index = 0, 0 end
    -- A stop moved by the keyboard stays highlighted however the rows are made again.
    if self.follow then
        for k, row in ipairs(rows) do if row.stop == self.follow then self.index = k break end end
    end
    self:clamp()
    if self.follow then self:showRow(self.index) end
end

-- Lines broken to fit are broken again for a new width (the dock sets it after the rows).
function Rows:setWidth(w)
    local changed = w ~= self.width
    ISPanelJoypad.setWidth(self, w)
    if changed then self:setRows(self.rows, true) end
end

function Rows:clamp() self.scroll = Util.clamp(self.scroll, 0, math.max(0, (self.total or 0) - self.height)) end

-- The first row whose bottom is below `at` (rows are in order of their tops, each starting where the one before ends),
-- by halving: a list of results may be hundreds of rows, of which a dozen are on show.
local function firstBelow(rows, at)
    local lo, hi = 1, #rows
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        local row = rows[mid]
        if row.top + row.height > at then hi = mid else lo = mid + 1 end
    end
    return lo
end

function Rows:rowAt(y)
    local at = y + self.scroll
    local rows = self.rows
    local i = firstBelow(rows, at)
    local row = rows[i]
    if row and at >= row.top and at < row.top + row.height then return i, row end
    return nil
end

function Rows:prerender()
    local mx, my = self:getMouseX(), self:getMouseY()
    self.hover = nil
    if self:isMouseOver() and mx >= 0 and mx < self.width then self.hover = self:rowAt(my) end
    self:setStencilRect(0, 0, self.width, self.height)
    local rows = self.rows
    for i = firstBelow(rows, self.scroll), #rows do
        local row = rows[i]
        local y = row.top - self.scroll
        if y >= self.height then break end
        if y + row.height > 0 then self:drawRow(i, row, y) end
    end
    if self.dragging and self.dropAt then
        local row = self.rows[self.dropAt]
        local y = row and (row.top - self.scroll) or ((self.total or 0) - self.scroll)
        self:drawRect(4, y - 1, self.width - 8, 2, 1, Theme.accent[1], Theme.accent[2], Theme.accent[3])
    end
    self:clearStencilRect()
    if (self.total or 0) > self.height then
        local span = self.height * self.height / self.total
        self:drawRect(self.width - 4, self.scroll / self.total * self.height, 3, span, 0.6, 0.6, 0.6, 0.6)
    end
end

function Rows:drawRow(i, row, y)
    if row.header then
        self:drawText(row.title, Theme.pad, y + 6, Theme.accent[1], Theme.accent[2], Theme.accent[3], 1, Theme.small)
        return
    end
    local active = (i == self.hover and not ISContextMenu.instance) or i == self.index or (i == self.hover)
    if active and (row.run or row.menu or row.explain) then self:drawRect(0, y, self.width, row.height, 0.35, 0.45, 0.5, 0.55) end
    local x, size = Theme.pad, math.min(row.height - 8, 28)
    if row.tick then
        local box, top = TICK - 4, y + (row.height - TICK + 4) / 2
        self:drawRectBorder(x, top, box, box, 0.9, Theme.dim[1], Theme.dim[2], Theme.dim[3])
        if row.tick.on() then self:drawRect(x + 3, top + 3, box - 6, box - 6, 1, Theme.accent[1], Theme.accent[2], Theme.accent[3]) end
        x = x + TICK + 2
    end
    if row.script then self:drawScriptItemIcon(row.script, x, y + (row.height - size) / 2, 1, size, size)
    elseif row.icon then
        local c = row.iconColor or Theme.text
        self:drawTextureScaledAspect(Theme.icon(row.icon), x + (size - 18) / 2, y + (row.height - 18) / 2, 18, 18, 1, c[1], c[2], c[3])
    end
    if row.script or row.icon then x = x + size + 6 end
    if row.number then
        self:drawTextCentre(row.number, x + 8, y + (row.height - Theme.smallH) / 2, 1, 1, 1, 1, Theme.small)
        x = x + 24
    end
    local right = self.width - Theme.pad - 4
    if row.right then
        self:drawTextRight(row.right, right, y + ((row.sub or row.wrapped) and 4 or (row.height - Theme.smallH) / 2), Theme.dim[1], Theme.dim[2], Theme.dim[3], 1, Theme.small)
        right = right - Theme.width(row.right) - 8
    end
    local c = row.color or Theme.text
    local fade = row.faded and 0.5 or 1
    x = Rows.textSpan(row, self.width, row.height)
    if row.wrap and row.wrapped then
        local top = y + (row.height - Theme.smallH * #row.wrapped) / 2
        for k, line in ipairs(row.wrapped) do
            self:drawText(Theme.fit(line, right - x), x, top + Theme.smallH * (k - 1), c[1], c[2], c[3], fade, Theme.small)
        end
    elseif row.wrapped then
        self:drawText(Theme.fit(row.title, right - x), x, y + 4, c[1], c[2], c[3], fade, Theme.small)
        local subRight = self.width - Theme.pad - 4
        for k, line in ipairs(row.wrapped) do
            self:drawText(Theme.fit(line, subRight - x), x, y + 4 + Theme.smallH * k, Theme.dim[1], Theme.dim[2], Theme.dim[3], fade, Theme.small)
        end
    elseif row.sub then
        self:drawText(Theme.fit(row.title, right - x), x, y + 4, c[1], c[2], c[3], fade, Theme.small)
        local subRight = self.width - Theme.pad - 4
        self:drawText(Theme.fit(Rows.subText(row, subRight - x), subRight - x), x, y + 4 + Theme.smallH, Theme.dim[1], Theme.dim[2], Theme.dim[3], fade, Theme.small)
    else
        self:drawText(Theme.fit(row.title, right - x), x, y + (row.height - Theme.smallH) / 2, c[1], c[2], c[3], fade, Theme.small)
    end
    self:drawRect(Theme.pad, y + row.height - 1, self.width - Theme.pad * 2, 1, 0.15, 1, 1, 1)
end

function Rows:onMouseWheel(del)
    if (self.total or 0) <= self.height then return true end
    self.scroll = self.scroll + del * Theme.row
    self:clamp()
    return true
end

function Rows:onMouseDown(x, y)
    self.pressed = self:rowAt(y)
    self.pressY = y
    self.dragging, self.dropAt = false, nil
    return true
end

function Rows:onMouseMove(dx, dy)
    if not (self.reorder and self.pressed and isMouseButtonDown(0)) then return true end
    local y = self:getMouseY()
    local row = self.rows[self.pressed]
    if row and row.stop and (self.dragging or math.abs(y - self.pressY) > 6) then
        self.dragging = true
        local i, over = self:rowAt(y)
        if not i then i = (y < 0) and 1 or (#self.rows + 1)
        elseif y + self.scroll > over.top + over.height / 2 then i = i + 1 end
        self.dropAt = i
    end
    return true
end
function Rows:onMouseMoveOutside(dx, dy) return self:onMouseMove(dx, dy) end

function Rows:onMouseUp(x, y)
    local pressed, dragging, drop = self.pressed, self.dragging, self.dropAt
    self.pressed, self.dragging, self.dropAt = nil, false, nil
    if dragging and pressed and drop then
        local to = drop > pressed and drop - 1 or drop
        if to ~= pressed and self.onReorder then Log.guard("rows:reorder", self.onReorder, self.rows[pressed], to) end
        return true
    end
    local i = self:rowAt(y)
    if i and i == pressed then
        local row = self.rows[i]
        self.index, Rows.focused, self.follow = i, self, nil
        -- The box itself ticks; the rest of the row does what the row does.
        if row.tick and x < Theme.pad + TICK + 2 then Log.guard("rows:tick", row.tick.flip, row)
        else self:activate(i) end
    end
    return true
end
function Rows:onMouseUpOutside(x, y)
    if self.dragging then return self:onMouseUp(x, y) end
    self.pressed, self.dragging, self.dropAt = nil, false, nil
    return true
end

function Rows:onRightMouseDown(x, y) return true end
function Rows:onRightMouseUp(x, y)
    local i = self:rowAt(y)
    if i then
        self.index, Rows.focused, self.follow = i, self, nil
        self:openMenu(i)
    end
    return true
end

-- The keyboard, for the list that has it (see the head of this file). Returns true when the
-- key was the list's; any other key is left to the map and the game.
function Rows.onKey(key)
    local list = Rows.focused
    if not list then return false end
    if not list:isReallyVisible() then Rows.focused = nil return false end
    local up, down = key == Keyboard.KEY_UP, key == Keyboard.KEY_DOWN
    if (up or down) and isCtrlKeyDown() then
        local row = list.rows[list.index]
        if not (list.reorder and list.onReorder and row and row.stop) then return true end
        -- The stop before or after it in the list (headers and other rows skipped).
        local d, to = up and -1 or 1, nil
        local j = list.index + d
        while list.rows[j] do
            if list.rows[j].stop then to = j break end
            j = j + d
        end
        if not to then return true end
        -- The rows are made again (now or later): the highlight follows the stop.
        list.follow, list.index = row.stop, to
        Log.guard("rows:reorder", list.onReorder, row, to)
        list:showRow(list.index)
        return true
    end
    if up or down then list.follow = nil list:step(up and -1 or 1) return true end
    if key == Keyboard.KEY_RETURN or key == Keyboard.KEY_NUMPADENTER then
        if list.index > 0 then list:activate(list.index) end
        return true
    end
    if key == Keyboard.KEY_APPS or (key == Keyboard.KEY_F10 and isShiftKeyDown()) then
        if list.index > 0 then list:openMenu(list.index) end
        return true
    end
    if key == Keyboard.KEY_ESCAPE then Rows.focused = nil return true end
    return false
end

-- Whether the list with the keyboard takes this key (so the map and the game do not).
function Rows.takes(key)
    local list = Rows.focused
    if not (list and list:isReallyVisible()) then return false end
    return key == Keyboard.KEY_UP or key == Keyboard.KEY_DOWN or key == Keyboard.KEY_RETURN or key == Keyboard.KEY_NUMPADENTER
        or key == Keyboard.KEY_APPS or key == Keyboard.KEY_F10 or key == Keyboard.KEY_ESCAPE
end

function Rows:activate(i)
    local row = self.rows[i]
    if row and row.run then Log.guard("rows:run", row.run, row)
    -- A row that only explains itself, or whose menu is what it is for (`openOnActivate`): a click, Enter and the A button
    -- open it.
    elseif row and (row.openOnActivate or (row.explain and not row.menu)) then self:openMenu(i) end
end

function Rows:openMenu(i)
    local row = self.rows[i]
    if not (row and (row.menu or row.explain)) then return end
    Log.guard("rows:menu", row.menu or Rows.explainMenu, row, self:getAbsoluteX() + 40, self:getAbsoluteY() + row.top - self.scroll + row.height, self)
end

-- The menu of a row that has only `explain`: its sentences as information rows. A list whose menus
-- are tracked (the search field closes the one an older answer opened) sets `open(actions, ctx, x, y)`.
function Rows.explainMenu(row, sx, sy, list)
    local actions = require("KnoxAtlas/ui/Actions").explainActions(row.explain)
    local ctx = { surface = list and list.surface or "card", focus = list }
    if list and list.openActions then return list.openActions(actions, ctx, sx, sy) end
    return require("KnoxAtlas/ui/Menus").open(actions, ctx, sx, sy)
end

-- Moves the highlighted row, skipping headers.
function Rows:step(delta)
    local i = self.index
    while true do
        i = i + delta
        local row = self.rows[i]
        if not row then return false end
        if not row.header and (row.run or row.menu or row.explain) then break end
    end
    self.index = i
    self:showRow(i)
    return true
end

-- Scrolls so row i is in view.
function Rows:showRow(i)
    local row = self.rows[i]
    if not row then return end
    if row.top < self.scroll then self.scroll = row.top end
    if row.top + row.height > self.scroll + self.height then self.scroll = row.top + row.height - self.height end
    self:clamp()
end

function Rows:onJoypadDirUp(joypadData) self:step(-1) end
function Rows:onJoypadDirDown(joypadData) self:step(1) end
function Rows:onJoypadDown(button, joypadData)
    if button == Joypad.AButton then
        if self.index > 0 then self:activate(self.index) end
    elseif button == Joypad.XButton then
        local row = self.rows[self.index]
        if row and row.tick then Log.guard("rows:tick", row.tick.flip, row) elseif self.index > 0 then self:openMenu(self.index) end
    elseif button == Joypad.YButton then
        if self.index > 0 then self:openMenu(self.index) end
    elseif button == Joypad.BButton and self.onBack then
        self.onBack(joypadData)
    end
end
function Rows:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    if self.index == 0 then self:step(1) end
end

Rows.prerender = Log.guarded("rows:draw", Rows.prerender)

return Rows
