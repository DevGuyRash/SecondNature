-- When Strength and Fitness next lose XP from going untrained, for the Skills
-- pane's hover and the Body tab's timeline. The game keeps an idle timer for
-- each in the player's mod data (XpSystem/XpUpdate.lua): every ten game
-- minutes it rises by getLoosingXpTick (10), any XP gained in the skill takes
-- 3000 off it, and once it is past 20000 the skill loses getLoosingXpValue
-- (1) XP each time the timer crosses a multiple of 1200. Past 31000 it starts
-- again from 0. The forecast replays those steps from the saved timer, so
-- when the next loss comes is exact while nothing is trained. How much each
-- loss takes is not: the game scales it like any XP (protein for Strength,
-- traits, boosts, sandbox), takes nothing while the survivor sleeps, and
-- none from Fitness while weight keeps Fitness XP from changing. On a server
-- the timer that counts is the server's (training lowers only that one), so
-- there is no forecast there.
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

-- One EveryTenMinutes step, as XpUpdate.everyTenMinutes takes it.
function SkillDecay.step(timer, mod, size)
    timer = timer + (size or tick(timer))
    local lost = false
    if timer > SkillDecay.start and mod ~= math.floor(timer / SkillDecay.every) then
        mod, lost = math.floor(timer / SkillDecay.every), true
    end
    if timer > SkillDecay.reset then timer = 0 end
    return timer, mod, lost
end

-- From a saved timer and mod, the game minutes to each of the next `count`
-- losses, the first step being `first` minutes away. The timer only changes
-- every ten minutes, so each replay is kept (a few, one per skill) until it does.
local replayed, kept = {}, 0
function SkillDecay.replay(timer, mod, count, first)
    local key = timer .. ":" .. mod .. ":" .. count
    local steps = replayed[key]
    if not steps then
        if kept >= 8 then replayed, kept = {}, 0 end
        steps = {}
        local step, size = 0, tick(timer)
        while step < horizon do
            -- Below the line nothing can happen: skip to the step before it.
            local quiet = timer < SkillDecay.start and math.floor((SkillDecay.start - timer) / size) - 1 or 0
            if quiet > 0 then
                timer, step = timer + quiet * size, step + quiet
            else
                local lost
                timer, mod, lost = SkillDecay.step(timer, mod, size)
                if lost then
                    steps[#steps + 1] = step
                    if #steps >= count then break end
                end
                step = step + 1
            end
        end
        replayed[key], kept = steps, kept + 1
    end
    local times = {}
    for index, step in ipairs(steps) do times[index] = (first or 10) + step * 10 end
    return times
end

-- {skill, level, xp, over = XP above the line for this level, losing = losses
-- under way, next = minutes to the next loss, held = Fitness XP held by
-- weight}, or nil.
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
    local out = {skill = skill, level = level, xp = xp, timer = timer, over = line and math.max(0, xp - line) or nil}
    out.server = isClient and read(function() return isClient() end, false) == true
    out.held = skill == "Fitness" and read(function() return not player:getNutrition():canAddFitnessXp() end, false) == true
    if xp <= 0 or out.held or out.server then return out end
    out.next = SkillDecay.replay(timer, mod, 1, Clock.untilTick(10))[1]
    -- Losing: past the line with the next loss a step of 1200 away at most (not
    -- the pause after the last one).
    out.losing = timer > SkillDecay.start and out.next ~= nil and out.next <= SkillDecay.every + 10
    return out
end

-- The hover's lines, for ISToolTip's rich text.
local function rgb(color) return string.format(" <RGB:%.2f,%.2f,%.2f> ", color.r, color.g, color.b) end

function SkillDecay.tooltip(f)
    if not f then return nil end
    local Theme = require "AutoMindful/Theme"
    local c = Theme.colors
    local function both(minutes) return Clock.game(minutes) .. " (" .. Clock.real(Clock.realSeconds(minutes)) .. " real)" end
    local every = Clock.game(SkillDecay.every)
    local lines = {rgb(c.muted) .. Theme.brand .. ": going untrained"}
    if f.server then
        lines[#lines + 1] = rgb(c.muted) .. "On a server, the server keeps this timer; Second Nature cannot read it."
        return table.concat(lines, " <LINE> ")
    elseif f.held then
        lines[#lines + 1] = rgb(c.muted) .. "Your weight holds Fitness XP where it is: none is lost while it does."
    elseif f.xp <= 0 or not f.next then
        lines[#lines + 1] = rgb(c.good) .. "No XP to lose."
    elseif f.losing then
        lines[#lines + 1] = rgb(c.warn) .. "Losing XP about every " .. every .. ": next in " .. both(f.next) .. "."
    else
        lines[#lines + 1] = rgb(c.text) .. "Starts losing XP in " .. both(f.next) .. ", then about every " .. every .. " for a week."
    end
    if f.over and f.level >= 1 and f.next then
        -- Right on the line (where a new survivor's starting levels sit), any loss takes the level.
        if f.over < 0.05 then
            lines[#lines + 1] = rgb(c.bad) .. string.format("Right on level %d's line: the next loss takes the level (none is lost while asleep).", f.level)
        else
            lines[#lines + 1] = rgb(f.over < 10 and c.warn or c.muted) .. string.format("%.1f XP above level %d's line; none is lost while asleep.", f.over, f.level)
        end
    end
    if f.losing then
        lines[#lines + 1] = rgb(c.faint) .. "Each " .. f.skill .. " XP gain winds the timer back " .. Clock.game(SkillDecay.trained)
            .. ": a little only repeats losses already taken, enough stops them."
    else
        lines[#lines + 1] = rgb(c.faint) .. "Each " .. f.skill .. " XP gain winds the timer back " .. Clock.game(SkillDecay.trained) .. ", up to a limit."
    end
    return table.concat(lines, " <LINE> ")
end

-- Coming up on the Body tab: each skill's next loss within `within` minutes
-- (the timeline's day), in warning colour when little XP is left above its
-- level's line.
function SkillDecay.events(player, within)
    local list = {}
    for _, skill in ipairs({"Strength", "Fitness"}) do
        local f = read(function() return SkillDecay.forecast(player, skill) end, nil)
        if f and f.next and f.next <= (within or math.huge) then
            list[#list + 1] = {text = f.skill .. " loses XP (untrained)", minutes = f.next, tone = f.over and f.over < 10 and "warn" or "muted"}
        end
    end
    return list
end

-- A card with no body: it only adds those events to the Body tab's Coming up.
SkillDecay.card = {id = "skillDecay", title = "Strength and Fitness", order = 90, timelineOnly = true,
    read = function(player) local list = SkillDecay.events(player, 24 * 60) return #list > 0 and list or nil end,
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
