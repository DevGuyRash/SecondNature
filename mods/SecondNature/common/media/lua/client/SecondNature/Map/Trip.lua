-- Following a route: where along it the player is, what to do next, when they
-- left it, and when they arrived.
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Route = require "SecondNature/Map/Route"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
-- `playerNum` is the number of the player who is following the route: Install sets it from the event that starts following
-- (there is one follower). Trip reads no player itself: Game gives the position to `update`.
local Trip = { view = nil, version = -1, playerNum = nil }

-- offMs: how long off the route before a new way is worked out.
Trip.env = { now = function() return 0 end, arrive = function() return 15 end, offMs = function() return 2500 end }

local OFF_DRIVE, OFF_WALK, REROUTE_MS = 28, 45, 5000

local function bearing(pts, i, j)
    return math.atan2(pts[j * 2] - pts[i * 2], pts[j * 2 - 1] - pts[i * 2 - 1])
end

local function turnKind(angle)
    local a = math.abs(angle)
    if a < 0.35 then return "straight" end
    local side = angle > 0 and "right" or "left" -- +y is south, so a positive turn is clockwise
    if a < 0.9 then return "slight_" .. side end
    if a < 2.3 then return side end
    return a < 2.9 and ("sharp_" .. side) or "uturn"
end

-- Index of the point about `span` tiles before or after point i.
local function reach(pts, i, dir, span)
    local n, j, d = #pts / 2, i, 0
    while j + dir >= 1 and j + dir <= n and d < span do
        d = d + Geom.dist(pts[j * 2 - 1], pts[j * 2], pts[(j + dir) * 2 - 1], pts[(j + dir) * 2])
        j = j + dir
    end
    return j
end

-- Turn-by-turn list for a leg: { { at = tiles from the start, kind, street }, ... }
function Trip.maneuvers(leg)
    local out = {}
    if leg.direct then return out end
    local pts, cum = leg.pts, { 0 }
    for i = 2, #pts / 2 do cum[i] = cum[i - 1] + Geom.dist(pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2]) end
    leg.cum = cum
    for r = 2, #leg.roads do
        local road, before = leg.roads[r], leg.roads[r - 1]
        local i = math.min(math.max(road.from, 2), #cum - 1)
        local a, b = reach(pts, i, -1, 12), reach(pts, i, 1, 12)
        local angle = bearing(pts, i, b) - bearing(pts, a, i)
        while angle > math.pi do angle = angle - 2 * math.pi end
        while angle < -math.pi do angle = angle + 2 * math.pi end
        local kind = turnKind(angle)
        -- The same street continuing under another name is not worth announcing.
        if not (road.street.name == before.street.name and kind == "straight") then
            local last = out[#out]
            if last and cum[i] - last.at < 10 and last.kind == "straight" then out[#out] = nil end
            out[#out + 1] = { at = cum[i], kind = kind, street = road.street.name, x = pts[i * 2 - 1], y = pts[i * 2] }
        end
    end
    return out
end

local function inBox(box, x, y, pad)
    return box and x >= box[1] - pad and x <= box[3] + pad and y >= box[2] - pad and y <= box[4] + pad
end

-- Reaching a stop: close enough, and on its floor when its floor is known (a flat map
-- cannot tell the roof from the cellar). A floor not known (nil, on the stop or for the
-- player) is not held against it; the ground floor (0) is a floor like any other.
local function arrived(stop, x, y, z)
    if stop.z ~= nil and z and math.floor(z) ~= stop.z then return false end
    local radius = Trip.env.arrive()
    if inBox(stop.box, x, y, math.min(radius, 6)) then return true end
    return Geom.dist(stop.x, stop.y, x, y) <= radius
end

-- The score of segment i of a leg (the distance to it, and a penalty for a long jump from `from`, where the player was last)
-- and the position along the leg of its nearest point.
local function score(pts, cum, x, y, from, i)
    local o = i * 2
    local d, _, _, t = Geom.project(x, y, pts[o - 1], pts[o], pts[o + 1], pts[o + 2])
    local pos = cum[i] + t * (cum[i + 1] - cum[i])
    -- A road that doubles back passes close by twice; prefer carrying on.
    local jump = math.abs(pos - from)
    return d + (jump > 80 and math.min(jump / 40, 12) or 0), pos
end

-- Segment i against the best so far: the lowest score wins, the first segment among equals.
local function look(pts, cum, x, y, from, i, best, at, bi)
    local sc, pos = score(pts, cum, x, y, from, i)
    if not best or sc < best or (sc == best and i < bi) then return sc, pos, i end
    return best, at, bi
end

-- Whether the box at list[b + 2 .. b + 5] lies farther from the point than the best score (the slack is for rounding).
local function boxFar(list, b, x, y, best)
    if not best then return false end
    local dx = math.max(list[b + 2] - x, 0, x - list[b + 4])
    local dy = math.max(list[b + 3] - y, 0, y - list[b + 5])
    local reach = best + 1e-7
    return Geom.hypot2(dx, dy) > reach * reach
end

-- Progress along the leg: nearest point, the lowest score over every segment. The penalty is never negative, so a segment cannot
-- score less than its distance, and the distance to a segment is at least that to the box around it (the leg's boxes, made by
-- Route.prepareLeg, in chunks of segments and groups of chunks): a box farther than the best score so far holds no winner, and
-- skipping it changes no answer. The segment last won with is measured first, to have a good score from the start; the rest follow
-- in order with the tie rule kept (see `look`), so the answer is that of a scan from the first segment.
local function locate(leg, x, y)
    local cum = leg.cum
    if not cum then
        cum = { 0 }
        for i = 2, #leg.pts / 2 do cum[i] = cum[i - 1] + Geom.dist(leg.pts[i * 2 - 3], leg.pts[i * 2 - 2], leg.pts[i * 2 - 1], leg.pts[i * 2]) end
        leg.cum = cum
    end
    local pts, last, from = leg.pts, #cum - 1, leg.at or 0
    local best, at, bi = nil, 0, 1
    local first = leg.index
    if not (first and first >= 1 and first <= last and first == math.floor(first)) or x ~= x or y ~= y then first = nil end
    if first then best, at = score(pts, cum, x, y, from, first) bi = first end
    if last == 1 then
        best, at = score(pts, cum, x, y, from, 1)
        bi = 1
    elseif last > 1 then
        -- Boxes are missing on legs a preview installed: made here, once (each point is looked at once, a tenth of the
        -- cost of one scan of the leg), where calculation would make them in steps.
        if not leg.boxes then Route.prepareLeg(leg) end
        local boxes, groups = leg.boxes, leg.groups
        if boxes and groups then
            -- Where a group or a chunk ends is read from the next one's start, so Route's sizes are not repeated here.
            local nb, ng = #boxes, #groups
            for g = 0, ng - 5, 5 do
                if not boxFar(groups, g, x, y, best) then
                    local to = g + 5 < ng and groups[g + 6] - 5 or nb - 5
                    for b = groups[g + 1], to, 5 do
                        if not boxFar(boxes, b, x, y, best) then
                            for i = boxes[b + 1], b + 5 <= nb - 5 and boxes[b + 6] - 1 or last do
                                if i ~= first then best, at, bi = look(pts, cum, x, y, from, i, best, at, bi) end
                            end
                        end
                    end
                end
            end
        else
            -- The plain scan, for a leg without boxes (inlined: never dearer than it).
            for i = 1, last do
                if i ~= first then
                    local o = i * 2
                    local d, _, _, t = Geom.project(x, y, pts[o - 1], pts[o], pts[o + 1], pts[o + 2])
                    local pos = cum[i] + t * (cum[i + 1] - cum[i])
                    local jump = math.abs(pos - from)
                    local sc = d + (jump > 80 and math.min(jump / 40, 12) or 0)
                    if not best or sc < best or (sc == best and i < bi) then best, at, bi = sc, pos, i end
                end
            end
        end
    end
    leg.at, leg.index = at, bi
    local px, py
    local span = cum[bi + 1] - cum[bi]
    local t = span > 0 and (at - cum[bi]) / span or 0
    px = leg.pts[bi * 2 - 1] + t * (leg.pts[bi * 2 + 1] - leg.pts[bi * 2 - 1])
    py = leg.pts[bi * 2] + t * (leg.pts[bi * 2 + 2] - leg.pts[bi * 2])
    return Geom.dist(x, y, px, py), at, px, py, t
end

-- Only the tests (tests/map/perf_trip.lua) call this, to compare it with the full scan it replaced.
Trip.locate = locate

-- A departure from the planned way (TEL-08) is counted once. It is open from the reroute that counted it until the player has followed
-- the way worked out then (on it, FOLLOWED tiles of it driven), or the route is worked out again for any other reason (a stop, a road
-- or an area changed, a vehicle entered, the index rebuilt: `Route.version` moved). While it is open the reroutes of a car that keeps
-- driving away (one every few seconds) go on, since the player needs a way, and are not counted. A leg the player was never on (they
-- began off it, or never joined the way worked out) is not left: such a reroute is not counted either. `lastOn` is the place of the
-- leg the player was last on, where a departure is counted: the planned road, not the one driven instead. `version` is the route's own
-- after the reroute, `from` how far along the way worked out the player first was while on it.
Trip.departure, Trip.lastOn = nil, nil
local FOLLOWED = 60

local function currentStreet(leg)
    for _, r in ipairs(leg.roads) do
        if leg.index and leg.index >= r.from and leg.index <= r.to then return r.street.name end
    end
    return nil
end

-- Ticks off the chosen roads of a leg the player has driven: on it for a while, then
-- near its end. Arriving while on it counts too: the stop can be reached (inside the
-- arrival radius) before the road's end is. A chosen part of a stretch counts when that
-- part was driven (its span is the part, not the whole stretch), and a short one that lies
-- between two samples counts when the player was on the route before it and is past it now
-- by a step a vehicle could have made: proximity to it, or to its end, never does.
local STEP = 60
-- `toStop` (arriving only): how far the player still is from the stop. Arriving inside the
-- arrival radius before a chosen road's end counts as driving it only when the rest of the
-- road is no longer than what is left to the stop (the road ends short of the stop, and the
-- player has turned off towards it); a stop on the road reached short of the road's end
-- leaves the rest of it undriven.
local function trackVias(leg, at, arriving, off, toStop)
    local onRoute = (off or 0) <= OFF_DRIVE
    local before = leg.prevOn and leg.prevAt or nil
    for i, v in ipairs(leg.vias or {}) do
        local span = leg.viaSpans and leg.viaSpans[i]
        if span then
            -- Being past it is not enough: it has to have been driven on (and being beside
            -- it, off the road, is not being on it).
            -- At arrival only an earlier sample counts: where the player stands now may be
            -- beside the road, having come another way.
            if not arriving and at > span[1] + 1 and at < span[2] and onRoute then leg.onVia = i end
            -- Its end, for counting it driven: four tiles short of it on a long one, but never
            -- before its start on a short one (a part of a few tiles would count from its start).
            local endAt = math.max(span[2] - 4, span[1] + 1 + math.min(3, span[2] - span[1]))
            if not arriving and onRoute and before and before <= span[1] + 1 and at >= endAt and at - before <= STEP then leg.onVia = i end
            -- The road's end has to lie clearly short of the stop (two tiles at least): a stop
            -- at the road's end, reached before it, leaves the rest of the road undriven.
            -- While driving, past its end or within four tiles of it (samples are a few tiles
            -- apart). Arriving, only if the road ends clearly short of the stop (two tiles at
            -- least): the four-tile allowance would let a stop at the road's end, reached short
            -- of it, count the road (GPT's review).
            local endAt = math.max(span[2] - 4, span[1] + 1 + math.min(3, span[2] - span[1]))
            local throughEnd
            if arriving then throughEnd = onRoute and (at >= span[2] or span[2] - at <= (toStop or 0) - 2)
            else throughEnd = at >= endAt end
            if not v.passed and leg.onVia == i and throughEnd then
                v.passed = true
                Route.dirty = true
                log:event("chosen.road.driven", { road = v.key, part = v.part, at = Num.round(at), arriving = arriving or nil })
            end
        end
    end
    if not arriving then leg.prevAt, leg.prevOn = at, onRoute end
end

-- Called a few times a second. Returns the view the HUD draws, or nil.
function Trip.update(x, y, z)
    if not (Route.plan and Route.plan.active) then Trip.view, Trip.departure = nil, nil return nil end
    local stop = Route.nextStop()
    if not stop then Trip.view, Trip.departure = nil, nil return nil end
    local now = Trip.env.now()
    if arrived(stop, x, y, z) then
        local trace = log:begin("trip.arrive", { stop = stop.name, at = { math.floor(x), math.floor(y), z } }, nil)
        local reached = Route.plan.stops[Route.indexOf(stop)]
        reached.done = true
        local current = Route.legs[1]
        if current and current.stop and current.stop.id == stop.id and not current.waiting and current.cum then
            local off, at = locate(current, x, y)
            -- How far the player still is from where arrival is: the stop's building (0 inside it),
            -- else where the vehicle is left for it, else the stop (Claude's review: the centre of a
            -- big building would let a road count with much of it undriven).
            local toStop
            if stop.box then
                local bx = math.max(stop.box[1] - x, 0, x - stop.box[3])
                local by = math.max(stop.box[2] - y, 0, y - stop.box[4])
                toStop = Geom.hypot(bx, by)
            else
                local tx, ty = Route.target(stop)
                toStop = Geom.dist(x, y, tx, ty)
            end
            trackVias(current, at, true, off, toStop)
        end
        -- Getting there is not driving the road chosen for it: said, not passed over. With no leg to this stop at all (the
        -- route could not be worked out: turn rules that cannot be read), nothing was followed to tell either way: not
        -- known, so not said (Opus review), and logged as such.
        local tracked = current and current.stop and current.stop.id == stop.id
        for _, v in ipairs(Route.plan.vias) do
            if v.stop == stop.id and not v.passed and not v.lost then
                if tracked then reached.withoutRoad = true
                else log:event("chosen.road.not.tracked", { stop = stop.name, road = v.key, why = "no leg to this stop to follow" }) end
            end
        end
        if reached.withoutRoad then log:event("reached.without.the.chosen.road", { stop = stop.name }) end
        local following = Route.nextStop()
        if not following then Route.plan.active = false end
        Route.dirty = true
        Route.calculate("arrived", nil)
        trace:finish(following and "continuing" or "finished", { next = following and following.name })
        if Trip.onArrive then Trip.onArrive(stop, following) end
        if not following then Trip.view = nil return nil end
        stop = following
    end
    local leg = Route.legs[1]
    if not leg or leg.stop.id ~= stop.id then Route.calculate("leg missing", nil) leg = Route.legs[1] end
    -- No leg (the route could not be worked out): nothing to guide by, so no view rather than the last one.
    if not leg or leg.stop.id ~= stop.id then Trip.view = nil return nil end
    if Trip.leg ~= leg then Trip.leg, Trip.turns, Trip.offSince = leg, Trip.maneuvers(leg), nil end
    local off, at, plannedX, plannedY, fraction = locate(leg, x, y)
    local total = leg.cum[#leg.cum]
    -- Getting to the road, and the last stretch from it, are off it by design.
    local beginning = at < 5 and Geom.dist(x, y, leg.pts[1], leg.pts[2]) <= leg.startGap + 10
    local ending = total - at < 5 and Geom.dist(x, y, stop.x, stop.y) <= leg.endGap + 15
    local driving = Route.env.driving()
    local limit = driving and OFF_DRIVE or OFF_WALK
    local d = Trip.departure
    if d then
        local why = nil
        if d.version ~= Route.version then why = "the route was worked out again"
        elseif off <= limit and not leg.waiting then
            d.from = d.from or at
            if at - d.from >= FOLLOWED then why = "the way worked out was followed" end
        else d.from = nil end
        if why then
            log:event("departure.over", { why = why, stop = stop.name })
            Trip.departure = nil
        end
    end
    local isOff = not leg.direct and off > limit and not beginning and not ending
    if leg.direct then isOff = off > 60 end
    -- A new way is being worked out: nothing to be off yet, or to tick off.
    if leg.waiting then isOff = false end
    if isOff then
        Trip.offSince = Trip.offSince or now
        if now - Trip.offSince > (Trip.env.offMs and Trip.env.offMs() or 2500) and now - (Trip.rerouted or -1e9) > REROUTE_MS then
            Trip.rerouted, Trip.offSince = now, nil
            -- The place counted is where the planned way was left: the last place of the planned leg the player was on (else its nearest
            -- point to them), so the proposal names the road that was planned, not the one driven instead; and once a departure, however
            -- many reroutes it takes.
            local lastOn = Trip.lastOn
            local was = lastOn and lastOn.leg == leg
            local counted = not Trip.departure and was and true or false
            local trace = log:begin("trip.reroute", { off = Num.round(off), from = { math.floor(x), math.floor(y) }, left = was and { math.floor(lastOn.x), math.floor(lastOn.y) } or nil, stop = stop.name,
                counted = counted, notCounted = not counted and (Trip.departure and "the same departure" or "the player was never on this leg") or nil }, nil)
            if counted then require("SecondNature/Map/Travel").leftRoute(lastOn.x, lastOn.y) end
            Route.calculate("left the route", nil)
            -- A departure is open only where one was counted (or already open): a leg never joined opens none.
            Trip.departure = (counted or Trip.departure) and { version = Route.version } or nil
            trace:finish("rerouted", { length = Num.round(Route.length), counted = counted })
            leg = Route.legs[1]
            Trip.leg, Trip.turns = leg, Trip.maneuvers(leg)
            off, at, plannedX, plannedY, fraction = locate(leg, x, y)
            total = leg.cum[#leg.cum]
        end
    else
        Trip.offSince = nil
    end
    -- Where on the planned leg the player last was (TEL-08: the place a departure is counted at).
    if off <= limit and not leg.waiting then
        local on = Trip.lastOn or {}
        on.leg, on.x, on.y = leg, plannedX, plannedY
        Trip.lastOn = on
    end
    -- Off the route, the last sample on it says nothing of what lies between.
    if isOff or leg.waiting then leg.prevOn = false end
    if not isOff and not leg.waiting then trackVias(leg, at, false, off) end
    local turn = nil
    for _, t in ipairs(Trip.turns) do if t.at > at + 3 then turn = t break end end
    local remaining = math.max(total - at, 0) + leg.endGap
    if leg.direct or (total - at < 3) then remaining = Geom.dist(x, y, stop.x, stop.y) end
    local tail, tailTime = 0, 0
    for i = 2, #Route.legs do
        local l = Route.legs[i]
        tail = tail + l.length + l.startGap + l.endGap
        tailTime = tailTime + Route.legTime(l)
    end
    local remainingTime = Route.timeOf(leg, remaining)
    -- Keep the winning segment as well as its projection. Looking up this point again in a simplified line would
    -- jump between crossings and loops. A new leg (or follower) cannot inherit an old cut between two samples.
    Trip.view = { leg = leg, points = leg.pts, owner = Trip.playerNum, version = Route.version, driving = driving,
        index = leg.index, fraction = fraction, px = plannedX, py = plannedY, x = x, y = y,
        stop = stop, waiting = leg.waiting, remaining = remaining, total = remaining + tail, more = #Route.legs - 1, turn = turn, turnIn = turn and turn.at - at or nil,
        street = currentStreet(leg), direct = leg.direct or (not turn and total - at < 3) or false, off = isOff, offBy = off, compass = Geom.compass(x, y, stop.x, stop.y),
        final = not turn and not leg.direct, seconds = Route.seconds(remainingTime), totalSeconds = Route.seconds(remainingTime + tailTime), bearing = math.atan2(stop.y - y, stop.x - x) }
    return Trip.view
end

function Trip.current()
    local v = Trip.view
    if v and Route.plan and Route.plan.active and v.owner == Trip.playerNum and v.version == Route.version and
        v.leg and v.leg == Route.legs[1] and v.points == v.leg.pts and v.waiting == v.leg.waiting then return v end
    return nil
end

-- One lead for the cue, chime and camera. A street-name change alone isn't a turn.
function Trip.lead(driving) return driving and 70 or 20 end
function Trip.approach(view)
    if not view or view.off or view.waiting or not view.turn or view.turn.kind == "straight" or not view.turnIn then return nil end
    return view.turnIn / Trip.lead(view.driving)
end

-- What is left of the route from where the player is, while following it; nil otherwise.
Route.remaining = function() return Trip.view and Trip.view.total or nil end

return Trip
