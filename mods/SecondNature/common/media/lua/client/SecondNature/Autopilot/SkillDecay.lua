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
-- none from Fitness while weight keeps Fitness XP from changing.
--
-- On a server the timer that counts is the server's: the game fires its AddXP
-- event (which winds the timer back) only there, and sends the client nothing
-- but the XP itself. So the client mirrors it: from the timer it has when the
-- survivor joins, stepped every ten minutes as the server steps it, wound back
-- 3000 for every rise in the skill's XP the client receives, and set to the
-- line just crossed whenever the skill loses XP to it (the server's timer is
-- then just past a multiple of 1200). That forecast is an estimate, and says so.
local Clock = require "SecondNature/Autopilot/Clock"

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

-- The mirror of the server's timers, per local player number: {player,
-- [skill] = {timer, mod, xp}}.
SkillDecay.mirrors = {}

local function onServer() return isClient and read(function() return isClient() end, false) == true end

local function xpOf(player, skill)
    return read(function() return player:getXp():getXP(Perks[skill]) end, nil)
end

function SkillDecay.mirror(player)
    local num = read(function() return player:getPlayerNum() end, 0)
    local mirror = SkillDecay.mirrors[num]
    if mirror and mirror.player == player then return mirror end
    -- Joined (or a new survivor in the slot): from the timer the client was given.
    local data = read(function() return player:getModData() end, nil) or {}
    mirror = {player = player}
    for skill, keys in pairs(SkillDecay.skills) do
        mirror[skill] = {timer = tonumber(data[keys.timer]) or SkillDecay.fresh, mod = tonumber(data[keys.mod]) or 0, xp = xpOf(player, skill)}
    end
    SkillDecay.mirrors[num] = mirror
    return mirror
end

-- Every ten minutes, as the server's XpUpdate steps it. A loss can only come
-- with that step, so an XP fall seen long after one is something else (the
-- server correcting what the client guessed).
SkillDecay.lossWindowMs = 10000
local function now() return getTimestampMs and getTimestampMs() or 0 end
function SkillDecay.tenMinutes()
    SkillDecay.steppedAt = now()
    for _, mirror in pairs(SkillDecay.mirrors) do
        for skill in pairs(SkillDecay.skills) do
            local m = mirror[skill]
            m.timer, m.mod = SkillDecay.step(m.timer, m.mod)
        end
    end
end

-- The skill's XP as the server last sent it: a rise is training (the server
-- took 3000 off its timer for it); a fall is the timer costing XP.
-- Where the server's timer is just after a loss, nearest the mirror's guess:
-- the first step past 20000 (a new run of losses), or just past a multiple of
-- 1200 above it. The middle of the step it can be in, and the mod it set.
function SkillDecay.afterLoss(timer, size)
    local half = (size or 10) / 2
    local first = SkillDecay.start + half
    local line = math.max(math.floor(SkillDecay.start / SkillDecay.every) + 1, math.floor((timer - half) / SkillDecay.every + 0.5))
    local crossing = line * SkillDecay.every + half
    if math.abs(timer - first) <= math.abs(timer - crossing) then return first, math.floor(first / SkillDecay.every) end
    return crossing, line
end

-- (Started the first time the survivor is seen, so it follows the XP from
-- the moment they join. The server sends XP about once a second: two gains
-- inside one second look like one here, which errs towards an earlier loss.)
function SkillDecay.watch(player)
    local mirror = SkillDecay.mirror(player)
    for skill in pairs(SkillDecay.skills) do
        local m, xp = mirror[skill], xpOf(player, skill)
        if xp and m.xp then
            if xp > m.xp + 1e-4 then
                m.timer = math.max(SkillDecay.fresh, m.timer - SkillDecay.trained)
            elseif xp < m.xp - 1e-4 and SkillDecay.steppedAt and now() - SkillDecay.steppedAt <= SkillDecay.lossWindowMs then
                m.timer, m.mod = SkillDecay.afterLoss(m.timer, tick(m.timer))
            end
        end
        m.xp = xp or m.xp
    end
end

function SkillDecay.install()
    local old = SkillDecay.hooks
    if old then
        Events.EveryTenMinutes.Remove(old.ten)
        Events.OnPlayerUpdate.Remove(old.update)
    end
    SkillDecay.hooks = {
        ten = function() if onServer() then pcall(SkillDecay.tenMinutes) end end,
        update = function(player)
            if onServer() and read(function() return player:isLocalPlayer() end, false) then pcall(SkillDecay.watch, player) end
        end,
    }
    if Events and Events.EveryTenMinutes then Events.EveryTenMinutes.Add(SkillDecay.hooks.ten) end
    if Events and Events.OnPlayerUpdate then Events.OnPlayerUpdate.Add(SkillDecay.hooks.update) end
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
    local server = onServer()
    if server then
        local m = SkillDecay.mirror(player)[skill]
        timer, mod = m.timer, m.mod
    end
    local level = read(function() return player:getPerkLevel(perk) end, 0)
    local xp = read(function() return player:getXp():getXP(perk) end, 0)
    local line = level >= 1 and read(function() return PerkFactory.getPerk(perk):getTotalXpForLevel(level) end, nil) or nil
    local out = {skill = skill, level = level, xp = xp, timer = timer, over = line and math.max(0, xp - line) or nil}
    out.estimated = server
    out.held = skill == "Fitness" and read(function() return not player:getNutrition():canAddFitnessXp() end, false) == true
    if xp <= 0 or out.held then return out end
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
    local Theme = require "SecondNature/Autopilot/Theme"
    local c = Theme.colors
    local function both(minutes) return Clock.game(minutes) .. " (" .. Clock.real(Clock.realSeconds(minutes)) .. " real)" end
    local every = Clock.game(SkillDecay.every)
    local lines = {rgb(c.muted) .. Theme.brand .. ": going untrained"}
    if f.held then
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
    if f.estimated and f.next then
        lines[#lines + 1] = rgb(c.faint) .. "On a server this is an estimate: the server keeps the timer, so it is followed here from your XP since you joined."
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
            list[#list + 1] = {text = f.skill .. " loses XP (untrained" .. (f.estimated and ", estimated" or "") .. ")", minutes = f.next, tone = f.over and f.over < 10 and "warn" or "muted"}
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
