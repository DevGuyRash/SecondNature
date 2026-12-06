-- The row kinds only Autopilot's window draws, added to the core's one scrolling list (Core/UI/Kit/Rows) with `Rows.kind`.
-- The core ships gap, head, text, fact, bar, buttons and row; these are Autopilot's own: a running job's title, a job to
-- start, columns of figures, moodle chips, a setting, a log entry, a card's head, a headline figure, a scale with zones
-- (meter), something coming up (event) and a body part with its buttons (wound).
--
-- What a row does follows the core list: `run(row, list)` for a click, Return or A; `tipRich` for its hover (rich text);
-- a button or chip is a zone target with `onClick(target, list)` and `tipRich`. `chevron` draws the ">" of a row that opens
-- a menu. Fonts follow the core Theme's text size (small, medium, large).
local Rows = require "SecondNature/Core/UI/Kit/Rows"
local Theme = require "SecondNature/Core/UI/Theme"
local Num = require "SecondNature/Core/Lang/Num"

local RowKinds = {}
local colors = Theme.colors

local function line(font) return Theme.line(font) end
local function fonts() return Theme.metrics() end
local function pad() return math.floor(line() * 0.55) end

-- A right-hand value that is either text or spans, and its width.
local function rightWidth(row)
    if row.rightSpans then return Theme.spansWidth(row.rightSpans) end
    return row.right and Theme.width(row.right) or 0
end

-- Hovered, or highlighted by the keyboard or the controller.
local function lit(list, hovered, data) return hovered or (data and data.index == list.index) end

local kinds = {}

kinds.title = {
    measure = function(row, w)
        local l = line()
        row.lines = row.sub and Theme.wrap(row.sub, w - l * 2.6 - (row.right and Theme.width(row.right) + 8 or 0)) or {}
        return math.max(l * 2.2, line(fonts().medium) + 2 + #row.lines * l)
    end,
    draw = function(self, row, x, y, w, h)
        local m = fonts()
        local l, medium = line(), line(m.medium)
        local size = math.floor(l * 2.1)
        self:rect(x, y, 3, h, row.color)
        if row.icon then self:drawTextureScaledAspect(row.icon, x + 9, y + math.floor((h - size) / 2), size, size, 1, 1, 1, 1) end
        local tx = x + 9 + size + 8
        local room = w - (tx - x) - (row.right and Theme.width(row.right) + 8 or 0)
        self:text(Theme.fit(row.text, room, m.medium), tx, y, colors.text, m.medium)
        if row.right then self:textRight(row.right, x + w, y + math.floor((medium - l) / 2), colors.faint) end
        for index, value in ipairs(row.lines) do self:text(value, tx, y + medium + 2 + (index - 1) * l, row.tone or colors.dim) end
    end,
}

kinds.job = {
    click = true,
    measure = function(row, w)
        local l = line()
        local room = w - l * 2.6 - 24
        row.lines = row.subSpans and Theme.wrapSpans(row.subSpans, room) or Theme.wrap(row.sub or "", room)
        return line(fonts().medium) + math.max(1, #row.lines) * l + pad() + (row.fraction and 6 or 0)
    end,
    draw = function(self, row, x, y, w, h, hovered, data)
        local m = fonts()
        local l, medium = line(), line(m.medium)
        local live = not row.disabled
        local on = lit(self, hovered, data) and live
        self:rect(x, y, w, h - 4, on and colors.hover or colors.raised)
        self:rect(x, y, 3, h - 4, row.color, live and 1 or 0.35)
        local size = math.floor(l * 1.9)
        if row.icon then
            self:drawTextureScaledAspect(row.icon, x + 10, y + math.floor((h - 4 - size) / 2), size, size, live and 1 or 0.35, 1, 1, 1)
        end
        local tx, top = x + 10 + size + 9, y + math.floor(pad() / 2) - 1
        self:text(row.title, tx, top, live and colors.text or colors.dim, m.medium)
        for index, value in ipairs(row.lines) do
            if row.subSpans then self:spanLine(value, tx, top + medium + (index - 1) * l, row.tone or colors.dim)
            else self:text(value, tx, top + medium + (index - 1) * l, row.tone or colors.dim) end
        end
        if row.chevron then self:textRight(">", x + w - 8, top + math.floor((medium - l) / 2), live and colors.dim or colors.faint)
        elseif on then self:textRight("Start", x + w - 8, top + math.floor((medium - l) / 2), row.color) end
        if row.fraction then
            local by = y + h - 11
            self:rect(tx, by, w - (tx - x) - 8, 3, colors.line)
            self:rect(tx, by, (w - (tx - x) - 8) * Num.clamp(row.fraction, 0, 1), 3, row.color)
        end
    end,
}

kinds.columns = {
    measure = function() return line() + 5 end,
    draw = function(self, row, x, y, w)
        self:text(row.label, x, y, row.color or colors.text)
        for index, cell in ipairs(row.cells) do
            self:textRight(cell.text, x + w * (0.72 + 0.28 * (index - 1)), y, cell.color or colors.dim)
        end
    end,
}

-- Each chip is its own hover target: its tip says what the moodle is.
kinds.chips = {
    zones = function(row, x, y)
        local l, zones = line(), {}
        for _, chip in ipairs(row.chips) do
            if chip.tipRich then
                zones[#zones + 1] = {x = x + chip.x, y = y + chip.row * (l + 10), w = chip.width, h = l + 6, target = chip}
            end
        end
        return zones
    end,
    measure = function(row, w)
        local l, x, count = line(), 0, 1
        for _, chip in ipairs(row.chips) do
            chip.width = Theme.width(chip.text) + (chip.icon and l + 14 or 12)
            if x > 0 and x + chip.width > w then x, count = 0, count + 1 end
            chip.x, chip.row = x, count - 1
            x = x + chip.width + 6
        end
        return count * (l + 10)
    end,
    draw = function(self, row, x, y)
        local l = line()
        for _, chip in ipairs(row.chips) do
            local cx, cy = x + chip.x, y + chip.row * (l + 10)
            self:rect(cx, cy, chip.width, l + 6, colors.raised)
            self:rect(cx, cy + l + 5, chip.width, 1, chip.color, 0.8)
            local tx = cx + 6
            if chip.icon then
                self:drawTextureScaledAspect(chip.icon, cx + 4, cy + 2, l + 2, l + 2, 1, 1, 1, 1)
                tx = cx + l + 10
            end
            self:text(chip.text, tx, cy + 3, colors.text)
        end
    end,
}

-- A setting: the label explains, the right side shows the current value.
kinds.setting = {
    click = true,
    measure = function() return line() + 8 end,
    draw = function(self, row, x, y, w, h, hovered, data)
        if lit(self, hovered, data) and not row.disabled then self:rect(x - 4, y, w + 8, h - 2, colors.hover) end
        local l = line()
        local right = row.value or ""
        if row.toggle ~= nil then
            local box = l - 2
            self:drawRectBorder(x + w - box, y + 4, box, box, 1, colors.border.r, colors.border.g, colors.border.b)
            if row.toggle then self:rect(x + w - box + 3, y + 7, box - 6, box - 6, row.color or colors.good) end
        else
            self:textRight(Theme.fit(right, w * 0.55) .. (row.chevron and "  >" or ""), x + w, y + 3, row.valueColor or colors.accent)
        end
        local shift = 0
        if row.icon then
            self:drawTextureScaledAspect(row.icon, x, y + 3, l, l, 1, 1, 1, 1)
            shift = l + 6
        end
        self:text(Theme.fit(row.label, w * (row.toggle ~= nil and 0.9 or 0.45) - shift), x + shift, y + 3, row.disabled and colors.faint or colors.text)
    end,
}

kinds.entry = {
    measure = function(row, w)
        row.clockWidth = Theme.width(row.clock or "") + 10 + (row.stripe and 6 or 0)
        row.lines = Theme.wrap(row.text, w - row.clockWidth)
        row.details = row.detail and Theme.wrap(row.detail, w - row.clockWidth) or {}
        return (#row.lines + #row.details) * line() + 5
    end,
    draw = function(self, row, x, y)
        local l = line()
        -- A stripe in the level's colour beside the time: the level reads at a glance, without the text colour alone.
        if row.stripe then
            self:rect(x, y + 2, 3, (#row.lines + #row.details) * l - 2, row.stripe, row.quiet and 0.45 or 0.9)
            x = x + 6
        end
        self:text(row.clock or "", x, y, colors.faint)
        local textX = x + row.clockWidth - (row.stripe and 6 or 0)
        for index, value in ipairs(row.lines) do self:text(value, textX, y + (index - 1) * l, row.color or colors.text) end
        for index, value in ipairs(row.details) do
            self:text(value, textX, y + (#row.lines + index - 1) * l, row.quiet and colors.faint or colors.dim)
        end
    end,
}

-- A card's head: title, a short status in its colour, and a sign. A click folds the card away or opens it.
kinds.card = {
    click = true,
    measure = function() return line() + pad() + 4 end,
    draw = function(self, row, x, y, w, h, hovered, data)
        local m = fonts()
        local l = line()
        local on = lit(self, hovered, data)
        if on then self:rect(x - 4, y, w + 8, h - 2, colors.hover) end
        local accent = row.color or colors.dim
        self:rect(x, y + 3, 3, l, accent)
        self:text(row.collapsed and "+" or "-", x + w - Theme.width("+"), y + 3, on and colors.text or colors.dim)
        local room = w - 12 - Theme.width("+") - 8
        if row.pill then
            local text = Theme.fit(row.pill.text, math.floor(room * 0.55))
            local pw = Theme.width(text) + 10
            local pc = row.pill.color or colors.dim
            local px = x + w - Theme.width("+") - 10 - pw
            self:drawRect(px, y + 2, pw, l + 2, 0.18, pc.r, pc.g, pc.b)
            self:text(text, px + 5, y + 3, pc)
            room = px - x - 20
        end
        self:text(Theme.fit(row.title, room, m.medium), x + 10, y + 3 - math.floor((line(m.medium) - l) / 2), colors.text, m.medium)
        self:rect(x, y + h - 3, w, 1, colors.line)
    end,
}

-- A big figure, a word about it in colour, and what it means in a sentence.
kinds.headline = {
    measure = function(row, w)
        row.lines = row.subSpans and Theme.wrapSpans(row.subSpans, w) or row.sub and Theme.wrap(row.sub, w) or {}
        return line(fonts().large) + #row.lines * line() + 4
    end,
    draw = function(self, row, x, y, w)
        local m = fonts()
        local big, l = line(m.large), line()
        self:text(row.big, x, y, colors.text, m.large)
        local bx = x + Theme.width(row.big, m.large) + 10
        local base = y + big - l - 2
        if row.word then self:text(Theme.fit(row.word, x + w - bx - (row.right and Theme.width(row.right) + 10 or 0)), bx, base, row.wordColor or colors.dim) end
        if row.right then self:textRight(row.right, x + w, base, row.rightColor or colors.dim) end
        for index, value in ipairs(row.lines) do
            local ly = y + big + 2 + (index - 1) * l
            if row.subSpans then self:spanLine(value, x, ly, row.subColor or colors.dim)
            else self:text(value, x, ly, row.subColor or colors.dim) end
        end
    end,
}

-- One value on a scale: the scale's zones shaded and named inside the bar, the game's lines numbered under it, and the
-- value as a solid marker. A hollow "ghost" marks where the value would be after something (the food being hovered), and
-- trend (1 or -1) puts an arrow on the marker for the way the value is moving. The legend ties each marker to its number.
-- zones: {from, to, color, label, alpha, quiet}; marks: {value, text}; legend: {{ghost = bool, spans = {...}}, ...}.
-- compact: the label left of the bar and the value right of it, for a stack of related scales. A quiet zone does not
-- apply right now: it stays dim even with the value in it.
local function scaleX(row, x, w, value)
    local span = row.high - row.low
    return x + math.floor(w * Num.clamp((value - row.low) / span, 0, 1) + 0.5)
end

local swatchWidth, markGap = 7, 6

local function legendWidth(row)
    local total = 0
    for index, item in ipairs(row.legend or {}) do
        total = total + (index > 1 and 10 or 0) + swatchWidth + 4 + Theme.spansWidth(item.spans)
    end
    return total
end

local function barHeight() return line() + 2 end

-- Where the bar sits in the row; measure and draw share it.
local function geometry(row, x, w)
    if row.compact then
        local lw, vw = row.labelWidth or Theme.width(row.label or ""), row.valueWidth or rightWidth(row)
        return x + lw + 8, w - lw - vw - 16, lw
    end
    return x, w
end

-- Numbers at the game's lines, each centred on its line and kept inside the bar. One that would touch its neighbour drops
-- to the next line down, so every line keeps its number. Returns the placed numbers and how many lines they use.
local function layoutMarks(row, bx, bw)
    local marks = {}
    for _, mark in ipairs(row.marks or {}) do marks[#marks + 1] = mark end
    table.sort(marks, function(a, b) return a.value < b.value end)
    local ends, placed = {}, {}
    for _, mark in ipairs(marks) do
        local tw = Theme.width(mark.text)
        local tx = math.max(bx, math.min(bx + bw - tw, scaleX(row, bx, bw, mark.value) - math.floor(tw / 2)))
        local lane = 1
        while ends[lane] and tx < ends[lane] + markGap do lane = lane + 1 end
        placed[#placed + 1] = {text = mark.text, x = tx, lane = lane, color = mark.color}
        ends[lane] = tx + tw
    end
    return placed, #ends
end

-- Measured with the row and drawn every frame: placed once per position.
local function placeMarks(row, bx, bw)
    local key = bx .. ":" .. bw .. ":" .. line()
    if row.placedMarks and row.placedMarks.key == key then return row.placedMarks.placed, row.placedMarks.lanes end
    local placed, lanes = layoutMarks(row, bx, bw)
    row.placedMarks = {key = key, placed = placed, lanes = lanes}
    return placed, lanes
end

-- The value marker: a coloured bar in a dark outline, taller than the scale.
local function marker(self, mx, top, height, c)
    self:drawRect(mx - 2, top, 5, height, 1, 0, 0, 0)
    self:drawRect(mx - 1, top + 1, 3, height - 2, 1, c.r, c.g, c.b)
end

-- A small solid triangle beside the marker, pointing the way the value moves.
local arrowGap, arrowLength = 4, 4
local function arrow(self, mx, middle, dir, c)
    for i = 0, arrowLength do
        local x = mx + dir * (arrowGap + arrowLength + 1 - i)
        self:drawRect(x, middle - i - 1, 1, 2 * i + 3, 0.9, 0, 0, 0)
    end
    for i = 0, arrowLength - 1 do
        local x = mx + dir * (arrowGap + arrowLength - i)
        self:drawRect(x, middle - i, 1, 2 * i + 1, 1, c.r, c.g, c.b)
    end
end

local function ghost(self, gx, top, height)
    self:drawRect(gx - 3, top, 7, height, 0.55, 0, 0, 0)
    self:drawRectBorder(gx - 3, top, 7, height, 0.95, colors.text.r, colors.text.g, colors.text.b)
end

-- A zone's name, centred, or moved to one side of its zone when a marker would cover it; left out when it does not fit or
-- no spot is clear (the card writes the effect that applies by the value, so nothing is lost).
local function zoneLabelX(label, zx, zr, avoid)
    local tw = Theme.width(label)
    if tw + 8 > zr - zx then return nil end
    local function clear(tx)
        for _, ax in ipairs(avoid) do if ax + 4 >= tx and ax - 4 <= tx + tw then return false end end
        return true
    end
    local centred = zx + math.floor((zr - zx - tw) / 2)
    for _, tx in ipairs({centred, zx + 4, zr - 4 - tw}) do if clear(tx) then return tx end end
end

kinds.meter = {
    measure = function(row, w)
        local l = line()
        local bx, bw = geometry(row, 0, w or 0)
        local _, lanes = placeMarks(row, bx, bw)
        return (row.compact and 0 or l + 3) + barHeight() + (lanes > 0 and lanes * l + 1 or 0) + 6
    end,
    draw = function(self, row, x, y, w)
        local l, bh = line(), barHeight()
        local bx, bw, lw = geometry(row, x, w)
        local by = row.compact and y or y + l + 3
        if row.compact then
            local ty = by + math.floor((bh - l) / 2)
            self:text(Theme.fit(row.label or "", lw), x, ty, row.labelColor or colors.dim)
            if row.rightSpans then self:spansRight(row.rightSpans, x + w, ty, row.rightColor or colors.text)
            elseif row.right then self:textRight(row.right, x + w, ty, row.rightColor or colors.text) end
        else
            local legend = row.legend and legendWidth(row) or rightWidth(row)
            local room = w - (legend > 0 and legend + 10 or 0)
            self:text(Theme.fit(row.label or "", room), x, y, row.labelColor or colors.text)
            if not row.legend then
                if row.rightSpans then self:spansRight(row.rightSpans, x + w, y, row.rightColor or colors.dim)
                elseif row.right then self:textRight(row.right, x + w, y, row.rightColor or colors.dim) end
            end
            local lx = x + w - legend
            for index, item in ipairs(row.legend or {}) do
                if index > 1 then lx = lx + 10 end
                if item.ghost then ghost(self, lx + 3, y + 3, l - 5)
                else marker(self, lx + 3, y + 2, l - 3, row.color or colors.text) end
                lx = lx + swatchWidth + 4
                local sw = Theme.spansWidth(item.spans)
                self:spansRight(item.spans, lx + sw, y, colors.dim)
                lx = lx + sw
            end
        end
        local vx = scaleX(row, bx, bw, row.value)
        local gx = row.ghost and scaleX(row, bx, bw, row.ghost)
        local trend = (row.trend == 1 or row.trend == -1) and row.trend or nil
        -- Zone names keep clear of the arrow as of the markers.
        local avoid = {vx, gx or vx, trend and vx + trend * (arrowGap + arrowLength) or vx}
        self:rect(bx, by, bw, bh, colors.line)
        local zoneText = by + math.floor((bh - l) / 2)
        for _, zone in ipairs(row.zones or {}) do
            local zx, zr = scaleX(row, bx, bw, zone.from), scaleX(row, bx, bw, zone.to)
            if zr > zx then
                local alpha = (zone.alpha or 0.32) * (zone.quiet and 0.45 or 1)
                self:drawRect(zx, by, zr - zx, bh, alpha, zone.color.r, zone.color.g, zone.color.b)
                -- The zone holding the value reads brightest, unless it does not apply now.
                local tx = zone.label and zoneLabelX(zone.label, zx, zr, avoid)
                if tx then
                    local inside = not zone.quiet and row.value >= zone.from and row.value <= zone.to
                    self:text(zone.label, tx, zoneText, inside and colors.text or zone.quiet and colors.faint or colors.dim)
                end
            end
        end
        for _, mark in ipairs(row.marks or {}) do
            self:drawRect(scaleX(row, bx, bw, mark.value), by, 1, bh, 0.8, colors.text.r, colors.text.g, colors.text.b)
        end
        if gx then
            local lo, hi = math.min(gx, vx), math.max(gx, vx)
            -- Along the bottom edge, clear of the zone names.
            if hi > lo then self:drawRect(lo, by + bh - 2, hi - lo, 2, 0.7, colors.text.r, colors.text.g, colors.text.b) end
            ghost(self, gx, by - 2, bh + 4)
        end
        marker(self, vx, by - 3, bh + 6, row.color or colors.text)
        if trend then arrow(self, vx, by + math.floor(bh / 2), trend, row.color or colors.text) end
        for _, mark in ipairs((placeMarks(row, bx, bw))) do
            self:text(mark.text, mark.x, by + bh + 2 + (mark.lane - 1) * l, mark.color or colors.faint)
        end
    end,
}

-- Something that will happen: a coloured mark, what, and when.
kinds.event = {
    measure = function(row, w)
        row.whenWidth = rightWidth(row) > 0 and rightWidth(row) + 10 or 0
        row.lines = Theme.wrap(row.text, w - 14 - row.whenWidth)
        return math.max(1, #row.lines) * line() + 3
    end,
    draw = function(self, row, x, y, w)
        local l, c = line(), row.color or colors.dim
        self:rect(x + 1, y + math.floor(l / 2) - 3, 6, 6, c)
        for index, value in ipairs(row.lines) do self:text(value, x + 14, y + (index - 1) * l, row.textColor or colors.text) end
        if row.rightSpans then self:spansRight(row.rightSpans, x + w, y, row.rightColor or colors.dim)
        elseif row.right then self:textRight(row.right, x + w, y, row.rightColor or colors.dim) end
    end,
}

-- A body part: its name, each condition in its own colour, a line on what comes next, and buttons at the right (Treat,
-- Dressing).
local function buttonLabel(button) return button.text .. (button.menu and "  >" or "") end

kinds.wound = {
    measure = function(row, w)
        local l = line()
        local buttons = 0
        for _, button in ipairs(row.buttons or {}) do buttons = buttons + Theme.width(buttonLabel(button)) + 16 + 6 end
        row.buttonWidth = buttons
        local room = w - 10
        -- The tags flow like words on the lines under the name.
        local tx, count = 0, 1
        for _, tag in ipairs(row.tags or {}) do
            local tw = Theme.width(tag.text) + 12
            if tx > 0 and tx + tw > room then tx, count = 0, count + 1 end
            tag.x, tag.row = tx, count
            tx = tx + tw
        end
        row.tagRows = #(row.tags or {}) > 0 and count or 0
        row.lines = row.subSpans and Theme.wrapSpans(row.subSpans, room) or row.sub and Theme.wrap(row.sub, room) or {}
        -- A title in coloured spans wraps beside the buttons instead of being cut.
        row.titleLines = row.titleSpans and Theme.wrapSpans(row.titleSpans, room - (row.buttonWidth or 0)) or nil
        local titleHeight = row.titleLines and math.max(1, #row.titleLines) * l or l
        return titleHeight + 2 + row.tagRows * l + #row.lines * l + pad()
    end,
    zones = function(row, x, y, w)
        local zones, bx = {}, x + w
        local l = line()
        for index = #(row.buttons or {}), 1, -1 do
            local button = row.buttons[index]
            local bw = Theme.width(buttonLabel(button)) + 16
            bx = bx - bw
            zones[#zones + 1] = {x = bx, y = y, w = bw, h = l + 4, target = button}
            bx = bx - 6
        end
        return zones
    end,
    draw = function(self, row, x, y, w, h, hovered, data, zones)
        local l = line()
        if hovered then self:rect(x - 4, y - 1, w + 8, h - 2, colors.raised) end
        self:rect(x, y, 3, h - pad() + 2, row.color or colors.dim)
        local tx = x + 10
        local extra = 0
        if row.titleLines then
            for index, words in ipairs(row.titleLines) do self:spanLine(words, tx, y + 1 + (index - 1) * l, colors.text) end
            extra = math.max(0, #row.titleLines - 1) * l
        else
            self:text(Theme.fit(row.title, w - 10 - (row.buttonWidth or 0)), tx, y + 1, colors.text)
        end
        for _, tag in ipairs(row.tags or {}) do
            self:text(tag.text, tx + tag.x, y + 3 + extra + tag.row * l, tag.color or colors.dim)
        end
        local sy = y + 2 + l + extra + row.tagRows * l
        for index, value in ipairs(row.lines) do
            if row.subSpans then self:spanLine(value, tx, sy + (index - 1) * l, row.subColor or colors.dim)
            else self:text(value, tx, sy + (index - 1) * l, row.subColor or colors.dim) end
        end
        for _, zone in ipairs(zones or {}) do
            local button = zone.target
            -- A quiet button shows only while the row is under the pointer.
            if hovered or not button.hoverOnly then
                local over = hovered and self:over(zone.x, zone.y, zone.w, zone.h)
                local live = not button.disabled
                local c = button.color or colors.accent
                self:rect(zone.x, zone.y, zone.w, zone.h, over and live and colors.hover or colors.raised)
                self:drawRectBorder(zone.x, zone.y, zone.w, zone.h, live and 0.8 or 0.25, c.r, c.g, c.b)
                local label = buttonLabel(button)
                self:text(label, zone.x + math.floor((zone.w - Theme.width(label)) / 2), zone.y + 2, live and colors.text or colors.faint)
            end
        end
    end,
}

RowKinds.kinds = kinds

-- Adds Autopilot's kinds to the core list (again after a reload of the core's Rows; the same tables each time).
function RowKinds.install()
    for name, kind in pairs(kinds) do
        if Rows.kinds[name] ~= kind then Rows.kind(name, kind) end
    end
end

return RowKinds
