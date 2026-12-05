-- The Body figure: the survivor's outline (male or female, as they are) with
-- each hurt part tinted by its worst wound, a bleeding part pulsing, and a
-- badge for what colour alone cannot say (! bleeding, B bite, * glass or a
-- bullet, ~ infected, D deep wound, / broken, ^ burn, x dirty dressing; the
-- two worst), and the survivor's health as a bar. Hover a part for its wounds
-- in words and Second Nature's plan for it; right-click it for the game's own
-- treatment menu; click it for the Health tab; hold to move, drag the corner
-- grip to resize. By default it shows only while something needs care, and
-- stays a little after. A piece of the core's HUD (Body.piece): the frame
-- (moving, the grip, docking beside the Vitals panel, the title bar, the hover
-- tip) is the core's; this reads the wounds (one state per local survivor,
-- Body.stateOf, kept while the figure is not shown) and draws the figure.
local CoreHud = require "SecondNature/Core/UI/Hud"
local Menu = require "SecondNature/Core/UI/Menu"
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

local Body = {}
Body.__index = Body
Body.refreshMs = 250
Body.woundsMs = 1000
-- How long "When hurt" keeps the figure up after the last wound needing care.
Body.lingerMs = 20000
Body.pulseMs = 1200
Body.pad = 8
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
local function heightFor(num, line)
    return math.floor((tonumber(HudSettings.get(num, "bodySize")) or 190) * math.max(1, (line or Theme.line()) / 16) + 0.5)
end

-- (The figure's size grows with the font: a grip drag is scaled back.)
function Body:sizeScale() return math.max(1, (self.line or Theme.line()) / 16) end

-- The figure keeps its shape, so a grip drag counts in height: across (scaled
-- to the figure's height) and down. Both growing, the corner follows the one
-- that went further; both shrinking, likewise; one each way, they add up. It
-- changes smoothly wherever the pointer goes.
function Body.sizeDelta(dx, dy)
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

-- What the figure shows for a survivor, kept per local player (a new survivor in the slot starts afresh), shown or
-- not: the wounds are read while it is hidden too, so it knows when to come up. `ui` is the frame it is drawn in.
local states = {}
function Body.stateOf(player)
    local num = player:getPlayerNum()
    local state = states[num]
    if not state or state.player ~= player then
        state = setmetatable({player = player, playerNum = num, wounds = {}, byType = {}, others = {},
            nextRefresh = 0, nextWounds = 0, hurtUntil = 0, nextTip = 0}, Body)
        states[num] = state
    end
    return state
end

-- The width the figure takes beside the Vitals panel: as last laid out, else the figure at its size and its padding.
function Body.widthOf(player, line)
    local state = Body.stateOf(player)
    if state.w then return state.w end
    local height = heightFor(state.playerNum, line)
    return math.floor(height * Regions.canvas[1] / Regions.canvas[2] + 0.5) + 2 * Body.pad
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
    if sign ~= self.sign or now >= self.nextTip then self.sign, self.nextTip, self.tipPart = sign, now + 5000, nil end
end

-- The figure and its wounds, read again once a second (or when a setting changed).
function Body:read(now)
    local figure = figureOf(self.player)
    if figure ~= self.figure or now >= self.nextWounds or self.readRevision ~= HudSettings.revision then
        self.figure, self.nextWounds, self.readRevision = figure, now + Body.woundsMs, HudSettings.revision
        self:readWounds(now)
    end
end

-- Whether the figure shows: always, never, or while hurt (and a little after),
-- and never hidden from under the pointer or an open menu.
function Body:wanted(now, ui)
    local mode = HudSettings.get(self.playerNum, "body")
    if mode == "off" then return false end
    self:read(now)
    if mode == "always" then return true end
    if now < self.hurtUntil then return true end
    if not ui then return false end
    if ui.press or ui:isMouseOver() then return true end
    return self:menuUp(ui)
end

-- A menu opened from the figure (the treatment menu or the quick menu) still open.
function Body:menuUp(ui)
    local menu = getPlayerContextMenu and getPlayerContextMenu(self.playerNum)
    return menu ~= nil and menu.origin == ui and select(2, pcall(menu.getIsVisible, menu)) == true
end

-- Every frame, from the frame's size: the wounds at their pace, laid out again at the refresh rate, while the grip is
-- dragged, or when a setting changed.
function Body:refresh(ui)
    self.ui, self.line, self.font, self.skin = ui, ui.line, ui.font, HudSettings.look(self.playerNum)
    local now = getTimestampMs()
    if now < self.nextRefresh and self.revision == HudSettings.revision and self.titleH == ui.titleH then
        if self.sizeDirty then
            self.sizeDirty = nil
            self:layout()
        end
        return
    end
    self.sizeDirty, self.titleH = nil, ui.titleH
    self.nextRefresh = now + Body.refreshMs
    self:read(now)
    self.revision = HudSettings.revision
    self:layout()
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
    local titleH = self.ui.titleH
    if titleH > 0 then width = math.max(width, Theme.width("BODY", font) + Theme.width(self.summary, font) + 32) end
    self.w = width
    local top0 = titleH > 0 and (titleH + 4) or pad
    self.figureX = math.floor((width - self.figureWidth) / 2)
    self.figureY = top0 + (barAt == "above" and barRow or 0)
    local below = self.figureY + height + 4
    self.othersY = below + (barAt == "below" and barRow or 0)
    self.h = self.othersY + #self.others * (line + 2) + pad - 4
    if barAt ~= "off" then
        local textW = Theme.width("100%", font) + 6
        self.bar = {x = pad, y = (barAt == "above" and top0 or below) + math.floor((line - 6) / 2), w = width - 2 * pad - textW, h = 6,
            textX = width - pad, textY = barAt == "above" and top0 or below}
    else
        self.bar = nil
    end
    -- What render draws, placed once here: each hurt part's box and colour,
    -- each badge's centre, the health bar's colour.
    local regions, scale = Regions[self.figure], self.scale
    self.tones = HudSettings.tones(num)
    local hs = health >= 75 and 0.25 * (100 - health) / 25 or 0.25 + 0.75 * math.min(1, (75 - health) / 75)
    self.healthColor = require("SecondNature/Autopilot/Hud/Vitals").colourInto(self.healthColor or {}, self.skin, hs)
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

function Body.otherLine(wound) return (wound.glyph and wound.glyph .. " " or "") .. wound.name end

-- The figure as laid out, in the frame (the title bar, its status, the grip and the hint are the frame's).
function Body:render()
    local figure, scale, ui = self.figure, self.scale, self.ui
    if not figure or not scale or not self.tinted or not self.skin or not ui then return end
    local look, font, line = self.skin, self.font, self.line
    local theme, ds = look.theme, self.drawStyle
    local base, outline = texture(figure, "body"), texture(figure, "outline")
    local fx, fy, fw, fh = self.figureX, self.figureY, self.figureWidth, self.figureHeight
    local muted = theme.muted
    if base and ds.fill > 0 then ui:drawTextureScaled(base, fx, fy, fw, fh, ds.fill, muted.r, muted.g, muted.b) end
    local hovered = (ui:isMouseOver() and not ui.press and not ui.passing) and self:partAt(ui:getMouseX(), ui:getMouseY()) or nil
    local pulse = 0.5 + 0.5 * math.sin(getTimestampMs() / Body.pulseMs * 2 * math.pi)
    for _, item in ipairs(self.tinted) do
        local tex, wound, c = texture(figure, item.name), item.wound, item.color
        if tex then
            local alpha = wound.bleeding and (0.45 + 0.5 * pulse) or (wound.tone == "good" and ds.healing or ds.hurt)
            ui:drawTextureScaled(tex, item.x, item.y, item.w, item.h, alpha, c.r, c.g, c.b)
        end
    end
    local box = hovered and Regions[figure][hovered]
    local tex = box and texture(figure, hovered)
    if tex then ui:drawTextureScaled(tex, fx + box[1] * scale, fy + box[2] * scale, box[3] * scale, box[4] * scale, 0.22, 1, 1, 1) end
    if outline then ui:drawTextureScaled(outline, fx, fy, fw, fh, ds.outline, theme.text.r, theme.text.g, theme.text.b) end
    -- Badges on top of everything, centred on their part: a light glyph on a
    -- dark chip, readable on any tint without hiding it.
    for _, badge in ipairs(self.badges) do
        Style.box(ui, badge.x - badge.w / 2, badge.y, badge.w, line, 4, 0.78, theme.bg)
        Style.edge(ui, badge.x - badge.w / 2, badge.y, badge.w, line, 4, 0.9, badge.color)
        ui:drawTextCentre(badge.glyph, badge.x, badge.y, 0.97, 0.96, 0.94, 1, font)
    end
    local bar = self.bar
    if bar then
        local track, c = theme.track, self.healthColor
        Style.pill(ui, bar.x, bar.y, bar.w, bar.h, track.a, track)
        Style.pill(ui, bar.x, bar.y, bar.w * math.max(0, math.min(1, self.health / 100)), bar.h, 1, c)
        Style.text(ui, self.healthText, bar.textX, bar.textY, self.healthFine and theme.text or c, 0.95, font, "right", look.shadow)
    end
    local y = self.othersY
    for _, wound in ipairs(self.others) do
        local tone = self.tones[wound.tone] or theme.text
        if hovered == wound.type then Style.box(ui, 3, y, self.w - 6, line + 2, 4, theme.hover.a, theme.hover) end
        Style.text(ui, wound.lineText or wound.name, Body.pad, y + 1, tone, 1, font, nil, look.shadow)
        y = y + line + 2
    end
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

-- Treat all, as the first of what the figure adds to its frame's menu: one request for every wound, greyed out with
-- the reason while it may not start (CareMenu's words and count).
function Body.treatAllEntry(player)
    local count, tips = CareMenu.treatable(player)
    if count == 0 then return nil end
    local allowed, why = Treat.allowed(player)
    return {id = "treatAll", label = Theme.brand .. ": treat all " .. count .. (count == 1 and " wound" or " wounds"), icon = "Item_Backpack_MedicalBlue",
        disabled = not allowed and (why or "") or nil,
        tooltip = (allowed and "" or (why .. " <LINE> ")) .. "Every wound in turn, most dangerous first: <LINE> " .. table.concat(tips, " <LINE> "),
        run = function() Treat.request(player, nil) end}
end

-- Right-click a part: the game's own menu for it (every treatment the game and
-- other mods offer, Second Nature's chained in), with the HUD's entries in a
-- submenu at the end; where the game has none to give, Second Nature's own
-- entries. Anywhere else on the figure, or paused (the game treats nothing
-- then): the frame's menu, which the figure's menuUp keeps it up for.
function Body:rightClick(ui, x, y)
    local Hud = require "SecondNature/Autopilot/Hud/Hud"
    local num = self.playerNum
    local typeName = self:partAt(x, y)
    local part = typeName and self:part(typeName)
    local speed = UIManager and UIManager.getSpeedControls and UIManager.getSpeedControls()
    local paused = speed and speed:getCurrentGameSpeed() == 0 and not (getDebug and getDebug())
    if not part or paused then
        local menu = Menu.open(num, CoreHud.entries(ui), {module = "autopilot", playerIndex = num, frame = ui}, getMouseX(), getMouseY())
        if menu then menu.origin = ui end
        return true
    end
    -- The part's own menu has Treat all already.
    if CareMenu.openGameMenu(self.player, part, ui) then
        Hud.submenu(getPlayerContextMenu(num), ui, {treatAll = true})
        return true
    end
    local menu = ISContextMenu.get(num, getMouseX(), getMouseY())
    menu.origin = ui
    CareMenu.fill(menu, self.player, part)
    CareMenu.treatAll(menu, self.player)
    Hud.submenu(menu, ui, {treatAll = true})
    return true
end

-- The hover tip for the part under a point of the figure: made again only when the part changes (or the wounds do).
function Body:tipAt(x, y)
    local part = self:partAt(x, y)
    if not part then return nil end
    if self.tipPart ~= part then self.tipPart, self.tipText = part, self:tipFor(part) end
    return self.tipText
end

local function hud() return require "SecondNature/Autopilot/Hud/Hud" end
local function stateOf(character) return Body.stateOf(character) end

-- The piece, for Core/UI/Hud: docked beside the Vitals panel from the start (alone, under the game's buttons), shown by
-- the Body figure setting, its size its own (the figure size setting, which the grip changes keeping the figure's
-- shape), its look the HUD's theme. Its click, tip and right-click take the content's coordinates, the figure the
-- frame's (title bar included).
function Body.piece()
    return {
        title = "BODY", home = {70, 120}, dock = "autopilot.vitals|right",
        wanted = function(character, frame) return stateOf(character):wanted(getTimestampMs(), frame) end,
        look = function(character) return hud().look(character:getPlayerNum()) end,
        size = function(frame, character)
            local state = stateOf(character)
            state:refresh(frame)
            return state.w, math.max(1, state.h - frame.titleH)
        end,
        status = function(frame, character)
            local state = stateOf(character)
            if not state.summary then return nil end
            return state.summary, state.summary:find("need") and state.tones and state.tones.warn or state.skin.theme.muted
        end,
        draw = function(frame, character)
            local state = stateOf(character)
            state.ui = frame
            state:render()
        end,
        click = function(frame, character, x, y) stateOf(character):clicked(x, y + frame.titleH) end,
        tip = function(frame, character, x, y) return stateOf(character):tipAt(x, y + frame.titleH) end,
        rightClick = function(frame, character, x, y) return stateOf(character):rightClick(frame, x, y + frame.titleH) end,
        menu = function(character)
            local entries = hud().entries(character, "body")
            local treat = Body.treatAllEntry(character)
            if treat then table.insert(entries, 1, treat) end
            return entries
        end,
        hide = function(character) hud().set(character, "body", "off") end,
        resize = {
            begin = function(frame, character)
                local state = stateOf(character)
                return {size = tonumber(HudSettings.get(state.playerNum, "bodySize")) or HudSettings.byKey.bodySize.default, scale = state:sizeScale()}
            end,
            -- The figure keeps its shape, so a drag counts in height (Body.sizeDelta). Live, and saved when let go.
            drag = function(frame, character, start, dx, dy)
                local state = stateOf(character)
                local entry = HudSettings.byKey.bodySize
                local value = HudSettings.clampSlider(entry, start.size + Body.sizeDelta(dx, dy) / start.scale)
                if value ~= (tonumber(HudSettings.get(state.playerNum, "bodySize")) or entry.default) then
                    HudSettings.live(state.playerNum, "bodySize", value ~= entry.default and value or nil)
                    state.sizeDirty = true
                end
            end,
            done = function(frame, character) HudSettings.setMany(character:getPlayerNum(), {}) end,
            reset = function(frame, character) HudSettings.set(character:getPlayerNum(), "bodySize", nil) end,
            changed = function(frame, character) return not HudSettings.isDefault(character:getPlayerNum(), "bodySize") end,
        },
    }
end

return Body
