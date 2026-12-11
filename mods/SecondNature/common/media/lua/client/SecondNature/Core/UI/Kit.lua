-- The widgets every module builds its windows from, on the game's own ISUI classes and in the look of UI/Theme.
-- Callbacks run under Log.guard, so a failing click is logged once and never reaches the game. Every widget takes `opts.id`,
-- module-qualified ("logistics.pane"): its guard sites are "<id>:kit.<what>", so one failing handler never silences another's
-- and the fault goes to that module's log. Nothing here pauses or
-- slows the game: a window is just elements in the UI manager.
--
--   Kit.button(parent, text, onClick, opts)       opts: tone ("primary" | "plain" | "ghost" | "danger"), tooltip, width, id
--   Kit.icon(parent, texture, size, onClick, opts) a square button with a picture
--   Kit.toggle(parent, text, on, onChange, opts)  a tick box with a caption; onChange(on, widget)
--   Kit.tabs(parent, tabs, onSelect, opts)        a flat strip of text tabs {id, title, right?, badge?}; opts: accent, current,
--                                                 vertical (a rail), id
--   Kit.card(parent, caption, onClick, opts)      a choice shown as caption, value and detail; card:set(value, detail, tone)
--   Kit.label(parent, text, tone, font)           one line; label:set(text, tone)
--   Kit.text(parent, text, tone)                  wrapped plain text that draws itself; text:set(...), text:measure(width)
--   Kit.rich(parent)                              rich text with a scroll bar; rich:set(text)
--   Kit.entry(parent, placeholder, onChange)      a text entry; onChange(text) after 120 ms without typing
--   Kit.rows(parent, opts)                        the scrolling row list (Kit/Rows), opts: emptyText, onRun, onReorder, onBack, player
--   Kit.ask / confirm / choose / tell(opts)       dialogs (Kit/Dialog)
--   Kit.window(opts)                              the window shell (Kit/Window)
--   Kit.place(widget, x, y, w, h), Kit.unfocus(window), Kit.tip(widget, text)
--
-- Built from Autopilot's Window and Rows, the Logistics module's former UIKit (button, icon, tab, card, toggle, label, text, rich, entry) and
-- the Map module's Ask. Colours are read from the palette at paint time, so a contrast change reaches open windows.
require "ISUI/ISButton"
require "ISUI/ISLabel"
require "ISUI/ISPanel"
require "ISUI/ISRichTextPanel"
require "ISUI/ISTextEntryBox"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Text = require "SecondNature/Core/Lang/Text"

local Kit = {}
local colors = Theme.colors

local function guard(site, fn, ...) if fn then return Log.guard(site, fn, ...) end end

-- Guard sites belong to the widget's `id` (module-qualified, "logistics.pane"), so one failing handler never rests
-- another's, and its faults go to the log of the module the id names; without an id they are the core's.
function Kit.site(id, what) return tostring(id or "core") .. ":kit." .. what end
local function rgba(c, scale, alpha) return { r = c.r, g = c.g, b = c.b, a = (alpha or c.a) * (scale or 1) } end

-- Placing -------------------------------------------------------------------------------------------------------------------

-- Moves and sizes a widget, touching only what changed (a size set every frame costs the game a layout).
function Kit.place(widget, x, y, width, height)
    if not widget then return end
    if x and widget.x ~= x then widget:setX(x) end
    if y and widget.y ~= y then widget:setY(y) end
    if width and widget.width ~= width then widget:setWidth(math.max(1, width)) end
    if height and widget.height ~= height then widget:setHeight(math.max(1, height)) end
end

function Kit.tip(widget, text)
    if widget.setTooltip then widget:setTooltip(text) else widget.tooltip = text end
end

-- Buttons -------------------------------------------------------------------------------------------------------------------

-- name -> { fill colour, fill alpha, hover alpha, line alpha, text colour }
local tones = {
    primary = { "accent", 0.20, 0.34, 0.65, "accent" },
    plain = { "text", 0.05, 0.12, 0.14, "text" },
    ghost = { "text", 0, 0.08, 0, "dim" },
    danger = { "bad", 0.14, 0.28, 0.50, "bad" },
}

local function paint(button)
    local tone = tones[button.tone] or tones.plain
    local scale = button.enable == false and 0.4 or 1
    local fill = colors[tone[1]]
    button.backgroundColor = rgba(fill, scale, tone[2])
    button.backgroundColorMouseOver = rgba(fill, scale, tone[3])
    button.borderColor = rgba(fill, scale, tone[4])
    button.textColor = rgba(colors[tone[5]], scale, 1)
    button.paintedVersion = Theme.version
end

-- A button repaints when the palette changes under it.
local function keepPainted(button)
    local native = button.prerender
    function button:prerender()
        if self.paintedVersion ~= Theme.version then paint(self) end
        if native then native(self) end
    end
end

function Kit.button(parent, text, onClick, opts)
    opts = opts or {}
    local m = Theme.metrics()
    local width = opts.width or Theme.width(text, m.small) + 2 * m.pad
    local button = ISButton:new(0, 0, width, m.button, text, nil, function(_, self) guard(Kit.site(opts.id, "button"), onClick, self) end)
    button:initialise()
    button.font = m.small
    button.tone = opts.tone or "plain"
    function button:setEnable(enabled)
        if self.enable == enabled then return end
        self.enable = enabled
        paint(self)
    end
    function button:setTone(name) if self.tone ~= name then self.tone = name; paint(self) end end
    function button:setText(value)
        self.title = value
        self:setWidth(Theme.width(value, self.font) + 2 * Theme.metrics().pad)
    end
    paint(button)
    keepPainted(button)
    if opts.tooltip then button:setTooltip(opts.tooltip) end
    if parent then parent:addChild(button) end
    return button
end

function Kit.icon(parent, texture, size, onClick, opts)
    opts = opts or {}
    local button = Kit.button(parent, "", onClick, { tone = "ghost", tooltip = opts.tooltip, id = opts.id })
    button:setImage(type(texture) == "string" and (Theme.icon(texture) or Theme.game(texture)) or texture)
    button:setWidth(size)
    button:setHeight(size)
    button:forceImageSize(math.floor(size * 0.62), math.floor(size * 0.62))
    button.textureColor = rgba(colors.text, 0.85, 1)
    return button
end

-- A tick box with a caption on one line.
function Kit.toggle(parent, text, on, onChange, opts)
    opts = opts or {}
    local m = Theme.metrics()
    local size = math.floor(m.smallH * 0.8)
    local button = Kit.button(parent, "", nil, { tone = "ghost", tooltip = opts.tooltip, id = opts.id })
    button.caption, button.on = text, on == true
    button:setWidth(size + m.gap + Theme.width(text, m.small) + m.pad)
    button.onclick = function(_, widget)
        widget.on = not widget.on
        guard(Kit.site(opts.id, "toggle"), onChange, widget.on, widget)
    end
    function button:set(value) self.on = value == true end
    function button:render()
        ISButton.render(self)
        local mm = Theme.metrics()
        local c = self.on and colors.accent or colors.faint
        local y = math.floor((self.height - size) / 2)
        self:drawRectBorder(2, y, size, size, 1, c.r, c.g, c.b)
        if self.on then self:drawRect(5, y + 3, size - 6, size - 6, 1, c.r, c.g, c.b) end
        local t = self.enable and colors.text or colors.faint
        local x = size + mm.gap + 2
        self:drawText(Theme.fit(self.caption, self.width - x), x, (self.height - mm.smallH) / 2, t.r, t.g, t.b, 1, mm.small)
    end
    return button
end

-- Tabs ----------------------------------------------------------------------------------------------------------------------

local Tabs = ISPanel:derive("SecondNatureTabs")

function Tabs:onMouseMove() self.pointer = true end
function Tabs:onMouseMoveOutside() self.pointer = nil end

function Tabs:at()
    local x, y = self:getMouseX(), self:getMouseY()
    for _, slot in ipairs(self.slots or {}) do
        if self.vertical then
            if y >= slot.y and y < slot.y + slot.h and x >= 0 and x < self.width then return slot end
        elseif x >= slot.x and x < slot.x + slot.w then return slot end
    end
end

-- Where each tab goes: in order from the left; one marked `right` sits at the right edge, apart from the rest. A vertical
-- strip (a rail) stacks them top to bottom, each a row tall and as wide as the strip.
function Tabs:arrange(width)
    width = width or self.width
    local m = Theme.metrics()
    self.slots = {}
    if self.vertical then
        local widest = 0
        for index, tab in ipairs(self.tabs) do
            local w = Theme.width(tab.title, m.small) + 2 * m.pad + (tab.badge and Theme.width(tab.badge, m.small) + m.gap or 0)
            widest = math.max(widest, w)
            self.slots[#self.slots + 1] = { id = tab.id, title = tab.title, badge = tab.badge, x = 0, y = (index - 1) * m.row, w = width, h = m.row }
        end
        self.needed = widest
        return
    end
    local x, gap = 6, 2
    for _, tab in ipairs(self.tabs) do
        local w = Theme.width(tab.title, m.small) + m.smallH + (tab.badge and Theme.width(tab.badge, m.small) + m.gap or 0)
        local slot = { id = tab.id, title = tab.title, badge = tab.badge, w = w, x = x, y = 0, h = self.height }
        if tab.right then slot.x = math.max(x, width - w - 6) end
        self.slots[#self.slots + 1] = slot
        x = slot.x + w + gap
    end
    self.needed = x + 4
end

-- The width every tab needs.
function Tabs:minWidth()
    self:arrange(0)
    local needed = self.needed
    self:arrange()
    return needed
end

function Tabs:select(id)
    if self.current == id then return end
    self.current = id
    if self.onSelect then guard(Kit.site(self.id, "tabs"), self.onSelect, id, self) end
end

function Tabs:setTabs(tabs)
    self.tabs = tabs
    self:arrange()
end

-- The rail: a row for each tab, the current one raised with an accent bar at its left edge (the former Logistics' navigation rail).
function Tabs:prerenderVertical(over)
    local m = Theme.metrics()
    for _, slot in ipairs(self.slots or {}) do
        local active = slot.id == self.current
        local a = self.accent or colors.accent
        if active then
            self:drawRect(0, slot.y, self.width, slot.h, 0.10, 1, 1, 1)
            self:drawRect(0, slot.y, 3, slot.h, 1, a.r, a.g, a.b)
        elseif slot == over then self:drawRect(0, slot.y, self.width, slot.h, colors.raised.a, 1, 1, 1) end
        local c = (active or slot == over) and colors.text or colors.dim
        local room = self.width - 2 * m.pad - (slot.badge and Theme.width(slot.badge, m.small) + m.gap or 0)
        local ty = slot.y + math.floor((slot.h - m.smallH) / 2)
        self:drawText(Theme.fit(slot.title, room), m.pad, ty, c.r, c.g, c.b, 1, m.small)
        if slot.badge then self:drawTextRight(slot.badge, self.width - m.pad, ty, a.r, a.g, a.b, 1, m.small) end
    end
end

function Tabs:prerender()
    local m = Theme.metrics()
    local over = self.pointer and self:at() or nil
    if self.vertical then return self:prerenderVertical(over) end
    self:drawRect(0, self.height - 1, self.width, 1, colors.line.a, colors.line.r, colors.line.g, colors.line.b)
    for _, slot in ipairs(self.slots or {}) do
        local active = slot.id == self.current
        local c = (active or slot == over) and colors.text or colors.dim
        if slot == over and not active then self:drawRect(slot.x, 0, slot.w, self.height - 1, colors.raised.a, 1, 1, 1) end
        local tx = slot.x + math.floor(m.smallH / 2)
        local room = slot.w - m.smallH - (slot.badge and Theme.width(slot.badge, m.small) + m.gap or 0)
        self:drawText(Theme.fit(slot.title, room), tx, math.floor((self.height - m.smallH) / 2), c.r, c.g, c.b, 1, m.small)
        if slot.badge then
            self:drawTextRight(slot.badge, slot.x + slot.w - math.floor(m.smallH / 2), math.floor((self.height - m.smallH) / 2),
                colors.accent.r, colors.accent.g, colors.accent.b, 1, m.small)
        end
        if active then
            local a = self.accent or colors.accent
            self:drawRect(slot.x, self.height - 2, slot.w, 2, 1, a.r, a.g, a.b)
        end
    end
end

function Tabs:onMouseDown()
    local slot = self:at()
    if slot then self:select(slot.id) end
    return slot ~= nil
end

function Kit.tabs(parent, tabs, onSelect, opts)
    opts = opts or {}
    local m = Theme.metrics()
    local strip = Tabs:new(0, 0, 100, m.smallH + 10)
    strip:initialise()
    strip.background = false
    strip.tabs, strip.onSelect, strip.accent = tabs or {}, onSelect, opts.accent
    strip.current, strip.vertical, strip.id = opts.current, opts.vertical == true, opts.id
    strip:arrange()
    if parent then parent:addChild(strip) end
    return strip
end

-- Cards ---------------------------------------------------------------------------------------------------------------------

-- A choice shown as caption, value and detail. Clicking opens its menu.
function Kit.card(parent, caption, onClick, opts)
    opts = opts or {}
    local m = Theme.metrics()
    local card = Kit.button(parent, "", onClick, { tone = "plain", tooltip = opts.tooltip, id = opts.id })
    card.caption, card.value, card.detail = caption, "", ""
    card:setHeight(m.smallH * 3 + 18)
    function card:set(value, detail, tone)
        self.value, self.detail, self.valueTone = tostring(value or ""), tostring(detail or ""), tone or "text"
    end
    function card:render()
        ISButton.render(self)
        local mm = Theme.metrics()
        local room, x, y = self.width - 2 * mm.pad, mm.pad, 8
        local f, v, d = colors.faint, colors[self.valueTone or "text"] or colors.text, colors.dim
        local caption = Theme.fit(self.caption, room - Theme.width("v", mm.small) - mm.gap, mm.small)
        self:drawText(caption, x, y, f.r, f.g, f.b, 1, mm.small)
        self:drawTextRight("v", self.width - mm.pad, y, f.r, f.g, f.b, 1, mm.small)
        self:drawText(Theme.fit(self.value, room, mm.small), x, y + mm.smallH + 1, v.r, v.g, v.b, 1, mm.small)
        self:drawText(Theme.fit(self.detail, room, mm.small), x, y + 2 * mm.smallH + 2, d.r, d.g, d.b, 1, mm.small)
    end
    return card
end

-- Text ----------------------------------------------------------------------------------------------------------------------

function Kit.label(parent, text, tone, font)
    local m = Theme.metrics()
    font = font or m.small
    local c = colors[tone or "text"] or colors.text
    local label = ISLabel:new(0, 0, Theme.line(font), tostring(text or ""), c.r, c.g, c.b, 1, font, true)
    label:initialise()
    if parent then parent:addChild(label) end
    function label:set(value, newTone)
        if newTone then
            local n = colors[newTone] or colors.text
            self.r, self.g, self.b = n.r, n.g, n.b
        end
        value = tostring(value or "")
        if self.shown == value then return end
        self.shown = value
        -- Naming a label moves it back to where it was made.
        local x = self.x
        self:setName(value)
        self:setX(x)
    end
    return label
end

-- Wrapped plain text that draws itself: no scroll bars, no rich-text markup. A last line that does not fit ends in dots.
function Kit.text(parent, text, tone)
    local m = Theme.metrics()
    local panel = ISPanel:new(0, 0, 10, m.smallH)
    panel:initialise()
    panel.background, panel.border = false, false
    panel.tone, panel.content = tone or "dim", tostring(text or "")
    function panel:set(value, newTone)
        value = tostring(value or "")
        if newTone then self.tone = newTone end
        if self.content ~= value then self.content = value end
    end
    -- The height the text needs at this width.
    function panel:measure(width)
        return #Theme.wrap(self.content, width, Theme.metrics().small) * Theme.metrics().smallH
    end
    function panel:prerender()
        local mm = Theme.metrics()
        local fit = math.max(1, math.floor((self.height + 2) / mm.smallH))
        local c = colors[self.tone] or colors.dim
        for index, line in ipairs(Theme.lines(self.content, self.width, mm.small, fit)) do
            self:drawText(line, 0, (index - 1) * mm.smallH, c.r, c.g, c.b, 1, mm.small)
        end
    end
    if parent then parent:addChild(panel) end
    return panel
end

-- The scroll bar is pinned to the frame: anchors move one by the change in size, which drifts when a widget is placed
-- several times.
local function pinScrollBar(widget)
    local native = widget.prerender
    function widget:prerender()
        local bar = self.vscroll
        if bar then
            bar:setAnchorRight(false)
            bar:setAnchorBottom(false)
            if bar.height ~= self.height then bar:setHeight(self.height) end
            if bar.x ~= self.width - bar.width then bar:setX(self.width - bar.width) end
        end
        if native then native(self) end
    end
end

function Kit.rich(parent)
    local m = Theme.metrics()
    local panel = ISRichTextPanel:new(0, 0, 10, 10)
    panel:initialise()
    panel.autosetheight, panel.clip, panel.background = false, true, false
    panel.defaultFont = m.small
    panel:setMargins(0, 2, 16, 2)
    if parent then parent:addChild(panel) end
    panel:addScrollBars()
    pinScrollBar(panel)
    function panel:set(value)
        if self.shown == value then return end
        self.shown, self.text = value, value
        self:paginate()
        self:setYScroll(0)
    end
    return panel
end

-- Entry ---------------------------------------------------------------------------------------------------------------------

-- A text entry: onChange(text) after the player has stopped typing for 120 ms. It is remembered on the root window so
-- Kit.unfocus can let the keyboard go when the window closes.
function Kit.entry(parent, placeholder, onChange, opts)
    local m = Theme.metrics()
    local entry = ISTextEntryBox:new("", 0, 0, 100, m.entry)
    entry:initialise()
    entry:instantiate()
    entry.backgroundColor, entry.borderColor = { r = 0, g = 0, b = 0, a = 0.5 }, rgba(colors.line, 1, 0.18)
    if placeholder and entry.setPlaceholderText then entry:setPlaceholderText(placeholder) end
    if entry.setClearButton then entry:setClearButton(true) end
    if onChange then
        entry.onTextChangeFunction = function(_, widget) widget.changedAt = Clock.wallMs() end
        local native = entry.prerender
        function entry:prerender()
            if native then native(self) end
            if self.changedAt and Clock.wallMs() - self.changedAt >= 120 then
                self.changedAt = nil
                guard(Kit.site(opts and opts.id, "entry"), onChange, self:getText())
            end
        end
    end
    if parent then
        parent:addChild(entry)
        local window = parent
        while window.parent do window = window.parent end
        window.kitEntries = window.kitEntries or {}
        window.kitEntries[#window.kitEntries + 1] = entry
    end
    return entry
end

-- Lets the keyboard go: while a text entry has it, the game offers no key to the UI manager.
function Kit.unfocus(window)
    for _, entry in ipairs(window and window.kitEntries or {}) do
        if entry:isFocused() then entry:unfocus() end
    end
end

-- Lists, dialogs and windows ---------------------------------------------------------------------------------------------------

function Kit.rows(parent, opts)
    opts = opts or {}
    local Rows = require "SecondNature/Core/UI/Kit/Rows"
    local list = Rows:new(0, 0, 100, 100)
    list:initialise()
    list:instantiate()
    list.id, list.module = opts.id, opts.module
    list.emptyText, list.onRun, list.onReorder, list.onBack, list.player = opts.emptyText, opts.onRun, opts.onReorder, opts.onBack, opts.player
    if opts.background then
        list.background = true
        list.backgroundColor, list.borderColor = rgba(colors.window, 1, 0.28), rgba(colors.line, 1, 0.13)
    end
    if parent then parent:addChild(list) end
    return list
end

function Kit.ask(opts) return require("SecondNature/Core/UI/Kit/Dialog").ask(opts) end
function Kit.confirm(opts) return require("SecondNature/Core/UI/Kit/Dialog").confirm(opts) end
function Kit.choose(opts) return require("SecondNature/Core/UI/Kit/Dialog").choose(opts) end
function Kit.tell(opts) return require("SecondNature/Core/UI/Kit/Dialog").tell(opts) end
function Kit.window(opts) return require("SecondNature/Core/UI/Kit/Window").new(opts) end

Kit.guard = guard
Kit.escape = Text.escapeRich

return Kit
