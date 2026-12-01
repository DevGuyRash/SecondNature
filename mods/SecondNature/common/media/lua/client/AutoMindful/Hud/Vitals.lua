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

-- The survivor's part of the screen (all of it, or their split-screen share).
local function screen(num)
    local left = getPlayerScreenLeft and read(function() return getPlayerScreenLeft(num) end, 0) or 0
    local top = getPlayerScreenTop and read(function() return getPlayerScreenTop(num) end, 0) or 0
    local width = getPlayerScreenWidth and read(function() return getPlayerScreenWidth(num) end, nil)
        or read(function() return getCore():getScreenWidth() end, 1920)
    local height = getPlayerScreenHeight and read(function() return getPlayerScreenHeight(num) end, nil)
        or read(function() return getCore():getScreenHeight() end, 1080)
    return left, top, width, height
end

-- Width in pixels: the chosen width at the game's normal font, grown with a larger font.
local function widthFor(num)
    return math.floor((tonumber(HudSettings.get(num, "width")) or 200) * math.max(1, Theme.line() / 16) + 0.5)
end

function Vitals:new(player)
    local num = player:getPlayerNum()
    local left, top = screen(num)
    local x = tonumber(HudSettings.get(num, "vitals.x")) or (left + 70)
    local y = tonumber(HudSettings.get(num, "vitals.y")) or (top + 120)
    local o = ISPanel.new(self, x, y, widthFor(num), 40)
    o.player, o.playerNum = player, num
    o.background, o.border = false, false
    o.rows, o.nextRefresh, o.nextMetrics, o.more = {}, 0, 0, 0
    return o
end

function Vitals:initialise()
    ISPanel.initialise(self)
    self.moveWithMouse = true
end

-- Back where the default puts it.
function Vitals:resetPosition()
    local left, top = screen(self.playerNum)
    self:setX(left + 70); self:setY(top + 120)
    local store = HudSettings.store(self.playerNum)
    store["vitals.x"], store["vitals.y"] = nil, nil
    HudSettings.save(self.playerNum)
end

-- What to show now: the rows (headings and stats).
function Vitals:collect(now)
    local num, player = self.playerNum, self.player
    if now >= self.nextMetrics or not self.metrics or self.metricsRevision ~= HudSettings.revision then
        self.metrics, self.nextMetrics = Metrics.all(HudSettings.rank(num)), now + Vitals.metricsMs
        self.metricsRevision = HudSettings.revision
    end
    local only, grouped = HudSettings.get(num, "onlyProblems") == true, HudSettings.get(num, "grouped") == true
    local trend = HudSettings.get(num, "trend") == true
    local rows, group = {}, nil
    for _, metric in ipairs(self.metrics) do
        if HudSettings.shown(num, metric) then
            local value = Metrics.value(metric, player)
            local warn = HudSettings.warn(num, metric)
            local problem = Metrics.problem(metric, value, warn, player)
            if value and (not only or problem or HudSettings.pinned(num, metric)) then
                if grouped and metric.group ~= group then
                    group = metric.group
                    rows[#rows + 1] = {heading = group}
                end
                rows[#rows + 1] = {metric = metric, value = value, warn = warn, problem = problem,
                    tone = Metrics.tone(metric, value, warn, player), fraction = Metrics.fraction(metric, value),
                    trend = trend and Metrics.trend(metric, player) or 0, text = metric.format(value, player)}
            end
        end
    end
    return rows
end

-- The panel's size, kept inside the survivor's part of the screen: rows that
-- do not fit are counted on a last line instead of running off the edge.
function Vitals:layout()
    local line = Theme.line()
    local left, top, width, height = screen(self.playerNum)
    self:setWidth(math.min(widthFor(self.playerNum), width))
    self:setX(math.max(left, math.min(self:getX(), left + width - self.width)))
    -- Moved up as far as it needs to fit, never above the top; only then are rows cut.
    local full = 8
    for _, row in ipairs(self.rows) do full = full + (row.heading and line + 2 or line + 4) end
    full = math.max(line + 8, full)
    self:setY(math.max(top, math.min(self:getY(), top + height - full)))
    local room = top + height - self:getY() - 8
    local used, shown = 0, 0
    for index, row in ipairs(self.rows) do
        local h = row.heading and line + 2 or line + 4
        if used + h > room - (index < #self.rows and line + 2 or 0) then break end
        used, shown = used + h, index
    end
    self.more = 0
    for index = shown + 1, #self.rows do if not self.rows[index].heading then self.more = self.more + 1 end end
    self.visibleRows = shown
    self:setHeight(math.max(line + 8, used + 8 + (self.more > 0 and line + 2 or 0)))
    -- Every row's widths and fitted name, measured once here, not every frame.
    local num, pad = self.playerNum, 6
    local icons, names, values = HudSettings.get(num, "icons") == true, HudSettings.get(num, "names") ~= "off", HudSettings.get(num, "values") ~= "off"
    for _, row in ipairs(self.rows) do
        if row.metric then
            local x = pad + (icons and line + 4 or 0)
            row.valueWidth = values and Theme.width(row.text) + 6 or 0
            row.trendWidth = row.trend ~= 0 and Theme.width("^") + 4 or 0
            local free = self.width - x - pad - row.valueWidth - row.trendWidth
            row.nameWidth = names and math.max(0, math.min(math.floor(free * 0.45), free - 24)) or 0
            row.name = row.nameWidth > 0 and Theme.fit(row.metric.label, row.nameWidth - 4) or nil
            row.barX, row.barW = x + row.nameWidth, math.max(0, free - row.nameWidth)
        end
    end
end

function Vitals:update()
    ISPanel.update(self)
    -- A survivor who left the slot (split-screen, a respawn) takes the panel with them.
    if getSpecificPlayer and getSpecificPlayer(self.playerNum) ~= self.player then
        local Hud = require "AutoMindful/Hud/Hud"
        Hud.remove(self.playerNum)
        return
    end
    local now = getTimestampMs()
    if now < self.nextRefresh and self.revision == HudSettings.revision then return end
    self.nextRefresh, self.revision = now + Vitals.refreshMs, HudSettings.revision
    self.moveWithMouse = HudSettings.get(self.playerNum, "lock") ~= true
    self.rows = self:collect(now)
    self.tipRow = nil
    self:layout()
end

local function color(c, alpha) return alpha or c.a or 1, c.r, c.g, c.b end

function Vitals:prerender()
    local opacity = tonumber(HudSettings.get(self.playerNum, "opacity")) or 0.6
    if opacity > 0 then self:drawRect(0, 0, self.width, self.height, opacity, 0.045, 0.047, 0.05) end
end

-- The rows, top to bottom. With only problems on and nothing wrong, it says so.
function Vitals:render()
    local num, line = self.playerNum, Theme.line()
    local icons, names, values = HudSettings.get(num, "icons") == true, HudSettings.get(num, "names") ~= "off", HudSettings.get(num, "values") ~= "off"
    local ticks = HudSettings.get(num, "ticks") == true
    local y, pad = 4, 6
    local hovered = self:isMouseOver() and self:rowAt(self:getMouseY()) or nil
    self.hits = {}
    if #self.rows == 0 then
        self:updateTip(nil)
        self:drawText(HudSettings.get(num, "onlyProblems") and "All well" or "No stats chosen", pad, y,
            colors.faint.r, colors.faint.g, colors.faint.b, 1, UIFont.Small)
        return
    end
    for index = 1, self.visibleRows or #self.rows do
        local row = self.rows[index]
        if row.heading then
            self:drawText(row.heading, pad, y, colors.muted.r, colors.muted.g, colors.muted.b, 0.9, UIFont.Small)
            y = y + line + 2
        else
            local metric, tone = row.metric, tones[row.tone] or colors.muted
            if hovered == index then self:drawRect(2, y - 1, self.width - 4, line + 3, 0.08, 1, 1, 1) end
            if icons then
                local tex = texture(metric.icon)
                if tex then self:drawTextureScaledAspect(tex, pad, y, line, line, 1, 1, 1, 1) end
            end
            -- The value and arrow took their room first (layout); the name gave way, then the bar.
            local barX, barW, trendWidth = row.barX or pad, row.barW or 0, row.trendWidth or 0
            if row.name then
                self:drawText(row.name, barX - row.nameWidth, y, colors.text.r, colors.text.g, colors.text.b, 1, UIFont.Small)
            end
            local barY, barH = y + math.floor(line / 2) - 2, 5
            if barW > 0 then
                self:drawRect(barX, barY, barW, barH, color(colors.line))
                self:drawRect(barX, barY, barW * row.fraction, barH, color(tone))
                if ticks and metric.lines then
                    for _, at in ipairs(metric.lines) do
                        self:drawRect(barX + math.floor(barW * Metrics.fraction(metric, at)), barY - 1, 1, barH + 2, 0.7, 0.92, 0.92, 0.9)
                    end
                end
            end
            local rx = barX + barW + 4
            if row.trend ~= 0 then
                self:drawText(row.trend > 0 and "^" or "v", rx, y, colors.muted.r, colors.muted.g, colors.muted.b, 1, UIFont.Small)
                rx = rx + trendWidth
            end
            if values then self:drawText(row.text, rx + 2, y, tone.r, tone.g, tone.b, 1, UIFont.Small) end
            self.hits[index] = {top = y, bottom = y + line + 4}
            y = y + line + 4
        end
    end
    if self.more > 0 then
        self:drawText("+" .. self.more .. " more (screen edge)", pad, y, colors.faint.r, colors.faint.g, colors.faint.b, 1, UIFont.Small)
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
    local lines = {{{metric.label, c.text}, {"  " .. row.text, tones[row.tone] or c.text}}}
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
        local timing = MoodleClock.when(level, row.value, MoodleClock.rate(player, metric.moodle), metric.lines, metric.falling)
        local function at(minutes, words)
            local game, real = Clock.parts(minutes)
            lines[#lines + 1] = {{words, c.muted}, {game, c.text}, {" (" .. real .. " real)", c.faint}}
        end
        if timing.worse then at(timing.worse, level == 0 and "Moodle shows in " or "Worse in ")
        elseif timing.gone then at(timing.gone, "Gone in ") end
    end
    if row.warn and not metric.band and not metric.calories then
        lines[#lines + 1] = {{(metric.ideal and "Counts as a problem " .. metric.format(metric.ideal + row.warn, player) .. " or "
            .. metric.format(metric.ideal - row.warn, player) or "Counts as a problem past " .. metric.format(row.warn, player)) .. ".", c.faint}}
    end
    lines[#lines + 1] = {{"Right-click for HUD settings.", c.faint}}
    return Theme.rich(lines)
end

-- The tooltip for the row under the pointer, worked out once per refresh.
function Vitals:updateTip(index)
    local row = index and self.rows[index]
    -- Not over a menu the player opened (the game keeps one per player).
    local menu = getPlayerContextMenu and getPlayerContextMenu(self.playerNum)
    local menuOpen = menu and read(function() return menu:getIsVisible() end, false)
    if not row or row.heading or menuOpen then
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
    if self.tipRow ~= row then self.tipRow, self.tip.description = row, self:tipFor(row) end
    self.tip:setVisible(true)
    self.tip:setDesiredPosition(getMouseX() + 22, getMouseY() + 22)
end

function Vitals:onMouseMoveOutside(dx, dy)
    ISPanel.onMouseMoveOutside(self, dx, dy)
    if self.tip then self.tip:setVisible(false) end
end

-- Where it was dropped, kept for next time (a drag can end outside it, too).
function Vitals:remember()
    local num = self.playerNum
    local x, y = math.floor(self:getX()), math.floor(self:getY())
    if x ~= HudSettings.get(num, "vitals.x") or y ~= HudSettings.get(num, "vitals.y") then
        local store = HudSettings.store(num)
        store["vitals.x"], store["vitals.y"] = x, y
        HudSettings.save(num)
    end
end

-- Only a real drag is remembered: a plain click leaves the default place free
-- to follow a new screen size.
function Vitals:onMouseDown(x, y)
    self.pressedAt = {self:getX(), self:getY()}
    return ISPanel.onMouseDown and ISPanel.onMouseDown(self, x, y)
end

local function moved(self)
    local at = self.pressedAt
    self.pressedAt = nil
    return at and (at[1] ~= self:getX() or at[2] ~= self:getY())
end

function Vitals:onMouseUp(x, y)
    ISPanel.onMouseUp(self, x, y)
    if moved(self) then self:remember() end
end

function Vitals:onMouseUpOutside(x, y)
    if ISPanel.onMouseUpOutside then ISPanel.onMouseUpOutside(self, x, y) end
    if moved(self) then self:remember() end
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
