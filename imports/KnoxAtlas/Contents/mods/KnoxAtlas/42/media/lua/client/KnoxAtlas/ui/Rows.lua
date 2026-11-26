-- A scrolling list used for search results, places, contents and stops. Rows:
--   { title, sub?, right?, icon? | script?, color?, header?, run?, menu?, stop?,
--     tick? = { on = function, flip = function } for a tick box in front }
-- Mouse, wheel, keyboard (through the owner) and controller all work; `reorder`
-- turns on dragging.
require "ISUI/ISPanelJoypad"
local Theme = require "KnoxAtlas/ui/Theme"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"

local Rows = ISPanelJoypad:derive("KnoxAtlasRows")
local TICK = 18

function Rows:new(x, y, w, h)
    local o = ISPanelJoypad.new(self, x, y, w, h)
    o:noBackground()
    o.rows, o.scroll, o.hover, o.index = {}, 0, nil, 0
    return o
end

function Rows:rowHeight(row) return row.header and (Theme.smallH + 10) or (row.sub and Theme.row or Theme.smallH + 12) end

function Rows:setRows(rows, keep)
    self.rows = rows
    self.total = 0
    for _, row in ipairs(rows) do
        row.top = self.total
        row.height = self:rowHeight(row)
        self.total = self.total + row.height
    end
    if not keep then self.scroll, self.index = 0, 0 end
    self:clamp()
end

function Rows:clamp() self.scroll = Util.clamp(self.scroll, 0, math.max(0, (self.total or 0) - self.height)) end

function Rows:rowAt(y)
    local at = y + self.scroll
    for i, row in ipairs(self.rows) do
        if at >= row.top and at < row.top + row.height then return i, row end
    end
    return nil
end

function Rows:prerender()
    local mx, my = self:getMouseX(), self:getMouseY()
    self.hover = nil
    if self:isMouseOver() and mx >= 0 and mx < self.width then self.hover = self:rowAt(my) end
    self:setStencilRect(0, 0, self.width, self.height)
    for i, row in ipairs(self.rows) do
        local y = row.top - self.scroll
        if y + row.height > 0 and y < self.height then self:drawRow(i, row, y) end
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
        self:drawText(row.title, Theme.pad, y + 6, Theme.accent[1], Theme.accent[2], Theme.accent[3], 1, UIFont.Small)
        return
    end
    local active = (i == self.hover and not ISContextMenu.instance) or i == self.index or (i == self.hover)
    if active and (row.run or row.menu) then self:drawRect(0, y, self.width, row.height, 0.35, 0.45, 0.5, 0.55) end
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
        self:drawTextCentre(row.number, x + 8, y + (row.height - Theme.smallH) / 2, 1, 1, 1, 1, UIFont.Small)
        x = x + 24
    end
    local right = self.width - Theme.pad - 4
    if row.right then
        self:drawTextRight(row.right, right, y + (row.sub and 4 or (row.height - Theme.smallH) / 2), Theme.dim[1], Theme.dim[2], Theme.dim[3], 1, UIFont.Small)
        right = right - Theme.width(row.right) - 8
    end
    local c = row.color or Theme.text
    local fade = row.faded and 0.5 or 1
    if row.sub then
        self:drawText(Theme.fit(row.title, right - x), x, y + 4, c[1], c[2], c[3], fade, UIFont.Small)
        local subRight = self.width - Theme.pad - 4
        self:drawText(Theme.fit(row.sub, subRight - x), x, y + 4 + Theme.smallH, Theme.dim[1], Theme.dim[2], Theme.dim[3], fade, UIFont.Small)
    else
        self:drawText(Theme.fit(row.title, right - x), x, y + (row.height - Theme.smallH) / 2, c[1], c[2], c[3], fade, UIFont.Small)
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
    if i then self:openMenu(i) end
    return true
end

function Rows:activate(i)
    local row = self.rows[i]
    if row and row.run then Log.guard("rows:run", row.run, row) end
end

function Rows:openMenu(i)
    local row = self.rows[i]
    if not (row and row.menu) then return end
    Log.guard("rows:menu", row.menu, row, self:getAbsoluteX() + 40, self:getAbsoluteY() + row.top - self.scroll + row.height, self)
end

-- Moves the highlighted row, skipping headers.
function Rows:step(delta)
    local i = self.index
    while true do
        i = i + delta
        local row = self.rows[i]
        if not row then return false end
        if not row.header and (row.run or row.menu) then break end
    end
    self.index = i
    local row = self.rows[i]
    if row.top < self.scroll then self.scroll = row.top end
    if row.top + row.height > self.scroll + self.height then self.scroll = row.top + row.height - self.height end
    self:clamp()
    return true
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
