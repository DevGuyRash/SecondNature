-- The Body figure: the survivor's outline (male or female, as they are) with
-- each hurt part tinted by its worst wound, a bleeding part pulsing, and a
-- badge for what colour alone cannot say (! bleeding, B bite, * glass or a
-- bullet, ~ infected, D deep wound, / broken, ^ burn, x dirty dressing; the
-- two worst). Hover a part for its wounds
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

-- Textures per figure and part, found once (a texture still loading is asked for again).
local textures = {}
local function texture(figure, name)
    local set = textures[figure]
    if not set then set = {}; textures[figure] = set end
    local tex = set[name]
    if not tex then
        tex = Theme.file("media/ui/AutoMindful/hud/" .. figure .. "/" .. name .. ".png")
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
    if now < self.hurtUntil then return true end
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
    if now < self.nextRefresh and self.revision == HudSettings.revision then return end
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

-- The size from the setting, a line under the figure for each part it has no
-- place for, and kept inside the survivor's part of the screen.
function Body:layout()
    local line, pad = Theme.line(), Body.pad
    local height = heightFor(self.playerNum)
    self.scale = height / Regions.canvas[2]
    self.figureWidth, self.figureHeight = math.floor(Regions.canvas[1] * self.scale + 0.5), height
    local width = self.figureWidth + 2 * pad
    for _, wound in ipairs(self.others) do
        wound.lineText = Body.otherLine(wound)
        width = math.max(width, Theme.width(wound.lineText) + 2 * pad)
    end
    self:setWidth(width)
    self:setHeight(height + 2 * pad + #self.others * (line + 2))
    local x, y = self:wantedPlace()
    self:setX(x); self:setY(y)
    self:clamp()
    self:arrangeDock()
    -- What render draws, placed once here: each hurt part's box and colour,
    -- each badge's centre.
    local regions, scale = Regions[self.figure], self.scale
    self.line, self.tones = line, HudSettings.tones(self.playerNum)
    self.opacity = tonumber(HudSettings.get(self.playerNum, "opacity")) or 0.6
    self.tinted, self.badges = {}, {}
    for name, wound in pairs(self.byType) do
        local box = regions[name]
        local item = {name = name, wound = wound, color = self.tones[wound.tone] or colors.muted,
            x = pad + box[1] * scale, y = pad + box[2] * scale, w = box[3] * scale, h = box[4] * scale}
        self.tinted[#self.tinted + 1] = item
        if wound.glyph then
            self.badges[#self.badges + 1] = {glyph = wound.glyph, x = item.x + item.w / 2, y = item.y + item.h / 2 - line / 2}
        end
    end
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
    -- Nothing until the figure's art has loaded (no empty box for a frame or two).
    if not self.figure or not texture(self.figure, "body") then return end
    local opacity = self.opacity or 0.6
    if opacity > 0 then self:drawRect(0, 0, self.width, self.height, opacity, 0.045, 0.047, 0.05) end
end

function Body.otherLine(wound) return (wound.glyph and wound.glyph .. " " or "") .. wound.name end
local outlineOffsets = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}}

function Body:render()
    local figure, scale, pad = self.figure, self.scale, Body.pad
    if not figure or not scale or not self.tinted then return end
    local base, outline = texture(figure, "body"), texture(figure, "outline")
    local fw, fh, line = self.figureWidth, self.figureHeight, self.line
    if base then self:drawTextureScaled(base, pad, pad, fw, fh, 0.22, 0.75, 0.77, 0.8) end
    local hovered = self:isMouseOver() and self:partAt(self:getMouseX(), self:getMouseY()) or nil
    local pulse = 0.5 + 0.5 * math.sin(getTimestampMs() / Body.pulseMs * 2 * math.pi)
    for _, item in ipairs(self.tinted) do
        local tex, wound, c = texture(figure, item.name), item.wound, item.color
        if tex then
            local alpha = wound.bleeding and (0.45 + 0.5 * pulse) or (wound.tone == "good" and 0.45 or 0.85)
            self:drawTextureScaled(tex, item.x, item.y, item.w, item.h, alpha, c.r, c.g, c.b)
        end
    end
    local box = hovered and Regions[figure][hovered]
    local tex = box and texture(figure, hovered)
    if tex then self:drawTextureScaled(tex, pad + box[1] * scale, pad + box[2] * scale, box[3] * scale, box[4] * scale, 0.18, 1, 1, 1) end
    if outline then self:drawTextureScaled(outline, pad, pad, fw, fh, 0.75, 0.86, 0.87, 0.88) end
    -- Badges on top of everything, centred on their part: a light glyph with a
    -- dark outline, readable on any tint without hiding it.
    for _, badge in ipairs(self.badges) do
        for _, d in ipairs(outlineOffsets) do
            self:drawTextCentre(badge.glyph, badge.x + d[1], badge.y + d[2], 0.05, 0.05, 0.06, 0.9, UIFont.Small)
        end
        self:drawTextCentre(badge.glyph, badge.x, badge.y, 0.97, 0.96, 0.94, 1, UIFont.Small)
    end
    local y = pad + fh
    for _, wound in ipairs(self.others) do
        local tone = self.tones[wound.tone] or colors.text
        if hovered == wound.type then self:drawRect(2, y, self.width - 4, line + 2, 0.08, 1, 1, 1) end
        self:drawText(wound.lineText or wound.name, pad, y + 1, tone.r, tone.g, tone.b, 1, UIFont.Small)
        y = y + line + 2
    end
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
    Hud.quickMenu(self.player, self, menu)
    return true
end

return Body
