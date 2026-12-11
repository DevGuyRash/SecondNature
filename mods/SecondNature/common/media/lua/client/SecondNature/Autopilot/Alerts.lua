-- Says so, out loud, when Recovery cannot keep the survivor safe by itself.
-- One problem is announced once, again after a while if it is still there, and
-- never again once it is over. Its cards, and the end-of-job card, are Core/UI/Toast's in Autopilot's colour and mark.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Toast = require "SecondNature/Core/UI/Toast"
local CoreTheme = require "SecondNature/Core/UI/Theme"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Theme = require "SecondNature/Core/UI/Theme"
local Tables = require "SecondNature/Core/Lang/Tables"

local Alerts = {}
local active = {}

-- Autopilot's card: its sage accent (a meaning of its own, so an accent of the core Theme) and its mark, a lotus over a line,
-- on a 32-unit grid centred on the badge.
local ACCENT, SAGE = "autopilot_card", {r = 0.67, g = 0.78, b = 0.60, a = 1}
Alerts.mark = {{0,-10,0,-8}, {-3,-5,3,-5}, {3,-5,6,-2}, {6,-2,6,2},
    {6,2,3,5}, {3,5,-3,5}, {-3,5,-6,2}, {-6,2,-6,-2}, {-6,-2,-3,-5}, {-8,8,8,8}}

-- A card for this survivor: {title, detail?, note?, status?} with Autopilot's brand, colour and mark.
function Alerts.card(player, fields)
    if not CoreTheme.accent(ACCENT) then CoreTheme.setAccent(ACCENT, SAGE) end
    local card = {brand = Theme.brandMark, theme = ACCENT, mark = Alerts.mark}
    Tables.assign(card, fields)
    return Toast.show(player:getPlayerNum(), card)
end
local firstRepeatMs, repeatLimitMs, sameTroubleMs = 120000, 900000, 600000

function Alerts.raise(player, id, text, now, audible)
    local mine = active[player] or {}
    active[player] = mine
    local alert = mine[id]
    -- Trouble that comes and goes is one trouble, not a new one each time.
    if alert and alert.over and now - alert.over > sameTroubleMs then alert = nil end
    if alert then alert.text, alert.over = text, nil end
    if alert and now >= alert.at and now < alert.nextAt then return false end
    local count = alert and alert.count + 1 or 1
    mine[id] = {text=text, at=now, since=alert and alert.since or now, count=count,
        nextAt=now + math.min(repeatLimitMs, firstRepeatMs * 2 ^ (count - 1))}
    log:headline("alert", {"id", id, "text", text, "count", count, "audible", audible == true}, player)
    Alerts.notice(player, "Autopilot needs you", text)
    if HaloTextHelper and HaloTextHelper.addBadText then pcall(HaloTextHelper.addBadText, player, text) end
    if audible and Options.alertSound() then
        -- Interface sound: the player hears it, the world does not.
        pcall(function() getSoundManager():playUISound("ZombieSurprisedPlayer") end)
    end
    return true
end

-- A short card that needs no session.
function Alerts.notice(player, title, detail)
    Alerts.card(player, {status = "stopped", title = title, detail = detail})
end

function Alerts.clear(player, id)
    local mine = active[player]
    if mine and mine[id] and not mine[id].over then
        mine[id].over = Clock.wallMs()
        log:event("alert.over", {"id", id, "lastedS", math.floor((mine[id].over - mine[id].since) / 1000)}, player)
    end
end

function Alerts.list(player)
    local result = {}
    for id, alert in pairs(active[player] or {}) do
        if not alert.over then result[#result + 1] = {id=id, text=alert.text, since=alert.since} end
    end
    table.sort(result, function(a, b) return a.since < b.since end)
    return result
end

function Alerts.forget(player) active[player] = nil end

return Alerts
