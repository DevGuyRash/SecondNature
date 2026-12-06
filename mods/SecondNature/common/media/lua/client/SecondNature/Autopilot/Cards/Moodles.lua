-- The Moodles card: every moodle showing, each with a bar and when it next
-- changes. Lifestyle's Zen and Mindfulness count down by their own rules
-- (ZenMoodle); the game's moodles by how fast the value behind each is moving
-- (MoodleClock). Each says when it is gone altogether the same way, last tier
-- or not.
local Clock = require "SecondNature/Autopilot/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Registry = require "SecondNature/Autopilot/Registry"
local ZenMoodle = require "SecondNature/Autopilot/ZenMoodle"
local MoodleClock = require "SecondNature/Autopilot/MoodleClock"
local Sort = require "SecondNature/Core/Lang/Sort"
local Num = require "SecondNature/Core/Lang/Num"
local colors = Theme.colors

local Card = {id = "moodles", title = "Moodles", order = 30}
local zenNames = {"Zen I", "Zen II", "Zen III", "Zen IV"}

-- Lifestyle's first ({timer = ...}), then the game's, most severe first.
function Card.read(player)
    local model = {}
    for _, name in ipairs({"Zen", "MindfulState"}) do
        local _, timer = ZenMoodle.countdown(player, name)
        if timer then model[#model + 1] = {name = name, timer = timer, label = name == "Zen" and zenNames[timer.tier] or timer.name} end
    end
    for _, entry in ipairs(MoodleClock.read(player)) do model[#model + 1] = entry end
    return #model > 0 and model or nil
end

local function zenFraction(t) return t.held and 1 or t.left / math.max(1, t.span) end

-- The pill names the worst of the game's moodles, or else how much of the first
-- Lifestyle tier is left, like its bar.
function Card.pill(m)
    local worst
    for _, entry in ipairs(m) do
        if not entry.timer and not entry.good and (not worst or entry.level > worst.level) then worst = entry end
    end
    if worst then return {text = worst.label, tone = worst.level >= 3 and "bad" or worst.level == 2 and "warn" or "muted"} end
    local first = m[1]
    if first.timer then
        local fraction = zenFraction(first.timer)
        -- The same stops as the bar's colour (Theme.timeLeft): amber from half, red from a quarter.
        return {text = first.label, tone = fraction > 0.5 and "good" or fraction > 0.25 and "warn" or "bad"}
    end
    return {text = first.label, tone = "good"}
end

-- Lifestyle's next drop each, and two changes among the game's moodles (a
-- moodle getting worse before one easing, then the soonest), so everyday ones
-- do not push other cards out of Coming up.
function Card.events(m)
    local list, game = {}, {}
    for _, entry in ipairs(m) do
        local t = entry.timer
        if t then
            -- A held tier has no clock running yet.
            if not t.held then
                list[#list + 1] = {text = entry.label .. (t.next > 0 and " fades a tier" or " ends"), minutes = t.left, tone = "muted"}
            end
        elseif entry.worse then
            game[#game + 1] = {text = entry.label .. " gets worse", minutes = entry.worse, tone = entry.good and "muted" or "warn", worse = true}
        elseif entry.gone then
            if entry.level > 1 then game[#game + 1] = {text = entry.label .. " eases a tier", minutes = entry.ease, tone = "muted"}
            else game[#game + 1] = {text = entry.label .. " clears", minutes = entry.gone, tone = "muted"} end
        end
    end
    Sort.sort(game, function(a, b)
        if a.worse ~= b.worse then return a.worse == true end
        return a.minutes < b.minutes
    end)
    for index = 1, math.min(2, #game) do list[#list + 1] = game[index] end
    return list
end

-- "All tiers gone in 6h 30m (2m real)." A Lifestyle moodle on its last tier
-- says so ("Last tier, gone in 40m"), a game moodle on its first "Clears in".
local function goneLine(rows, minutes, words)
    local game, realTime = Clock.parts(minutes)
    rows[#rows + 1] = {kind = "text", color = colors.dim, spans = {{words},
        {game, colors.text}, {" (" .. realTime .. " real)", colors.faint}, {"."}}}
end

local function timeSpans(minutes, words)
    local game, realTime = Clock.parts(minutes)
    return {{words, colors.dim}, {game, colors.text}, {" (" .. realTime .. " real)", colors.faint}}
end

local function lifestyleRows(rows, entry)
    local t = entry.timer
    local game, realTime = Clock.parts(t.left)
    if t.held then
        rows[#rows + 1] = {kind = "bar", label = entry.label, color = Registry.color("meditation"), fraction = 1,
            rightSpans = {{"held while you meditate", Registry.color("meditation")}}}
        rows[#rows + 1] = {kind = "text", color = colors.dim, spans = {{"Lasts "}, {game, colors.text}, {" (" .. realTime .. " real)", colors.faint},
            {" after you stop" .. (t.next > 0 and ", then a tier at a time." or ".")}}}
        return
    end
    local fraction = Num.clamp(zenFraction(t), 0, 1)
    rows[#rows + 1] = {kind = "bar", label = entry.label, color = Theme.timeLeft(fraction), fraction = fraction,
        rightSpans = {{game, colors.text}, {" left", colors.dim}, {" (" .. realTime .. " real)", colors.faint}}}
    goneLine(rows, t.gone, t.next == 0 and "Last tier, gone in " or "All tiers gone in ")
end

local function gameRows(rows, entry)
    local right
    if entry.worse then right = timeSpans(entry.worse, "worse in ")
    elseif entry.gone and entry.level > 1 then right = timeSpans(entry.ease, "eases in ")
    elseif entry.gone then right = {{"easing", colors.dim}}
    elseif entry.clock and not entry.measured then right = {{"timing it", colors.faint}}
    elseif entry.clock then right = {{entry.level >= 4 and "at its worst" or "holding", colors.dim}}
    else right = {{"tier " .. entry.level .. " of 4", colors.faint}} end
    local color = entry.good and colors.good or Theme.timeLeft(1 - entry.severity)
    rows[#rows + 1] = {kind = "bar", label = entry.label, color = color, fraction = math.max(0.04, entry.severity), rightSpans = right}
    if entry.gone then goneLine(rows, entry.gone, entry.level == 1 and "Clears in " or "All tiers gone in ") end
end

function Card.rows(window, m, rows)
    local estimated
    for _, entry in ipairs(m) do
        if entry.timer then lifestyleRows(rows, entry) else gameRows(rows, entry) end
        estimated = estimated or entry.worse or entry.gone
    end
    -- Lifestyle's times follow its rules; the game's follow how fast each is moving now.
    if estimated then rows[#rows + 1] = {kind = "text", color = colors.faint, text = "Game moodle times assume the current rate holds."} end
end

return Card
