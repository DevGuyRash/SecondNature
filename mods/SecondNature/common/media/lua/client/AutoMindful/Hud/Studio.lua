-- The HUD settings window: every HUD setting (HudSettings.schema) on five
-- tabs, with the panels on screen as the live preview.
--   Stats: each stat's checkbox, how it shows, which way it counts and its
--     value now; hold a stat a moment, then drag it to reorder it in its
--     group (Hold to move sets how long); each group can be hidden, shown all
--     or none, and held at its heading and dragged to put the groups in order
--     (the skill categories inside Skills the same way).
--   Warnings: where each stat starts to count as a problem, on a slider
--     notched at the moodle's tiers.
--   Layout, Style, Body: switches, choices and sliders.
-- Hover anything for what it does; right-click a row to put it back to its
-- default; the footer resets the tab or everything.
require "ISUI/ISPanel"
require "ISUI/ISToolTip"
local HudSettings = require "AutoMindful/Hud/HudSettings"
local Metrics = require "AutoMindful/Hud/Metrics"
local Style = require "AutoMindful/Hud/Style"
local Theme = require "AutoMindful/Theme"

local Studio = ISPanel:derive("SecondNatureHudStudio")
Studio.windows = {}
Studio.holdMs = 220
Studio.valuesMs = 500

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end
local function now() return getTimestampMs and getTimestampMs() or 0 end

local textures = {}
local function texture(path)
    if not path then return nil end
    if textures[path] == nil then textures[path] = (getTexture and read(function() return getTexture(path) end, false)) or false end
    return textures[path] or nil
end

function Studio:new(player)
    local num = player:getPlayerNum()
    local line = Theme.line()
    local width = math.floor(500 * math.max(1, line / 16) + 0.5)
    local height = math.floor(640 * math.max(1, line / 16) + 0.5)
    -- On the survivor's part of the screen (split-screen too).
    local Panel = require "AutoMindful/Hud/Panel"
    local left, top, sw, sh = Panel.screen(num)
    height = math.min(height, sh - 40)
    local x = tonumber(HudSettings.get(num, "studio.x")) or (left + math.floor((sw - width) / 2))
    local y = tonumber(HudSettings.get(num, "studio.y")) or (top + math.floor((sh - height) / 2))
    local o = ISPanel.new(self, math.max(left, math.min(x, left + sw - width)), math.max(top, math.min(y, top + sh - 60)), width, height)
    o.player, o.playerNum, o.tab, o.scroll = player, num, "stats", 0
    o.background, o.border = false, false
    o.values, o.texts, o.flippedTexts, o.nextValues = {}, {}, {}, 0
    o.swatch, o.tabBoxes = {}, {}
    return o
end

function Studio:initialise()
    ISPanel.initialise(self)
    self.moveWithMouse = false
    self:measure()
end

-- Text measures and the parts of the window: header, tabs, body, footer.
function Studio:measure()
    self.font = UIFont and UIFont.Small
    self.line = Theme.line(self.font)
    local line = self.line
    self.headerH = line + 16
    self.tabsH = line + 12
    self.footerH = line + 22
    self.bodyTop = self.headerH + self.tabsH
    self.bodyH = self.height - self.bodyTop - self.footerH
    self.pad = 14
    -- Fixed labels, measured once per font.
    self.statValueW = Theme.width("10.0 / 50", self.font)
    self.statDirectionW = Theme.width("Counts down", self.font) + 24
    self.statModeW = Theme.width("If a problem", self.font) + 14
end

function Studio:look() return HudSettings.look(self.playerNum) end

-- ---------------------------------------------------------------- items
-- Each tab is a list of items, each {kind, h, y, ...}, rebuilt when a setting
-- changes; render draws them and the mouse finds them by y.
function Studio:build()
    local num = self.playerNum
    self.items, self.built = {}, HudSettings.revision
    self.buildTab, self.buildWidth = self.tab, self.width
    local y = 6
    local function add(item) item.y = y; y = y + item.h; self.items[#self.items + 1] = item; return item end
    local line = self.line
    if self.tab == "stats" or self.tab == "warnings" then
        local text = self.tab == "stats"
            and "Tick the stats to show. Drag a stat or a group heading by its handle to reorder it. Hover anything for what it is."
            or "Drag where each stat starts to count as a problem: its colour turns there, and Only show problems shows it from there. The notches are the moodle's tiers."
        add({kind = "note", text = text, h = #Theme.wrap(text, self.width - 2 * self.pad - 8, self.font) * line + 10})
        local group, sub
        local store = HudSettings.store(num)
        local order, groups, skills = store.order or "", store.groupOrder or "", store.skillOrder or ""
        -- (Asking for the skill categories also notices perks the game added since.)
        Metrics.skillGroups()
        if self.metricsOrder ~= order or self.metricsGroups ~= groups or self.metricsSkills ~= skills or not self.metricList
                or self.metricsRevision ~= Metrics.skillsRevision then
            self.metricList = HudSettings.metrics(num)
            self.metricsOrder, self.metricsGroups, self.metricsSkills = order, groups, skills
            self.metricsRevision = Metrics.skillsRevision
        end
        for _, metric in ipairs(self.metricList) do
            -- A skill has no warning line (only Decay, which is no setting): none on the Warnings tab.
            if not (self.tab == "warnings" and metric.skill) then
                if metric.group ~= group then
                    group, sub = metric.group, nil
                    add({kind = "group", h = line + 16, group = group, label = group, scope = "groups"})
                end
                if metric.subKey ~= sub then
                    sub = metric.subKey
                    if sub then add({kind = "group", h = line + 16, group = sub, label = metric.subLabel, scope = "skills", depth = 1, top = group}) end
                end
                if self.tab == "stats" then
                    add({kind = "stat", h = line + 10, metric = metric, group = sub or group, top = group})
                elseif not HudSettings.groupHidden(num, group) then
                    add({kind = "warning", h = line * 2 + 14, metric = metric, group = group})
                end
            end
        end
    else
        for _, tab in ipairs(HudSettings.tabs) do
            if tab.id == self.tab then
                for _, section in ipairs(tab.sections or {}) do
                    add({kind = "section", h = line + 16, section = section, title = HudSettings.sectionTitles[section] or section})
                    for _, entry in ipairs(HudSettings.schema) do
                        if entry.section == section then
                            local item = {kind = entry.kind, entry = entry, h = line + 12}
                            if entry.kind == "choice" then item.h = self:placeChoice(item) end
                            add(item)
                        end
                    end
                end
            end
        end
        if self.tab == "layout" then
            local Options = require "AutoMindful/Options"
            local key = Options.hudKey and Options.hudKey() or 0
            add({kind = "note", h = line + 12, text = key ~= 0 and ("Show or hide the HUD with " .. tostring(getKeyName and getKeyName(key) or key) .. ".")
                or "A key to show or hide the HUD can be set in Options, Mods, Second Nature."})
        end
    end
    -- What each row shows of the settings, worked out here rather than every
    -- frame (each lookup builds a settings key): any change to them rebuilds.
    for _, it in ipairs(self.items) do
        if it.kind == "group" or it.kind == "stat" then
            it.ownHidden = HudSettings.groupHidden(num, it.group)
            it.hidden = it.ownHidden or (it.top ~= nil and HudSettings.groupHidden(num, it.top))
            if it.metric then it.showMode = HudSettings.mode(num, it.metric) end
        end
    end
    self.contentH = y + 8
    self:clampScroll()
end

-- A choice's buttons: beside its name where they fit, else on lines under it.
function Studio:placeChoice(item)
    local font, line, pad = self.font, self.line, self.pad
    local labelW = math.floor((self.width - 2 * pad) * 0.36)
    local x0, right = pad + labelW, self.width - pad - 10
    local x, row = x0, 0
    item.buttons = {}
    for _, choice in ipairs(item.entry.choices) do
        local w = Theme.width(choice[2], font) + 16
        if x + w > right and x > x0 then x, row = x0, row + 1 end
        item.buttons[#item.buttons + 1] = {x = x, row = row, w = w, choice = choice}
        x = x + w + 4
    end
    item.rows = row + 1
    return item.rows * (line + 8) + 6
end

function Studio:clampScroll()
    self.scroll = math.max(0, math.min(self.scroll, math.max(0, (self.contentH or 0) - self.bodyH)))
end

-- ---------------------------------------------------------------- update
Studio.skillsMs = 2000
function Studio:update()
    ISPanel.update(self)
    if getSpecificPlayer and getSpecificPlayer(self.playerNum) ~= self.player then return self:close() end
    if self.built ~= HudSettings.revision or self.buildTab ~= self.tab or self.buildWidth ~= self.width then self:build() end
    local t = now()
    -- Every so often: skills the game (or a mod) added since the list was made.
    if t >= (self.nextSkills or 0) then
        self.nextSkills = t + Studio.skillsMs
        Metrics.skillGroups()
        -- Only the Stats and Warnings tabs are built from the metric list; never rebuilt under a drag (tried again shortly).
        if (self.tab == "stats" or self.tab == "warnings") and self.metricsRevision ~= Metrics.skillsRevision then
            if self.press then self.nextSkills = t + 250 else self:build() end
        end
    end
    if t >= self.nextValues then
        self.nextValues = t + Studio.valuesMs
        self.values, self.texts, self.flippedTexts = {}, {}, {}
    end
    self:track()
end

-- A press under way: the window moving, a slider, a scrollbar, a stat being dragged.
function Studio:track()
    local press = self.press
    if not press then return end
    if isMouseButtonDown and not read(function() return isMouseButtonDown(0) end, true) then return self:release(nil, nil) end
    local mx, my = getMouseX(), getMouseY()
    if press.kind == "window" then
        self:setX(press.x + mx - press.mx); self:setY(press.y + my - press.my)
    elseif press.kind == "slider" then
        self:slide(press.item, self:getMouseX())
    elseif press.kind == "scroll" then
        local track = self.bodyH - press.thumb
        if track > 0 then
            self.scroll = press.scroll + (my - press.my) / track * (self.contentH - self.bodyH)
            self:clampScroll()
        end
    elseif press.kind == "stat" or press.kind == "group" then
        -- It drags from its handle at once; elsewhere once moved up or down a few
        -- pixels, or held still a moment (Hold to move, at least a short hold).
        if not press.dragging then
            local hold = math.max(Studio.holdMs, tonumber(HudSettings.get(self.playerNum, "hold")) or 400)
            if press.grip or math.abs(my - press.my) > 8 or now() - press.at >= hold then press.dragging = true end
        end
        if press.dragging then press.targetY = self:getMouseY() end
    end
end

-- ---------------------------------------------------------------- drawing
function Studio:prerender()
    local look = self:look()
    local theme = look.theme
    Style.box(self, 0, 0, self.width, self.height, 8, 0.99, theme.bg)
    Style.edge(self, 0, 0, self.width, self.height, 8, 0.5, theme.border or theme.track)
end

function Studio:render()
    if not self.items then self:build() end
    local look = self:look()
    local theme, font, line, pad = look.theme, self.font, self.line, self.pad
    -- Header: the name, the brand, the close button.
    Style.text(self, "HUD settings", pad, 8, theme.text, 1, UIFont.Medium or font)
    Style.text(self, Theme.brand, pad + Theme.width("HUD settings", UIFont.Medium or font) + 10, 8 + math.floor((Theme.line(UIFont.Medium or font) - line) / 2), theme.faint, 1, font)
    local cx = self.width - pad - line
    local overClose = self:isMouseOver() and self:over(cx - 4, 4, line + 8, line + 8)
    if overClose then Style.box(self, cx - 4, 4, line + 8, line + 8, 4, 0.12, theme.text) end
    Style.text(self, "x", cx + line / 2, 6, overClose and theme.text or theme.muted, 1, font, "centre")
    self.closeBox = self.closeBox or {}
    self.closeBox[1], self.closeBox[2], self.closeBox[3], self.closeBox[4] = cx - 4, 4, line + 8, line + 8
    -- Tabs.
    local x, ty = pad, self.headerH
    for index, tab in ipairs(HudSettings.tabs) do
        local w = Theme.width(tab.label, font) + 20
        local selected = tab.id == self.tab
        local over = self:isMouseOver() and self:over(x, ty, w, self.tabsH)
        if selected then
            Style.box(self, x, ty + 2, w, self.tabsH - 4, 5, 0.16, look.accent)
        elseif over then
            Style.box(self, x, ty + 2, w, self.tabsH - 4, 5, theme.hover.a * 1.5, theme.hover)
        end
        Style.text(self, tab.label, x + w / 2, ty + math.floor((self.tabsH - line) / 2), selected and look.accent or (over and theme.text or theme.muted), 1, font, "centre")
        local box = self.tabBoxes[index] or {}
        box[1], box[2], box[3], box[4], box[5] = x, ty, w, self.tabsH, tab
        self.tabBoxes[index] = box
        x = x + w + 4
    end
    self:drawRect(pad, self.bodyTop - 1, self.width - 2 * pad, 1, 0.08, 1, 1, 1)
    -- The body, scrolled.
    self:setStencilRect(0, self.bodyTop, self.width, self.bodyH)
    local hovered = self:isMouseOver() and self:itemAt(self:getMouseX(), self:getMouseY()) or nil
    for _, item in ipairs(self.items) do
        local y = self.bodyTop + item.y - self.scroll
        if y + item.h >= self.bodyTop and y <= self.bodyTop + self.bodyH then
            self:drawItem(item, y, hovered == item and not (self.press and self.press.dragging), look)
        end
    end
    self:drawDrag(look)
    self:clearStencilRect()
    self:drawScrollbar(look)
    self:drawFooter(look)
    self:tipFor(hovered)
end

function Studio:over(x, y, w, h)
    local mx, my = self:getMouseX(), self:getMouseY()
    return mx >= x and mx < x + w and my >= y and my < y + h
end

function Studio:drawItem(item, y, hovered, look)
    local theme, font, line, pad = look.theme, self.font, self.line, self.pad
    local kind = item.kind
    if hovered and kind ~= "note" and kind ~= "section" then
        Style.box(self, pad - 6, y, self.width - 2 * pad + 2, item.h, 5, theme.hover.a, theme.hover)
    end
    if kind == "note" then
        item.lines = item.lines or Theme.wrap(item.text, self.width - 2 * pad - 8, font)
        local lines = item.lines
        for index, text in ipairs(lines) do Style.text(self, text, pad, y + 4 + (index - 1) * line, theme.muted, 1, font) end
    elseif kind == "section" then
        self:drawHeading(item.title, y, look, nil)
    elseif kind == "group" then
        self:drawGroup(item, y, look)
    elseif kind == "toggle" then
        local value = HudSettings.get(self.playerNum, item.entry.key) == true
        self:drawLabel(item, y, look)
        self:drawSwitch(self.width - pad - 34, y + math.floor((item.h - 16) / 2), value, look)
    elseif kind == "choice" then
        self:drawLabel(item, y, look)
        local value = HudSettings.get(self.playerNum, item.entry.key)
        for _, b in ipairs(item.buttons) do
            local by = y + 5 + b.row * (line + 8)
            local selected = b.choice[1] == value
            local over = self:isMouseOver() and self:over(b.x, by, b.w, line + 6)
            if selected then Style.box(self, b.x, by, b.w, line + 6, 5, 0.9, look.accent)
            else
                Style.box(self, b.x, by, b.w, line + 6, 5, over and 0.16 or 0.07, theme.text)
            end
            Style.text(self, b.choice[2], b.x + b.w / 2, by + 3, selected and theme.bg or (over and theme.text or theme.muted), 1, font, "centre")
            b.y = by
        end
    elseif kind == "slider" then
        self:drawLabel(item, y, look)
        self:drawSlider(item, y, look)
    elseif kind == "stat" then
        self:drawStat(item, y, hovered, look)
    elseif kind == "warning" then
        self:drawWarning(item, y, look)
    end
end

-- A section's or group's heading: the title in the accent, a rule after it,
-- and on the right what the heading can do.
function Studio:drawHeading(title, y, look, rightWidth, indent)
    local font, line, pad = self.font, self.line, self.pad + (indent or 0)
    local ty = y + 8
    local text = string.upper(title)
    Style.text(self, text, pad, ty, look.accent, indent and 0.7 or 0.9, font)
    local x = pad + Theme.width(text, font) + 10
    local right = self.width - pad - (rightWidth or 0) - 6
    if right > x then self:drawRect(x, ty + math.floor(line / 2), right - x, 1, 0.08, 1, 1, 1) end
end

-- A small text button: returns its box.
function Studio:smallButton(text, xRight, y, look, active, box)
    local font, line = self.font, self.line
    local w = Theme.width(text, font) + 14
    local x = xRight - w
    local over = self:isMouseOver() and self:over(x, y, w, line + 4)
    Style.box(self, x, y, w, line + 4, 4, active and 0.85 or (over and 0.16 or 0.07), active and look.accent or look.theme.text)
    Style.text(self, text, x + w / 2, y + 2, active and look.theme.bg or (over and look.theme.text or look.theme.muted), 1, font, "centre")
    box = box or {}
    box[1], box[2], box[3], box[4] = x, y, w, line + 4
    return box
end

function Studio:drawGroup(item, y, look)
    local num = self.playerNum
    if self.press and self.press.dragging and self.press.item == item then return end
    -- The button says the group's own choice (what a click changes); a category
    -- whose Skills group is hidden is dimmed, not marked hidden itself.
    local own, hidden = item.ownHidden, item.hidden
    local right = self.width - self.pad
    local by = y + 6
    local b = item.buttons or {}
    item.buttons = b
    if self.tab == "stats" then
        b.none = self:smallButton("None", right, by, look, false, b.none); right = b.none[1] - 4
        b.all = self:smallButton("All", right, by, look, false, b.all); right = b.all[1] - 4
    end
    b.hide = self:smallButton(own and "Hidden" or "Shown", right, by, look, not hidden, b.hide); right = b.hide[1] - 4
    -- The handle: a group is dragged into order by it (Stats tab).
    if self.tab == "stats" then Style.handle(self, item.depth and (self.pad + 2) or 3, y + 9, 0.3, look.theme.muted) end
    self:drawHeading(item.label or item.group, y, look, self.width - self.pad - right, item.depth and 14 or nil)
end

function Studio:drawLabel(item, y, look)
    local entry = item.entry
    local default = HudSettings.isDefault(self.playerNum, entry.key)
    Style.text(self, entry.label, self.pad, y + math.floor(((entry.kind == "choice" and (self.line + 6) or item.h) - self.line) / 2) + (entry.kind == "choice" and 5 or 0),
        look.theme.text, default and 0.9 or 1, self.font)
    if not default then
        -- A changed setting: a small dot in the accent before it.
        Style.box(self, self.pad - 8, y + math.floor(item.h / 2) - 2, 4, 4, 2, 0.9, look.accent)
    end
end

function Studio:drawSwitch(x, y, on, look)
    local theme = look.theme
    Style.pill(self, x, y, 34, 16, on and 0.9 or 0.16, on and look.accent or theme.text)
    local knob = on and (x + 34 - 14) or (x + 2)
    Style.box(self, knob, y + 2, 12, 12, 6, 1, on and theme.bg or theme.muted)
end

-- A slider: the track, the filled part to the value, the knob, the value.
function Studio:sliderBox(item)
    local labelW = math.floor((self.width - 2 * self.pad) * 0.36)
    local valueW = Theme.width("600 px", self.font) + 10
    return self.pad + labelW, self.width - self.pad - valueW - (self.pad + labelW)
end

function Studio:drawSlider(item, y, look)
    local entry, theme = item.entry, look.theme
    local value = tonumber(HudSettings.get(self.playerNum, entry.key)) or entry.default
    local x, w = self:sliderBox(item)
    local cy = y + math.floor(item.h / 2)
    local f = (value - entry.min) / (entry.max - entry.min)
    Style.pill(self, x, cy - 2, w, 4, theme.track.a * 1.5, theme.track)
    Style.pill(self, x, cy - 2, w * f, 4, 0.9, look.accent)
    local d = (entry.default - entry.min) / (entry.max - entry.min)
    self:drawRect(x + w * d, cy - 5, 1, 10, 0.35, theme.text.r, theme.text.g, theme.text.b)
    Style.box(self, x + w * f - 6, cy - 6, 12, 12, 6, 1, theme.text)
    Style.text(self, HudSettings.format(entry, value), self.width - self.pad, cy - math.floor(self.line / 2), theme.text, 1, self.font, "right")
    item.track = item.track or {}
    item.track[1], item.track[2] = x, w
end

-- Set a slider from where the mouse is on it.
function Studio:slide(item, mx)
    local track = item.track
    if not track then return end
    if item.kind == "warning" then return self:slideWarning(item, mx) end
    local entry = item.entry
    local f = math.max(0, math.min(1, (mx - track[1]) / track[2]))
    local value = HudSettings.clampSlider(entry, entry.min + f * (entry.max - entry.min))
    if value ~= tonumber(HudSettings.get(self.playerNum, entry.key)) then
        -- Live while dragged; saved when let go.
        HudSettings.preview(self.playerNum, entry.key, value ~= entry.default and value or nil)
    end
end

-- The live value of a stat, read at most twice a second.
function Studio:valueOf(metric)
    local v = self.values[metric.id]
    if v == nil then
        v = Metrics.value(metric, self.player) or false
        self.values[metric.id] = v
    end
    return v or nil
end

-- Its value as text, made once per reading (not every frame).
function Studio:valueText(metric, flipped)
    local texts = flipped and self.flippedTexts or self.texts
    local text = texts[metric.id]
    if text == nil then
        local value = self:valueOf(metric)
        text = value and Metrics.text(metric, value, flipped, self.player) or "-"
        texts[metric.id] = text
    end
    return text
end

local modeWords = {auto = "Auto", always = "Always", problem = "If a problem", off = "Off"}
-- Which way a stat reads and counts, kept on its row until a setting changes.
local function rowLook(item, num)
    if item.lookRevision == nil or item.lookRevision ~= HudSettings.revision then
        item.lookRevision = HudSettings.revision
        item.lookFlipped = HudSettings.flipped(num, item.metric)
        item.lookDown = HudSettings.direction(num, item.metric) == "left"
    end
    return item.lookFlipped, item.lookDown
end

function Studio:drawStat(item, y, hovered, look)
    local num, metric = self.playerNum, item.metric
    local theme, font, line, pad = look.theme, self.font, self.line, self.pad
    if self.press and self.press.dragging and self.press.item == item then return end
    local mode = item.showMode or HudSettings.mode(num, metric)
    local on = mode ~= "off"
    local groupHidden = item.hidden
    local alpha = (on and not groupHidden) and 1 or 0.5
    local cy = y + math.floor((item.h - line) / 2)
    -- Handle, checkbox, picture, name.
    Style.handle(self, pad - 2, y + math.floor(item.h / 2) - 5, hovered and 0.7 or 0.3, theme.muted)
    local bx = pad + 10
    Style.box(self, bx, y + math.floor(item.h / 2) - 7, 14, 14, 3, on and 0.95 or 0.14, on and look.accent or theme.text)
    local tick = on and Style.texture("check")
    if tick then self:drawTextureScaled(tick, bx + 1, y + math.floor(item.h / 2) - 6, 12, 12, 1, theme.bg.r, theme.bg.g, theme.bg.b) end
    item.check = item.check or {}
    item.check[1], item.check[2], item.check[3], item.check[4] = bx - 2, y, 18, item.h
    local x = bx + 22
    local tex = texture(metric.icon)
    if tex then self:drawTextureScaledAspect(tex, x, cy, line, line, alpha, 1, 1, 1) end
    x = x + line + 6
    local flipped, down = rowLook(item, num)
    local label = Metrics.labelFor(metric, flipped)
    -- Right side: the value now, which way it counts, how it shows.
    local right = self.width - pad - 6
    local valueText = self:valueText(metric, flipped)
    local vw = self.statValueW
    Style.text(self, valueText, right, cy, theme.faint, alpha, font, "right")
    right = right - vw - 8
    item.dir = nil
    if metric.percent and metric.good and metric.good ~= "middle" then
        -- Which way it runs as things get worse: down from 100% (fine when full) or up from 0%.
        local text = down and "Counts down" or "Counts up"
        local w = self.statDirectionW
        local over = hovered and self:over(right - w, y + 3, w, item.h - 6)
        Style.box(self, right - w, y + 3, w, item.h - 6, 4, over and 0.16 or 0.07, theme.text)
        Style.arrow(self, right - w + 6, y + math.floor(item.h / 2) - 2, 6, not down, alpha * 0.8, theme.muted)
        Style.text(self, text, right - w / 2 + 5, cy, over and theme.text or theme.muted, alpha, font, "centre")
        item.dirBox = item.dirBox or {}
        item.dirBox[1], item.dirBox[2], item.dirBox[3], item.dirBox[4] = right - w, y + 3, w, item.h - 6
        item.dir = item.dirBox
        right = right - w - 6
    end
    local mw = self.statModeW
    local overMode = hovered and self:over(right - mw, y + 3, mw, item.h - 6)
    local strong = mode == "always" or mode == "problem"
    Style.box(self, right - mw, y + 3, mw, item.h - 6, 4, strong and 0.22 or (overMode and 0.16 or 0.07), strong and look.accent or theme.text)
    Style.text(self, modeWords[mode], right - mw / 2, cy, strong and look.accent or (overMode and theme.text or theme.muted), alpha, font, "centre")
    item.mode = item.mode or {}
    item.mode[1], item.mode[2], item.mode[3], item.mode[4] = right - mw, y + 3, mw, item.h - 6
    right = right - mw - 8
    if item.fitFor ~= label or item.fitWidth ~= right - x then item.fitFor, item.fitWidth, item.fit = label, right - x, Theme.fit(label, right - x, font) end
    Style.text(self, item.fit, x, cy, theme.text, alpha, font)
end

-- The dragged stat follows the mouse; a line shows where it will land.
function Studio:drawDrag(look)
    local press = self.press
    if not press or not press.dragging then return end
    local item, theme = press.item, look.theme
    local y = (press.targetY or press.startY) - math.floor(item.h / 2)
    local target = (press.kind == "group" and self:groupDropTarget()) or (press.kind ~= "group" and self:dropTarget()) or nil
    if target then
        local ty = self.bodyTop + target.y - self.scroll
        Style.pill(self, self.pad, ty - 1, self.width - 2 * self.pad, 3, 0.95, look.accent)
    end
    Style.box(self, self.pad - 6, y, self.width - 2 * self.pad + 2, item.h, 5, 0.95, theme.bg)
    Style.edge(self, self.pad - 6, y, self.width - 2 * self.pad + 2, item.h, 5, 0.9, look.accent)
    self:drawStatFloating(item, y, look)
end

function Studio:drawStatFloating(item, y, look)
    local saved = self.press
    self.press = nil
    if item.kind == "group" then self:drawGroup(item, y, look) else self:drawStat(item, y, false, look) end
    self.press = saved
end

-- Where a dragged group lands: before the next group heading of its kind (the
-- groups, or the skill categories inside Skills) below the pointer, or after
-- the last of them (target.after; the line at the end of its stats).
function Studio:groupDropTarget()
    local press = self.press
    if not press or not press.dragging or press.kind ~= "group" then return nil end
    local cy = (press.targetY or press.startY) - self.bodyTop + self.scroll
    local scope, top = press.item.scope, press.item.top
    local lastEnd = 0
    for _, item in ipairs(self.items) do
        if item.kind == "group" and item.scope == scope then
            if cy < item.y + item.h / 2 then return item, false end
        end
        -- The end of the kind's last block: the list's end, or the end of Skills' stats.
        if scope == "groups" or item.top == top or item.group == top or (item.kind == "group" and item.scope == scope) then
            lastEnd = item.y + item.h
        end
    end
    -- (One table reused: a drag asks every frame.)
    local after = self.groupEnd or {after = true}
    self.groupEnd, after.y = after, lastEnd
    return after, true
end

-- Where a dragged stat lands: before the stat item under the mouse (in its
-- group), or after the group's last.
function Studio:dropTarget()
    local press = self.press
    if not press or not press.dragging then return nil end
    local cy = (press.targetY or press.startY) - self.bodyTop + self.scroll
    local best, last
    for _, item in ipairs(self.items) do
        if item.kind == "stat" and item.group == press.item.group then
            last = item
            if not best and cy < item.y + item.h / 2 then best = item end
        end
    end
    if best then return best, false end
    if not last then return nil, true end
    -- (One table reused: a drag asks every frame.)
    local after = self.endTarget or {after = true}
    self.endTarget, after.y = after, last.y + last.h
    return after, true
end

function Studio:drawWarning(item, y, look)
    local num, metric = self.playerNum, item.metric
    local theme, font, line, pad = look.theme, self.font, self.line, self.pad
    local flipped, down = rowLook(item, num)
    local label = Metrics.labelFor(metric, flipped)
    local tex = texture(metric.icon)
    local x = pad
    if tex then self:drawTextureScaledAspect(tex, x, y + 4, line, line, 1, 1, 1, 1) end
    x = x + line + 6
    Style.text(self, label, x, y + 4, theme.text, 1, font)
    item.track, item.reset = nil, nil
    local warn = HudSettings.warn(num, metric)
    if metric.band or metric.calories or metric.positive or metric.fatal or not warn then
        local why = (metric.band and "The game's healthy weight band") or (metric.calories and "Between the game's lines for losing and gaining weight")
            or (metric.fatal and "Any of it")
            or "Never counts as a problem"
        Style.text(self, why, self.width - pad, y + 4, theme.faint, 1, font, "right")
        return
    end
    local custom = not HudSettings.same(warn, metric.warn)
    -- The words on the right: where it counts as a problem (made again when a setting changes).
    local words = item.wordsRevision == HudSettings.revision and item.words
    if words then
    elseif metric.ideal then
        -- Degrees as the game's option shows them.
        local celsius = metric.id ~= "TEMPERATURE" or read(function() return getCore():getOptionDisplayAsCelsius() end, true)
        local degrees = celsius and warn or warn * 9 / 5
        words = "more than " .. string.format("%g", math.floor(degrees * 10 + 0.5) / 10) .. (metric.id == "TEMPERATURE" and (celsius and " C" or " F") or "") .. " off"
    elseif metric.level then words = "from tier " .. math.floor(warn + 1)
    else
        -- As the panel reads it: a bar full when fine is a problem below the line.
        -- In the game's numbers: a need is a problem above its line, the rest below.
        words = (metric.good == "high" and "below " or "above ") .. Metrics.text(metric, warn, flipped, self.player)
    end
    item.words, item.wordsRevision = words, HudSettings.revision
    local ww = Theme.width(words, font)
    Style.text(self, words, self.width - pad, y + 4, custom and look.accent or theme.muted, 1, font, "right")
    if custom then
        item.reset = self:smallButton("Reset", self.width - pad - ww - 8, y + 2, look, false, item.resetBox)
        item.resetBox = item.reset
    end
    -- The slider, as the bar on the panel reads (counting down: full is fine).
    local sx, sw = x, self.width - pad - x
    local sy = y + line + 9
    local lo, hi = metric.min, metric.max
    -- Around an ideal: from a tenth of a degree (a line of 0 would count any step off).
    if metric.ideal then lo, hi = (metric.max - metric.min) / 80, (metric.max - metric.min) / 2 end
    local f = (warn - lo) / (hi - lo)
    if flipped and not metric.ideal then f = 1 - f end
    f = math.max(0, math.min(1, f))
    local ramp, steps = look.ramp, look.steps
    -- The track coloured as the stat would be along it.
    -- (Worked out once per warning line and direction: the item is rebuilt with
    -- every settings change, the palette with it.)
    local seg, c = 24, self.swatch
    local rgb = item.warningRGB
    if not rgb or item.warningAt ~= warn or item.warningFlipped ~= flipped then
        rgb = rgb or {}
        for i = 0, seg - 1 do
            local t = (i + 0.5) / seg
            local v = lo + (flipped and not metric.ideal and (1 - t) or t) * (hi - lo)
            local s = metric.ideal and Metrics.severity(metric, metric.ideal + v, warn, self.player) or Metrics.severity(metric, v, warn, self.player)
            Style.rampInto(c, ramp, s, steps)
            rgb[i * 3 + 1], rgb[i * 3 + 2], rgb[i * 3 + 3] = c.r, c.g, c.b
        end
        item.warningRGB, item.warningAt, item.warningFlipped = rgb, warn, flipped
    end
    for i = 0, seg - 1 do
        self:drawRect(sx + sw * i / seg, sy, sw / seg + 0.5, 4, 0.55, rgb[i * 3 + 1], rgb[i * 3 + 2], rgb[i * 3 + 3])
    end
    if metric.lines and not metric.ideal then
        for _, at in ipairs(metric.lines) do
            local lf = (at - lo) / (hi - lo)
            if flipped then lf = 1 - lf end
            self:drawRect(sx + sw * lf, sy - 3, 1, 10, 0.6, theme.text.r, theme.text.g, theme.text.b)
        end
    end
    Style.box(self, sx + sw * f - 6, sy - 4, 12, 12, 6, 1, theme.text)
    item.track = item.trackBox or {}
    item.track[1], item.track[2] = sx, sw
    item.trackBox, item.lo, item.hi, item.flipped = item.track, lo, hi, flipped and not metric.ideal
end

function Studio:slideWarning(item, mx)
    local track, metric = item.track, item.metric
    local f = math.max(0, math.min(1, (mx - track[1]) / track[2]))
    if item.flipped then f = 1 - f end
    local value = item.lo + f * (item.hi - item.lo)
    -- On steps of a hundredth of the range; moodle levels on whole tiers.
    if metric.level then value = math.floor(value) + 0.5
    else
        local step = (item.hi - item.lo) / 100
        value = item.lo + math.floor((value - item.lo) / step + 0.5) * step
    end
    -- Near a moodle line it snaps to it.
    for _, at in ipairs(metric.lines or {}) do
        if not metric.ideal and math.abs(value - at) <= (item.hi - item.lo) * 0.015 then value = at end
    end
    HudSettings.setWarn(self.playerNum, metric, value, true)
end

function Studio:drawScrollbar(look)
    local contentH = self.contentH or 0
    if contentH <= self.bodyH then self.thumb = nil; return end
    local h = math.max(30, self.bodyH * self.bodyH / contentH)
    local y = self.bodyTop + (self.bodyH - h) * self.scroll / (contentH - self.bodyH)
    local x = self.width - 7
    Style.pill(self, x, y, 4, h, (self.press and self.press.kind == "scroll") and 0.6 or 0.3, look.theme.text)
    self.thumbBox = self.thumbBox or {}
    self.thumbBox[1], self.thumbBox[2], self.thumbBox[3], self.thumbBox[4] = x - 4, y, 12, h
    self.thumb = self.thumbBox
end

-- A footer button: returns its box (the same table each frame).
function Studio:footerButton(look, text, x, by, primary, danger, box)
    local theme, font, line = look.theme, self.font, self.line
    local w = Theme.width(text, font) + 20
    local over = self:isMouseOver() and self:over(x, by, w, line + 6)
    local c = primary and look.accent or (danger and Style.rampInto(self.swatch, look.ramp, 1) or theme.text)
    Style.box(self, x, by, w, line + 6, 5, primary and (over and 1 or 0.85) or (over and 0.2 or 0.08), c)
    Style.text(self, text, x + w / 2, by + 3, primary and theme.bg or (danger and c or (over and theme.text or theme.muted)), 1, font, "centre")
    box = box or {}
    box[1], box[2], box[3], box[4] = x, by, w, line + 6
    return box
end

function Studio:drawFooter(look)
    local font, line, pad = self.font, self.line, self.pad
    local y = self.height - self.footerH
    self:drawRect(pad, y, self.width - 2 * pad, 1, 0.08, 1, 1, 1)
    local by = y + math.floor((self.footerH - line - 6) / 2)
    local tabLabel
    for _, tab in ipairs(HudSettings.tabs) do if tab.id == self.tab then tabLabel = tab.label end end
    self.resetLabel = (self.resetLabelTab == self.tab and self.resetLabel) or ("Reset " .. (tabLabel or ""))
    self.resetLabelTab = self.tab
    self.resetTab = self:footerButton(look, self.resetLabel, pad, by, false, false, self.resetTab)
    local confirming = self.confirmAll and now() < self.confirmAll
    self.resetAll = self:footerButton(look, confirming and "Click again to reset everything" or "Reset everything",
        self.resetTab[1] + self.resetTab[3] + 6, by, false, confirming, self.resetAll)
    local cw = Theme.width("Close", font) + 20
    self.closeButton = self:footerButton(look, "Close", self.width - pad - cw, by, true, false, self.closeButton)
end

-- ---------------------------------------------------------------- mouse
function Studio:itemAt(x, y)
    if y < self.bodyTop or y >= self.bodyTop + self.bodyH then return nil end
    local cy = y - self.bodyTop + self.scroll
    for _, item in ipairs(self.items or {}) do
        if cy >= item.y and cy < item.y + item.h then return item end
    end
end

local function inside(box, x, y) return box and x >= box[1] and x < box[1] + box[3] and y >= box[2] and y < box[2] + box[4] end

function Studio:onMouseDown(x, y)
    -- A release acts only on a press that began here.
    self.downHere = true
    if inside(self.closeBox, x, y) then return true end
    if y < self.headerH then
        self.press = {kind = "window", mx = getMouseX(), my = getMouseY(), x = self:getX(), y = self:getY()}
        return true
    end
    for _, box in ipairs(self.tabBoxes or {}) do
        if inside(box, x, y) then self.tab, self.scroll = box[5].id, 0; return true end
    end
    if self.thumb and inside(self.thumb, x, y) then
        self.press = {kind = "scroll", my = getMouseY(), scroll = self.scroll, thumb = self.thumb[4]}
        return true
    end
    local item = self:itemAt(x, y)
    if not item then return true end
    if item.kind == "slider" and item.track and x >= item.track[1] - 8 then
        self.press = {kind = "slider", item = item}
        self:slide(item, x)
    elseif item.kind == "warning" then
        if item.reset and inside(item.reset, x, y) then return true end
        if item.track then self.press = {kind = "slider", item = item}; self:slide(item, x) end
    elseif item.kind == "stat" then
        if inside(item.check, x, y) or inside(item.mode, x, y) or inside(item.dir, x, y) then return true end
        self.press = {kind = "stat", item = item, at = now(), my = getMouseY(), startY = y, grip = x < self.pad + 10}
    elseif item.kind == "group" and self.tab == "stats" and item.buttons then
        -- A group's heading is held, then dragged into order; its buttons are clicked.
        local b = item.buttons
        if inside(b.hide, x, y) or inside(b.all, x, y) or inside(b.none, x, y) then return true end
        self.press = {kind = "group", item = item, at = now(), my = getMouseY(), startY = y, grip = x < (item.depth and self.pad + 14 or 14)}
    end
    return true
end

function Studio:onMouseUp(x, y)
    if self.press then self.downHere = nil; return self:release(x, y) end
    if not self.downHere then return true end
    self.downHere = nil
    local num = self.playerNum
    if inside(self.closeBox, x, y) or inside(self.closeButton, x, y) then return self:close() end
    if inside(self.resetTab, x, y) then HudSettings.reset(num, self.tab); self:sync(); return true end
    if inside(self.resetAll, x, y) then
        if self.confirmAll and now() < self.confirmAll then
            self.confirmAll = nil
            HudSettings.reset(num, "all")
            self:sync()
        else
            self.confirmAll = now() + 3000
        end
        return true
    end
    local item = self:itemAt(x, y)
    if not item then return true end
    self:click(item, x, y)
    return true
end

function Studio:click(item, x, y)
    local num = self.playerNum
    if item.kind == "toggle" then
        self:set(item.entry.key, not (HudSettings.get(num, item.entry.key) == true))
    elseif item.kind == "choice" then
        for _, b in ipairs(item.buttons) do
            if b.y and inside({b.x, b.y, b.w, self.line + 6}, x, y) then self:set(item.entry.key, b.choice[1]) end
        end
    elseif item.kind == "group" and item.buttons then
        if inside(item.buttons.hide, x, y) then
            HudSettings.setGroupHidden(num, item.group, not HudSettings.groupHidden(num, item.group))
        elseif inside(item.buttons.all, x, y) or inside(item.buttons.none, x, y) then
            local on = inside(item.buttons.all, x, y)
            -- Every stat of the group at once, saved once.
            local changes = {}
            for _, metric in ipairs(self.metricList or HudSettings.metrics(num)) do
                if metric.group == item.group or metric.subKey == item.group then
                    local mode = HudSettings.mode(num, metric)
                    if on and mode == "off" then changes[#changes + 1] = {metric, Metrics.defaults[metric.id] or "auto"}
                    elseif not on and mode ~= "off" then changes[#changes + 1] = {metric, "off"} end
                end
            end
            -- (Ticking all in a hidden group shows the group too, in the same save.)
            local also = (on and HudSettings.groupHidden(num, item.group)) and {{"group." .. item.group, nil}} or nil
            if #changes > 0 or also then HudSettings.setModes(num, changes, also) end
        end
        self:sync()
    elseif item.kind == "stat" then
        local metric = item.metric
        local mode = HudSettings.mode(num, metric)
        if inside(item.check, x, y) then
            HudSettings.setMode(num, metric, mode == "off" and ((Metrics.defaults[metric.id] ~= nil and Metrics.defaults[metric.id]) or "auto") or "off")
        elseif inside(item.mode, x, y) then
            local nextMode = {auto = "always", always = "problem", problem = "auto", off = "auto"}
            HudSettings.setMode(num, metric, nextMode[mode])
        elseif inside(item.dir, x, y) then
            HudSettings.setDirection(num, metric, HudSettings.direction(num, metric) == "left" and "need" or "left")
        end
        self:sync()
    elseif item.kind == "warning" and item.reset and inside(item.reset, x, y) then
        HudSettings.setWarn(num, item.metric, nil)
    end
end

-- A setting changed here: saved, and the panels follow (made or removed).
function Studio:set(key, value)
    local Hud = require "AutoMindful/Hud/Hud"
    local entry = HudSettings.byKey[key]
    Hud.set(self.player, key, (entry and value == entry.default) and nil or value)
end

function Studio:sync()
    local Hud = require "AutoMindful/Hud/Hud"
    Hud.sync(self.player)
end

function Studio:release(x, y)
    local press = self.press
    self.press = nil
    if not press then return true end
    if press.kind == "slider" then
        HudSettings.save(self.playerNum)
    elseif press.kind == "window" then
        local store = HudSettings.store(self.playerNum)
        store["studio.x"], store["studio.y"] = math.floor(self:getX()), math.floor(self:getY())
        HudSettings.save(self.playerNum)
    elseif press.kind == "stat" then
        if press.dragging then
            self.press = press
            local target, after = self:dropTarget()
            self.press = nil
            if target and target ~= press.item then
                HudSettings.place(self.playerNum, press.item.metric, (not after) and target.metric or nil)
            end
        elseif x and y then
            self:click(press.item, x, y)
        end
    elseif press.kind == "group" then
        if press.dragging then
            self.press = press
            local target, after = self:groupDropTarget()
            self.press = nil
            local item = press.item
            if target and target ~= item then
                HudSettings.reorder(self.playerNum, item.scope, item.group, (not after) and target.group or nil)
            end
        elseif x and y then
            self:click(press.item, x, y)
        end
    end
    return true
end

function Studio:onMouseUpOutside(x, y)
    self.downHere = nil
    if self.press then self:release(nil, nil) end
end

function Studio:onMouseMove() if self.press then self:track() end end
function Studio:onMouseMoveOutside() if self.press then self:track() end end

function Studio:onMouseWheel(delta)
    self.scroll = self.scroll + delta * (self.line + 10) * 2
    self:clampScroll()
    return true
end

-- Right-click a row: back to its default.
function Studio:onRightMouseUp(x, y)
    local num, item = self.playerNum, self:itemAt(x, y)
    if not item then return true end
    if item.entry then
        self:set(item.entry.key, nil)
    elseif item.kind == "stat" then
        local store = HudSettings.store(num)
        store["mode." .. item.metric.id], store["show." .. item.metric.id], store["pin." .. item.metric.id], store["dir." .. item.metric.id] = nil, nil, nil, nil
        HudSettings.save(num)
        HudSettings.revision = (HudSettings.revision or 0) + 1
        self:sync()
    elseif item.kind == "warning" then
        HudSettings.setWarn(num, item.metric, nil)
    elseif item.kind == "group" then
        HudSettings.setGroupHidden(num, item.group, false)
        self:sync()
    end
    return true
end

-- ---------------------------------------------------------------- tips
function Studio:tipFor(item)
    if not item or (self.press and self.press.dragging) then return self:hideTip() end
    -- A choice's tip names the button under the pointer: worked out again when that changes.
    local sub = nil
    if item.kind == "choice" then
        local mx, my = self:getMouseX(), self:getMouseY()
        for index, b in ipairs(item.buttons or {}) do
            if b.y and mx >= b.x and mx < b.x + b.w and my >= b.y and my < b.y + self.line + 6 then sub = index end
        end
    end
    local same = self.tipItem == item and self.tipRevision == HudSettings.revision and self.tipSub == sub
    if same and self.tipEmpty then return self:hideTip() end
    if not same then
        self.tipText0 = self:tipText(item)
        self.tipItem, self.tipRevision, self.tipSub, self.tipEmpty = item, HudSettings.revision, sub, self.tipText0 == nil
        if self.tip and self.tipText0 then self.tip.description = self.tipText0 end
    end
    local text = self.tipText0
    if not text then return self:hideTip() end
    if not self.tip then
        self.tip = ISToolTip:new()
        self.tip:initialise()
        self.tip:addToUIManager()
        self.tip:setOwner(self)
        self.tip:setAlwaysOnTop(true)
    end
    self.tip.description = text
    self.tip:setVisible(true)
    self.tip:setDesiredPosition(getMouseX() + 22, getMouseY() + 22)
end

function Studio:hideTip() if self.tip then self.tip:setVisible(false) end end

function Studio:tipText(item)
    local c, num = Theme.colors, self.playerNum
    local lines
    if item.entry then
        local entry = item.entry
        lines = {{{entry.label, c.text}}, {{entry.tip or "", c.muted}}}
        if entry.kind == "choice" then
            local mx, my = self:getMouseX(), self:getMouseY()
            for _, b in ipairs(item.buttons or {}) do
                if b.y and inside({b.x, b.y, b.w, self.line + 6}, mx, my) and b.choice[3] then
                    lines[#lines + 1] = {{b.choice[2] .. ": ", c.text}, {b.choice[3], c.muted}}
                end
            end
        end
        lines[#lines + 1] = {{"Default: " .. HudSettings.label(entry.key, entry.default) .. ". Right-click to put it back.", c.faint}}
    elseif item.kind == "stat" or item.kind == "warning" then
        local metric = item.metric
        local flipped = HudSettings.flipped(num, metric)
        lines = {{{Metrics.labelFor(metric, flipped), c.text}}}
        if flipped then lines[#lines + 1] = {{"(its bar counts down: full when all is well)", c.faint}} end
        lines[#lines + 1] = {{metric.about or "", c.muted}}
        local value = self:valueOf(metric)
        if value then lines[#lines + 1] = {{"Now ", c.muted}, {Metrics.text(metric, value, flipped, self.player), c.text}} end
        if item.kind == "stat" then
            local mode = HudSettings.mode(num, metric)
            for _, m in ipairs(HudSettings.modes) do
                if m[1] == mode then lines[#lines + 1] = {{m[2] .. ": ", c.text}, {m[3], c.muted}} end
            end
            lines[#lines + 1] = {{"Hold it a moment, then drag to reorder; right-click to put it back.", c.faint}}
        else
            lines[#lines + 1] = {{"Past this line its colour turns and Only show problems shows it. Right-click for the moodle's own line.", c.faint}}
        end
    elseif item.kind == "group" then
        lines = {{{item.label or item.group, c.text}},
            {{Metrics.groupAbout[item.group] or ("The skills in " .. (item.label or item.group) .. ", from the game's own list."), c.muted}},
            {{"Shown or Hidden: the whole group on the panel. All or None: tick every stat in it, or none.", c.faint}}}
        if self.tab == "stats" then lines[#lines + 1] = {{"Hold it a moment, then drag to put it in order; right-click to show it again.", c.faint}} end
    else
        return nil
    end
    return Theme.rich(lines)
end

function Studio:close()
    self:hideTip()
    if self.tip then self.tip:removeFromUIManager(); self.tip = nil end
    self:setVisible(false)
    self:removeFromUIManager()
    if Studio.windows[self.playerNum] == self then Studio.windows[self.playerNum] = nil end
    return true
end

-- Open the window for a survivor (on a tab), or bring it forward.
function Studio.open(player, tab)
    local num = player:getPlayerNum()
    local window = Studio.windows[num]
    if not window or window.player ~= player then
        if window then window:close() end
        window = Studio:new(player)
        window:initialise()
        window:addToUIManager()
        Studio.windows[num] = window
    end
    if tab then window.tab, window.scroll = tab, 0 end
    window:setVisible(true)
    if window.bringToTop then window:bringToTop() end
    return window
end

return Studio
