-- A row of small labels that wrap onto more lines: the filters in use, and filters the current results suggest. Clicking one
-- runs it. Drawn by the panel itself (no child widget to keep in sync: the strip is made again as often as its view is), in
-- the core's palette and fonts; the core's Kit has no widget of this kind, so it is the module's own.
--   { text, count?, active? (a condition in use: its menu on click), strong? (stands out), run }
-- `Chips:new(x, y, width)`, `chips:setChips(list)` (lays out and sets the height: 0 for none), `chips.all` (the list on show).
require "ISUI/ISPanel"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"

local Chips = ISPanel:derive("SecondNatureMapChips")
local LINES = 3 -- at most three lines: suggestions that do not fit are left out, filters in use never

function Chips:new(x, y, width)
    local o = ISPanel.new(self, x, y, width, 0)
    o:noBackground()
    o.chips, o.boxes = {}, {}
    return o
end

function Chips:chipText(chip)
    -- A condition in use opens its menu: "..." says so.
    local text = chip.active and (chip.text .. " ...") or chip.text
    if chip.count then text = text .. "  " .. tostring(chip.count) end
    return text
end

-- Works out where each chip goes and how tall the strip is. Conditions in use and + Filter (strong) are always shown;
-- suggestions may not be.
function Chips:setChips(chips)
    local m = Theme.metrics()
    local pad, gap = math.floor(m.pad * 0.75), math.max(4, m.gap)
    self.all = chips
    self.themeSeen = Theme.version
    self.chips, self.boxes = {}, {}
    local x, y, h, line = pad, 2, m.smallH + 4, 1
    for _, chip in ipairs(chips) do
        local w = Theme.width(self:chipText(chip), m.small) + pad * 2
        if x + w > self.width - pad and x > pad then
            if line >= LINES and not chip.active and not chip.strong then break end
            x, y, line = pad, y + h + gap, line + 1
        end
        local i = #self.chips + 1
        self.chips[i] = chip
        self.boxes[i] = { x = x, y = y, w = w, h = h }
        x = x + w + gap
    end
    self:setHeight(#chips > 0 and (y + h + 4) or 0)
end

function Chips:setWidth(w)
    local changed = w ~= self.width
    ISPanel.setWidth(self, w)
    if changed and self.all then self:setChips(self.all) end
end

function Chips:at(x, y)
    for i, b in ipairs(self.boxes) do
        if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then return i end
    end
    return nil
end

function Chips:onMouseDown() return true end
function Chips:onMouseUp(x, y)
    local i = self:at(x, y)
    local chip = i and self.chips[i]
    if chip and chip.run then Log.guard("map.chips:run", chip.run, chip) end
    return true
end

function Chips:paint()
    local m = Theme.metrics()
    local colors = Theme.colors
    local pad = math.floor(m.pad * 0.75)
    -- What was laid out with the font it had is laid out again when the text size changes.
    if self.themeSeen ~= Theme.version and self.all then self:setChips(self.all) end
    local hover = self:isMouseOver() and self:at(self:getMouseX(), self:getMouseY())
    for i, chip in ipairs(self.chips) do
        local b = self.boxes[i]
        local lit = chip.active or chip.strong
        local line = lit and colors.accent or colors.border
        local text = lit and colors.accent or colors.text
        local fill = i == hover and colors.hover or colors.raised
        self:drawRect(b.x, b.y, b.w, b.h, fill.a, 1, 1, 1)
        self:drawRectBorder(b.x, b.y, b.w, b.h, 0.8, line.r, line.g, line.b)
        self:drawText(self:chipText(chip), b.x + pad, b.y + 2, text.r, text.g, text.b, 1, m.small)
    end
end

function Chips:prerender()
    Log.guardSteady("map.chips:draw", self.paint, self)
end

return Chips
