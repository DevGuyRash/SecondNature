-- The Navigate view (PRD 3, UX-03): following the route. It is a view of the one route and
-- the one trip the Plan view shows, not a copy of either: the next maneuver and how far,
-- the street the player is on, whether they are off the route, and every stop still to go
-- with how far and how long, the two meanings of the time kept apart and the stays at
-- stops apart from both. Plain rows for the dock's list; nothing here draws or keeps state.
local Theme = require "KnoxAtlas/ui/Theme"
local Targets = require "KnoxAtlas/ui/Targets"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Game = require "KnoxAtlas/Game"
local Sightings = require "KnoxAtlas/Sightings"
local Options = require "KnoxAtlas/Options"
local Util = require "KnoxAtlas/Util"
local Navigate = {}
local t = Theme.t

-- The two lines for the maneuver strip and the view's head: what to do, then where it leads.
function Navigate.lines(view)
    if view.off and not view.direct then return t("offRoute"), t("toStop", view.stop.name, Game.distance(view.remaining)) end
    local sub = t("toStop", view.stop.name, Game.distance(view.remaining)) .. "  -  " .. Util.duration(view.seconds)
    if view.more > 0 then sub = sub .. "  " .. t("moreStops", tostring(view.more)) end
    -- A street the player has not discovered is not named.
    if view.turn then
        local street = Game.known(view.turn.x, view.turn.y) and view.turn.street or t("theRoad")
        return t("turnIn", t("turn_" .. view.turn.kind, street), Game.distance(view.turnIn)), sub
    end
    if view.direct then return t("headFor", view.compass, Game.distance(view.remaining)), sub end
    local x, y = Game.position()
    return t("continueOn", view.street and Game.known(x, y) and view.street or t("theRoad")), sub
end

-- How far and how long to a stop, in words: the expected time, the time at the speed the
-- vehicle holds when it holds one, and the planned stay at the stops before it.
function Navigate.etaText(e)
    if e.working then return t("working") end
    local text = Game.distance(e.distance) .. "  -  " .. t("etaExpected", Util.duration(e.expected))
    if e.steady then text = text .. "  -  " .. t("etaSteady", Util.duration(e.steady)) end
    if e.stay > 0 then text = text .. "  -  " .. t("etaDwell", Util.duration(e.stay)) end
    return text
end

-- What the quiet route is going by, said as it is: the map's own danger, and the zombies
-- the player saw (how many places still count, how long ago the newest was), kept apart.
-- Nil unless the route is a quiet one.
function Navigate.riskRow()
    if not (Route.plan and Route.plan.objective == "quiet") then return nil end
    local map, seen = Options.get("riskMap"), Options.get("sightings")
    local n, newest = 0, nil
    if seen then n, newest = Sightings.summary(getGameTime():getWorldAgeHours(), Options.get("sightingLife")) end
    if n > 0 then
        local help = t("quietSightingsHelp", Util.duration(newest * 3600))
        if map then return { title = t("quietSightings", tostring(n)), sub = help, icon = "map_skull" } end
        return { title = t("quietSightingsOnly", tostring(n)), sub = help, icon = "map_skull" }
    end
    if not map then return { title = t("quietNone"), sub = t("quietNoneHelp"), icon = "map_skull" } end
    if not seen then return { title = t("quietMapOnly"), sub = t("quietMapOnlyHelp"), icon = "map_skull" } end
    return { title = t("quietNoSightings"), sub = t("quietNoSightingsHelp"), icon = "map_skull" }
end

-- { title, sub, rows, icon, navigate = true } for the dock. `placeMenu(target)` gives a
-- row its menu, as in the Plan view; `centerOn(x, y)` is what clicking a row does.
function Navigate.view(placeMenu, centerOn)
    local view = Trip.view
    local rows, title, sub = {}, nil, nil
    local following = Route.plan ~= nil and Route.plan.active
    if view then
        title, sub = Navigate.lines(view)
        local x, y = Game.position()
        -- The street the player is on, when it is one that was found and is known.
        if view.street and not view.direct and Game.known(x, y) then rows[#rows + 1] = { title = t("navOn", view.street), icon = "map_arroweast" } end
        if view.off and not view.direct then
            rows[#rows + 1] = { title = t("navOff", Game.distance(view.offBy)), sub = t("navOffHelp"), color = Theme.bad, icon = "map_exclamation" }
        end
        if view.waiting then rows[#rows + 1] = { title = t("working") } end
    else
        -- Not being followed: said, with what could be.
        local coming = Route.nextStop()
        title = following and t("navNoGuidance") or t("navNotFollowing")
        sub = coming and t("navNext", coming.name, tostring(#Route.pending())) or t("navDone")
    end
    local risk = Navigate.riskRow()
    if risk then rows[#rows + 1] = risk end
    local etas = Route.etas(view and view.remaining or nil, Game.steadySpeed())
    if #etas > 0 then
        rows[#rows + 1] = { header = true, title = t("navStops", tostring(#etas)) }
        for i, e in ipairs(etas) do
            local target = Targets.stop(e.stop)
            rows[#rows + 1] = { title = e.stop.name, sub = Navigate.etaText(e), number = tostring(i), menu = placeMenu and placeMenu(target) or nil,
                run = centerOn and function() centerOn(e.stop.x, e.stop.y) end or nil }
        end
    end
    return { title = title, sub = sub, rows = rows, icon = "map_arrowsoutheast", navigate = true }
end

return Navigate
