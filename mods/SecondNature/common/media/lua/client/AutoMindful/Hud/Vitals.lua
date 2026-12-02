-- The Vitals panel: the stats a player chose, each a row with the moodle's
-- picture, its name, a bar notched at the moodle's tiers, its value and which
-- way it is heading, coloured along a ramp as it worsens (quiet while fine).
-- Groups have headings that fold on a click and still count their problems;
-- the title bar says how things stand at a glance. Hover a row for what it
-- means and when it next changes, right-click for options, hold to move,
-- drag the corner grip to resize.
local Panel = require "AutoMindful/Hud/Panel"
local Metrics = require "AutoMindful/Hud/Metrics"
local HudSettings = require "AutoMindful/Hud/HudSettings"
local Style = require "AutoMindful/Hud/Style"
local MoodleClock = require "AutoMindful/MoodleClock"
local Clock = require "AutoMindful/Clock"
local Theme = require "AutoMindful/Theme"

local Vitals = Panel:derive("SecondNatureVitals")
Vitals.metricsMs = 10000
Vitals.sizeKey, Vitals.sizeAxis = "width", "x"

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
function Vitals.widthFor(num, line)
    return math.floor((tonumber(HudSettings.get(num, "width")) or 230) * math.max(1, (line or Theme.line()) / 16) + 0.5)
end

function Vitals:new(player)
    local num = player:getPlayerNum()
    local o = Panel.new(self, player, "vitals", 70, 120, Vitals.widthFor(num), 40)
    o.rows, o.nextRefresh, o.nextMetrics, o.more = {}, 0, 0, 0
    return o
end

-- A stat's colour now: along the ramp as it worsens; while it is fine and
-- Quiet when fine is on, a muted colour that warms only as it nears its line.
local calm, hot = {}, {}
local function colourInto(out, look, s)
    Style.rampInto(hot, look.ramp, s, look.steps)
    if look.calm and s < 0.25 then
        Style.calmInto(calm, look.ramp)
        local t = (s / 0.25) ^ 2
        out.r, out.g, out.b = calm.r + (hot.r - calm.r) * t, calm.g + (hot.g - calm.g) * t, calm.b + (hot.b - calm.b) * t
    else
        out.r, out.g, out.b = hot.r, hot.g, hot.b
    end
    out.a = 1
    return out
end
Vitals.colourInto = colourInto

-- What to show now: the rows (headings and stats), and the summary.
function Vitals:collect(now)
    local num, player = self.playerNum, self.player
    -- The list itself changes only with the orders (of the stats, the groups
    -- and the skill categories) or a new stat or skill in the game: not remade
    -- for every setting, nor every step of a slider.
    local store = HudSettings.store(num)
    local order, groups, skills = store.order or "", store.groupOrder or "", store.skillOrder or ""
    if now >= self.nextMetrics or not self.metrics or self.metricsOrder ~= order or self.metricsGroups ~= groups or self.metricsSkills ~= skills then
        self.metrics, self.nextMetrics = HudSettings.metrics(num), now + Vitals.metricsMs
        self.metricsOrder, self.metricsGroups, self.metricsSkills = order, groups, skills
    end
    local grouped = HudSettings.get(num, "grouped") == true
    -- The strip draws no headings, so nothing in it can be folded away.
    local strip = HudSettings.get(num, "columns") == "strip"
    local trend = HudSettings.get(num, "trend") == true
    local look = self.look
    -- A group heading is {heading = its label, group = its key (the group's
    -- name, or "Skills/<category>" for a skill category: one level in, depth 1)}.
    -- A skill's row sits under its group's heading and its category's; folding
    -- the group folds the categories with it.
    local rows, heading, top = {}, nil, nil
    local problems, worst = 0, 0
    for _, metric in ipairs(self.metrics) do
        if not HudSettings.groupHidden(num, metric.group) and not (metric.subKey and HudSettings.groupHidden(num, metric.subKey))
            and HudSettings.shown(num, metric) then
            local value = Metrics.value(metric, player)
            if value then
                local warn = HudSettings.warn(num, metric)
                local problem = Metrics.problem(metric, value, warn, player)
                local s = Metrics.severity(metric, value, warn, player)
                if problem then problems, worst = problems + 1, math.max(worst, s) end
                if grouped then
                    if not top or top.group ~= metric.group then
                        top = {heading = metric.group, group = metric.group, depth = 0, folded = not strip and HudSettings.folded(num, metric.group),
                            problems = 0, worst = 0, hidden = 0}
                        rows[#rows + 1], heading = top, top
                    end
                    if not metric.subKey then
                        heading = top
                    elseif top.folded then
                        heading = top
                    elseif not heading or heading.group ~= metric.subKey then
                        heading = {heading = metric.subLabel, group = metric.subKey, depth = 1, folded = not strip and HudSettings.folded(num, metric.subKey),
                            problems = 0, worst = 0, hidden = 0}
                        rows[#rows + 1] = heading
                    end
                end
                if top and problem then top.problems, top.worst = top.problems + 1, math.max(top.worst, s) end
                if heading and heading ~= top and problem then heading.problems, heading.worst = heading.problems + 1, math.max(heading.worst, s) end
                if heading and heading.folded then
                    heading.hidden = heading.hidden + 1
                elseif HudSettings.visible(num, metric, problem) then
                    local flipped = HudSettings.flipped(num, metric)
                    local direction = trend and Metrics.trend(metric, player) or 0
                    rows[#rows + 1] = {metric = metric, value = value, warn = warn, problem = problem, severity = s, flipped = flipped,
                        label = Metrics.labelFor(metric, flipped), text = Metrics.text(metric, value, flipped, player),
                        fraction = Metrics.fraction(metric, value, flipped), trend = flipped and -direction or direction,
                        worsening = Metrics.worsening(metric, direction), color = colourInto({}, look, s)}
                end
            end
        end
    end
    -- A heading with nothing under it (and not folded) goes; with only problems
    -- on, a folded one goes too unless it holds one, so nothing showing still
    -- means nothing is wrong.
    local only = HudSettings.get(num, "onlyProblems") == true
    for index = #rows, 1, -1 do
        local row = rows[index]
        -- (Nothing under it: the next row is no deeper heading's, nor a stat's.)
        local after = rows[index + 1]
        local empty = not after or (after.heading and after.depth <= (row.depth or 0))
        if row.heading and ((not row.folded and empty) or (row.folded and only and row.problems == 0)) then table.remove(rows, index) end
    end
    for _, row in ipairs(rows) do
        if row.heading then row.color = colourInto({}, look, row.worst) end
    end
    self.problems, self.worst = problems, worst
    self.summaryColor = colourInto(self.summaryColor or {}, look, problems > 0 and math.max(0.3, worst) or 0)
    self.summary = problems == 0 and "All well" or (problems == 1 and "1 to watch" or (problems .. " to watch"))
    return rows
end

-- The panel's size and every row's place, bar, notches and hover box, worked
-- out once per refresh rather than every frame: one column or two, kept
-- inside the survivor's part of the screen, rows that do not fit counted on a
-- last line instead of running off the edge.
function Vitals:layout()
    local num, line, font = self.playerNum, self.line, self.font
    local left, top, width, height = Panel.screen(num)
    local compact = HudSettings.get(num, "compact") == true
    local stacked = HudSettings.get(num, "rowStyle") == "stacked"
    local bar = self.look.bar
    local values = HudSettings.get(num, "values")
    local style = {line = line, font = font, pad = compact and 6 or 8, icons = HudSettings.get(num, "icons") == true,
        names = HudSettings.get(num, "names"), values = values, ticks = HudSettings.get(num, "ticks") == true, bar = bar,
        stacked = stacked, compact = compact}
    style.barH = (bar == "slim" and 2) or (compact and 5 or 7)
    if values == "bar" and bar ~= "none" and bar ~= "slim" and not stacked then style.barH = line + 2 end
    style.rowH = stacked and (line + style.barH + (compact and 6 or 10)) or (math.max(line, style.barH) + (compact and 3 or 7))
    style.headH = line + (compact and 3 or 7)
    self.style = style
    local rows = self.rows
    local function h(row) return row.heading and style.headH or style.rowH end
    self.opacity = tonumber(HudSettings.get(num, "opacity")) or 0.72
    self.emptyText = HudSettings.get(num, "onlyProblems") and "All well" or "No stats chosen"
    style.strip = HudSettings.get(num, "columns") == "strip"
    if style.strip then return self:layoutStrip(style, left, top, width, height) end
    -- Two columns only where both fit side by side, with a docked figure beside them.
    local colW = math.min(Vitals.widthFor(num, line), width)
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
            if row.heading and row.depth == 0 and index > 1 and (not best or math.abs(acc - total / 2) < best) then split, best = index, math.abs(acc - total / 2) end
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
    local top0, bottomPad = self.titleH + (self.titleH > 0 and 2 or style.pad - 2), style.pad - 2
    -- Moved up as far as it needs to fit, never above the top; only then are rows cut.
    local full = top0 + math.max(line, tall[1], tall[2]) + bottomPad
    self:setY(math.max(top, math.min(wantY, top + height - full)))
    local room = top + height - self:getY() - top0 - bottomPad
    local limit = (tall[1] > room or tall[2] > room) and (room - line - 2) or room
    -- Each column in order until a row does not fit; the rest of it is counted.
    -- A heading left with none of its stats under it goes too.
    local used, more = 0, 0
    local function fill(first, last, x0)
        local y, open, lastShown = 0, true, nil
        for index = first, last do
            local row = rows[index]
            local rh = h(row)
            row.shown = open and y + rh <= limit
            if row.shown then
                row.x0, row.y, lastShown = x0, top0 + y, row
                y = y + rh
            else
                open = false
                if row.metric then more = more + 1 end
            end
        end
        if lastShown and lastShown.heading and not lastShown.folded then lastShown.shown, y = false, lastShown.y - top0 end
        used = math.max(used, y)
    end
    fill(1, split - 1, 0)
    if split <= #rows then fill(split, #rows, colW) end
    self.more, self.moreY = more, top0 + used
    self.moreText = more > 0 and ("+" .. more .. " more (screen edge)") or nil
    self:setHeight(math.max(top0 + line + bottomPad, top0 + used + bottomPad + (more > 0 and line + 2 or 0)))
    self:placeRows(style, rows, colW)
end

-- Inside each row: picture, name, bar, value and arrow, lined up in columns
-- across the panel (names and values as wide as the widest shown).
function Vitals:placeRows(style, rows, colW)
    local line, pad, font = style.line, style.pad, style.font
    local iconW = style.icons and (line + 6) or 0
    local arrowW = 0
    local nameW, valueW = 0, 0
    for _, row in ipairs(rows) do
        if row.metric and row.shown then
            nameW = math.max(nameW, Theme.width(row.label, font))
            valueW = math.max(valueW, Theme.width(row.text, font))
            if row.trend ~= 0 then arrowW = 9 end
        end
    end
    local inner = colW - 2 * pad - iconW
    local showValue = style.values ~= "off"
    local valueBeside = showValue and (style.values == "beside" or style.bar == "none" or style.bar == "slim" or style.stacked)
    local beside = valueBeside and (valueW + 6) or 0
    local names = style.names ~= "off"
    if style.names == "auto" and inner - beside - arrowW - nameW - 8 < 50 then names = false end
    if not style.stacked then nameW = names and math.min(nameW + 8, math.floor(inner * 0.5)) or 0 end
    for _, row in ipairs(rows) do
        if row.shown and row.heading then
            row.left, row.right, row.top, row.bottom = row.x0, row.x0 + colW, row.y, row.y + style.headH
            row.labelText = string.upper(row.heading)
            row.labelW = Theme.width(row.labelText, font)
            row.countText = row.folded and (row.problems > 0 and tostring(row.problems) or (row.hidden > 0 and tostring(row.hidden) or nil)) or nil
            row.countW = row.countText and (Theme.width(row.countText, font) + 10) or 0
        elseif row.shown then
            local x0, y = row.x0, row.y
            row.left, row.right, row.top, row.bottom = x0, x0 + colW, y, y + style.rowH
            row.iconTex = style.icons and texture(row.metric.icon) or nil
            row.iconX, row.iconY = x0 + pad, y + math.floor((line - line) / 2)
            local x = x0 + pad + iconW
            local right = x0 + colW - pad
            -- A stat without a picture keeps its name even with names hidden.
            local named = names or not row.iconTex
            row.valueBeside = valueBeside
            row.valueRight = right - arrowW
            row.arrowX = right - 7
            if style.stacked then
                row.name = named and Theme.fit(row.label, math.max(0, right - x - beside - arrowW - 4), font) or nil
                row.nameX, row.textY = x, y
                row.barX, row.barW, row.barY, row.barH = x, math.max(0, right - x), y + line + 3, style.barH
            else
                local nw = named and (names and nameW or math.min(Theme.width(row.label, font) + 8, math.floor(inner * 0.5))) or 0
                row.name = nw > 0 and Theme.fit(row.label, nw - 6, font) or nil
                row.nameX, row.textY = x, y + math.floor((math.max(line, style.barH) - line) / 2)
                row.barX = x + nw
                row.barW = math.max(0, right - arrowW - beside - row.barX)
                row.barH = style.barH
                row.barY = y + math.floor((math.max(line, style.barH) - style.barH) / 2)
                if style.bar == "slim" then row.barY = row.textY + line - 1 end
            end
            row.iconY = row.textY
            row.valueInBar = showValue and not valueBeside and row.barW >= Theme.width(row.text, font) + 8
            if showValue and not valueBeside and not row.valueInBar then
                -- Too narrow to write in: beside it after all.
                row.barW = math.max(0, row.barW - Theme.width(row.text, font) - 6)
                row.valueBeside = true
            end
            if style.bar == "none" then row.barW = 0 end
            row.valueX = row.barX + row.barW / 2
            self:placeMarks(style, row)
        end
    end
end

-- Notches where each moodle tier starts, and the segments split there.
function Vitals:placeMarks(style, row)
    row.ticks, row.segments = nil, nil
    if row.barW <= 0 then return end
    -- Neither notches nor segments to place.
    if style.bar ~= "segments" and (not style.ticks or style.bar == "slim") then return end
    local metric = row.metric
    local cuts = {}
    if metric.lines then
        for k, at in ipairs(metric.lines) do cuts[k] = Metrics.fraction(metric, at, row.flipped) end
        table.sort(cuts)
    end
    if style.ticks and #cuts > 0 and style.bar ~= "segments" and style.bar ~= "slim" then
        row.ticks = {}
        for k, f in ipairs(cuts) do row.ticks[k] = row.barX + math.floor(row.barW * f + 0.5) end
    end
    if style.bar == "segments" then
        if #cuts == 0 then cuts = {0.25, 0.5, 0.75} end
        row.segments = {}
        local from = 0
        for _, f in ipairs(cuts) do
            if f > from + 0.02 and f < 0.98 then row.segments[#row.segments + 1] = {from, f}; from = f end
        end
        row.segments[#row.segments + 1] = {from, 1}
    end
end

-- The horizontal strip: each stat a small cell, its moodle picture and value
-- on top (a stat with no picture: its name, in a cell twice as wide), its bar
-- below; a little gap between groups; wrapping at the screen's edge, short of
-- a docked figure. Lines that do not fit are counted.
Vitals.stripCell = 74
function Vitals:layoutStrip(style, left, top, width, height)
    local line, font, rows = style.line, style.font, self.rows
    local pad = 4
    local scale = math.max(1, line / 16)
    local cellW, cellH, gap = math.floor(Vitals.stripCell * scale + 0.5), line + 12, 8
    local values = style.values ~= "off"
    local arrow = 9
    local avail = math.max(cellW + 8, width - self:figureRoom())
    local top0 = self.titleH + (self.titleH > 0 and 2 or 4)
    -- Each cell's width from what it holds, never wider than a line.
    local x, y, widest, started = 6, top0, 0, false
    for _, row in ipairs(rows) do
        row.shown = false
        if row.heading then
            if started and x > 6 then x = x + gap end
        else
            row.iconTex = style.icons and texture(row.metric.icon) or nil
            row.valueWidth = values and Theme.width(row.text, font) or 0
            row.trendWidth = row.trend ~= 0 and arrow or 0
            local needs = (row.iconTex and line or Theme.width(row.label, font)) + row.valueWidth + row.trendWidth + 4 * pad
            row.cellW = math.min(math.max(row.iconTex and cellW or 2 * cellW, needs), avail - 12)
            if x + row.cellW > avail - 6 and x > 6 then x, y = 6, y + cellH end
            row.x0, row.y, started = x, y, true
            x = x + row.cellW
            widest = math.max(widest, x)
        end
    end
    local wantX, wantY = self:wantedPlace()
    local full = y + cellH + 6
    self:setY(math.max(top, math.min(wantY, top + height - full)))
    local room = top + height - self:getY()
    local limit = full > room and (room - line - 6) or room
    local used, more, any = top0, 0, false
    for _, row in ipairs(rows) do
        if row.metric then
            any = true
            row.shown = row.y + cellH <= limit
            if row.shown then used = math.max(used, row.y + cellH) else more = more + 1 end
        end
    end
    self.more, self.moreY = more, used + 2
    self.moreText = more > 0 and ("+" .. more .. " more (screen edge)") or nil
    -- Short of room, the short form.
    if self.moreText and Theme.width(self.moreText, font) + 8 > avail then self.moreText = "+" .. more .. " more" end
    -- Wide enough for its cells, its title, and the "+N more" line or the empty note.
    local textWidth = (self.moreText and Theme.width(self.moreText, font)) or ((not any) and Theme.width(self.emptyText, font)) or 0
    local titleWidth = self.titleH > 0 and (Theme.width("VITALS  " .. (self.summary or ""), font) + 24) or 0
    self:setWidth(math.min(math.max(widest + 6, textWidth + 12, cellW, titleWidth), avail))
    self:setX(math.max(left, math.min(wantX, left + width - self.width)))
    self:setHeight(math.max(top0 + line + 8, used + 6 + (more > 0 and line + 2 or 0)))
    -- A strip cell's bar is a pill or segments, never slim; one table for all of them.
    local marks = {ticks = style.ticks, bar = style.bar == "segments" and "segments" or "pill"}
    for _, row in ipairs(rows) do
        if row.shown then
            local x0, y0, w = row.x0, row.y, row.cellW
            row.left, row.right, row.top, row.bottom = x0, x0 + w, y0, y0 + cellH
            row.valueRight = x0 + w - pad - row.trendWidth
            row.arrowX = x0 + w - pad - 7
            row.textY = y0 + 2
            row.name = (not row.iconTex) and Theme.fit(row.label, math.max(0, w - row.valueWidth - row.trendWidth - 3 * pad), font) or nil
            row.nameX = x0 + pad
            row.iconX, row.iconY = x0 + pad, y0 + 2
            row.barX, row.barW, row.barY, row.barH = x0 + pad, w - 2 * pad, y0 + line + 5, 4
            row.valueBeside = row.valueWidth > 0
            self:placeMarks(marks, row)
        end
    end
end

function Vitals:update()
    if not Panel.update(self) then return end
    local now = getTimestampMs()
    local rate = tonumber(HudSettings.get(self.playerNum, "rate")) or 250
    if now < self.nextRefresh and self.revision == HudSettings.revision then
        -- Being resized: lay out again from the new size, the stats not read again.
        if self.sizeDirty then
            self.sizeDirty = nil
            self.tipKey = nil
            self:layout()
            self:arrangeDock()
        end
        return
    end
    self.sizeDirty = nil
    self.nextRefresh, self.revision = now + rate, HudSettings.revision
    self.rows = self:collect(now)
    self.tipKey = nil
    self:layout()
    self:arrangeDock()
end

function Vitals:prerender()
    if not self.look then return end
    self:drawFrame(self.opacity or 0.72)
end

-- A bar: the empty track, the filled part, the notches cut where the moodle's
-- tiers start; or segments; or a slim line.
function Vitals:drawBar(row, color, alpha)
    local theme, style = self.look.theme, self.style
    local x, y, w, h = row.barX, row.barY, row.barW, row.barH
    if w <= 0 then return end
    local track = theme.track
    if row.segments then
        for _, seg in ipairs(row.segments) do
            local sx = x + math.floor(w * seg[1] + 0.5) + (seg[1] > 0 and 1 or 0)
            local sw = math.floor(w * seg[2] + 0.5) - math.floor(w * seg[1] + 0.5) - (seg[1] > 0 and 1 or 0) - (seg[2] < 1 and 1 or 0)
            Style.box(self, sx, y, sw, h, 2, track.a, track)
            local filled = math.max(0, math.min(1, (row.fraction - seg[1]) / (seg[2] - seg[1])))
            if filled > 0 then Style.box(self, sx, y, sw * filled, h, 2, alpha, color) end
        end
        return
    end
    if style.bar == "slim" then
        self:drawRect(x, y, w, h, track.a, track.r, track.g, track.b)
        self:drawRect(x, y, w * row.fraction, h, alpha, color.r, color.g, color.b)
        return
    end
    Style.pill(self, x, y, w, h, track.a, track)
    Style.pill(self, x, y, w * row.fraction, h, alpha, color)
    if row.ticks then
        local bg = theme.bg
        for _, tx in ipairs(row.ticks) do
            if tx > x + 2 and tx < x + w - 2 then self:drawRect(tx, y, 1, h, 0.45, bg.r, bg.g, bg.b) end
        end
    end
end

-- The rows as laid out. With only problems on and nothing wrong, it says so.
function Vitals:render()
    local style, look = self.style, self.look
    if not style or not look then return end
    local theme, font, line, shadow = look.theme, self.font, self.line, look.shadow
    self:drawTitle("VITALS", self.summary, self.problems and self.problems > 0 and self.summaryColor or theme.muted)
    if #self.rows == 0 then
        self:hideTip()
        Style.text(self, self.emptyText or "", style.pad, self.titleH + (self.titleH > 0 and 2 or 4), theme.faint, 1, font, nil, shadow)
        self:drawGrip(); self:drawHintBelow()
        return
    end
    local hovered = (self:isMouseOver() and not self.press and not self.passing) and self:rowAt(self:getMouseX(), self:getMouseY()) or nil
    if style.strip then
        self:renderStrip(style, hovered)
    else
        for _, row in ipairs(self.rows) do
            if row.shown and row.heading then
                self:drawHeading(row, style, hovered == row)
            elseif row.shown then
                self:drawRow(row, style, hovered == row)
            end
        end
    end
    if self.moreText then Style.text(self, self.moreText, style.pad, self.moreY, theme.faint, 1, font, nil, shadow) end
    self:drawGrip()
    self:drawHintBelow()
    self:showTip(hovered and hovered.metric and hovered or nil)
end

function Vitals:drawHeading(row, style, hovered)
    local look, font = self.look, self.font
    local theme = look.theme
    -- A skill category sits a step in from its group's heading.
    local x, y = row.x0 + style.pad + row.depth * 8, row.y + math.floor((style.headH - self.line) / 2)
    local foldable = HudSettings.get(self.playerNum, "foldClick") == true
    if hovered and foldable then Style.box(self, row.x0 + 3, row.y, style.colW - 6, style.headH, 4, theme.hover.a, theme.hover) end
    local cs = math.max(5, math.floor(self.line * 0.36))
    local cy = y + math.floor((self.line - cs) / 2)
    if foldable then Style.chevron(self, x, cy, cs, not row.folded, 0.7, theme.muted) end
    local tx = x + (foldable and cs + 6 or 0)
    Style.text(self, row.labelText, tx, y, look.accent, 0.8, font, nil, look.shadow)
    local lineX = tx + row.labelW + 8
    local right = row.x0 + style.colW - style.pad
    if row.countText then
        local warn = row.problems > 0
        local cw = row.countW
        Style.box(self, right - cw, y + 1, cw, self.line - 1, math.floor((self.line - 1) / 2), warn and 0.9 or 0.35, warn and row.color or theme.muted)
        Style.text(self, row.countText, right - cw / 2, y, warn and theme.bg or theme.text, 1, font, "centre")
        right = right - cw - 6
    end
    if right > lineX then self:drawRect(lineX, y + math.floor(self.line / 2), right - lineX, 1, 0.08, 1, 1, 1) end
end

function Vitals:drawRow(row, style, hovered)
    local look, font = self.look, self.font
    local theme, shadow = look.theme, look.shadow
    local color, fine = row.color, row.severity < 0.25
    if hovered then Style.box(self, row.x0 + 3, row.y, style.colW - 6, style.rowH, 4, theme.hover.a, theme.hover) end
    if row.iconTex then
        local size = self.line
        self:drawTextureScaledAspect(row.iconTex, row.iconX, row.iconY, size, size, fine and 0.85 or 1, 1, 1, 1)
    end
    if row.name then Style.text(self, row.name, row.nameX, row.textY, fine and theme.text or theme.text, fine and 0.85 or 1, font, nil, shadow) end
    self:drawBar(row, color, fine and 0.9 or 1)
    local valueColor = fine and theme.text or color
    if row.valueInBar then
        -- A dark edge keeps the value readable on any fill.
        local vy = row.barY + math.floor((row.barH - self.line) / 2)
        self:drawTextCentre(row.text, row.valueX + 1, vy + 1, 0, 0, 0, 0.85, font)
        self:drawTextCentre(row.text, row.valueX, vy, 1, 1, 1, 1, font)
    elseif row.valueBeside then
        Style.text(self, row.text, row.valueRight, row.textY, valueColor, fine and 0.85 or 1, font, "right", shadow)
    end
    self:drawTrend(row, row.arrowX, row.textY + math.floor((self.line - 5) / 2))
end

-- The arrow: worsening in the stat's colour, recovering in the ramp's good colour.
local good = {}
function Vitals:drawTrend(row, x, y)
    if row.trend == 0 then return end
    local theme = self.look.theme
    local color = row.worsening and (row.severity >= 0.25 and row.color or theme.muted) or Style.rampInto(good, self.look.ramp, 0)
    Style.arrow(self, x, y, 7, row.trend > 0, 0.9, color)
end

function Vitals:renderStrip(style, hovered)
    local look, font, line = self.look, self.font, self.line
    local theme, shadow = look.theme, look.shadow
    for _, row in ipairs(self.rows) do
        if row.shown then
            local fine = row.severity < 0.25
            if hovered == row then Style.box(self, row.left + 1, row.top, row.right - row.left - 2, row.bottom - row.top, 4, theme.hover.a, theme.hover) end
            if row.iconTex then
                self:drawTextureScaledAspect(row.iconTex, row.iconX, row.iconY, line, line, fine and 0.85 or 1, 1, 1, 1)
            elseif row.name then
                Style.text(self, row.name, row.nameX, row.textY, theme.text, 0.9, font, nil, shadow)
            end
            if row.valueWidth > 0 then
                Style.text(self, row.text, row.valueRight, row.textY, fine and theme.text or row.color, fine and 0.85 or 1, font, "right", shadow)
            end
            self:drawTrend(row, row.arrowX, row.textY + math.floor((line - 5) / 2))
            self:drawBar(row, row.color, fine and 0.9 or 1)
        end
    end
end

-- The stat row or heading under a point of the panel.
function Vitals:rowAt(x, y)
    for _, row in ipairs(self.rows) do
        if row.shown and row.left and x >= row.left and x < row.right and y >= row.top and y < row.bottom then return row end
    end
end

-- A grip drag is scaled back by the font and split across the columns.
function Vitals:sizeScale()
    local columns = (self.style and self.style.colW and self.width > self.style.colW + 1) and 2 or 1
    return math.max(1, self.line / 16) * columns
end

-- A grip drag: sideways sets the width; up or down, the panel's height can
-- only change with its arrangement, so dragging it well up splits the stats
-- into two columns (where they fit) and well down puts them back in one.
function Vitals:beginResize(press)
    press.columns = tonumber(HudSettings.get(self.playerNum, "columns")) or 1
end

function Vitals:resizeTo(press, dx, dy)
    Panel.resizeTo(self, press, dx, dy)
    local from = press.columns
    if from ~= 1 and from ~= 2 then return end
    local want = from
    if from == 1 and dy < -press.height / 3 then want = 2 elseif from == 2 and dy > press.height / 2 then want = 1 end
    local now = tonumber(HudSettings.get(self.playerNum, "columns")) or 1
    -- Switched to two only where the layout would show them side by side; once
    -- two (chosen before, or by this drag), they stay, whatever fits now.
    local fits = true
    if want == 2 and want ~= now then
        local _, _, screenWidth = Panel.screen(self.playerNum)
        local colW = math.min(Vitals.widthFor(self.playerNum, self.line), screenWidth)
        fits = colW * 2 + self:figureRoom() <= screenWidth
    end
    if from == 1 and want == 2 and now ~= 2 and not fits then want = 1 end
    if want ~= now then
        local entry = HudSettings.byKey.columns
        -- The default is kept as nothing, as every setting is.
        -- The drag goes on from here at the new arrangement's scale, so the edge
        -- keeps to the pointer.
        press.size, press.mx = self:sizeValue(), getMouseX()
        -- (At the scale of what is drawn: one column where two do not fit.)
        press.scale = math.max(1, self.line / 16) * ((want == 2 and fits) and 2 or 1)
        if entry and want == entry.default then want = nil end
        HudSettings.store(self.playerNum).columns = want
        self:resized()
    end
end

-- The strip sizes itself to its cells: no grip to resize it.
function Vitals:inGrip(x, y)
    if self.style and self.style.strip then return false end
    return Panel.inGrip(self, x, y)
end

-- A click on a heading folds or opens its group.
function Vitals:clicked(x, y)
    local row = self:rowAt(x, y)
    if row and row.heading and HudSettings.get(self.playerNum, "foldClick") == true then
        HudSettings.setFolded(self.playerNum, row.group, not row.folded)
    end
end

-- What a row means: its value and what the stat is, the moodle's own words,
-- when it next changes at the current rate, and where it counts as a problem.
function Vitals:tipFor(row)
    local metric, player = row.metric, self.player
    local c = Theme.colors
    local valueColor = row.severity >= 0.25 and row.color or c.text
    local lines = {{{row.label, c.text}, {"  " .. row.text, valueColor}}}
    if row.flipped then lines[#lines + 1] = {{"Counting down: " .. metric.label .. " " .. metric.format(row.value, player) .. ".", c.faint}} end
    if metric.about then lines[#lines + 1] = {{metric.about, c.muted}} end
    if metric.moodle then
        local moodles = read(function() return player:getMoodles() end, nil)
        local kind = MoodleType and MoodleType[metric.moodle]
        local level = moodles and kind and read(function() return moodles:getMoodleLevel(kind) end, 0) or 0
        if level > 0 then
            local name = read(function() return moodles:getMoodleDisplayString(kind) end, nil)
            local about = read(function() return moodles:getMoodleDescriptionString(kind) end, nil)
            if name then lines[#lines + 1] = {{name .. ", tier " .. level .. " of 4", valueColor}} end
            if about and about ~= "" then lines[#lines + 1] = {{Theme.plain(about) or about, c.muted}} end
        end
        if metric.lines and not metric.level then
            local timing = MoodleClock.when(level, row.value, MoodleClock.rate(player, metric.moodle), metric.lines, metric.falling)
            local function at(minutes, words)
                local game, real = Clock.parts(minutes)
                lines[#lines + 1] = {{words, c.muted}, {game, c.text}, {" (" .. real .. " real)", c.faint}}
            end
            if timing.worse then at(timing.worse, level == 0 and "Moodle shows in " or "Worse in ")
            elseif timing.gone then at(timing.gone, "Gone in ") end
        end
    end
    if row.warn and not metric.band and not metric.calories and not metric.level and not metric.fatal then
        local shown = metric.ideal and (metric.format(metric.ideal + row.warn, player) .. " or " .. metric.format(metric.ideal - row.warn, player))
            or (row.flipped and metric.percent and Metrics.text(metric, row.warn, true, player)) or metric.format(row.warn, player)
        local down = HudSettings.direction(self.playerNum, metric) == "left"
        local words = metric.ideal and "Counts as a problem past " or (down and "Counts as a problem below " or "Counts as a problem above ")
        lines[#lines + 1] = {{words .. shown .. ".", c.faint}}
    end
    lines[#lines + 1] = {{"Right-click for options. Hold to move.", c.faint}}
    return Theme.rich(lines)
end

return Vitals
