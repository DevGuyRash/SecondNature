-- The Navigate view (PRD 3, UX-03): following the route. It is a view of the one route and
-- the one trip the Plan view shows, not a copy of either: the next maneuver and how far,
-- the street the player is on, whether they are off the route, and every stop still to go
-- with how far and how long, the two meanings of the time kept apart and the stays at
-- stops apart from both. Rows for the dock's list (the core's row kinds: Kit/Rows); nothing here draws or keeps state.
local Theme = require "SecondNature/Core/UI/Theme"
local Menu = require "SecondNature/Core/UI/Menu"
local Body = require "SecondNature/Core/Body/Body"
local Words = require "SecondNature/Map/Words"
local Targets = require "SecondNature/Map/UI/Targets"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Game = require "SecondNature/Map/Game"
local Sightings = require "SecondNature/Map/Sightings"
local Vehicles = require "SecondNature/Map/Vehicles"
local Fuel = require "SecondNature/Map/Fuel"
local Dusk = require "SecondNature/Map/Dusk"
local Travel = require "SecondNature/Map/Travel"
local Options = require "SecondNature/Map/Options"
local Format = require "SecondNature/Map/Format"
local Navigate = {}
local t = Words.t

-- A line made of a street's name, shortened to fit `width` at `font` when it does not: the street
-- is what gives way, never the rest (the maneuver and above all the distance, which is what the
-- player reads it for). `make(name)` is the whole line for a name; `compact` is the line without
-- "onto the street" (the maneuver and the distance; a function, made only when needed), and `bare` the distance alone, each tried when
-- the one before does not fit, so what is returned fits whenever anything of it can.
local function giveWay(make, name, width, font, compact, bare)
    local whole = make(name)
    if not width or Theme.width(whole, font) <= width then return whole end
    -- The name can contain more than one byte or code unit per character.
    -- Let the theme choose the boundary and recheck the translated whole.
    local part = Theme.fit(name, width - Theme.width(make(""), font), font)
    if part ~= "" and part ~= "..." then
        local line = make(part)
        if Theme.width(line, font) <= width then return line end
    end
    local short = compact and compact()
    if short and Theme.width(short, font) <= width then return short end
    return bare or short or make("...")
end

-- The width the strip is to have: it grows at once when its text does not fit (a line cut for want
-- of a few pixels is the thing that was seen), and is only made narrower when it is 12 px or more
-- too wide, so it does not shiver. nil when it is as it should be.
function Navigate.stripWidth(current, wanted)
    if wanted > current or current - wanted > 12 then return wanted end
    return nil
end

-- Opens a menu of core entries for the player of `list` (a row list: its `player` is the player's number) at a screen point, with
-- the caller's context (`surface`, `target`, ...) given the module and the list to give the controller back to.
function Navigate.openMenu(list, entries, ctx, sx, sy, above)
    ctx = ctx or {}
    ctx.module = "map"
    if ctx.focus == nil then ctx.focus = list end
    return Menu.open(list and list.player or nil, entries, ctx, sx, sy, above)
end

-- A fixed heading or strip must reserve the same lines it paints. Leave short text
-- (including its spacing) alone, and flow longer translated text at its actual font.
function Navigate.detailLines(text, room, font)
    if Theme.width(text, font) <= room then return { text } end
    return Theme.wrap(text, room, font)
end

-- The two lines for the maneuver strip and the view's head: what to do, then where it leads (of the route's follower).
-- With `width` (and the `font` it is drawn in) the first line is made to fit by shortening the
-- street's name, never the distance.
function Navigate.lines(view, width, font)
    if view.waiting then return t("working"), t("toStop", view.stop.name, Game.distance(view.remaining)) end
    if view.off and not view.direct then return t("offRoute"), t("toStop", view.stop.name, Game.distance(view.remaining)) end
    local sub = t("toStop", view.stop.name, Game.distance(view.remaining)) .. "  -  " .. Format.duration(view.seconds)
    if view.more > 0 then sub = sub .. "  " .. t(view.more == 1 and "moreStopsOne" or "moreStops", tostring(view.more)) end
    -- A street the player has not discovered is not named.
    if view.turn then
        local street = Game.known(view.turn.x, view.turn.y) and view.turn.street or t("theRoad")
        local distance = Game.distance(view.turnIn)
        return giveWay(function(name) return t("turnIn", t("turn_" .. view.turn.kind, name), distance) end, street, width, font,
            function() return t("turnIn", t("turnShort_" .. view.turn.kind), distance) end, distance), sub
    end
    if view.direct then return t("headFor", view.compass, Game.distance(view.remaining)), sub end
    local x, y = Game.position(nil)
    return t("continueOn", view.street and Game.known(x, y) and view.street or t("theRoad")), sub
end

-- Who a call is for as a body: a character (made into its body), a body, or nobody given: the route's follower, else the player at
-- the controls (nil when there is no one).
function Navigate.bodyOf(who)
    if who == nil then return Game.speaker() end
    if type(who) == "table" and who.character ~= nil then return who end
    return Body.of(who)
end

-- What the rest of the route needs in fuel against the tank of the vehicle `who` is in (a character or its body; nobody given: the
-- route's follower, else the player at the controls): the assessment (Fuel.assess) and its words ({ row, tone, why }), or nil
-- when that player is in no vehicle.
function Navigate.fuel(who)
    local player = Navigate.bodyOf(who)
    local a = player and Vehicles.assess(player, Vehicles.tilesToGo())
    if not a then return nil end
    return a, Fuel.lines(a, t, Game.distance)
end

-- The row for what the fuel needs, the verdict as its title and the rest in lines under it (which
-- Rows breaks to the width of the list, where a subtitle would be cut), or nil when there is no
-- vehicle or no route left. Colored when it may not reach or is unsure.
function Navigate.fuelRow(who)
    local _, fuel = Navigate.fuel(who)
    if not (fuel and fuel.title) then return nil end
    return { title = fuel.title, lines = fuel.lines, icon = "map_fuel", tone = fuel.tone == "bad" and "bad" or (fuel.tone == "maybe" and "warn" or nil) }
end

-- The row for whether the end of the route is reached in daylight (`text` from Navigate.dusk).
function Navigate.lightRow(text) return { title = t("duskEndTitle"), lines = { text } } end

-- Whether each of `etas` (Route.etas) is reached in daylight, in words (nil for a stop whose way is
-- still being worked out), by the stop's id; and the last one's, the end of the route. The driving
-- time is a range once earlier trips have been timed (Travel.interval).
function Navigate.dusk(etas)
    local list, byStop = Dusk.stops(etas, Travel.interval), {}
    for i, d in ipairs(list) do byStop[etas[i].stop.id] = Dusk.text(d, t) end
    return byStop, etas[#etas] and byStop[etas[#etas].stop.id] or nil
end

-- How far and how long to a stop, in words: the expected time, the time at the speed the
-- vehicle holds when it holds one, and the planned stay at the stops before it.
function Navigate.etaText(e)
    if e.working then return t("working") end
    local text = Game.distance(e.distance) .. "  -  " .. t("etaExpected", Format.duration(e.expected))
    if e.steady then text = text .. "  -  " .. t("etaSteady", Format.duration(e.steady)) end
    if e.stay > 0 then text = text .. "  -  " .. t("etaDwell", Format.duration(e.stay)) end
    return text
end

-- What the quiet route is going by, said as it is: the map's own danger, and the zombies
-- the player saw (how many places still count, how long ago the newest was), kept apart.
-- The title and the subtitle are tags; the sentence behind them is the row's `explain` (the dock gives such a row its menu).
-- Nil unless the route is a quiet one.
function Navigate.riskRow()
    if not (Route.plan and Route.plan.objective == "quiet") then return nil end
    local map, seen = Options.get("riskMap"), Options.get("sightings")
    local n, newest = 0, nil
    if seen then n, newest = Sightings.summary(getGameTime():getWorldAgeHours(), Options.get("sightingLife")) end
    if n > 0 then
        local ago = Format.duration(newest * 3600)
        local title = map and t(n == 1 and "quietSightingsOne" or "quietSightings", tostring(n)) or t(n == 1 and "quietSightingsOnlyOne" or "quietSightingsOnly", tostring(n))
        return { title = title, sub = t("quietSightingsTag", ago), explain = { t("quietSightingsHelp", ago) }, icon = "map_skull" }
    end
    -- The sentence says which of the two is why: sightings off, or on and none seen lately.
    if not map then
        local why = seen and t("quietNoneHelp") or t("quietNoneOffHelp")
        return { title = t("quietNone"), sub = t("quietNoneTag"), explain = { why }, icon = "map_skull" }
    end
    if not seen then return { title = t("quietMapOnly"), sub = t("quietMapOnlyTag"), explain = { t("quietMapOnlyHelp") }, icon = "map_skull" } end
    return { title = t("quietNoSightings"), sub = t("quietNoSightingsTag"), explain = { t("quietNoSightingsHelp") }, icon = "map_skull" }
end

-- A route not worked out because its turn rules cannot be read (Route.calculate refused it): a row that says so, for as
-- long as it lasts, in the Plan view and here; activating it (a click, Enter, the A button) opens the Turns menu, any choice
-- in which replaces the rules. Nil otherwise. `Navigate.turnMenu()` gives the Turns menu's entries (set by UI/Actions, which
-- requires this module).
Navigate.turnMenu = function() return {} end
function Navigate.unreadableRow()
    if not (Route.refused and Route.refused.plan == Route.plan) then return nil end
    return { title = t("turnsUnreadableTitle"), sub = t("turnsUnreadableTag"), tone = "bad", icon = "map_exclamation", openOnActivate = true,
        menu = function(_, sx, sy, list)
            Navigate.openMenu(list, Navigate.turnMenu(), { surface = list and list.surface or "trip" }, sx, sy, false)
        end }
end

-- { title, sub, rows, icon, navigate = true } for the dock. `placeMenu(target)` gives a
-- row its menu, as in the Plan view; `centerOn(x, y)` is what clicking a row does; `who` (a character or its body) is the player
-- whose vehicle the fuel is read for (nobody given: the follower, else the player at the controls).
function Navigate.view(placeMenu, centerOn, who)
    local view = Trip.view
    local rows, title, sub = {}, nil, nil
    local following = Route.plan ~= nil and Route.plan.active
    if view then
        title, sub = Navigate.lines(view, nil, nil)
        local x, y = Game.position(nil)
        -- The street the player is on, when it is one that was found and is known.
        if view.street and not view.direct and Game.known(x, y) then rows[#rows + 1] = { title = t("navOn", view.street), icon = "map_arroweast" } end
        if view.off and not view.direct then
            rows[#rows + 1] = { title = t("navOff", Game.distance(view.offBy)), sub = t("navOffHelp"), tone = "bad", icon = "map_exclamation" }
        end
        if view.waiting then rows[#rows + 1] = { title = t("working") } end
    else
        -- Not being followed: said, with what could be.
        local coming = Route.nextStop()
        title = following and t("navNoGuidance") or t("navNotFollowing")
        -- Not "yet": with rules that cannot be read there is no guidance until the player replaces them, said by the row (and,
        -- while following, by the title in other words); a paused trip still says it is not followed.
        local unreadable = Navigate.unreadableRow()
        if unreadable then
            if following then title = t("navUnreadable") end
            rows[#rows + 1] = unreadable
        end
        sub = coming and t("navNext", coming.name, tostring(#Route.pending())) or t("navDone")
    end
    local risk = Navigate.riskRow()
    if risk then rows[#rows + 1] = risk end
    -- The fuel the rest of the route needs, said once there is a vehicle and a route.
    local fuelRow = Navigate.fuelRow(who)
    if fuelRow then rows[#rows + 1] = fuelRow end
    local etas = Route.etas(view and view.remaining or nil, Game.steadySpeed())
    if #etas > 0 then
        local light = Navigate.dusk(etas)
        rows[#rows + 1] = { kind = "head", text = t("navStops", tostring(#etas)) }
        for i, e in ipairs(etas) do
            e.dusk = light[e.stop.id]
            local target = Targets.stop(e.stop)
            -- The light on a line of its own: the subtitle is one line, cut to fit.
            local text = Navigate.etaText(e)
            rows[#rows + 1] = { key = "stop" .. tostring(e.stop.id), title = e.stop.name, lines = e.dusk and { text, e.dusk } or { text }, number = tostring(i), menu = placeMenu and placeMenu(target, nil, nil) or nil,
                run = centerOn and function() centerOn(e.stop.x, e.stop.y) end or nil }
        end
    end
    -- The head's first line, made to fit the dock's width when it is drawn (Dock:prerender).
    local fit = view and function(width, font) return (Navigate.lines(view, width, font)) end or nil
    return { title = title, sub = sub, rows = rows, icon = "map_arrowsoutheast", navigate = true, fitTitle = fit }
end

return Navigate
