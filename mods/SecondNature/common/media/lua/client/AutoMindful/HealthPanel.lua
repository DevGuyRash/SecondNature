-- Second Nature inside the game's own Health tab: a button to the Body tab,
-- a line on weight under the body, and the one-click care on each part's
-- right-click menu. Every hook calls the game's (and other mods') version
-- first; nothing is shown while the panel is looking after someone else.
require "ISUI/ISButton"
require "ISUI/ISToolTip"
local Clock = require "AutoMindful/Clock"
local FirstAid = require "AutoMindful/FirstAid"
local Nutrition = require "AutoMindful/Nutrition"
local Theme = require "AutoMindful/Theme"
local Treat = require "AutoMindful/Treat"
local colors = Theme.colors

AutoMindful = AutoMindful or {}
local Panel = AutoMindful.HealthPanel or {}
AutoMindful.HealthPanel = Panel
local shared = AutoMindful.healthPanelHook or {}
AutoMindful.healthPanelHook = shared

local function open(player, card)
    local window = AutoMindful.UI.open(player)
    window.focusCard = card
    window:show("body")
    window:invalidate(true)
end

local function tooltip(text)
    local tip = ISToolTip:new()
    tip:initialise()
    tip:setVisible(false)
    tip.description = text
    return tip
end

-- One line on nutrition for the strip under the body picture, longest
-- first: the line drops whole phrases to fit, never part of a word.
-- Each is plain text with the same in coloured spans: the weight, the band in
-- its colour, the trend in the Body tab's colour for it.
-- Drawn every frame: worked out once a second.
local summaryMs, summaries = 1000, {}
function Panel.summary(player)
    local now = getTimestampMs and getTimestampMs() or 0
    local kept = summaries[player]
    if kept and now >= kept.at and now - kept.at < summaryMs then return kept.texts, kept.tone, kept.candidates end
    local texts, tone, candidates = Panel.measureSummary(player)
    summaries[player] = {at = now, texts = texts, tone = tone, candidates = candidates}
    return texts, tone, candidates
end

function Panel.measureSummary(player)
    local s = Nutrition.read(player)
    if not s then return nil end
    local weight = string.format("%.1f kg", s.weight)
    local band = Nutrition.name(s.band):lower()
    local short = {weight .. ", " .. band, {{weight, colors.text}, {", ", colors.muted}, {band, colors[s.band.tone] or colors.muted}}}
    local candidates = {}
    if s.perDay ~= 0 then
        local trend = string.format("%s%.2f kg/day", s.perDay > 0 and "+" or "-", math.abs(s.perDay))
        -- The Body tab's colour for the trend (toward the goal or away), else the band's.
        local ok, tone = pcall(function()
            s.goal = require("AutoMindful/Diet").goal(player)
            return require("AutoMindful/Cards/Nutrition").trendTone(s)
        end)
        local spans = {short[2][1], short[2][2], short[2][3], {", ", colors.muted}, {trend, ok and tone or colors[s.band.tone] or colors.muted}}
        candidates[#candidates + 1] = {short[1] .. ", " .. trend, spans}
    end
    candidates[#candidates + 1] = short
    candidates[#candidates + 1] = {weight, {{weight, colors.text}}}
    local texts = {}
    for index, entry in ipairs(candidates) do texts[index] = entry[1] end
    return texts, s.band.tone, candidates
end

local function addButton(panel)
    if panel.secondNature or not panel.fitness then return end
    local font = UIFont.Small
    local label = Theme.brand
    local button = ISButton:new(panel.fitness:getRight() + 6, panel.fitness:getY(), Theme.width(label, font) + 16, panel.fitness:getHeight(),
        label, panel, function() open(panel.character, "nutrition") end)
    button:initialise()
    button:instantiate()
    button.tooltip = "Nutrition, wounds and what is coming up, in the Second Nature window."
    panel:addChild(button)
    panel.secondNature = button
end

-- Tones (good, warn, bad, muted) are colours of the same name.
local tones = colors

-- Each frame: the button right after Fitness (other mods line theirs up
-- after the last button; following them back would chase them off the
-- panel), the weight line in the bottom strip. Only the survivor's own panel.
local function decorate(panel)
    local button = panel.secondNature
    if not button then return end
    local mine = not panel.otherPlayer and panel.character and panel.character:isLocalPlayer()
    button:setVisible(mine and panel.fitness:getIsVisible())
    if not mine then return end
    button:setX(panel.fitness:getRight() + 6)
    button:setY(panel.fitness:getY())
    local texts, _, candidates = Panel.summary(panel.character)
    button.tooltip = (texts and (texts[1] .. ". ") or "") .. "Nutrition, wounds and what is coming up, in the Second Nature window."
    if candidates then
        -- Right of the game's own hint on the bottom line, never over it.
        local line = Theme.line()
        local hint = Theme.width(getText("IGUI_health_RightClickTreatement")) + 24
        local room = panel.width - hint - 8
        local y = panel.height - line - (UI_BORDER_SPACING or 5)
        for _, entry in ipairs(candidates) do
            local width = Theme.spansWidth(entry[2])
            if width <= room then
                local words = Theme.wrapSpans(entry[2], math.huge)[1] or {}
                for _, word in ipairs(words) do
                    local c = word.color or colors.text
                    panel:drawText(word.text, panel.width - 8 - width + word.x, y, c.r, c.g, c.b, 0.9, UIFont.Small)
                end
                break
            end
        end
    end
end

local function menuFor(panel, part)
    local player = panel.character
    if panel.otherPlayer or not player or not player:isLocalPlayer() then return end
    local context = getPlayerContextMenu and getPlayerContextMenu(player:getPlayerNum())
    if not context or panel.blockingMessage then return end
    local allowed, why = Treat.allowed(player)
    local plan = Treat.plan(player, part)
    local name = FirstAid.partName(part)
    local option = context:addOption(Theme.brand .. ": treat the " .. name:lower(), player, function() Treat.request(player, part) end)
    if option then
        local cost = Treat.cost(plan)
        local bleeder = Treat.bleedingElsewhere(player, part)
        if plan.count == 0 or not allowed then option.notAvailable = true end
        local text = plan.count > 0 and (cost .. ". <LINE> " .. Treat.tip(plan, bleeder and ("The bleeding " .. bleeder:lower() .. " is dressed first.") or nil))
            or (#plan.missing > 0 and ("Not found nearby: " .. table.concat(plan.missing, "; ") .. ".") or "Nothing to do for it now.")
        if not allowed then text = why .. " <LINE> " .. text end
        option.toolTip = tooltip(text)
    end
    local dressings = Treat.dressings(player)
    if (part:bandaged() or plan.count > 0) and #dressings > 0 and allowed then
        local parent = context:addOption(Theme.brand .. ": " .. (part:bandaged() and "fresh dressing" or "dress with"))
        local sub = ISContextMenu:getNew(context)
        context:addSubMenu(parent, sub)
        for _, choice in ipairs(dressings) do
            sub:addOption(choice.name .. " (" .. choice.where .. ")", player, function()
                Treat.request(player, part, {change = true, prefer = choice.item})
            end)
        end
    end
    local parts, count = player:getBodyDamage():getBodyParts(), 0
    for index = 0, parts:size() - 1 do if FirstAid.danger(player, parts:get(index)) > 0 then count = count + 1 end end
    if count > 1 then
        local all = context:addOption(Theme.brand .. ": treat all " .. count .. " wounds", player, function() Treat.request(player, nil) end)
        if all and not allowed then all.notAvailable = true; all.toolTip = tooltip(why) end
    end
    -- The game hides a menu it left empty; ours may have filled it, and a
    -- joypad needs the focus the game would have given it.
    if not context:isEmpty() and not context:getIsVisible() then
        context:setVisible(true)
        local joypad = JoypadState and JoypadState.players and JoypadState.players[player:getPlayerNum() + 1]
        if joypad and updateJoypadFocus then
            context.mouseOver, context.origin = 1, panel
            joypad.focus = context
            updateJoypadFocus(joypad)
        end
    end
end

-- Wraps a method so the game's (and other mods') version always runs
-- first, and ours runs once however many times it was wrapped since.
local function chain(class, name, after)
    if class[name] == shared[name] then return end
    local original = class[name]
    shared.depth = shared.depth or {}
    local wrapper = function(self, ...)
        local depth = shared.depth
        depth[name] = (depth[name] or 0) + 1
        local ok, err = pcall(original, self, ...)
        depth[name] = depth[name] - 1
        if not ok then error(err, 0) end
        if depth[name] == 0 then
            local done, failure = pcall(after, self, ...)
            if not done and not shared.logged then
                shared.logged = true
                print("[AutoMindful] Health panel " .. name .. " skipped: " .. tostring(failure))
            end
        end
    end
    shared[name] = wrapper
    class[name] = wrapper
end

function Panel.install()
    local class = ISHealthPanel
    if not class then return end
    chain(class, "createChildren", addButton)
    chain(class, "render", function(self)
        if not self.secondNature then addButton(self) end
        decorate(self)
    end)
    -- The game sizes the tab to its Fitness button; ours sits past it.
    chain(class, "update", function(self)
        local button = self.secondNature
        if button and button:getIsVisible() and self.setWidthAndParentWidth and button:getRight() + 8 > self.width then
            self:setWidthAndParentWidth(button:getRight() + 8)
        end
    end)
    chain(class, "doBodyPartContextMenu", menuFor)
end

return Panel
