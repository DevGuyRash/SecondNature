-- The Vitals panel: the stats a player chose, each a row with the moodle's
-- picture, its name, a bar with the moodle's tier marks, the value and which
-- way it is moving; coloured by the moodle's tier (or the warning line). It
-- stays put on the screen; hover a row for what it means and when it next
-- changes, right-click for the quick settings, drag it to move it.
require "ISUI/ISPanel"
require "ISUI/ISToolTip"
local Metrics = require "AutoMindful/Hud/Metrics"
local HudSettings = require "AutoMindful/Hud/HudSettings"
local MoodleClock = require "AutoMindful/MoodleClock"
local Clock = require "AutoMindful/Clock"
local Theme = require "AutoMindful/Theme"
local colors = Theme.colors

local Vitals = ISPanel:derive("SecondNatureVitals")
Vitals.refreshMs = 250
Vitals.metricsMs = 10000

local tones = {good = colors.good, warn = colors.warn, bad = colors.bad, muted = colors.muted}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local textures = {}
local function texture(path)
    if not path then return nil end
    if textures[path] == nil then textures[path] = (getTexture and read(function() return getTexture(path) end, false)) or false end
    return textures[path] or nil
end

function Vitals:new(player)
    local num = player:getPlayerNum()
    local x = HudSettings.get(num, "vitals.x") or ((getPlayerScreenLeft and getPlayerScreenLeft(num) or 0) + 70)
    local y = HudSettings.get(num, "vitals.y") or ((getPlayerScreenTop and getPlayerScreenTop(num) or 0) + 120)
    local o = ISPanel.new(self, tonumber(x) or 70, tonumber(y) or 120, HudSettings.get(num, "width"), 40)
    o.player, o.playerNum = player, num
    o.background, o.border = false, false
    o.rows, o.nextRefresh, o.nextMetrics = {}, 0, 0
    return o
end

function Vitals:initialise()
    ISPanel.initialise(self)
    self.moveWithMouse = true
end

-- What to show now: the rows (headings and stats) and the panel's height.
function Vitals:collect(now)
    local num = self.playerNum
    if now >= self.nextMetrics or not self.metrics then
        self.metrics, self.nextMetrics = Metrics.all(), now + Vitals.metricsMs
    end
    local only, grouped = HudSettings.get(num, "onlyProblems") == true, HudSettings.get(num, "grouped") == true
    local rows, group = {}, nil
    for _, metric in ipairs(self.metrics) do
        if HudSettings.shown(num, metric) then
            local value = Metrics.value(metric, self.player)
            local warn = HudSettings.warn(num, metric)
            local problem = Metrics.problem(metric, value, warn)
            if value and (not only or problem or HudSettings.pinned(num, metric)) then
                if grouped and metric.group ~= group then
                    group = metric.group
                    rows[#rows + 1] = {heading = group}
                end
                rows[#rows + 1] = {metric = metric, value = value, warn = warn, problem = problem,
                    tone = Metrics.tone(metric, value, warn), fraction = Metrics.fraction(metric, value),
                    trend = HudSettings.get(num, "trend") and Metrics.trend(metric, self.player) or 0}
            end
        end
    end
    return rows
end

function Vitals:layout()
    local line = Theme.line()
    local height = 0
    for _, row in ipairs(self.rows) do height = height + (row.heading and line + 2 or line + 4) end
    self:setWidth(HudSettings.get(self.playerNum, "width"))
    self:setHeight(math.max(line + 8, height + 8))
end

function Vitals:update()
    ISPanel.update(self)
    local now = getTimestampMs()
    if now < self.nextRefresh and self.revision == HudSettings.revision then return end
    self.nextRefresh, self.revision = now + Vitals.refreshMs, HudSettings.revision
    self.moveWithMouse = HudSettings.get(self.playerNum, "lock") ~= true
    self.rows = self:collect(now)
    self:layout()
end

local function color(c, alpha) return alpha or c.a or 1, c.r, c.g, c.b end

function Vitals:prerender()
    local opacity = tonumber(HudSettings.get(self.playerNum, "opacity")) or 0.6
    if opacity > 0 then self:drawRect(0, 0, self.width, self.height, opacity, 0.045, 0.047, 0.05) end
end

-- The rows, top to bottom; nothing at all when no stat is showing (with only
-- problems on, an empty panel means all is well).
function Vitals:render()
    local num, line = self.playerNum, Theme.line()
    local icons, names, values = HudSettings.get(num, "icons") == true, HudSettings.get(num, "names") ~= "off", HudSettings.get(num, "values") ~= "off"
    local ticks = HudSettings.get(num, "ticks") == true
    local y, pad = 4, 6
    local hovered = self:isMouseOver() and self:rowAt(self:getMouseY()) or nil
    self.hits = {}
    if #self.rows == 0 and HudSettings.get(num, "onlyProblems") then
        self:drawText("All well", pad, y, colors.faint.r, colors.faint.g, colors.faint.b, 1, UIFont.Small)
        return
    end
    for index, row in ipairs(self.rows) do
        if row.heading then
            self:drawText(row.heading, pad, y, colors.muted.r, colors.muted.g, colors.muted.b, 0.9, UIFont.Small)
            y = y + line + 2
        else
            local metric, tone = row.metric, tones[row.tone] or colors.muted
            local x = pad
            if hovered == index then self:drawRect(2, y - 1, self.width - 4, line + 3, 0.08, 1, 1, 1) end
            if icons then
                local tex = texture(metric.icon)
                if tex then self:drawTextureScaledAspect(tex, x, y, line, line, 1, 1, 1, 1) end
                x = x + line + 4
            end
            local valueText = values and metric.format(row.value, self.player) or nil
            local valueWidth = valueText and Theme.width(valueText) + 6 or 0
            local trendWidth = row.trend ~= 0 and Theme.width("^") + 4 or 0
            local nameWidth = 0
            if names then
                nameWidth = math.floor((self.width - x - pad) * 0.42)
                self:drawText(Theme.fit(metric.label, nameWidth - 4), x, y, colors.text.r, colors.text.g, colors.text.b, 1, UIFont.Small)
            end
            local barX = x + nameWidth
            local barW = math.max(10, self.width - barX - pad - valueWidth - trendWidth)
            local barY, barH = y + math.floor(line / 2) - 2, 5
            self:drawRect(barX, barY, barW, barH, color(colors.line))
            self:drawRect(barX, barY, barW * row.fraction, barH, color(tone))
            if ticks and metric.lines then
                for _, at in ipairs(metric.lines) do
                    local f = Metrics.fraction(metric, at)
                    self:drawRect(barX + math.floor(barW * f), barY - 1, 1, barH + 2, 0.7, 0.92, 0.92, 0.9)
                end
            end
            local rx = barX + barW + 4
            if row.trend ~= 0 then
                self:drawText(row.trend > 0 and "^" or "v", rx, y, colors.muted.r, colors.muted.g, colors.muted.b, 1, UIFont.Small)
                rx = rx + trendWidth
            end
            if valueText then self:drawText(valueText, rx + 2, y, tone.r, tone.g, tone.b, 1, UIFont.Small) end
            self.hits[index] = {top = y, bottom = y + line + 4}
            y = y + line + 4
        end
    end
    self:updateTip(hovered)
end

function Vitals:rowAt(mouseY)
    for index, hit in pairs(self.hits or {}) do
        if mouseY >= hit.top and mouseY < hit.bottom then return index end
    end
end

-- What a row means: the moodle's own words, the value against its tier lines
-- and warning line, and when it next changes at the current rate.
function Vitals:tipFor(row)
    local metric, player = row.metric, self.player
    local c = colors
    local lines = {{{metric.label, c.text}, {"  " .. metric.format(row.value, player), tones[row.tone] or c.text}}}
    if metric.moodle then
        local moodles = read(function() return player:getMoodles() end, nil)
        local kind = MoodleType and MoodleType[metric.moodle]
        local level = moodles and kind and read(function() return moodles:getMoodleLevel(kind) end, 0) or 0
        if level > 0 then
            local name = read(function() return moodles:getMoodleDisplayString(kind) end, nil)
            local about = read(function() return moodles:getMoodleDescriptionString(kind) end, nil)
            if name then lines[#lines + 1] = {{name .. ", tier " .. level .. " of 4", tones[row.tone] or c.text}} end
            if about and about ~= "" then lines[#lines + 1] = {{Theme.plain(about) or about, c.muted}} end
        end
        local rate = MoodleClock.rate(player, metric.moodle)
        local timing = MoodleClock.when(level, row.value, rate, metric.lines, metric.falling)
        local function at(minutes, words)
            local game, real = Clock.parts(minutes)
            lines[#lines + 1] = {{words, c.muted}, {game, c.text}, {" (" .. real .. " real)", c.faint}}
        end
        if timing.worse then at(timing.worse, level == 0 and "Moodle shows in " or "Worse in ")
        elseif timing.gone then at(timing.gone, "Gone in ") end
    end
    if row.warn and not metric.band then
        lines[#lines + 1] = {{(metric.ideal and "Counts as a problem " .. metric.format(metric.ideal + row.warn, player) .. " or "
            .. metric.format(metric.ideal - row.warn, player) or "Counts as a problem past " .. metric.format(row.warn, player)) .. ".", c.faint}}
    end
    lines[#lines + 1] = {{"Right-click for HUD settings.", c.faint}}
    return Theme.rich(lines)
end

function Vitals:updateTip(index)
    local row = index and self.rows[index]
    if not row or row.heading or (ISContextMenu and ISContextMenu.instance and ISContextMenu.instance.visibleCheck) then
        if self.tip then self.tip:setVisible(false) end
        return
    end
    if not self.tip then
        self.tip = ISToolTip:new()
        self.tip:initialise()
        self.tip:addToUIManager()
        self.tip:setOwner(self)
        self.tip:setAlwaysOnTop(true)
    end
    self.tip.description = self:tipFor(row)
    self.tip:setVisible(true)
    self.tip:setDesiredPosition(getMouseX() + 22, getMouseY() + 22)
end

function Vitals:onMouseMoveOutside(dx, dy)
    ISPanel.onMouseMoveOutside(self, dx, dy)
    if self.tip then self.tip:setVisible(false) end
end

-- Where it was dropped, kept for next time.
function Vitals:onMouseUp(x, y)
    ISPanel.onMouseUp(self, x, y)
    local num = self.playerNum
    if math.floor(self:getX()) ~= HudSettings.get(num, "vitals.x") or math.floor(self:getY()) ~= HudSettings.get(num, "vitals.y") then
        HudSettings.store(num)["vitals.x"], HudSettings.store(num)["vitals.y"] = math.floor(self:getX()), math.floor(self:getY())
        HudSettings.save(num)
    end
end

function Vitals:onRightMouseUp(x, y)
    local Hud = require "AutoMindful/Hud/Hud"
    Hud.quickMenu(self.player)
    return true
end

function Vitals:close()
    if self.tip then self.tip:setVisible(false); self.tip:removeFromUIManager(); self.tip = nil end
    self:setVisible(false)
    self:removeFromUIManager()
end

return Vitals
