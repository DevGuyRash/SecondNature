-- The Body figure: the survivor's outline (male or female, as they are) with
-- each hurt part tinted by its worst wound, a bleeding part pulsing, and a
-- small badge for what colour alone cannot say (! bleeding, * glass or a
-- bullet, ~ infected, / broken, x dirty dressing). Hover a part for its wounds
-- in words and Second Nature's plan for it; right-click it for the game's own
-- treatment menu; click it for the Health tab. By default it shows only while
-- something needs care, and stays a little after.
local Panel = require "AutoMindful/Hud/Panel"
local HudSettings = require "AutoMindful/Hud/HudSettings"
local Regions = require "AutoMindful/Hud/BodyRegions"
local Wounds = require "AutoMindful/Wounds"
local Treat = require "AutoMindful/Treat"
local CareMenu = require "AutoMindful/CareMenu"
local FirstAid = require "AutoMindful/FirstAid"
local Clock = require "AutoMindful/Clock"
local Theme = require "AutoMindful/Theme"
local colors = Theme.colors

local Body = Panel:derive("SecondNatureBody")
Body.refreshMs = 250
Body.woundsMs = 1000
-- How long "When hurt" keeps the figure up after the last wound needing care.
Body.lingerMs = 20000
Body.pulseMs = 1200
Body.pad = 6

local tones = {good = colors.good, warn = colors.warn, bad = colors.bad, muted = colors.muted}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- The figure's height in pixels: the chosen size, grown with a larger font.
local function heightFor(num)
    return math.floor((tonumber(HudSettings.get(num, "bodySize")) or 170) * math.max(1, Theme.line() / 16) + 0.5)
end

local function figureOf(player) return read(function() return player:isFemale() end, false) and "female" or "male" end

local function texture(figure, name) return Theme.file("media/ui/AutoMindful/hud/" .. figure .. "/" .. name .. ".png") end

function Body:new(player)
    local num = player:getPlayerNum()
    local height = heightFor(num)
    local width = math.floor(height * Regions.canvas[1] / Regions.canvas[2] + 0.5)
    -- By default just right of the Vitals panel, both under the game's buttons.
    local vitalsWidth = (tonumber(HudSettings.get(num, "width")) or 200) * math.max(1, Theme.line() / 16)
    local o = Panel.new(self, player, "body", 70 + math.floor(vitalsWidth) + 8, 120, width + 2 * Body.pad, height + 2 * Body.pad)
    o.wounds, o.byType, o.others = {}, {}, {}
    o.nextRefresh, o.nextWounds, o.hurtUntil = 0, 0, 0
    return o
end

-- A part needs care when any of its wounds is bad or a warning, or it is in danger.
local function needsCare(wound) return wound.danger > 0 or wound.tone == "bad" or wound.tone == "warn" end

-- The wounds now, keyed by the part's type; types the figure has no region for
-- (another mod's) are listed under it instead.
function Body:readWounds(now)
    local regions = Regions[self.figure]
    local list = Wounds.read(self.player)
    local byType, others, hurt = {}, {}, false
    for _, wound in ipairs(list) do
        wound.glyph = nil
        for _, tag in ipairs(wound.tags) do if tag.glyph then wound.glyph = tag.glyph; break end end
        wound.bleeding = read(function() return wound.part:bleeding() end, false)
        if regions[wound.type] then byType[wound.type] = wound else others[#others + 1] = wound end
        hurt = hurt or needsCare(wound)
    end
    self.wounds, self.byType, self.others = list, byType, others
    if hurt then self.hurtUntil = now + Body.lingerMs end
end

-- Whether the figure shows: always, never, or while hurt (and a little after),
-- and never hidden from under the pointer or an open menu.
function Body:wanted(now)
    local mode = HudSettings.get(self.playerNum, "body")
    if mode == "always" then return true end
    if mode == "off" then return false end
    if now < self.hurtUntil then return true end
    if self:getIsVisible() and self:isMouseOver() then return true end
    -- The menu opened from the figure: up until it closes.
    local menu = self.menuOpened and getPlayerContextMenu and getPlayerContextMenu(self.playerNum)
    self.menuOpened = (menu and read(function() return menu:getIsVisible() end, false)) or nil
    return self.menuOpened == true and self:getIsVisible()
end

function Body:update()
    if not Panel.update(self) then return end
    local now = getTimestampMs()
    if now < self.nextRefresh and self.revision == HudSettings.revision then return end
    self.nextRefresh = now + Body.refreshMs
    local figure = figureOf(self.player)
    if figure ~= self.figure or now >= self.nextWounds or self.revision ~= HudSettings.revision then
        self.figure, self.nextWounds = figure, now + Body.woundsMs
        self:readWounds(now)
        self.tipKey = nil
    end
    self.revision = HudSettings.revision
    local show = self:wanted(now)
    if show ~= self:getIsVisible() then
        self:setVisible(show)
        if not show then self:hideTip() end
    end
    if show then self:layout() end
end

-- The size from the setting, a line under the figure for each part it has no
-- place for, and kept inside the survivor's part of the screen.
function Body:layout()
    local line, pad = Theme.line(), Body.pad
    local height = heightFor(self.playerNum)
    self.scale = height / Regions.canvas[2]
    self.figureWidth, self.figureHeight = math.floor(Regions.canvas[1] * self.scale + 0.5), height
    local width = self.figureWidth + 2 * pad
    for _, wound in ipairs(self.others) do width = math.max(width, Theme.width(wound.name) + 2 * pad) end
    self:setWidth(width)
    self:setHeight(height + 2 * pad + #self.others * (line + 2))
    self:clamp()
end

-- The part under a point of the panel: the smallest box holding it, so a hand
-- wins over the forearm box it overlaps.
function Body:partAt(x, y)
    local regions = Regions[self.figure or "male"]
    local scale, pad = self.scale or 0, Body.pad
    if scale <= 0 then return nil end
    local cx, cy = (x - pad) / scale, (y - pad) / scale
    local best, area
    for name, box in pairs(regions) do
        if cx >= box[1] and cx < box[1] + box[3] and cy >= box[2] and cy < box[2] + box[4] then
            if not area or box[3] * box[4] < area then best, area = name, box[3] * box[4] end
        end
    end
    if best then return best end
    -- The lines under the figure: another mod's parts.
    local line = Theme.line()
    local index = math.floor((y - pad - self.figureHeight) / (line + 2)) + 1
    local wound = index >= 1 and self.others[index]
    return wound and wound.type or nil
end

-- The game's body part for a type name ("Hand_L").
function Body:part(typeName)
    local wound = self.byType[typeName]
    if wound then return wound.part end
    for _, other in ipairs(self.others) do if other.type == typeName then return other.part end end
    local kind = BodyPartType and BodyPartType.FromString and read(function() return BodyPartType.FromString(typeName) end, nil)
    return kind and read(function() return self.player:getBodyDamage():getBodyPart(kind) end, nil)
end

function Body:prerender()
    local opacity = tonumber(HudSettings.get(self.playerNum, "opacity")) or 0.6
    if opacity > 0 then self:drawRect(0, 0, self.width, self.height, opacity, 0.045, 0.047, 0.05) end
end

local function rgb(c) return c.r, c.g, c.b end
local outlineOffsets = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}}

function Body:render()
    local figure, scale, pad = self.figure, self.scale, Body.pad
    if not figure or not scale then return end
    local base, outline = texture(figure, "body"), texture(figure, "outline")
    local fw, fh = self.figureWidth, self.figureHeight
    if base then self:drawTextureScaled(base, pad, pad, fw, fh, 0.22, 0.75, 0.77, 0.8) end
    local hovered = self:isMouseOver() and self:partAt(self:getMouseX(), self:getMouseY()) or nil
    local pulse = 0.5 + 0.5 * math.sin(getTimestampMs() / Body.pulseMs * 2 * math.pi)
    local regions, line = Regions[figure], Theme.line()
    for name, box in pairs(regions) do
        local wound = self.byType[name]
        local x, y, w, h = pad + box[1] * scale, pad + box[2] * scale, box[3] * scale, box[4] * scale
        if wound or hovered == name then
            local tex = texture(figure, name)
            if tex then
                if wound then
                    local alpha = wound.bleeding and (0.45 + 0.5 * pulse) or (wound.tone == "good" and 0.45 or 0.85)
                    local r, g, b = rgb(tones[wound.tone] or colors.muted)
                    self:drawTextureScaled(tex, x, y, w, h, alpha, r, g, b)
                end
                if hovered == name then self:drawTextureScaled(tex, x, y, w, h, 0.18, 1, 1, 1) end
            end
        end
    end
    if outline then self:drawTextureScaled(outline, pad, pad, fw, fh, 0.75, 0.86, 0.87, 0.88) end
    -- Badges on top of everything, centred on their part: a light glyph with a
    -- dark outline, readable on any tint without hiding it.
    for name, wound in pairs(self.byType) do
        local box = regions[name]
        if wound.glyph and box then
            local cx, cy = pad + (box[1] + box[3] / 2) * scale, pad + (box[2] + box[4] / 2) * scale - line / 2
            for _, d in ipairs(outlineOffsets) do
                self:drawTextCentre(wound.glyph, cx + d[1], cy + d[2], 0.05, 0.05, 0.06, 0.9, UIFont.Small)
            end
            self:drawTextCentre(wound.glyph, cx, cy, 0.97, 0.96, 0.94, 1, UIFont.Small)
        end
    end
    local y = pad + fh
    for _, wound in ipairs(self.others) do
        local tone = tones[wound.tone] or colors.text
        if hovered == wound.type then self:drawRect(2, y, self.width - 4, line + 2, 0.08, 1, 1, 1) end
        self:drawText((wound.glyph and wound.glyph .. " " or "") .. wound.name, pad, y + 1, tone.r, tone.g, tone.b, 1, UIFont.Small)
        y = y + line + 2
    end
    self:showTip(hovered)
end

-- A part in words: its wounds worst first, when it heals and when the dressing
-- soaks through, then what Second Nature would do for it and what that uses.
function Body:tipFor(typeName)
    local c = colors
    local wound = self.byType[typeName]
    if not wound then
        for _, other in ipairs(self.others) do if other.type == typeName then wound = other end end
    end
    local part = self:part(typeName)
    local name = wound and wound.name or (part and FirstAid.partName(part)) or typeName
    local lines = {{{name, c.text}}}
    if not wound then
        lines[#lines + 1] = {{"No injuries.", c.good}}
    else
        for _, tag in ipairs(wound.tags) do
            lines[#lines + 1] = {{(tag.glyph and tag.glyph .. " " or "- "), c.faint}, {tag.text, tones[tag.tone] or c.text}}
        end
        local function at(minutes, words, tone)
            local game, real = Clock.parts(minutes)
            lines[#lines + 1] = {{words, c.muted}, {game, tone}, {" (" .. real .. " real)", c.faint}}
        end
        if wound.heal then at(wound.heal, "Heals in about ", c.good) end
        if wound.dirtyIn then at(wound.dirtyIn, "Dressing soaks through in about ", c.warn) end
    end
    local text = Theme.rich(lines)
    if part and wound and needsCare(wound) then
        local plan = read(function() return Treat.plan(self.player, part) end, nil)
        if plan and plan.count > 0 then
            text = text .. " <LINE> " .. Theme.rich({{{Theme.brand .. " would: ", c.muted}, {Treat.cost(plan), c.text}}})
                .. " <LINE> " .. Treat.tip(plan)
        elseif plan and #plan.missing > 0 then
            text = text .. " <LINE> " .. Treat.tip(plan)
        end
    end
    return text .. " <LINE> " .. Theme.rich({{{"Right-click to treat, click for the Health tab.", c.faint}}})
end

-- Click: the game's Health tab, as its own Health button does.
function Body:clicked(x, y)
    if not self:partAt(x, y) then return end
    local info = getPlayerInfoPanel and getPlayerInfoPanel(self.playerNum)
    if info and info.toggleView and xpSystemText then info:toggleView(xpSystemText.health) end
end

-- Right-click a part: the game's own menu for it (every treatment the game and
-- other mods offer, Second Nature's chained in), with the HUD's settings at
-- the end; where the game has none to give, Second Nature's own entries.
-- Anywhere else on the panel: the HUD's quick menu.
function Body:onRightMouseUp(x, y)
    local Hud = require "AutoMindful/Hud/Hud"
    local typeName = self:partAt(x, y)
    local part = typeName and self:part(typeName)
    if not part then
        Hud.quickMenu(self.player, self)
        return true
    end
    self:hideTip()
    self.menuOpened = true
    if CareMenu.openGameMenu(self.player, part, self) then
        Hud.quickMenu(self.player, self, getPlayerContextMenu(self.playerNum))
        return true
    end
    local speed = UIManager and UIManager.getSpeedControls and UIManager.getSpeedControls()
    if speed and speed:getCurrentGameSpeed() == 0 then return true end
    local menu = ISContextMenu.get(self.playerNum, getMouseX(), getMouseY())
    menu.origin = self
    CareMenu.fill(menu, self.player, part)
    Hud.quickMenu(self.player, self, menu)
    return true
end

return Body
