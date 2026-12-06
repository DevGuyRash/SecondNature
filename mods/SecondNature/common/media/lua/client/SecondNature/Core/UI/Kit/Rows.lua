-- The one scrolling list. A view describes what to show as rows (plain tables); this measures, draws, scrolls, hovers and
-- clicks them. There are no child widgets to keep in sync: a row that is not relevant is simply not in the list.
--
-- Mouse, wheel, keyboard and controller all work. A list clicked takes the keyboard (`Rows.focused`) until Escape or a
-- click elsewhere: Up and Down move the highlight, Return does what a click does, Shift+F10 or the menu key opens the row's
-- menu, Ctrl+Up and Ctrl+Down move a movable row one place. Whoever owns the keyboard calls `Rows.onKey(key)` (Kit's window
-- does) and `Rows.takes(key)` from `isKeyConsumed`. The controller: up and down step, A activates, X flips or opens the
-- menu, Y opens the menu, B calls `onBack`.
--
-- A row is a table with a `kind` ("row" when absent). The kinds the core ships:
--   row      the usual line: title, sub (one line) | lines (strings, each wrapped under the title) | subSpans, right |
--            rightSpans (text on the right), rightTone, icon (a texture, or the name of one), check (a tick box, true or
--            false), number, tone (a palette name) or color (a colour), accent (a stripe at the left), faded, current,
--            indent, wrap (the title itself wraps), fraction (a bar under the line), tooltip (plain text) | tipRich (rich).
--   head     a heading: text, right.
--   text     wrapped text: text | spans, color, indent, bullet, tight.
--   fact     label, value | valueSpans, valueColor, note | noteSpans.
--   bar      label, right | rightSpans, fraction, color, gain, loss.
--   buttons  buttons = { {text, onClick, color, disabled, menu, tooltip}, ... } in a row.
--   gap      height.
-- What a row does: `run(row, list)`; `flip(row, list)` (a row with a `check` flips it by a click on its box, or by a click
-- anywhere when it has no run); `menu` (a function (row, screenX, screenY, list) or a list of UI/Menu entries opened for
-- the list's player) by right click, Shift+F10 or Y; `openOnActivate` (a click opens the menu when there is no run);
-- `movable` (can be dragged and moved by Ctrl+Up/Down, calling `list.onReorder(row, newIndex)`).
-- A module adds a kind with `Rows.kind(name, {measure, draw, zones?, click?})`: measure(row, width, list) gives the height
-- (and any data the draw needs), draw(list, row, x, y, width, height, hovered, data, zones) draws it at (x, y) and may call
-- `list:text`, `list:textRight` and the element's own draw calls; `zones(row, x, y, width, height)` lists hit boxes
-- {x, y, w, h, target} whose target's `onClick(target)` runs on a click; `click = true` makes the row itself clickable.
--
-- Built from Autopilot's Rows (declarative kinds, measure and draw), the Map module's Rows (keyboard, controller, per-row
-- menus, reorder) and the Logistics module's K.list (check, icon, heading, empty text).
require "ISUI/ISPanelJoypad"
require "ISUI/ISToolTip"
local Safe = require "SecondNature/Core/Lang/Safe"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Text = require "SecondNature/Core/Lang/Text"
local Num = require "SecondNature/Core/Lang/Num"

local Rows = ISPanelJoypad:derive("SecondNatureRows")
Rows.kinds = {}
Rows.focused = nil

local colors = Theme.colors

function Rows.kind(name, definition) Rows.kinds[name] = definition end

local function guard(site, fn, ...) return Log.guard(site, fn, ...) end

-- Guard sites belong to the list (its `id`, module-qualified: "logistics.pane"), so one failing handler never rests
-- another list's: "<id>:rows.<what>", logged to the module the id names.
function Rows:site(what) return tostring(self.id or "core") .. ":rows." .. what end

-- A row's identity across rebuilds: its key, else its id, title, text or label (a view builds new tables twice a second).
local function keyOf(row) return row.key or row.id or row.title or row.text or row.label end

-- Highlights row i (0: none), remembering which row it is.
function Rows:setIndex(i)
    self.index = i
    local entry = self.layout[i]
    self.indexKey = entry and keyOf(entry.row) or nil
end

function Rows:new(x, y, width, height)
    local o = ISPanelJoypad.new(self, x, y, width, height)
    o:noBackground()
    o.rows, o.layout, o.scroll, o.index, o.contentHeight = {}, {}, 0, 0, 0
    return o
end

-- Drawing helpers for kinds: text in a colour table (alpha from the colour unless given).
function Rows:text(value, x, y, c, font, alpha)
    self:drawText(value, x, y, c.r, c.g, c.b, alpha or c.a, font or Theme.metrics().small)
end
function Rows:textRight(value, x, y, c, font, alpha)
    self:drawTextRight(value, x, y, c.r, c.g, c.b, alpha or c.a, font or Theme.metrics().small)
end
function Rows:rect(x, y, w, h, c, alpha) self:drawRect(x, y, w, h, alpha or c.a, c.r, c.g, c.b) end
-- Placed words from Theme.wrapSpans, one line at (x, y).
function Rows:spanLine(line, x, y, fallback, font)
    for _, word in ipairs(line) do self:text(word.text, x + word.x, y, word.color or fallback or colors.text, font) end
end
-- Spans on one line, ending at x.
function Rows:spansRight(spans, x, y, fallback, font)
    local lines = Theme.wrapSpans(spans, math.huge, font)
    if lines[1] then self:spanLine(lines[1], x - Theme.spansWidth(spans, font), y, fallback, font) end
end

local function toneOf(row, default)
    if row.color then return row.color end
    return colors[row.tone or default or "text"] or colors[default or "text"]
end

local function actionable(row) return row.run ~= nil or row.menu ~= nil or row.flip ~= nil or row.click == true end

-- Whether choosing the row does anything: it has its own action, or the list has one for plain rows.
function Rows:can(row) return actionable(row) or (self.onRun ~= nil and (row.kind or "row") == "row") end

-- Kinds -------------------------------------------------------------------------------------------------------------------

local kinds = Rows.kinds

kinds.gap = { measure = function(row) return row.height or Theme.metrics().pad end, draw = function() end }

kinds.head = {
    measure = function() local m = Theme.metrics(); return m.smallH + m.pad end,
    draw = function(self, row, x, y, w)
        local m = Theme.metrics()
        local right = row.right and Theme.fit(row.right, math.floor(w * 0.4)) or nil
        local rightW = right and Theme.width(right) + m.gap or 0
        self:text(Theme.fit(row.text, w - rightW), x, y + 2, colors.dim)
        if right then self:textRight(right, x + w, y + 2, colors.faint) end
        self:rect(x, y + m.smallH + 4, w, 1, colors.line)
    end,
}

kinds.text = {
    measure = function(row, w)
        local m = Theme.metrics()
        local room = w - (row.indent or 0) - (row.bullet and 12 or 0)
        local lines = row.spans and Theme.wrapSpans(row.spans, room) or Theme.wrap(row.text, room)
        return math.max(1, #lines) * m.smallH + (row.tight and 0 or 3), { lines = lines }
    end,
    draw = function(self, row, x, y, w, h, hovered, data)
        local m = Theme.metrics()
        local tx = x + (row.indent or 0)
        if row.bullet then
            self:rect(tx + 1, y + math.floor(m.smallH / 2) - 2, 4, 4, row.color or colors.dim)
            tx = tx + 12
        end
        for index, line in ipairs(data.lines) do
            local ly = y + (index - 1) * m.smallH
            if row.spans then self:spanLine(line, tx, ly, row.color) else self:text(line, tx, ly, row.color or colors.text) end
        end
    end,
}

kinds.fact = {
    measure = function(row, w)
        local m = Theme.metrics()
        local notes = row.noteSpans and Theme.wrapSpans(row.noteSpans, w - 12) or row.note and Theme.wrap(row.note, w - 12) or {}
        return m.smallH * (1 + #notes) + 4, { notes = notes }
    end,
    draw = function(self, row, x, y, w, h, hovered, data)
        local m = Theme.metrics()
        local valueW = row.valueSpans and Theme.spansWidth(row.valueSpans) or Theme.width(row.value or "")
        local valueRoom = math.min(valueW, math.floor(w * 0.6))
        self:text(Theme.fit(row.label, w - valueRoom - m.gap), x, y, colors.dim)
        if row.valueSpans and valueW <= valueRoom then self:spansRight(row.valueSpans, x + w, y, row.valueColor)
        else self:textRight(Theme.fit(row.value or Theme.joinSpans(row.valueSpans), valueRoom), x + w, y, row.valueColor or colors.text) end
        for index, line in ipairs(data.notes) do
            local ny = y + index * m.smallH
            if row.noteSpans then self:spanLine(line, x + 12, ny, colors.dim) else self:text(line, x + 12, ny, colors.dim) end
        end
    end,
}

kinds.bar = {
    measure = function() return Theme.metrics().smallH + 14 end,
    draw = function(self, row, x, y, w)
        local m = Theme.metrics()
        local rightText = row.right
        local rightW = row.rightSpans and Theme.spansWidth(row.rightSpans) or row.right and Theme.width(row.right) or 0
        if rightW > math.floor(w * 0.5) then
            rightText = Theme.fit(row.right or Theme.joinSpans(row.rightSpans), math.floor(w * 0.5))
            rightW = Theme.width(rightText)
        end
        local gainW = row.gain and Theme.width(row.gain) + 10 or 0
        local room = w - (rightW > 0 and rightW + 8 or 0) - gainW
        local label = Theme.fit(row.label, room)
        self:text(label, x, y, colors.text)
        if row.gain then self:text(row.gain, x + Theme.width(label) + 10, y, row.loss and colors.bad or colors.good) end
        if row.rightSpans and rightText == nil then self:spansRight(row.rightSpans, x + w, y, colors.dim)
        elseif rightText then self:textRight(rightText, x + w, y, colors.dim) end
        self:rect(x, y + m.smallH + 2, w, 5, colors.line)
        local c = row.color or colors.accent
        self:rect(x, y + m.smallH + 2, w * Num.clamp(row.fraction or 0, 0, 1), 5, c, 1)
    end,
}

kinds.buttons = {
    measure = function() return Theme.metrics().smallH + 14 end,
    zones = function(row, x, y, w, h)
        local count, gap, zones = #row.buttons, 6, {}
        local each = math.floor((w - gap * (count - 1)) / math.max(1, count))
        for index, button in ipairs(row.buttons) do
            zones[index] = { x = x + (index - 1) * (each + gap), y = y, w = each, h = h - 6, target = button }
        end
        return zones
    end,
    draw = function(self, row, x, y, w, h, hovered, data, zones)
        local m = Theme.metrics()
        for _, zone in ipairs(zones or {}) do
            local button = zone.target
            local live = not button.disabled
            local over = hovered and self:over(zone.x, zone.y, zone.w, zone.h)
            local c = button.color or colors.dim
            self:rect(zone.x, zone.y, zone.w, zone.h, over and live and colors.hover or colors.raised)
            self:drawRectBorder(zone.x, zone.y, zone.w, zone.h, live and 0.85 or 0.25, c.r, c.g, c.b)
            local label = Theme.fit(tostring(button.text or "") .. (button.menu and "  >" or ""), zone.w - 10)
            self:text(label, zone.x + math.floor((zone.w - Theme.width(label)) / 2), zone.y + math.floor((zone.h - m.smallH) / 2), live and colors.text or colors.faint)
        end
    end,
}

-- The usual line. Where its parts go is worked out in `measure` and kept as `data`, so a frame only reads it.
local function box(m) return math.floor(m.smallH * 0.8) end

local function leftEdge(row, m)
    local x = (row.indent or 0) * 14
    local spots = {}
    if row.check ~= nil then spots.check = x; x = x + box(m) + m.gap end
    if row.icon ~= nil then
        local size = m.smallH + 6 -- the same at every row height, so the room beside it is known before the height is
        spots.icon, spots.iconSize = x, size
        x = x + size + m.gap
    end
    if row.number ~= nil then spots.number = x; x = x + math.max(24, Theme.width(row.number) + 6) end
    return x, spots
end

kinds.row = {
    click = false,
    measure = function(row, w)
        local m = Theme.metrics()
        local data = {}
                local x = leftEdge(row, m)
        local rightW = 0
        if row.rightSpans then
            -- Never more than the half reserved here: wider coloured text is drawn as plain text cut to it.
            local full = Theme.spansWidth(row.rightSpans)
            rightW = math.min(full, math.floor((w - x) * 0.5))
            if full > rightW then data.right = Theme.fit(Theme.joinSpans(row.rightSpans), rightW); rightW = Theme.width(data.right) end
        elseif row.right then
            data.right = Theme.fit(row.right, math.floor((w - x) * 0.45))
            rightW = Theme.width(data.right)
        end
        if row.menu and rightW == 0 and not row.noChevron then data.chevron = true; rightW = Theme.width(">") end
        data.rightW = rightW
        local titleRoom = w - x - (rightW > 0 and rightW + m.gap or 0)
        local lines = 1
        if row.wrap then
            data.titleLines = Theme.wrap(row.title, titleRoom)
            lines = math.max(1, #data.titleLines)
        end
        local under = 0
        if row.subSpans then data.sub = Theme.wrapSpans(row.subSpans, w - x); under = #data.sub
        elseif row.lines then
            data.sub = {}
            for _, line in ipairs(row.lines) do for _, part in ipairs(Theme.wrap(line, w - x)) do data.sub[#data.sub + 1] = part end end
            under = #data.sub
        elseif row.sub then under = 1 end
        local height = m.smallH * (lines + under) + 12 + (row.fraction and 6 or 0)
        data.titleRoom, data.under = titleRoom, under
        return height, data
    end,
    draw = function(self, row, x, y, w, h, hovered, data)
        local m = Theme.metrics()
        local live = self:can(row)
        local fade = row.faded and 0.5 or 1
        local active = (hovered or data.index == self.index) and live
        if row.current or active then
            local c = row.current and colors.pick or colors.hover
            self:rect(x - 4, y, w + 8, h - 1, c)
            if row.current then self:rect(x - 4, y, 2, h - 1, colors.accent, 1) end
        end
        if row.accent then self:rect(x - 4, y, 3, h - 1, row.accent, fade) end
        local tx, spots = leftEdge(row, m)
        local one = row.sub == nil and row.lines == nil and row.subSpans == nil and not row.wrap
        local top = y + (one and math.floor((h - m.smallH) / 2) or 6)
        if spots.check then
            local b = box(m)
            local by = y + math.floor((h - b) / 2)
            local c = row.check and colors.accent or colors.faint
            self:drawRectBorder(x + spots.check, by, b, b, 1, c.r, c.g, c.b)
            if row.check then self:drawRect(x + spots.check + 3, by + 3, b - 6, b - 6, 1, c.r, c.g, c.b) end
        end
        if spots.icon then
            local texture = row.icon
            if type(texture) == "string" then texture = Theme.icon(texture) end
            if texture then
                self:drawTextureScaledAspect(texture, x + spots.icon, y + math.floor((h - spots.iconSize) / 2), spots.iconSize, spots.iconSize, fade, 1, 1, 1)
            end
        end
        if spots.number then self:text(row.number, x + spots.number, top, colors.text, nil, fade) end
        local base = x + tx
        local tone = toneOf(row)
        local rightTone = colors[row.rightTone or "dim"] or colors.dim
        if row.rightSpans and not data.right then self:spansRight(row.rightSpans, x + w, top, rightTone)
        elseif data.right then self:textRight(data.right, x + w, top, rightTone, nil, fade)
        elseif data.chevron then self:textRight(">", x + w, top, colors.dim) end
        if data.titleLines then
            for index, line in ipairs(data.titleLines) do self:text(line, base, top + (index - 1) * m.smallH, tone, nil, fade) end
            top = top + #data.titleLines * m.smallH
        else
            self:text(Theme.fit(row.title, data.titleRoom), base, top, tone, nil, fade)
            top = top + m.smallH
        end
        if row.subSpans then
            for index, line in ipairs(data.sub) do self:spanLine(line, base, top + (index - 1) * m.smallH, colors.dim) end
        elseif row.lines then
            for index, line in ipairs(data.sub) do self:text(line, base, top + (index - 1) * m.smallH, colors.dim, nil, fade) end
        elseif row.sub then
            self:text(Theme.fit(row.sub, w - tx), base, top, colors.dim, nil, fade)
        end
        if row.fraction then
            local by = y + h - 7
            self:rect(base, by, w - tx, 3, colors.line)
            self:rect(base, by, (w - tx) * Num.clamp(row.fraction, 0, 1), 3, row.accent or colors.accent, 1)
        end
        self:rect(x, y + h - 1, w, 1, colors.line, 0.5 * colors.line.a)
    end,
}

-- Layout ------------------------------------------------------------------------------------------------------------------

local function pad() return Theme.metrics().pad end

-- The scroll indicator overlaps the right edge only while there is something to scroll.
function Rows:innerWidth()
    return self.width - pad() * 2 - (self.contentHeight > self.height and 6 or 0)
end

function Rows:over(x, y, w, h)
    local mx, my = self:getMouseX(), self:getMouseY()
    return mx >= x and mx < x + w and my >= y and my < y + h
end

function Rows:measure()
    local x, p = pad(), pad()
    local list = {}
    -- The width depends on whether the indicator shows, which depends on the height: twice settles it.
    for _ = 1, 2 do
        local y, w = p, self:innerWidth()
        list = {}
        for index, row in ipairs(self.rows) do
            local name = row.kind or "row"
            local kind = kinds[name]
            local h, data = 0, nil
            if kind then
                h, data = guard(self:site("measure:" .. name), kind.measure, row, w, self)
                h = tonumber(h) or 0
            end
            data = data or {}
            data.index = index
            list[index] = { row = row, kind = kind, name = name, x = x, y = y, w = w, h = h, data = data,
                zones = kind and kind.zones and guard(self:site("zones:" .. name), kind.zones, row, x, y, w, h) or nil }
            y = y + h
        end
        self.contentHeight = y + p
        self.layout = list
        self.layoutWidth = w
    end
    self:clamp()
end

function Rows:clamp()
    self.scroll = math.max(0, math.min(self.scroll, math.max(0, self.contentHeight - self.height)))
end

-- `keep` leaves the scroll where it was (rows made again for the same view); a fresh list starts at the top.
function Rows:setRows(rows, keep)
    self.rows = rows or {}
    if not keep then self.scroll = 0 end
    self:measure()
    -- The highlight stays on the same row however the rows are made again (a view rebuilds them twice a second): found by
    -- its key; a row that is gone drops the highlight.
    if self.indexKey ~= nil then
        local found = 0
        for i, entry in ipairs(self.layout) do if keyOf(entry.row) == self.indexKey then found = i; break end end
        self.index = found
        if found == 0 then self.indexKey = nil end
    elseif self.index > #self.layout then self.index = 0 end
    if self.moved and self.index > 0 then self:showRow(self.index) end
    self.moved = nil
end

-- Lines broken to fit are broken again for a new size.
function Rows:setWidth(w)
    local changed = w ~= self.width
    ISPanelJoypad.setWidth(self, w)
    if changed and self.rows then self:measure() end
end
function Rows:setHeight(h)
    local changed = h ~= self.height
    ISPanelJoypad.setHeight(self, h)
    if changed and self.rows then self:measure() end
end

-- The first entry whose bottom is below `at` (entries are in order of their tops), by halving: a list of results may be
-- hundreds of rows, of which a dozen are on show.
local function firstBelow(list, at)
    local lo, hi = 1, #list
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        local e = list[mid]
        if e.y + e.h > at then hi = mid else lo = mid + 1 end
    end
    return lo
end

function Rows:rowAt(y)
    local at = y + self.scroll
    local i = firstBelow(self.layout, at)
    local e = self.layout[i]
    if e and at >= e.y and at < e.y + e.h then return i, e end
end

function Rows:showRow(i)
    local e = self.layout[i]
    if not e then return end
    if e.y < self.scroll then self.scroll = e.y end
    if e.y + e.h > self.scroll + self.height then self.scroll = e.y + e.h - self.height end
    self:clamp()
end

-- Pointer ------------------------------------------------------------------------------------------------------------------

-- Only react to the pointer when no other window is in front of it: the game delivers moves to the top element only.
function Rows:onMouseMove() self.pointer = true; self:updateDrag(); return true end
function Rows:onMouseMoveOutside() self.pointer = nil; self:updateDrag(); return true end

-- Whether a context menu is open for this list's player (the game keeps one per player: getPlayerContextMenu).
local playerOf
local function menuOpen(self)
    local index = playerOf(self)
    if index == nil or not getPlayerContextMenu then return false end
    local menu = getPlayerContextMenu(index)
    return menu ~= nil and menu:isAnyVisible() == true
end

function Rows:hovered()
    if not self.pointer or menuOpen(self) then return nil end
    local mx = self:getMouseX()
    if mx < 0 or mx >= self.width then return nil end
    return self:rowAt(self:getMouseY())
end

local function targetAt(self, entry)
    if not entry then return nil end
    for index, zone in ipairs(entry.zones or {}) do
        local y = zone.y - self.scroll
        if self:over(zone.x, y, zone.w, zone.h) then return zone.target, "zone" .. index end
    end
    if entry.kind and entry.kind.click or self:can(entry.row) then return entry.row, "row" end
end

local function checkHit(self, entry)
    local row = entry.row
    if row.check == nil or not row.flip then return false end
    local m = Theme.metrics()
    local x = entry.x + (row.indent or 0) * 14
    local mx = self:getMouseX()
    return mx >= x and mx < x + box(m) + m.gap
end

-- The scroll bar: a thumb at the right edge that can be dragged, and a track that jumps to where it is clicked.
function Rows:thumb()
    local span = math.max(8, self.height * self.height / self.contentHeight)
    local room = self.contentHeight - self.height
    return room > 0 and (self.scroll / room * (self.height - span)) or 0, span
end

function Rows:scrollToThumb(top)
    local _, span = self:thumb()
    local room = self.height - span
    if room <= 0 then return end
    self.scroll = Num.clamp(top / room, 0, 1) * (self.contentHeight - self.height)
    self:clamp()
end

function Rows:prerender()
    -- A click outside the list lets the keyboard go: the keys a list takes are its own only while it has the keyboard.
    local down = isMouseButtonDown and isMouseButtonDown(0) or false
    if down and not self.wasDown and Rows.focused == self and not self:isMouseOver() then Rows.focused = nil end
    self.wasDown = down
    local m = Theme.metrics()
    self:setStencilRect(0, 0, self.width, self.height)
    local hovered = self:hovered()
    self.hover = hovered
    local list = self.layout
    if #list == 0 and self.emptyText then
        local text = Theme.wrap(self.emptyText, self.width - pad() * 4)
        for index, line in ipairs(text) do
            self:drawTextCentre(line, self.width / 2, pad() * 2 + (index - 1) * m.smallH, colors.faint.r, colors.faint.g, colors.faint.b, 1, m.small)
        end
    end
    for i = firstBelow(list, self.scroll), #list do
        local e = list[i]
        local y = e.y - self.scroll
        if y >= self.height then break end
        if y + e.h > 0 and e.kind then
            local zones
            if e.zones then
                zones = {}
                for k, z in ipairs(e.zones) do zones[k] = { x = z.x, y = z.y - self.scroll, w = z.w, h = z.h, target = z.target } end
            end
            guard(self:site("draw:" .. e.name), e.kind.draw, self, e.row, e.x, y, e.w, e.h, hovered == i, e.data, zones)
        end
    end
    if self.drag and self.drag.dropAt then
        local at = self.drag.dropAt
        local e = list[at]
        local y = e and (e.y - self.scroll) or (self.contentHeight - pad() - self.scroll)
        self:drawRect(4, y - 1, self.width - 8, 2, 1, colors.accent.r, colors.accent.g, colors.accent.b)
    end
    self:clearStencilRect()
    if self.contentHeight > self.height then
        local top, span = self:thumb()
        self:drawRect(self.width - 4, top, 3, span, self.barDrag and 0.9 or 0.6, colors.dim.r, colors.dim.g, colors.dim.b)
    end
    self:updateTip(hovered)
end

-- Tooltips ----------------------------------------------------------------------------------------------------------------

function Rows:updateTip(i)
    local entry = i and self.layout[i]
    local target = entry and targetAt(self, entry) or (entry and entry.row)
    local tip = target and (target.tipRich or (target.tooltip and Text.escapeRich(target.tooltip)))
    if tip then
        if not self.tipUI then
            self.tipUI = ISToolTip:new()
            self.tipUI:initialise()
            self.tipUI:setOwner(self)
            self.tipUI:setAlwaysOnTop(true)
            self.tipUI:setVisible(false)
        end
        if not self.tipUI:getIsVisible() then
            self.tipUI:addToUIManager()
            self.tipUI:setVisible(true)
        end
        self.tipUI.description = tip
        self.tipUI:setDesiredPosition(getMouseX() + 22, getMouseY() + 22)
    else self:hideTip() end
end

function Rows:hideTip()
    if self.tipUI and self.tipUI:getIsVisible() then
        self.tipUI:setVisible(false)
        self.tipUI:removeFromUIManager()
    end
end

-- Doing what a row does -----------------------------------------------------------------------------------------------------

local function sound() if getSoundManager then getSoundManager():playUISound("UIActivateButton") end end

-- The player whose menus these are: set on the list, else the one a parent window carries.
playerOf = function(self)
    local node = self
    while node do
        if node.player ~= nil then
            if type(node.player) == "number" then return node.player end
            return Safe.call(node.player, "getPlayerNum")
        end
        node = node.parent
    end
end

-- `atPointer`: opened by a click, so it opens where the pointer is; by the keyboard or the controller it opens under the row.
function Rows:openMenu(i, atPointer)
    local entry = self.layout[i]
    local row = entry and entry.row
    if not (row and row.menu) then return false end
    local sx, sy = self:getAbsoluteX() + 40, self:getAbsoluteY() + entry.y - self.scroll + entry.h
    if atPointer then sx, sy = getMouseX(), getMouseY() end
    if type(row.menu) == "function" then
        guard(self:site("menu"), row.menu, row, sx, sy, self)
        return true
    end
    local index = playerOf(self)
    if index == nil then
        Log.module("core"):warn("rows.menuNoPlayer", { row = row.title })
        return false
    end
    local Menu = require "SecondNature/Core/UI/Menu"
    Menu.open(index, row.menu, { row = row, list = self, module = self.module }, sx, sy)
    return true
end

function Rows:activate(i)
    local entry = self.layout[i]
    local row = entry and entry.row
    if not row or not self:can(row) then return end
    sound()
    if row.run then guard(self:site("run"), row.run, row, self)
    elseif self.onRun and not row.menu then guard(self:site("run"), self.onRun, row, self)
    elseif row.check ~= nil and row.flip then guard(self:site("flip"), row.flip, row, self)
    elseif row.menu and (row.openOnActivate or not row.flip) then self:openMenu(i) end
end

function Rows:onMouseDown(x, y)
    self.barDrag = nil
    if self.contentHeight > self.height and x >= self.width - 10 then
        local top, span = self:thumb()
        if y >= top and y < top + span then self.barDrag = { offset = y - top }
        else self:scrollToThumb(y - span / 2) end
        self:setCapture(true)
        return true
    end
    self.pressed = self:rowAt(y)
    self.pressedTarget, self.pressedKey, self.pressedPart = nil, nil, nil
    self.pressY, self.drag = y, nil
    local entry = self.layout[self.pressed or 0]
    if entry then
        local target, part = targetAt(self, entry)
        self.pressedKey = keyOf(entry.row) or self.pressed -- a row with nothing to name it is its place
        if part and part:sub(1, 4) == "zone" then
            self.pressedTarget, self.pressedPart = target, part
            self.pressedLabel = target.text or target.title or target.label
        end
    end
    return true
end

function Rows:dragTo()
    local d = self.drag
    if not d then return end
    local y = self:getMouseY()
    local i, e = self:rowAt(y)
    if not i then i = (y < 0) and 1 or (#self.layout + 1)
    elseif y + self.scroll > e.y + e.h / 2 then i = i + 1 end
    d.dropAt = i
end

function Rows:updateDrag()
    if self.barDrag then
        if isMouseButtonDown and not isMouseButtonDown(0) then self.barDrag = nil; self:setCapture(false)
        else self:scrollToThumb(self:getMouseY() - self.barDrag.offset) end
        return
    end
    if self.onReorder and self.pressed and isMouseButtonDown and isMouseButtonDown(0) then
        local entry = self.layout[self.pressed]
        if entry and entry.row.movable and (self.drag or math.abs(self:getMouseY() - (self.pressY or 0)) > 6) then
            self.drag = self.drag or { from = self.pressed }
            self:dragTo()
        end
    end
end

function Rows:onMouseUp(x, y)
    if self.barDrag then self.barDrag = nil; self:setCapture(false); return true end
    local pressed, drag, key, part, label = self.pressed, self.drag, self.pressedKey, self.pressedPart, self.pressedLabel
    self.pressed, self.pressedTarget, self.pressedKey, self.pressedPart, self.drag = nil, nil, nil, nil, nil
    if drag and drag.dropAt and pressed then
        local to = drag.dropAt > pressed and drag.dropAt - 1 or drag.dropAt
        if to ~= pressed and self.onReorder then guard(self:site("reorder"), self.onReorder, self.layout[pressed].row, to) end
        return true
    end
    -- The row pressed is the row released on: the same row by identity, in whatever place the rebuild gave it. The rows are
    -- the new ones, so what runs is the current row, never another that took the pressed one's place.
    local i, entry = self:rowAt(y)
    if i and key ~= nil and (keyOf(entry.row) or i) == key then
        Rows.focused = self
        self:setIndex(i)
        local target
        if part then
            local current, now = targetAt(self, entry)
            if now == part and current and (current.text or current.title or current.label) == label then target = current else return true end
        end
        if target then
            if target.onClick and not target.disabled then sound(); guard(self:site("zone"), target.onClick, target, self) end
        elseif checkHit(self, entry) then sound(); guard(self:site("flip"), entry.row.flip, entry.row, self)
        else self:activate(i) end
    end
    return true
end

function Rows:onMouseUpOutside(x, y)
    if self.barDrag then self.barDrag = nil; self:setCapture(false) end
    if self.drag then return self:onMouseUp(x, y) end
    self.pressed, self.pressedTarget, self.pressedKey, self.pressedPart = nil, nil, nil, nil
    return true
end

function Rows:onRightMouseDown() return true end
function Rows:onRightMouseUp(x, y)
    local i = self:rowAt(y)
    if i then
        Rows.focused = self
        self:setIndex(i)
        self:openMenu(i, true)
        return true
    end
    -- Nothing under the pointer: the window the list is in may have a menu of its own (a window's right-click menu).
    local node = self.parent
    while node do
        if node.onRightClick then return node:onRightClick(x, y) end
        node = node.parent
    end
    return false
end

function Rows:onMouseWheel(delta)
    if self.contentHeight <= self.height then return false end
    self.scroll = self.scroll + delta * Theme.metrics().row
    self:clamp()
    return true
end

-- The keyboard ----------------------------------------------------------------------------------------------------------------

-- Moves the highlight to the next row that can be chosen.
function Rows:step(delta)
    local i = self.index
    while true do
        i = i + delta
        local e = self.layout[i]
        if not e then return false end
        if self:can(e.row) then break end
    end
    self:setIndex(i)
    self:showRow(i)
    return true
end

function Rows:moveRow(delta)
    local entry = self.layout[self.index]
    if not (self.onReorder and entry and entry.row.movable) then return true end
    local j, to = self.index + delta, nil
    while self.layout[j] do
        if self.layout[j].row.movable then to = j; break end
        j = j + delta
    end
    if not to then return true end
    -- The rows are made again (now or later): the highlight follows the row.
    self.indexKey = keyOf(entry.row)
    self.index, self.moved = to, true
    guard(self:site("reorder"), self.onReorder, entry.row, to)
    self:showRow(self.index)
    return true
end

-- The list with the keyboard handles the key: true when it was the list's, false when it is left to the window and the game.
function Rows.onKey(key)
    local list = Rows.focused
    if not list then return false end
    if not list:isReallyVisible() then Rows.focused = nil; return false end
    local up, down = key == Keyboard.KEY_UP, key == Keyboard.KEY_DOWN
    if (up or down) and isCtrlKeyDown() then return list:moveRow(up and -1 or 1) end
    if up or down then list:step(up and -1 or 1); return true end
    if key == Keyboard.KEY_RETURN or key == Keyboard.KEY_NUMPADENTER then
        if list.index > 0 then list:activate(list.index) end
        return true
    end
    if key == Keyboard.KEY_APPS or (key == Keyboard.KEY_F10 and isShiftKeyDown()) then
        if list.index > 0 then list:openMenu(list.index) end
        return true
    end
    if key == Keyboard.KEY_ESCAPE then Rows.focused = nil; return true end
    return false
end

-- Whether the list with the keyboard takes this key (so the window and the game do not).
function Rows.takes(key)
    local list = Rows.focused
    if not (list and list:isReallyVisible()) then return false end
    return key == Keyboard.KEY_UP or key == Keyboard.KEY_DOWN or key == Keyboard.KEY_RETURN or key == Keyboard.KEY_NUMPADENTER
        or key == Keyboard.KEY_APPS or (key == Keyboard.KEY_F10 and isShiftKeyDown()) or key == Keyboard.KEY_ESCAPE
end

-- Gives this list the keyboard (a window does when it opens with a list in front).
function Rows:focus()
    Rows.focused = self
    if self.index == 0 then self:step(1) end
end

-- The controller ---------------------------------------------------------------------------------------------------------------

function Rows:onJoypadDirUp() self:step(-1) end
function Rows:onJoypadDirDown() self:step(1) end
function Rows:onJoypadDown(button, joypadData)
    local entry = self.layout[self.index]
    if button == Joypad.AButton then
        if self.index > 0 then self:activate(self.index) end
    elseif button == Joypad.XButton then
        if entry and entry.row.check ~= nil and entry.row.flip then guard(self:site("flip"), entry.row.flip, entry.row, self)
        elseif self.index > 0 then self:openMenu(self.index) end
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

return Rows
