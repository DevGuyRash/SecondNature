-- A row of small labels that wrap onto more lines: the filters in use, and filters
-- the current results suggest. Clicking one runs it.
--   { text, count?, active? (a condition in use: its menu on click), strong? (stands out), run }
require "ISUI/ISPanel"
local Theme = require "KnoxAtlas/ui/Theme"
local Log = require "KnoxAtlas/Log"

local Chips = ISPanel:derive("KnoxAtlasChips")
local GAP, PAD = 4, 6

function Chips:new(x, y, w)
    local o = ISPanel.new(self, x, y, w, 0)
    o:noBackground()
    o.chips, o.boxes = {}, {}
    return o
end

function Chips:chipText(chip)
    -- A condition in use opens its menu: "..." says so (it used to be an x, to remove).
    local text = chip.active and (chip.text .. " ...") or chip.text
    if chip.count then text = text .. "  " .. tostring(chip.count) end
    return text
end

-- Works out where each chip goes and how tall the strip is.
-- At most three lines; suggestions that do not fit are left out, filters in use never.
local LINES = 3
function Chips:setChips(chips)
    self.all = chips
    self.chips, self.boxes = {}, {}
    local x, y, h, line = PAD, 2, Theme.smallH + 4, 1
    for _, chip in ipairs(chips) do
        local w = Theme.width(self:chipText(chip)) + PAD * 2
        if x + w > self.width - PAD and x > PAD then
            -- Conditions in use and + Filter (strong) are always shown; suggestions may not be.
            if line >= LINES and not chip.active and not chip.strong then break end
            x, y, line = PAD, y + h + GAP, line + 1
        end
        local i = #self.chips + 1
        self.chips[i] = chip
        self.boxes[i] = { x = x, y = y, w = w, h = h }
        x = x + w + GAP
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
    if chip and chip.run then Log.guard("chips:run", chip.run, chip) end
    return true
end

function Chips:prerender()
    local hover = self:isMouseOver() and self:at(self:getMouseX(), self:getMouseY())
    for i, chip in ipairs(self.chips) do
        local b = self.boxes[i]
        local lit = chip.active or chip.strong
        local c = lit and Theme.accent or Theme.dim
        self:drawRect(b.x, b.y, b.w, b.h, i == hover and 0.5 or 0.3, 0.3, 0.3, 0.32)
        self:drawRectBorder(b.x, b.y, b.w, b.h, 0.8, c[1], c[2], c[3])
        self:drawText(self:chipText(chip), b.x + PAD, b.y + 2, lit and c[1] or Theme.text[1], lit and c[2] or Theme.text[2], lit and c[3] or Theme.text[3], 1, Theme.small)
    end
end

Chips.prerender = Log.guarded("chips:draw", Chips.prerender)

return Chips
