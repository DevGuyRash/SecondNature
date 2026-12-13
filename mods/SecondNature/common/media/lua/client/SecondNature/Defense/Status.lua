-- The status line's text (one strip at the top of the survivor's screen, drawn by a passive piece of Core/UI/Hud, see
-- Feature.lua): what to say, in parts the strip drops from the end until it fits, and in what colour. Pure but for the
-- facing it reads from the player. Directions are relative to the survivor's facing.
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local hypot = Geom.hypot -- the core's one implementation, bound once for the hot loops
local Assess = require "SecondNature/Core/Safety/Assess"
local Model = require "SecondNature/Core/Safety/Model"
local Options = require "SecondNature/Defense/Options"

local Status = {}


local GAIT_WORD = { sneak = "sneaking", walk = "walking", run = "jogging", sprint = "sprinting" }
local TACTIC_WORD = {
    wound = "health falling, check wound", noBandage = "health falling, no bandage",
    evade = "evading", hide = "slipping out of sight", lurk = "hiding", standby = "standing guard",
    window = "escaping through a window", organize = "packing bags", shelter = "sheltering inside",
    fight = "fighting", rest = "resting", recover = "on the ground", arm = "equipping", treat = "bandaging", climb = "climbing",
    throw = "throwing", car = "in the car", salvage = "fetching a broken weapon's part", drop = "dropping a broken handle",
}

-- Relative bearing of (x, y) from the player: ahead, right, behind, left.
function Status.bearing(player, x, y)
    local fx, fy = player:getForwardDirectionX(), player:getForwardDirectionY()
    local dx, dy = x - player:getX(), y - player:getY()
    local len = hypot(dx, dy)
    if len < 0.01 then return "here" end
    dx, dy = dx / len, dy / len
    local dot = fx * dx + fy * dy
    local cross = fx * dy - fy * dx
    if dot > 0.7 then return "ahead" end
    if dot < -0.5 then return "behind" end
    return cross > 0 and "right" or "left"
end

-- How to take control back, from the options actually in effect. The toggle key acts for
-- the keyboard player (player 1) only, so other split-screen players are not told to use it.
function Status.releaseHint(opts, playerNum)
    local ways = {}
    if (opts.holdRelease or 0) > 0 then ways[#ways + 1] = "hold a move key" end
    local key = Options.toggleKey()
    if playerNum == 0 and key and key ~= 0 then ways[#ways + 1] = "press " .. tostring(getKeyName(key)) end
    if opts.aimRelease then ways[#ways + 1] = "aim" end
    if #ways == 0 then return nil end
    return table.concat(ways, ", ") .. " to take over"
end

-- The message as parts (first: headline, last when present: how to take control back) and
-- its colour. Parts in between are details that may be dropped to fit a narrow viewport.
function Status.parts(ctl, player)
    local s = ctl.summary
    if not s or not s.engaged then return nil end
    local opts = ctl.opts or {}
    local pursuing = #s.engaged
    if ctl.mode == "engaged" then
        local word = TACTIC_WORD[ctl.tactic] or tostring(ctl.tactic or "in control")
        -- The climb tactic has phases: getting to the rope or ladder, tying one, climbing.
        if ctl.tactic == "climb" then
            if ctl.tie then word = "tying an escape rope"
            elseif ctl.climb and ctl.climb.stage == "approach" then
                word = "heading for a " .. (ctl.climb.opt and ctl.climb.opt.kind or "rope")
            end
        end
        local parts = { "Defense: " .. word }
        if ctl.moving and ctl.gait then parts[#parts + 1] = GAIT_WORD[ctl.gait] or ctl.gait end
        if pursuing > 0 then
            parts[#parts + 1] = Status.doing(s) .. string.format(", nearest %.1f tiles", s.nearestEngaged or 0)
            if s.fastestClass then parts[#parts + 1] = Model.CLASS_NAME[s.fastestClass] end
        end
        -- Kills since Defense last took control, not a running total.
        local kills = (ctl.fight.kills or 0) - (ctl.fight.killsAtEngage or 0)
        if kills > 0 then parts[#parts + 1] = kills .. " killed" end
        local hint = Status.releaseHint(opts, Num.of(player:getPlayerNum()))
        if hint then parts[#parts + 1] = hint end
        local wounded = ctl.tactic == "wound" or ctl.tactic == "noBandage"
        return parts, wounded and { 1, 0.85, 0.4 } or { 0.55, 0.9, 1 }, hint ~= nil
    end
    if ctl.assist and pursuing > 0 then
        local behind = 0
        for _, z in ipairs(s.engaged) do
            if z.x and z.y and Status.bearing(player, z.x, z.y) == "behind" then behind = behind + 1 end
        end
        local parts = { "Defense: " .. Status.doing(s) .. string.format(", nearest %.1f tiles", s.nearestEngaged or 0) }
        if behind > 0 then parts[#parts + 1] = behind .. " behind you" end
        if (s.coverage or 0) > 0.6 then parts[#parts + 1] = "nearly surrounded" end
        local a = ctl.advice
        if a and a.x and a.y then parts[#parts + 1] = "away from them: " .. Status.bearing(player, a.x, a.y) end
        local danger = (s.level or 0) >= Assess.DANGER
        return parts, danger and { 1, 0.45, 0.35 } or { 1, 0.85, 0.4 }, false
    end
    return nil
end

-- What the zombies after the survivor are doing, most pressing first: "2 chasing, 1 coming to a noise, 1 searching".
local DOING = { { "attack", "attacking" }, { "chase", "chasing" }, { "closing", "closing in" }, { "noise", "coming to a noise" }, { "search", "searching" } }
function Status.doing(s)
    local counts = {}
    for _, z in ipairs(s.engaged or {}) do
        local a = z.activity or "chase"
        counts[a] = (counts[a] or 0) + 1
    end
    local words = {}
    for _, d in ipairs(DOING) do
        if counts[d[1]] then words[#words + 1] = counts[d[1]] .. " " .. d[2] end
    end
    -- (One remembered as after the survivor but standing where it lost it is still counted: Threat's memory.)
    local others = #(s.engaged or {})
    for _, d in ipairs(DOING) do others = others - (counts[d[1]] or 0) end
    if others > 0 then words[#words + 1] = others .. " lost you" end
    return #words > 0 and table.concat(words, ", ") or "0 pursuing"
end

-- Join parts, dropping details (never the headline or the release hint) until the text fits
-- `maxWidth`; as a last resort cut characters from the headline, so how to take control
-- back stays readable, and only then from the hint itself.
function Status.fit(parts, keepLast, maxWidth, measure)
    local list = {}
    for i, p in ipairs(parts) do list[i] = p end
    local text = table.concat(list, " | ")
    while measure(text) > maxWidth and #list > (keepLast and 2 or 1) do
        table.remove(list, keepLast and #list - 1 or #list)
        text = table.concat(list, " | ")
    end
    if keepLast and #list == 2 and measure(text) > maxWidth then
        local head, hint = list[1], list[2]
        while #head > 4 and measure(head .. "... | " .. hint) > maxWidth do
            head = string.sub(head, 1, #head - 1)
        end
        text = head .. "... | " .. hint
    end
    while measure(text) > maxWidth and #text > 4 do
        text = string.sub(text, 1, #text - 4) .. "..."
    end
    return text
end

return Status
