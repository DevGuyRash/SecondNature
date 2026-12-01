-- The HUD's settings, each declared once here: the HUD tab draws them, the
-- HUD's right-click menu offers the quick ones, and they are saved per
-- computer and per split-screen player (like the window's place), in
-- Zomboid/Lua/AutoMindful/hud-<player>.txt as key=value lines.
local Metrics = require "AutoMindful/Hud/Metrics"
local Theme = require "AutoMindful/Theme"

local HudSettings = {}

-- {key, kind = "toggle" | "choice", default, choices = {{value, label}}, label, tip, quick}
HudSettings.schema = {
    {key = "vitals", kind = "toggle", default = true, label = "Show the Vitals panel", quick = true,
        tip = "A small panel on the screen with the stats you choose, read live from the game."},
    {key = "body", kind = "choice", default = "hurt", label = "Body figure",
        choices = {{"hurt", "When hurt"}, {"always", "Always"}, {"off", "Hidden"}},
        tip = "The survivor's outline, each hurt part coloured by its worst wound. When hurt: shows while a wound needs care and a little after, never while you are pointing at it."},
    {key = "onlyProblems", kind = "toggle", default = false, label = "Only show problems", quick = true,
        tip = "Show a stat only once it passes its warning line (pinned stats always show). Nothing showing means nothing is wrong."},
    {key = "lock", kind = "toggle", default = false, label = "Lock in place", quick = true,
        tip = "The panels cannot be dragged by accident."},
    {key = "columns", kind = "choice", default = 1, label = "Layout",
        choices = {{1, "One column"}, {2, "Two columns"}, {"strip", "Horizontal strip"}},
        tip = "The stats in one column; split over two side by side (shorter, wider); or as a strip of small cells side by side, each its moodle picture (or its name, where it has none), value and bar, wrapping at the screen's edge."},
    {key = "compact", kind = "toggle", default = false, label = "Compact rows",
        tip = "Rows closer together, for more stats in less height. (The strip's cells are always compact.)"},
    {key = "grouped", kind = "toggle", default = true, label = "Group headings",
        tip = "Survival, Mental, Body, Nutrition and Other as headings; off lists the stats one after another."},
    {key = "icons", kind = "toggle", default = true, label = "Icons", tip = "The game's moodle picture beside each stat that has one."},
    {key = "names", kind = "choice", default = "full", label = "Stat names",
        choices = {{"full", "Full"}, {"off", "Off (icons only)"}}, tip = "The stat's name beside its bar. (The strip shows a stat's name only where it has no moodle picture.)"},
    {key = "values", kind = "choice", default = "beside", label = "Values",
        choices = {{"beside", "Beside the bar"}, {"bar", "In the bar"}, {"off", "Off"}},
        tip = "The number beside each bar, written over a taller bar, or not at all."},
    {key = "trend", kind = "toggle", default = true, label = "Trend arrows",
        tip = "An arrow when a stat is rising or falling, measured over the last game minutes."},
    {key = "ticks", kind = "toggle", default = true, label = "Moodle tier marks",
        tip = "A mark on the bar where each moodle tier starts, from the game's own lines."},
    {key = "width", kind = "choice", default = 200, label = "Width",
        choices = {{160, "Narrow"}, {200, "Normal"}, {260, "Wide"}, {320, "Widest"}}, tip = "How wide the Vitals panel is. (Each of the strip's cells fits what it holds.)"},
    {key = "bodySize", kind = "choice", default = 170, label = "Body figure size",
        choices = {{120, "Small"}, {170, "Normal"}, {230, "Large"}}, tip = "How tall the body figure is."},
    {key = "palette", kind = "choice", default = "standard", label = "Colours",
        choices = {{"standard", "Standard"}, {"colourblind", "Colour-blind safe"}},
        tip = "Good, warning and bad as green, amber and red; or as blue, yellow and orange-red, which differ in lightness too, so they stay apart with any colour vision. The badges on the body figure say it without colour anyway."},
    {key = "opacity", kind = "choice", default = 0.6, label = "Background",
        choices = {{0, "None"}, {0.35, "Light"}, {0.6, "Medium"}, {0.85, "Dark"}}, tip = "How dark the panels' background is."},
}

-- The colours for good, warning, bad and quiet, by the Colours setting. The
-- colour-blind palette is Okabe and Ito's sky blue, yellow and vermillion.
HudSettings.palettes = {
    standard = {good = Theme.colors.good, warn = Theme.colors.warn, bad = Theme.colors.bad, muted = Theme.colors.muted},
    colourblind = {good = {r = 0.34, g = 0.71, b = 0.91, a = 1}, warn = {r = 0.94, g = 0.89, b = 0.26, a = 1},
        bad = {r = 0.84, g = 0.37, b = 0.0, a = 1}, muted = Theme.colors.muted},
}

local byKey = {}
for _, entry in ipairs(HudSettings.schema) do byKey[entry.key] = entry end
HudSettings.byKey = byKey

local stores = {}

local function file(playerNum) return "AutoMindful/hud-" .. tostring(playerNum) .. ".txt" end

local function decode(text)
    if text == "true" then return true elseif text == "false" then return false end
    return tonumber(text) or text
end

local function load(playerNum)
    local store = {}
    if getFileReader then
        pcall(function()
            local reader = getFileReader(file(playerNum), false)
            if not reader then return end
            local line = reader:readLine()
            while line do
                local key, value = line:match("^([^=]+)=(.*)$")
                if key then store[key] = decode(value) end
                line = reader:readLine()
            end
            reader:close()
        end)
    end
    return store
end

function HudSettings.store(playerNum)
    playerNum = playerNum or 0
    stores[playerNum] = stores[playerNum] or load(playerNum)
    return stores[playerNum]
end

function HudSettings.save(playerNum)
    local store = HudSettings.store(playerNum)
    if not getFileWriter then return false end
    local keys = {}
    for key in pairs(store) do keys[#keys + 1] = key end
    table.sort(keys)
    local ok = pcall(function()
        local writer = getFileWriter(file(playerNum), true, false)
        if not writer then return end
        for _, key in ipairs(keys) do writer:write(key .. "=" .. tostring(store[key]) .. "\n") end
        writer:close()
    end)
    return ok
end

-- A setting's value: the player's, else the schema's default.
function HudSettings.get(playerNum, key)
    local value = HudSettings.store(playerNum)[key]
    if value ~= nil then return value end
    local entry = byKey[key]
    return entry and entry.default
end

function HudSettings.set(playerNum, key, value)
    HudSettings.store(playerNum)[key] = value
    HudSettings.save(playerNum)
    HudSettings.revision = (HudSettings.revision or 0) + 1
end

function HudSettings.label(key, value)
    local entry = byKey[key]
    for _, choice in ipairs(entry and entry.choices or {}) do
        if choice[1] == value then return choice[2] end
    end
    return tostring(value)
end

-- Per stat: shown, pinned (shows even with only problems), and the warning line.
function HudSettings.shown(playerNum, metric)
    local value = HudSettings.store(playerNum)["show." .. metric.id]
    if value == nil then return Metrics.defaults[metric.id] == true end
    return value == true
end

function HudSettings.pinned(playerNum, metric) return HudSettings.store(playerNum)["pin." .. metric.id] == true end

function HudSettings.warn(playerNum, metric)
    local value = HudSettings.store(playerNum)["warn." .. metric.id]
    if type(value) == "number" then return value end
    return metric.warn
end

-- Warning lines a player can pick for a stat: its moodle's tier lines where it
-- has one (named by tier), otherwise quarters of its range.
function HudSettings.warnChoices(metric)
    local out = {}
    if metric.lines then
        for index, line in ipairs(metric.lines) do out[#out + 1] = {line, "From moodle tier " .. index} end
    elseif metric.ideal then
        for _, degrees in ipairs({0.5, 1, 1.5, 2}) do out[#out + 1] = {degrees, string.format("%.1f degrees off", degrees)} end
    elseif metric.good == "high" or metric.good == "low" then
        for _, part in ipairs({0.25, 0.5, 0.75}) do
            local value = metric.min + part * (metric.max - metric.min)
            out[#out + 1] = {value, (metric.good == "high" and "Below " or "Above ") .. math.floor(part * 100 + 0.5) .. "%"}
        end
    end
    return out
end

-- The player's order of the stats: id -> position, from "order=id,id,...".
function HudSettings.rank(playerNum)
    local rank, text = {}, HudSettings.store(playerNum).order
    if type(text) == "string" then
        local index = 0
        for id in text:gmatch("[^,]+") do index = index + 1; rank[id] = index end
    end
    return rank
end

-- Move a stat one place up (-1) or down (1) among the stats of its group.
function HudSettings.move(playerNum, metric, step)
    local list = Metrics.all(HudSettings.rank(playerNum))
    local ids, at = {}, nil
    for _, m in ipairs(list) do
        ids[#ids + 1] = m.id
        if m.id == metric.id then at = #ids end
    end
    local other = at and list[at + step]
    if not other or other.group ~= metric.group then return false end
    ids[at], ids[at + step] = ids[at + step], ids[at]
    HudSettings.set(playerNum, "order", table.concat(ids, ","))
    return true
end

-- Whether two warning lines are the same (a saved number may come back a hair off).
function HudSettings.same(a, b) return a ~= nil and b ~= nil and math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a)) end

function HudSettings.tones(playerNum)
    return HudSettings.palettes[HudSettings.get(playerNum, "palette")] or HudSettings.palettes.standard
end

function HudSettings.forget() stores = {} end

return HudSettings
