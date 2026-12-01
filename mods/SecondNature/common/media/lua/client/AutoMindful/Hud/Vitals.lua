-- The Vitals panel: the stats a player chose, each a row with the moodle's
-- picture, its name, a bar with the moodle's tier marks, the value and which
-- way it is moving; coloured by the moodle's tier (or the warning line). It
-- stays put on the screen; hover a row for what it means and when it next
-- changes, right-click for the quick settings, drag it to move it.
local Panel = require "AutoMindful/Hud/Panel"
local Metrics = require "AutoMindful/Hud/Metrics"
local HudSettings = require "AutoMindful/Hud/HudSettings"
local MoodleClock = require "AutoMindful/MoodleClock"
local Clock = require "AutoMindful/Clock"
local Theme = require "AutoMindful/Theme"
local colors = Theme.colors

local Vitals = Panel:derive("SecondNatureVitals")
Vitals.refreshMs = 250
Vitals.metricsMs = 10000


local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local textures = {}
Vitals.textures = textures
local function texture(path)
    if not path then return nil end
    if textures[path] == nil then textures[path] = (getTexture and read(function() return getTexture(path) end, false)) or false end
    return textures[path] or nil
end

-- Width in pixels: the chosen width at the game's normal font, grown with a larger font.
local function widthFor(num)
    return math.floor((tonumber(HudSettings.get(num, "width")) or 200) * math.max(1, Theme.line() / 16) + 0.5)
end

function Vitals:new(player)
    local o = Panel.new(self, player, "vitals", 70, 120, widthFor(player:getPlayerNum()), 40)
    o.rows, o.nextRefresh, o.nextMetrics, o.more = {}, 0, 0, 0
    return o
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

-- The panel's size and every row's place, bar, tick marks and hover box,
-- worked out once per refresh rather than every frame: one column or two,
-- kept inside the survivor's part of the screen, rows that do not fit
-- counted on a last line instead of running off the edge.
function Vitals:layout()
    local num, line, pad = self.playerNum, Theme.line(), 6
    local left, top, width, height = Panel.screen(num)
    local compact = HudSettings.get(num, "compact") == true
    local style = {line = line, pad = pad, tones = HudSettings.tones(num), icons = HudSettings.get(num, "icons") == true,
        names = HudSettings.get(num, "names") ~= "off", values = HudSettings.get(num, "values"), ticks = HudSettings.get(num, "ticks") == true,
        rowH = compact and line + 1 or line + 4, headH = compact and line or line + 2}
    self.style = style
    local rows = self.rows
    local function h(row) return row.heading and style.headH or style.rowH end
    self.opacity = tonumber(HudSettings.get(num, "opacity")) or 0.6
    self.emptyText = HudSettings.get(num, "onlyProblems") and "All well" or "No stats chosen"
    style.strip = HudSettings.get(num, "columns") == "strip"
    if style.strip then return self:layoutStrip(style, left, top, width, height) end
    -- Two columns only where both fit side by side, with a docked figure beside them.
    local colW = math.min(widthFor(num), width)
    local figure = self:figureRoom()
    local columns = (tonumber(HudSettings.get(num, "columns")) == 2 and colW * 2 + figure <= width) and 2 or 1
    -- The second column starts at the group heading nearest half the height,
    -- so no group is cut in two; without headings, once the first holds half.
    local total = 0
    for _, row in ipairs(rows) do total = total + h(row) end
    local split = #rows + 1
    if columns == 2 then
        local acc, best = 0, nil
        for index, row in ipairs(rows) do
            if row.heading and index > 1 and (not best or math.abs(acc - total / 2) < best) then split, best = index, math.abs(acc - total / 2) end
            if not best and not rows[1].heading and acc >= total / 2 then split = index; break end
            acc = acc + h(row)
        end
    end
    -- Nothing for a second column (one group, one row): one column.
    if split > #rows then columns = 1 end
    style.colW = colW
    self:setWidth(colW * columns)
    local wantX, wantY = self:wantedPlace()
    self:setX(math.max(left, math.min(wantX, left + width - self.width)))
    local tall = {0, 0}
    for index, row in ipairs(rows) do
        local column = index < split and 1 or 2
        tall[column] = tall[column] + h(row)
    end
    -- Moved up as far as it needs to fit, never above the top; only then are rows cut.
    local full = math.max(line, tall[1], tall[2]) + 8
    self:setY(math.max(top, math.min(wantY, top + height - full)))
    local room = top + height - self:getY() - 8
    local limit = (tall[1] > room or tall[2] > room) and (room - line - 2) or room
    -- Each column in order until a row does not fit; the rest of it is counted.
    -- A heading left with none of its stats under it goes too.
    local used, more = 0, 0
    local function fill(first, last, x0)
        local y, open, lastShown = 4, true, nil
        for index = first, last do
            local row = rows[index]
            local rh = h(row)
            row.shown = open and y - 4 + rh <= limit
            if row.shown then
                row.x0, row.y, lastShown = x0, y, row
                y = y + rh
            else
                open = false
                if row.metric then more = more + 1 end
            end
        end
        if lastShown and lastShown.heading then lastShown.shown, y = false, lastShown.y end
        used = math.max(used, y - 4)
    end
    fill(1, split - 1, 0)
    if split <= #rows then fill(split, #rows, colW) end
    self.more, self.moreY = more, used + 4
    self.moreText = more > 0 and ("+" .. more .. " more (screen edge)") or nil
    self:setHeight(math.max(line + 8, used + 8 + (more > 0 and line + 2 or 0)))
    -- Each stat row: the value and arrow take their room first, the name gives
    -- way, then the bar. A value too wide for its bar goes beside it.
    local beside, inBar = style.values == "beside", style.values == "bar"
    for _, row in ipairs(rows) do
        if row.metric and row.shown then
            local x = row.x0 + pad + (style.icons and line + 4 or 0)
            local textWidth = Theme.width(row.text)
            row.trendWidth = row.trend ~= 0 and Theme.width("^") + 4 or 0
            local function place(side)
                row.valueWidth = side and textWidth + 6 or 0
                local free = row.x0 + colW - x - pad - row.valueWidth - row.trendWidth
                row.nameWidth = style.names and math.max(0, math.min(math.floor(free * 0.45), free - 24)) or 0
                row.barX, row.barW = x + row.nameWidth, math.max(0, free - row.nameWidth)
            end
            place(beside)
            row.valueInBar = inBar and textWidth + 6 <= row.barW
            if inBar and not row.valueInBar then place(true) end
            row.valueBeside = row.valueWidth > 0
            row.name = row.nameWidth > 0 and Theme.fit(row.metric.label, row.nameWidth - 4) or nil
            row.barH = row.valueInBar and line or (compact and 4 or 5)
            row.barY = row.y + math.floor((line - row.barH) / 2)
            row.valueX = row.barX + row.barW / 2
            row.trendX = row.barX + row.barW + 4
            -- Tier marks across a thin bar; along the bottom edge of one with the value on it.
            row.tickY = row.valueInBar and (row.barY + row.barH - 3) or (row.barY - 1)
            row.tickH = row.valueInBar and 4 or (row.barH + 2)
            row.ticks = nil
            if style.ticks and row.metric.lines and row.barW > 0 then
                row.ticks = {}
                for k, at in ipairs(row.metric.lines) do row.ticks[k] = row.barX + math.floor(row.barW * Metrics.fraction(row.metric, at)) end
            end
            row.left, row.right, row.top, row.bottom = row.x0, row.x0 + colW, row.y, row.y + style.rowH
        end
    end
end

-- The horizontal strip: each stat a small cell, its moodle picture and value
-- on top (a stat with no picture: its name, in a cell twice as wide), its bar
-- with tier marks below; a little gap between groups; wrapping at the
-- screen's edge, short of a docked figure. Lines that do not fit are counted.
-- Values off and trend arrows apply; names, compact rows and width are the
-- columns' (each cell fits what it holds).
Vitals.stripCell = 70
function Vitals:layoutStrip(style, left, top, width, height)
    local line, pad, rows = style.line, 3, self.rows
    local scale = math.max(1, line / 16)
    local cellW, cellH, gap = math.floor(Vitals.stripCell * scale + 0.5), line + 8, 6
    local values = style.values ~= "off"
    local arrow = Theme.width("^") + 2
    local avail = math.max(cellW + 8, width - self:figureRoom())
    -- Each cell's width from what it holds, never wider than a line.
    local x, y, widest, started = 4, 4, 0, false
    for _, row in ipairs(rows) do
        if row.heading then
            if started and x > 4 then x = x + gap end
        else
            row.iconTex = style.icons and texture(row.metric.icon) or nil
            row.valueWidth = values and Theme.width(row.text) or 0
            row.trendWidth = row.trend ~= 0 and arrow or 0
            local needs = (row.iconTex and line or 0) + row.valueWidth + row.trendWidth + 4 * pad
            row.cellW = math.min(math.max(row.iconTex and cellW or 2 * cellW, needs), avail - 8)
            if x + row.cellW > avail - 4 and x > 4 then x, y = 4, y + cellH end
            row.x0, row.y, started = x, y, true
            x = x + row.cellW
            widest = math.max(widest, x)
        end
    end
    local wantX, wantY = self:wantedPlace()
    local full = y + cellH + 4
    self:setY(math.max(top, math.min(wantY, top + height - full)))
    local room = top + height - self:getY()
    local limit = full > room and (room - line - 6) or room
    local used, more, any = 0, 0, false
    for _, row in ipairs(rows) do
        row.shown = false
        if row.metric then
            any = true
            row.shown = row.y + cellH <= limit
            if row.shown then used = math.max(used, row.y + cellH) else more = more + 1 end
        end
    end
    self.more, self.moreY = more, used + 2
    self.moreText = more > 0 and ("+" .. more .. " more (screen edge)") or nil
    -- Short of room, the short form.
    if self.moreText and Theme.width(self.moreText) + 8 > avail then self.moreText = "+" .. more .. " more" end
    -- Wide enough for its cells, and for the "+N more" line or the empty note.
    local textWidth = (self.moreText and Theme.width(self.moreText)) or ((not any) and Theme.width(self.emptyText)) or 0
    self:setWidth(math.min(math.max(widest, textWidth + 4, cellW) + 4, avail))
    self:setX(math.max(left, math.min(wantX, left + width - self.width)))
    self:setHeight(math.max(line + 8, used + 4 + (more > 0 and line + 2 or 0)))
    for _, row in ipairs(rows) do
        if row.shown then
            local x0, y0, w = row.x0, row.y, row.cellW
            row.left, row.right, row.top, row.bottom = x0, x0 + w, y0, y0 + cellH
            row.valueRight = x0 + w - pad
            row.trendX = row.valueRight - row.valueWidth - row.trendWidth
            row.name = (not row.iconTex) and Theme.fit(row.metric.label, math.max(0, w - row.valueWidth - row.trendWidth - 3 * pad)) or nil
            row.barX, row.barW, row.barY, row.barH = x0 + pad, w - 2 * pad, y0 + line + 2, 3
            row.tickY, row.tickH = row.barY - 1, row.barH + 2
            row.ticks = nil
            if style.ticks and row.metric.lines then
                row.ticks = {}
                for k, at in ipairs(row.metric.lines) do row.ticks[k] = row.barX + math.floor(row.barW * Metrics.fraction(row.metric, at)) end
            end
        end
    end
end

function Vitals:update()
    if not Panel.update(self) then return end
    local now = getTimestampMs()
    if now < self.nextRefresh and self.revision == HudSettings.revision then return end
    self.nextRefresh, self.revision = now + Vitals.refreshMs, HudSettings.revision
    self.rows = self:collect(now)
    self.tipKey = nil
    self:layout()
    self:arrangeDock()
end

local function color(c, alpha) return alpha or c.a or 1, c.r, c.g, c.b end
local outline = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}}

function Vitals:prerender()
    local opacity = self.opacity or 0.6
    if opacity > 0 then self:drawRect(0, 0, self.width, self.height, opacity, 0.045, 0.047, 0.05) end
end

-- The rows as laid out. With only problems on and nothing wrong, it says so.
function Vitals:render()
    local style = self.style
    if not style then return end
    local line, pad, tones, colW = style.line, style.pad, style.tones, style.colW
    if #self.rows == 0 then
        self:hideTip()
        self:drawText(self.emptyText or "", pad, 4,
            colors.faint.r, colors.faint.g, colors.faint.b, 1, UIFont.Small)
        return
    end
    local hovered = self:isMouseOver() and self:rowAt(self:getMouseX(), self:getMouseY()) or nil
    local m, t = colors.muted, colors.text
    if style.strip then return self:renderStrip(style, hovered) end
    for _, row in ipairs(self.rows) do
        if row.shown and row.heading then
            self:drawText(row.heading, row.x0 + pad, row.y, m.r, m.g, m.b, 0.9, UIFont.Small)
        elseif row.shown then
            local y, tone = row.y, tones[row.tone] or m
            if hovered == row then self:drawRect(row.x0 + 2, y - 1, colW - 4, style.rowH - 1, 0.08, 1, 1, 1) end
            if style.icons then
                local tex = texture(row.metric.icon)
                if tex then self:drawTextureScaledAspect(tex, row.x0 + pad, y, line, line, 1, 1, 1, 1) end
            end
            if row.name then self:drawText(row.name, row.barX - row.nameWidth, y, t.r, t.g, t.b, 1, UIFont.Small) end
            if row.barW > 0 then
                self:drawRect(row.barX, row.barY, row.barW, row.barH, color(colors.line))
                self:drawRect(row.barX, row.barY, row.barW * row.fraction, row.barH, row.valueInBar and 0.7 or 1, tone.r, tone.g, tone.b)
                if row.ticks then
                    for _, tx in ipairs(row.ticks) do self:drawRect(tx, row.tickY, 1, row.tickH, 0.7, 0.92, 0.92, 0.9) end
                end
                if row.valueInBar then
                    -- A dark outline keeps the value readable on any fill.
                    for _, d in ipairs(outline) do
                        self:drawTextCentre(row.text, row.valueX + d[1], y + d[2], 0, 0, 0, 0.9, UIFont.Small)
                    end
                    self:drawTextCentre(row.text, row.valueX, y, t.r, t.g, t.b, 1, UIFont.Small)
                end
            end
            if row.trend ~= 0 then self:drawText(row.trend > 0 and "^" or "v", row.trendX, y, m.r, m.g, m.b, 1, UIFont.Small) end
            if row.valueBeside then self:drawText(row.text, row.trendX + row.trendWidth + 2, y, tone.r, tone.g, tone.b, 1, UIFont.Small) end
        end
    end
    if self.moreText then
        self:drawText(self.moreText, pad, self.moreY, colors.faint.r, colors.faint.g, colors.faint.b, 1, UIFont.Small)
    end
    self:showTip(hovered)
end

function Vitals:renderStrip(style, hovered)
    local line, tones, t = style.line, style.tones, colors.text
    for _, row in ipairs(self.rows) do
        if row.shown then
            local tone = tones[row.tone] or colors.muted
            if hovered == row then self:drawRect(row.left + 1, row.top + 1, row.right - row.left - 2, row.bottom - row.top - 2, 0.08, 1, 1, 1) end
            if row.iconTex then
                self:drawTextureScaledAspect(row.iconTex, row.left + 3, row.top + 1, line, line, 1, 1, 1, 1)
            elseif row.name then
                self:drawText(row.name, row.left + 3, row.top + 1, t.r, t.g, t.b, 1, UIFont.Small)
            end
            if row.valueWidth > 0 then self:drawTextRight(row.text, row.valueRight, row.top + 1, tone.r, tone.g, tone.b, 1, UIFont.Small) end
            if row.trend ~= 0 then self:drawText(row.trend > 0 and "^" or "v", row.trendX, row.top + 1, colors.muted.r, colors.muted.g, colors.muted.b, 1, UIFont.Small) end
            self:drawRect(row.barX, row.barY, row.barW, row.barH, color(colors.line))
            self:drawRect(row.barX, row.barY, row.barW * row.fraction, row.barH, 1, tone.r, tone.g, tone.b)
            if row.ticks then
                for _, tx in ipairs(row.ticks) do self:drawRect(tx, row.tickY, 1, row.tickH, 0.7, 0.92, 0.92, 0.9) end
            end
        end
    end
    if self.moreText then
        self:drawText(self.moreText, 4, self.moreY, colors.faint.r, colors.faint.g, colors.faint.b, 1, UIFont.Small)
    end
    self:showTip(hovered)
end

-- The stat row under a point of the panel.
function Vitals:rowAt(x, y)
    for _, row in ipairs(self.rows) do
        if row.shown and row.metric and x >= row.left and x < row.right and y >= row.top and y < row.bottom then return row end
    end
end

-- What a row means: the moodle's own words, the value against its tier lines
-- and warning line, and when it next changes at the current rate.
function Vitals:tipFor(row)
    local metric, player = row.metric, self.player
    local c, tones = colors, HudSettings.tones(self.playerNum)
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

return Vitals
