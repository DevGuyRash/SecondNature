-- Second Nature inside the game's own Health tab: a button to the Body tab,
-- a line on weight under the body, a Treat all button, and the one-click care
-- on each part's right-click menu (Treat all on the tab's empty space too).
-- Every hook calls the game's (and other mods') version first; nothing is shown while the panel is looking after someone else.
require "ISUI/ISButton"
require "ISUI/ISToolTip"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Clock = require "SecondNature/Autopilot/Clock"
local Nutrition = require "SecondNature/Autopilot/Nutrition"
local Theme = require "SecondNature/Autopilot/Theme"
local CareMenu = require "SecondNature/Autopilot/CareMenu"
local Treat = require "SecondNature/Autopilot/Treat"
local colors = Theme.colors

local Handles = require "SecondNature/Autopilot/Handles"
local Panel = Handles.HealthPanel or {}
Handles.HealthPanel = Panel
local shared = Handles.healthPanelHook or {}
Handles.healthPanelHook = shared

local function open(player, card)
    local window = Handles.UI.open(player)
    window.focusCard = card
    window:show("body")
    window:invalidate(true)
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
            s.goal = require("SecondNature/Autopilot/Diet").goal(player)
            return require("SecondNature/Autopilot/Cards/Nutrition").trendTone(s)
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

-- What a panel's Treat all button needs, worked out once a second (it looks
-- around for supplies): how many wounds can be treated, the tooltip, and why
-- not. Kept on the panel, for the survivor it shows.
local treatMs = 1000
function Panel.treatState(panel)
    local player = panel.character
    local now = getTimestampMs and getTimestampMs() or 0
    local kept = panel.treatKept
    if kept and kept.player == player and now >= kept.at and now - kept.at < treatMs then return kept end
    local count, tips = CareMenu.treatable(player)
    local allowed, why = Treat.allowed(player)
    local tip = count > 0 and ((allowed and "" or (why .. " <LINE> ")) .. "Every wound in turn, most dangerous first: <LINE> " .. table.concat(tips, " <LINE> ")) or nil
    kept = {at = now, player = player, count = count, allowed = allowed, tip = tip}
    panel.treatKept = kept
    return kept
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
    -- Treat all, after it: every wound Second Nature can treat, in one click.
    local all = ISButton:new(button:getRight() + 6, button:getY(), Theme.width("Treat all", font) + 16, button:getHeight(),
        "Treat all", panel, function() Treat.request(panel.character, nil) end)
    all:initialise()
    all:instantiate()
    all:setVisible(false)
    panel:addChild(all)
    panel.treatAll = all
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
    if not mine then
        if panel.treatAll then panel.treatAll:setVisible(false) end
        return
    end
    button:setX(panel.fitness:getRight() + 6)
    button:setY(panel.fitness:getY())
    local texts, _, candidates = Panel.summary(panel.character)
    button.tooltip = (texts and (texts[1] .. ". ") or "") .. "Nutrition, wounds and what is coming up, in the Second Nature window."
    local all = panel.treatAll
    if all then
        -- Only with something to treat; greyed out, and why, when treating is not allowed.
        local state = Panel.treatState(panel)
        all:setVisible(button:getIsVisible() and state.count > 0)
        all:setX(button:getRight() + 6)
        all:setY(button:getY())
        all:setEnable(state.allowed == true)
        if all.tooltip ~= state.tip then all.tooltip = state.tip end
    end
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
    CareMenu.fill(context, player, part)
    CareMenu.treatAll(context, player)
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

-- Right-click on the tab's empty space (not a part's row, which has its own
-- menu): Treat all, when there is something to treat. Nothing while another
-- menu is up, the game is paused (it treats nothing then) or for someone else.
local function blankMenu(panel)
    local player = panel.character
    if panel.otherPlayer or not player or not player:isLocalPlayer() or panel.blockingMessage then return end
    local num = player:getPlayerNum()
    local current = getPlayerContextMenu and getPlayerContextMenu(num)
    if current and current:getIsVisible() then return end
    local speed = UIManager and UIManager.getSpeedControls and UIManager.getSpeedControls()
    if speed and speed:getCurrentGameSpeed() == 0 and not (getDebug and getDebug()) then return end
    if CareMenu.treatable(player) == 0 then return end
    local menu = ISContextMenu.get(num, getMouseX(), getMouseY())
    menu.origin = panel
    CareMenu.treatAll(menu, player)
end

-- Wraps a method so the game's (and other mods') version always runs first. Put in again at game start, the
-- wrapper goes back outside whatever another mod put over it, and ours runs once however often that happened.
local function chain(class, name, after, key)
    key = key or name
    shared.depth = shared.depth or {}
    Hooks.wrap("autopilot", class, name, function(nextFn, self, ...)
        local depth = shared.depth
        depth[key] = (depth[key] or 0) + 1
        local ok, err = pcall(nextFn, self, ...)
        depth[key] = depth[key] - 1
        if not ok then error(err, 0) end
        if depth[key] == 0 then
            local done, failure = pcall(after, self, ...)
            if not done and not shared.logged then
                shared.logged = true
                print("[SecondNature] Health panel " .. name .. " skipped: " .. tostring(failure))
            end
        end
    end, {add = true, id = "healthpanel:" .. key})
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
        local last = self.treatAll and self.treatAll:getIsVisible() and self.treatAll or button
        if button and button:getIsVisible() and self.setWidthAndParentWidth and last:getRight() + 8 > self.width then
            self:setWidthAndParentWidth(last:getRight() + 8)
        end
    end)
    chain(class, "doBodyPartContextMenu", menuFor)
    chain(class, "onRightMouseUp", blankMenu)
    -- The figure is a child of the tab that takes the click itself (doing
    -- nothing with it), so its empty space never reaches the tab: hand it on.
    if ISNewHealthPanel then
        chain(ISNewHealthPanel, "onRightMouseUp", function(self)
            if self.parent and self.parent.secondNature then blankMenu(self.parent) end
        end, "figureRightMouseUp")
    end
end

return Panel
