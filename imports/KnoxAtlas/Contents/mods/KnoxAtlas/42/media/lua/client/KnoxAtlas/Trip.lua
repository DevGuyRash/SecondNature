-- Following a route: where along it the player is, what to do next, when they
-- left it, and when they arrived.
local Util = require "KnoxAtlas/Util"
local Route = require "KnoxAtlas/Route"
local Log = require "KnoxAtlas/Log"
local Trip = { view = nil, version = -1 }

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
        d = d + Util.dist(pts[j * 2 - 1], pts[j * 2], pts[(j + dir) * 2 - 1], pts[(j + dir) * 2])
        j = j + dir
    end
    return j
end

-- Turn-by-turn list for a leg: { { at = tiles from the start, kind, street }, ... }
function Trip.maneuvers(leg)
    local out = {}
    if leg.direct then return out end
    local pts, cum = leg.pts, { 0 }
    for i = 2, #pts / 2 do cum[i] = cum[i - 1] + Util.dist(pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2]) end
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

local function arrived(stop, x, y)
    local radius = Trip.env.arrive()
    if inBox(stop.box, x, y, math.min(radius, 6)) then return true end
    return Util.dist(stop.x, stop.y, x, y) <= radius
end

-- Progress along the leg: nearest point, searching near the last position first.
local function locate(leg, x, y)
    local cum = leg.cum
    if not cum then
        cum = { 0 }
        for i = 2, #leg.pts / 2 do cum[i] = cum[i - 1] + Util.dist(leg.pts[i * 2 - 3], leg.pts[i * 2 - 2], leg.pts[i * 2 - 1], leg.pts[i * 2]) end
        leg.cum = cum
    end
    local best, at, bi = nil, 0, 1
    for i = 1, #cum - 1 do
        local o = i * 2
        local d, _, _, t = Util.project(x, y, leg.pts[o - 1], leg.pts[o], leg.pts[o + 1], leg.pts[o + 2])
        local pos = cum[i] + t * (cum[i + 1] - cum[i])
        -- A road that doubles back passes close by twice; prefer carrying on.
        local jump = math.abs(pos - (leg.at or 0))
        local score = d + (jump > 80 and math.min(jump / 40, 12) or 0)
        if not best or score < best then best, at, bi = score, pos, i end
    end
    leg.at, leg.index = at, bi
    local px, py
    local span = cum[bi + 1] - cum[bi]
    local t = span > 0 and (at - cum[bi]) / span or 0
    px = leg.pts[bi * 2 - 1] + t * (leg.pts[bi * 2 + 1] - leg.pts[bi * 2 - 1])
    py = leg.pts[bi * 2] + t * (leg.pts[bi * 2 + 2] - leg.pts[bi * 2])
    return Util.dist(x, y, px, py), at
end

local function currentStreet(leg)
    for _, r in ipairs(leg.roads) do
        if leg.index and leg.index >= r.from and leg.index <= r.to then return r.street.name end
    end
    return nil
end

-- Called a few times a second. Returns the view the HUD draws, or nil.
function Trip.update(x, y)
    if not (Route.plan and Route.plan.active) then Trip.view = nil return nil end
    local stop = Route.nextStop()
    if not stop then Trip.view = nil return nil end
    local now = Trip.env.now()
    if arrived(stop, x, y) then
        local trace = Log.begin("trip.arrive", { stop = stop.name, at = { math.floor(x), math.floor(y) } })
        Route.plan.stops[Route.indexOf(stop)].done = true
        local following = Route.nextStop()
        if not following then Route.plan.active = false end
        Route.dirty = true
        Route.calculate("arrived")
        trace:finish(true, following and "continuing" or "finished", { next = following and following.name })
        if Trip.onArrive then Trip.onArrive(stop, following) end
        if not following then Trip.view = nil return nil end
        stop = following
    end
    local leg = Route.legs[1]
    if not leg or leg.stop.id ~= stop.id then Route.calculate("leg missing") leg = Route.legs[1] end
    if not leg then return nil end
    if Trip.leg ~= leg then Trip.leg, Trip.turns, Trip.offSince = leg, Trip.maneuvers(leg), nil end
    local off, at = locate(leg, x, y)
    local total = leg.cum[#leg.cum]
    -- Getting to the road, and the last stretch from it, are off it by design.
    local beginning = at < 5 and Util.dist(x, y, leg.pts[1], leg.pts[2]) <= leg.startGap + 10
    local ending = total - at < 5 and Util.dist(x, y, stop.x, stop.y) <= leg.endGap + 15
    local limit = Route.env.driving() and OFF_DRIVE or OFF_WALK
    local isOff = not leg.direct and off > limit and not beginning and not ending
    if leg.direct then isOff = off > 60 end
    -- A new way is being worked out: nothing to be off yet, or to tick off.
    if leg.waiting then isOff = false end
    if isOff then
        Trip.offSince = Trip.offSince or now
        if now - Trip.offSince > (Trip.env.offMs and Trip.env.offMs() or 2500) and now - (Trip.rerouted or -1e9) > REROUTE_MS then
            Trip.rerouted, Trip.offSince = now, nil
            local trace = Log.begin("trip.reroute", { off = Util.round(off), from = { math.floor(x), math.floor(y) }, stop = stop.name })
            require("KnoxAtlas/Travel").leftRoute(x, y)
            Route.calculate("left the route")
            trace:finish(true, "rerouted", { length = Util.round(Route.length) })
            leg = Route.legs[1]
            Trip.leg, Trip.turns = leg, Trip.maneuvers(leg)
            off, at = locate(leg, x, y)
            total = leg.cum[#leg.cum]
        end
    else
        Trip.offSince = nil
    end
    if not isOff and not leg.waiting then
        for i, v in ipairs(leg.vias or {}) do
            local span = leg.viaSpans[i]
            -- Being past it is not enough: it has to have been driven on.
            if at > span[1] + 1 and at < span[2] then leg.onVia = i end
            if not v.passed and leg.onVia == i and at >= span[2] - 4 then
                v.passed = true
                Route.dirty = true
                Log.step("chosen road driven", { road = v.key, at = Util.round(at) })
            end
        end
    end
    local turn = nil
    for _, t in ipairs(Trip.turns) do if t.at > at + 3 then turn = t break end end
    local remaining = math.max(total - at, 0) + leg.endGap
    if leg.direct or (total - at < 3) then remaining = Util.dist(x, y, stop.x, stop.y) end
    local tail = 0
    for i = 2, #Route.legs do tail = tail + Route.legs[i].length + Route.legs[i].startGap + Route.legs[i].endGap end
    Trip.view = { stop = stop, waiting = leg.waiting, remaining = remaining, total = remaining + tail, more = #Route.legs - 1, turn = turn, turnIn = turn and turn.at - at or nil,
        street = currentStreet(leg), direct = leg.direct or (not turn and total - at < 3) or false, off = isOff, offBy = off, compass = Util.compass(x, y, stop.x, stop.y),
        final = not turn and not leg.direct, seconds = Route.seconds(remaining), totalSeconds = Route.seconds(remaining + tail), bearing = math.atan2(stop.y - y, stop.x - x) }
    return Trip.view
end

-- What is left of the route from where the player is, while following it; nil otherwise.
Route.remaining = function() return Trip.view and Trip.view.total or nil end

return Trip
