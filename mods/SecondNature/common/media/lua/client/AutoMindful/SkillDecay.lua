-- When Strength and Fitness next lose XP from going untrained, for the Skills
-- pane's hover and the Body tab's timeline. The game keeps an idle timer for
-- each in the player's mod data (XpSystem/XpUpdate.lua): every ten game
-- minutes it rises by getLoosingXpTick (10), any XP gained in the skill takes
-- 3000 off it, and once it is past 20000 the skill loses getLoosingXpValue
-- (1) XP each time the timer crosses a multiple of 1200. Past 31000 it starts
-- again from 0. The forecast replays those steps from the saved timer, so it
-- is exact while nothing is trained.
local Clock = require "AutoMindful/Clock"

local SkillDecay = {}
SkillDecay.skills = {
    Strength = {timer = "strengthUpTimer", mod = "strengthMod"},
    Fitness = {timer = "fitnessUpTimer", mod = "fitnessMod"},
}
-- XpUpdate's numbers; the tick and loss come from the game where it says.
SkillDecay.start, SkillDecay.every, SkillDecay.reset, SkillDecay.fresh, SkillDecay.trained = 20000, 1200, 31000, -50000, 3000
-- How far ahead to replay: two full idle cycles of ten-minute steps.
local horizon = 2 * (31000 + 50000) / 10

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local function tick(timer)
    local value = getLoosingXpTick and read(function() return getLoosingXpTick(timer) end, nil)
    return type(value) == "number" and value > 0 and value or 10
end

local function loss()
    local value = getLoosingXpValue and read(function() return getLoosingXpValue() end, nil)
    return type(value) == "number" and value < 0 and -value or 1
end

-- One EveryTenMinutes step, as XpUpdate.everyTenMinutes takes it.
function SkillDecay.step(timer, mod)
    timer = timer + tick(timer)
    local lost = false
    if timer > SkillDecay.start and mod ~= math.floor(timer / SkillDecay.every) then
        mod, lost = math.floor(timer / SkillDecay.every), true
    end
    if timer > SkillDecay.reset then timer = 0 end
    return timer, mod, lost
end

-- From a saved timer and mod, the game minutes to each of the next `count`
-- losses, the first step being `first` minutes away. The timer only changes
-- every ten minutes, so the replay is kept until it does.
local replayed = {}
function SkillDecay.replay(timer, mod, count, first)
    local key = timer .. ":" .. mod .. ":" .. count
    local steps = replayed[key]
    if not steps then
        steps = {}
        local step = 0
        for _ = 1, horizon do
            local lost
            timer, mod, lost = SkillDecay.step(timer, mod)
            if lost then
                steps[#steps + 1] = step
                if #steps >= count then break end
            end
            step = step + 1
        end
        replayed = {[key] = steps}
    end
    local times = {}
    for index, step in ipairs(steps) do times[index] = (first or 10) + step * 10 end
    return times
end

-- {skill, level, xp, over = XP above the line for this level, losing = losses
-- under way, next = minutes to the next loss, levelIn = minutes until the
-- level is lost (nil past the horizon), per = XP each loss takes}, or nil.
function SkillDecay.forecast(player, skill)
    local keys, perk = SkillDecay.skills[skill], Perks and Perks[skill]
    if not keys or not perk or not player then return nil end
    local data = read(function() return player:getModData() end, nil)
    if not data then return nil end
    local timer = tonumber(data[keys.timer]) or SkillDecay.fresh
    local mod = tonumber(data[keys.mod]) or 0
    local level = read(function() return player:getPerkLevel(perk) end, 0)
    local xp = read(function() return player:getXp():getXP(perk) end, 0)
    local line = level >= 1 and read(function() return PerkFactory.getPerk(perk):getTotalXpForLevel(level) end, nil) or nil
    local per = loss()
    local out = {skill = skill, level = level, xp = xp, per = per, timer = timer, losing = timer > SkillDecay.start}
    if xp <= 0 then return out end
    -- The level goes once XP falls below its line: this many losses.
    local needed = line and math.floor((xp - line) / per) + 1 or 1
    out.over = line and xp - line or nil
    local times = SkillDecay.replay(timer, mod, math.max(1, needed), Clock.untilTick(10))
    out.next = times[1]
    if line and #times >= needed then out.levelIn = times[needed] end
    return out
end

-- The hover's lines, for ISToolTip's rich text.
local function rgb(color) return string.format(" <RGB:%.2f,%.2f,%.2f> ", color.r, color.g, color.b) end

function SkillDecay.tooltip(f)
    if not f then return nil end
    local Theme = require "AutoMindful/Theme"
    local c = Theme.colors
    local function both(minutes) return Clock.game(minutes) .. " (" .. Clock.real(Clock.realSeconds(minutes)) .. " real)" end
    local lines = {rgb(c.muted) .. Theme.brand .. ": going untrained"}
    if f.xp <= 0 or not f.next then
        lines[#lines + 1] = rgb(c.good) .. "No XP to lose."
    elseif f.losing then
        lines[#lines + 1] = rgb(c.warn) .. "Losing " .. f.per .. " XP every " .. Clock.game(SkillDecay.every) .. ": next in " .. both(f.next) .. "."
    else
        lines[#lines + 1] = rgb(c.text) .. "Starts losing " .. f.per .. " XP in " .. both(f.next) .. ", then every " .. Clock.game(SkillDecay.every) .. "."
    end
    if f.levelIn and f.level >= 1 then
        lines[#lines + 1] = rgb(f.losing and c.bad or c.muted) .. "Level " .. f.level .. " lost in " .. both(f.levelIn) .. " if not trained."
    end
    lines[#lines + 1] = rgb(c.faint) .. "Any " .. f.skill .. " XP puts it off " .. Clock.game(SkillDecay.trained) .. "."
    return table.concat(lines, " <LINE> ")
end

-- Coming up on the Body tab: the next loss, and the level when it goes; one
-- event when the next loss is the one that takes the level.
function SkillDecay.events(player)
    local list = {}
    for _, skill in ipairs({"Strength", "Fitness"}) do
        local f = read(function() return SkillDecay.forecast(player, skill) end, nil)
        if f and f.next then
            if f.levelIn ~= f.next then
                list[#list + 1] = {text = f.skill .. " loses " .. f.per .. " XP (untrained)", minutes = f.next, tone = "muted"}
            end
            if f.levelIn then list[#list + 1] = {text = f.skill .. " drops to level " .. (f.level - 1), minutes = f.levelIn, tone = "warn"} end
        end
    end
    return list
end

-- A card with no body: it only adds those events to the Body tab's Coming up.
SkillDecay.card = {id = "skillDecay", title = "Strength and Fitness", order = 90, timelineOnly = true,
    read = function(player) local list = SkillDecay.events(player) return #list > 0 and list or nil end,
    events = function(list) return list end}

function SkillDecay.installTooltip(class)
    if not class or type(class.updateTooltip) ~= "function" or SkillDecay.tooltipClass == class then return end
    local previous = class.updateTooltip
    class.updateTooltip = function(bar, ...)
        local function finish(...)
            local id = read(function() return bar.perk:getId() end, nil)
            if SkillDecay.skills[id] and type(bar.message) == "string" then
                local text = read(function() return SkillDecay.tooltip(SkillDecay.forecast(bar.char, id)) end, nil)
                if text then bar.message = bar.message .. " <LINE><LINE> " .. text end
            end
            return ...
        end
        return finish(previous(bar, ...))
    end
    SkillDecay.tooltipClass = class
end

return SkillDecay
