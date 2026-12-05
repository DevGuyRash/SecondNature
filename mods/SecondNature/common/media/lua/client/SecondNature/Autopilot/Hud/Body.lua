-- The Body figure: the survivor's outline (male or female, as they are) with
-- each hurt part tinted by its worst wound, a bleeding part pulsing, and a
-- badge for what colour alone cannot say (! bleeding, B bite, * glass or a
-- bullet, ~ infected, D deep wound, / broken, ^ burn, x dirty dressing; the
-- two worst), and the survivor's health as a bar. Hover a part for its wounds
-- in words and Second Nature's plan for it; right-click it for the game's own
-- treatment menu; click it for the Health tab; hold to move, drag the corner
-- grip to resize. By default it shows only while something needs care, and
-- stays a little after.
local Panel = require "SecondNature/Autopilot/Hud/Panel"
local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
local Regions = require "SecondNature/Autopilot/Hud/BodyRegions"
local Wounds = require "SecondNature/Autopilot/Wounds"
local Treat = require "SecondNature/Autopilot/Treat"
local CareMenu = require "SecondNature/Autopilot/CareMenu"
local FirstAid = require "SecondNature/Autopilot/FirstAid"
local Clock = require "SecondNature/Autopilot/Clock"
local Theme = require "SecondNature/Autopilot/Theme"
local Style = require "SecondNature/Autopilot/Hud/Style"
local colors = Theme.colors

local Body = Panel:derive("SecondNatureBody")
Body.refreshMs = 250
Body.woundsMs = 1000
-- How long "When hurt" keeps the figure up after the last wound needing care.
Body.lingerMs = 20000
Body.pulseMs = 1200
Body.pad = 8
Body.sizeKey, Body.sizeAxis = "bodySize", "y"
-- How each figure style draws: the whole figure's fill and outline, and a
-- hurt part's fill (a part that is only healing is softer).
Body.styles = {
    silhouette = {fill = 0.20, outline = 0.70, hurt = 0.85, healing = 0.45},
    outline = {fill = 0.0, outline = 0.85, hurt = 0.80, healing = 0.40},
    solid = {fill = 0.45, outline = 0.55, hurt = 0.95, healing = 0.60},
}


local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- The figure's height in pixels: the chosen size, grown with a larger font.
local function heightFor(num)
    return math.floor((tonumber(HudSettings.get(num, "bodySize")) or 190) * math.max(1, Theme.line() / 16) + 0.5)
end

-- (The figure's size grows with the font: a grip drag is scaled back.)
function Body:sizeScale() return math.max(1, Theme.line() / 16) end

-- The figure keeps its shape, so a grip drag counts in height: across (scaled
-- to the figure's height) and down. Both growing, the corner follows the one
-- that went further; both shrinking, likewise; one each way, they add up. It
-- changes smoothly wherever the pointer goes.
function Body:sizeDelta(press, dx, dy)
    local across = dx * Regions.canvas[2] / Regions.canvas[1]
    if across >= 0 and dy >= 0 then return math.max(across, dy) end
    if across <= 0 and dy <= 0 then return math.min(across, dy) end
    return across + dy
end

local function figureOf(player) return read(function() return player:isFemale() end, false) and "female" or "male" end

-- Textures per figure and part, found once (a texture still loading is asked for again).
local textures = {}
local function texture(figure, name)
    local set = textures[figure]
    if not set then set = {}; textures[figure] = set end
    local tex = set[name]
    if not tex then
        tex = Theme.file("media/ui/SecondNature/hud/" .. figure .. "/" .. name .. ".png")
        set[name] = tex
    end
    return tex
end

function Body:new(player)
    local num = player:getPlayerNum()
    local height = heightFor(num)
    local width = math.floor(height * Regions.canvas[1] / Regions.canvas[2] + 0.5)
    -- Docked beside the Vitals panel by default; alone, under the game's buttons.
    local o = Panel.new(self, player, "body", 70, 120, width + 2 * Body.pad, height + 2 * Body.pad)
    o.wounds, o.byType, o.others = {}, {}, {}
    o.nextRefresh, o.nextWounds, o.hurtUntil, o.nextTip = 0, 0, 0, 0
    return o
end

-- Hidden until its first update says otherwise (no empty box for a frame).
function Body:initialise()
    Panel.initialise(self)
    self:setVisible(false)
end

-- A part needs care when its worst wound is bad or a warning. Stitches or a
-- splint only waiting to come off, a clean dressing, a healing burn: not.
local function needsCare(wound) return wound.tone == "bad" or wound.tone == "warn" end

-- The wounds now, keyed by the part's type; types the figure has no region for
-- (another mod's) are listed under it instead.
function Body:readWounds(now)
    local regions = Regions[self.figure]
    local list = Wounds.read(self.player)
    local byType, others, hurt, sign = {}, {}, false, {}
    for _, wound in ipairs(list) do
        -- The two worst badges, worst first (the tags come worst first).
        local glyphs = ""
        for _, tag in ipairs(wound.tags) do
            if tag.glyph and #glyphs < 2 and not glyphs:find(tag.glyph, 1, true) then glyphs = glyphs .. tag.glyph end
        end
        wound.glyph = glyphs ~= "" and glyphs or nil
        wound.bleeding = read(function() return wound.part:bleeding() end, false)
        if regions[wound.type] then byType[wound.type] = wound else others[#others + 1] = wound end
        hurt = hurt or needsCare(wound)
        sign[#sign + 1] = wound.type .. wound.tone .. #wound.tags .. (wound.glyph or "")
    end
    self.wounds, self.byType, self.others = list, byType, others
    if hurt then self.hurtUntil = now + Body.lingerMs end
    -- The tooltip (and the plan in it, which looks around for supplies) is
    -- worked out again when the wounds change, else every few seconds.
    sign = table.concat(sign, "|")
    if sign ~= self.sign or now >= self.nextTip then self.sign, self.nextTip, self.tipKey = sign, now + 5000, nil end
end

-- Whether the figure shows: always, never, or while hurt (and a little after),
-- and never hidden from under the pointer or an open menu.
function Body:wanted(now)
    local mode = HudSettings.get(self.playerNum, "body")
    if mode == "always" then return true end
    if mode == "off" then return false end
    if now < self.hurtUntil or self.press then return true end
    if self:getIsVisible() and self:isMouseOver() then return true end
    return self:getIsVisible() and self:menuUp()
end

-- A menu opened from the figure (the treatment menu or the quick menu) still open.
function Body:menuUp()
    local menu = getPlayerContextMenu and getPlayerContextMenu(self.playerNum)
    return menu ~= nil and menu.origin == self and select(2, pcall(menu.getIsVisible, menu)) == true
end

function Body:update()
    if not Panel.update(self) then return end
    local now = getTimestampMs()
    if now < self.nextRefresh and self.revision == HudSettings.revision then
        -- Being resized: lay out again from the new size, nothing read again.
        if self.sizeDirty then
            self.sizeDirty = nil
            if self:getIsVisible() then self:layout() end
        end
        return
    end
    self.sizeDirty = nil
    self.nextRefresh = now + Body.refreshMs
    local figure = figureOf(self.player)
    if figure ~= self.figure or now >= self.nextWounds or self.revision ~= HudSettings.revision then
        self.figure, self.nextWounds = figure, now + Body.woundsMs
        self:readWounds(now)
    end
    self.revision = HudSettings.revision
    local show = self:wanted(now)
    if show ~= self:getIsVisible() then
        self:setVisible(show)
        if not show then self:hideTip() end
    end
    if show then self:layout() end
end

-- The size from the setting, the title and health bar, a line under the
-- figure for each part it has no place for, and kept inside the survivor's
-- part of the screen.
function Body:layout()
    local num, pad = self.playerNum, Body.pad
    local line, font = self.line, self.font
    local height = heightFor(num)
    self.scale = height / Regions.canvas[2]
    self.figureWidth, self.figureHeight = math.floor(Regions.canvas[1] * self.scale + 0.5), height
    self.drawStyle = Body.styles[HudSettings.get(num, "bodyStyle")] or Body.styles.silhouette
    self.badgesOn = HudSettings.get(num, "badges") == true
    -- The health bar: its own row above or below the figure.
    local barAt = HudSettings.get(num, "healthBar")
    local health = read(function() return self.player:getBodyDamage():getHealth() end, 100)
    self.health = health
    self.healthText = math.floor(health + 0.5) .. "%"
    local barRow = barAt ~= "off" and (line + 4) or 0
    local width = self.figureWidth + 2 * pad
    for _, wound in ipairs(self.others) do
        wound.lineText = Body.otherLine(wound)
        width = math.max(width, Theme.width(wound.lineText, font) + 2 * pad)
    end
    -- (Kahlua has no next(): count instead.)
    local care, any = 0, #self.others > 0
    for _, wound in pairs(self.byType) do
        any = true
        if needsCare(wound) then care = care + 1 end
    end
    for _, wound in ipairs(self.others) do if needsCare(wound) then care = care + 1 end end
    self.summary = care == 0 and (any and "Healing" or "Unhurt") or (care == 1 and "1 needs care" or (care .. " need care"))
    if self.titleH > 0 then width = math.max(width, Theme.width("BODY", font) + Theme.width(self.summary, font) + 32) end
    self:setWidth(width)
    local top0 = self.titleH > 0 and (self.titleH + 4) or pad
    self.figureX = math.floor((width - self.figureWidth) / 2)
    self.figureY = top0 + (barAt == "above" and barRow or 0)
    local below = self.figureY + height + 4
    self.othersY = below + (barAt == "below" and barRow or 0)
    self:setHeight(self.othersY + #self.others * (line + 2) + pad - 4)
    if barAt ~= "off" then
        local textW = Theme.width("100%", font) + 6
        self.bar = {x = pad, y = (barAt == "above" and top0 or below) + math.floor((line - 6) / 2), w = width - 2 * pad - textW, h = 6,
            textX = width - pad, textY = barAt == "above" and top0 or below}
    else
        self.bar = nil
    end
    local x, y = self:wantedPlace()
    self:setX(x); self:setY(y)
    self:clamp()
    self:arrangeDock()
    -- What render draws, placed once here: each hurt part's box and colour,
    -- each badge's centre, the health bar's colour.
    local regions, scale = Regions[self.figure], self.scale
    self.tones = HudSettings.tones(num)
    self.opacity = tonumber(HudSettings.get(num, "bodyOpacity")) or 0.72
    local hs = health >= 75 and 0.25 * (100 - health) / 25 or 0.25 + 0.75 * math.min(1, (75 - health) / 75)
    self.healthColor = require("SecondNature/Autopilot/Hud/Vitals").colourInto(self.healthColor or {}, self.look, hs)
    self.healthFine = hs < 0.25
    self.tinted, self.badges = {}, {}
    local fx, fy = self.figureX, self.figureY
    for name, wound in pairs(self.byType) do
        local box = regions[name]
        local item = {name = name, wound = wound, color = self.tones[wound.tone] or colors.muted,
            x = fx + box[1] * scale, y = fy + box[2] * scale, w = box[3] * scale, h = box[4] * scale}
        self.tinted[#self.tinted + 1] = item
        if wound.glyph and self.badgesOn then
            local bw = Theme.width(wound.glyph, font) + 6
            self.badges[#self.badges + 1] = {glyph = wound.glyph, x = item.x + item.w / 2, y = item.y + item.h / 2 - line / 2, w = bw, color = item.color}
        end
    end
end

-- The part under a point of the panel: the smallest box holding it, so a hand
-- wins over the forearm box it overlaps.
-- Each figure's parts as a list, made once: the hit test runs every frame the
-- pointer is over the figure, and walking a table by its keys allocates in
-- the game's Lua.
local partLists = {}
local function partList(figure)
    local list = partLists[figure]
    if not list then
        list = {}
        for name, box in pairs(Regions[figure] or {}) do list[#list + 1] = {name, box} end
        table.sort(list, function(a, b) return a[1] < b[1] end)
        partLists[figure] = list
    end
    return list
end

function Body:partAt(x, y)
    local scale = self.scale or 0
    if scale <= 0 or not self.figureX then return nil end
    local cx, cy = (x - self.figureX) / scale, (y - self.figureY) / scale
    local best, area
    local list = partList(self.figure or "male")
    for i = 1, #list do
        local name, box = list[i][1], list[i][2]
        if cx >= box[1] and cx < box[1] + box[3] and cy >= box[2] and cy < box[2] + box[4] then
            if not area or box[3] * box[4] < area then best, area = name, box[3] * box[4] end
        end
    end
    if best then return best end
    -- The lines under the figure: another mod's parts.
    local index = math.floor((y - self.othersY) / (self.line + 2)) + 1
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
    -- Nothing until the figure's art has loaded (no empty box for a frame or two).
    if not self.figure or not texture(self.figure, "body") or not self.look then return end
    self:drawFrame(self.opacity or 0.72)
end

function Body.otherLine(wound) return (wound.glyph and wound.glyph .. " " or "") .. wound.name end

function Body:render()
    local figure, scale = self.figure, self.scale
    if not figure or not scale or not self.tinted or not self.look then return end
    local look, font, line = self.look, self.font, self.line
    local theme, ds = look.theme, self.drawStyle
    self:drawTitle("BODY", self.summary, self.summary:find("need") and self.tones.warn or theme.muted)
    local base, outline = texture(figure, "body"), texture(figure, "outline")
    local fx, fy, fw, fh = self.figureX, self.figureY, self.figureWidth, self.figureHeight
    local muted = theme.muted
    if base and ds.fill > 0 then self:drawTextureScaled(base, fx, fy, fw, fh, ds.fill, muted.r, muted.g, muted.b) end
    local hovered = (self:isMouseOver() and not self.press and not self.passing) and self:partAt(self:getMouseX(), self:getMouseY()) or nil
    local pulse = 0.5 + 0.5 * math.sin(getTimestampMs() / Body.pulseMs * 2 * math.pi)
    for _, item in ipairs(self.tinted) do
        local tex, wound, c = texture(figure, item.name), item.wound, item.color
        if tex then
            local alpha = wound.bleeding and (0.45 + 0.5 * pulse) or (wound.tone == "good" and ds.healing or ds.hurt)
            self:drawTextureScaled(tex, item.x, item.y, item.w, item.h, alpha, c.r, c.g, c.b)
        end
    end
    local box = hovered and Regions[figure][hovered]
    local tex = box and texture(figure, hovered)
    if tex then self:drawTextureScaled(tex, fx + box[1] * scale, fy + box[2] * scale, box[3] * scale, box[4] * scale, 0.22, 1, 1, 1) end
    if outline then self:drawTextureScaled(outline, fx, fy, fw, fh, ds.outline, theme.text.r, theme.text.g, theme.text.b) end
    -- Badges on top of everything, centred on their part: a light glyph on a
    -- dark chip, readable on any tint without hiding it.
    for _, badge in ipairs(self.badges) do
        Style.box(self, badge.x - badge.w / 2, badge.y, badge.w, line, 4, 0.78, theme.bg)
        Style.edge(self, badge.x - badge.w / 2, badge.y, badge.w, line, 4, 0.9, badge.color)
        self:drawTextCentre(badge.glyph, badge.x, badge.y, 0.97, 0.96, 0.94, 1, font)
    end
    local bar = self.bar
    if bar then
        local track, c = theme.track, self.healthColor
        Style.pill(self, bar.x, bar.y, bar.w, bar.h, track.a, track)
        Style.pill(self, bar.x, bar.y, bar.w * math.max(0, math.min(1, self.health / 100)), bar.h, 1, c)
        Style.text(self, self.healthText, bar.textX, bar.textY, self.healthFine and theme.text or c, 0.95, font, "right", look.shadow)
    end
    local y = self.othersY
    for _, wound in ipairs(self.others) do
        local tone = self.tones[wound.tone] or theme.text
        if hovered == wound.type then Style.box(self, 3, y, self.width - 6, line + 2, 4, theme.hover.a, theme.hover) end
        Style.text(self, wound.lineText or wound.name, Body.pad, y + 1, tone, 1, font, nil, look.shadow)
        y = y + line + 2
    end
    self:drawGrip()
    self:drawHintBelow()
    self:showTip(hovered)
end

-- A part in words: its wounds worst first, when it heals and when the dressing
-- soaks through, then what Second Nature would do for it and what that uses.
function Body:tipFor(typeName)
    local c, tones = colors, HudSettings.tones(self.playerNum)
    local wound = self.byType[typeName]
    if not wound then
        for _, other in ipairs(self.others) do if other.type == typeName then wound = other end end
    end
    local part = self:part(typeName)
    local name = wound and wound.name or (part and FirstAid.partName(part)) or typeName
    local lines = {{{name, c.text}}}
    if not wound then
        lines[#lines + 1] = {{"No injuries.", tones.good}}
    else
        for _, tag in ipairs(wound.tags) do
            lines[#lines + 1] = {{(tag.glyph and tag.glyph .. " " or "- "), c.faint}, {tag.text, tones[tag.tone] or c.text}}
        end
        local function at(minutes, words, tone)
            local game, real = Clock.parts(minutes)
            lines[#lines + 1] = {{words, c.muted}, {game, tone}, {" (" .. real .. " real)", c.faint}}
        end
        if wound.boneSplinted then
            local game, real = Clock.parts(wound.boneSplinted)
            lines[#lines + 1] = {{"Bone mends in about ", c.muted}, {game, tones.good}, {" once splinted", c.muted}, {" (" .. real .. " real)", c.faint}}
            lines[#lines + 1] = {{"Unsplinted it takes " .. Clock.game(wound.bone) .. ".", c.faint}}
        elseif wound.bone then
            at(wound.bone, "Bone mends unsplinted in about ", tones.good)
        end
        if wound.healDressed then
            -- Undressed it heals many times slower: the time a dressing would give first.
            local game, real = Clock.parts(wound.healDressed)
            lines[#lines + 1] = {{wound.bone and "Wounds heal in about " or "Heals in about ", c.muted}, {game, tones.good}, {" once dressed", c.muted}, {" (" .. real .. " real)", c.faint}}
            lines[#lines + 1] = {{"Undressed it takes " .. Clock.game(wound.heal) .. ".", c.faint}}
        elseif wound.heal then
            at(wound.heal, wound.bone and "Wounds heal in about " or "Heals in about ", tones.good)
        end
        if wound.dirtyIn then at(wound.dirtyIn, "Dressing soaks through in about ", tones.warn) end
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
    return text .. " <LINE> " .. Theme.rich({{{"Right-click to treat, click for the Health tab, hold to move.", c.faint}}})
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
    if self.passing or not self.rightDown then self.rightDown = nil; return nil end
    self.rightDown = nil
    local Hud = require "SecondNature/Autopilot/Hud/Hud"
    local typeName = self:partAt(x, y)
    local part = typeName and self:part(typeName)
    self:hideTip()
    local speed = UIManager and UIManager.getSpeedControls and UIManager.getSpeedControls()
    local paused = speed and speed:getCurrentGameSpeed() == 0 and not (getDebug and getDebug())
    -- Off the figure, or paused (the game treats nothing then): the HUD's quick menu.
    if not part or paused then
        local menu = Hud.quickMenu(self.player, self)
        if menu then menu.origin = self end
        return true
    end
    if CareMenu.openGameMenu(self.player, part, self) then
        Hud.quickMenu(self.player, self, getPlayerContextMenu(self.playerNum))
        return true
    end
    local menu = ISContextMenu.get(self.playerNum, getMouseX(), getMouseY())
    menu.origin = self
    CareMenu.fill(menu, self.player, part)
    CareMenu.treatAll(menu, self.player)
    Hud.quickMenu(self.player, self, menu)
    return true
end

return Body
