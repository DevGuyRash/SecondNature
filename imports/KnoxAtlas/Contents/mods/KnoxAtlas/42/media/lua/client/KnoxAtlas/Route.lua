-- The route being planned or followed: stops in order, road choices, and the
-- calculated legs. Intent (stops, choices) is separate from the calculation,
-- which is thrown away and rebuilt whenever the intent changes.
local Util = require "KnoxAtlas/Util"
local Roads = require "KnoxAtlas/Roads"
local Log = require "KnoxAtlas/Log"
local Route = { plan = nil, legs = {}, undo = {}, pace = { drive = 11, walk = 1.6 }, version = 0 }

-- Supplied by the game glue: where the player is, whether they drive, and how
-- dangerous a place is expected to be (0..1).
Route.env = { position = function() return 0, 0 end, driving = function() return false end, risk = nil, loaded = function() return true end }

Route.DIRECT = 140 -- on foot, closer than this is a straight line

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, inner in pairs(v) do out[k] = copy(inner) end
    return out
end

function Route.exists() return Route.plan ~= nil and #Route.plan.stops > 0 end

function Route.pending()
    local out = {}
    if Route.plan then for _, s in ipairs(Route.plan.stops) do if not s.done then out[#out + 1] = s end end end
    return out
end

function Route.nextStop() return Route.pending()[1] end

function Route.indexOf(stop)
    if not Route.plan then return nil end
    for i, s in ipairs(Route.plan.stops) do if s.id == stop.id then return i end end
    return nil
end

function Route.summary()
    if not Route.plan then return nil end
    local names = {}
    for i, s in ipairs(Route.plan.stops) do names[i] = (s.done and "[done] " or "") .. s.name .. " @" .. tostring(math.floor(s.x)) .. "," .. tostring(math.floor(s.y)) end
    return { stops = names, active = Route.plan.active or false, objective = Route.plan.objective, avoidHighways = Route.plan.avoidHighways or false,
        roads = #Route.plan.vias, avoid = #Route.plan.avoid, length = Route.length and Util.round(Route.length), legs = #Route.legs, name = Route.plan.name }
end

local function options()
    local plan = Route.plan
    local avoid = {}
    for _, k in ipairs(plan.avoid) do
        local edge = Roads.fromKey(k)
        if edge then avoid[edge.id] = true end
    end
    return { objective = plan.objective, avoidHighways = plan.avoidHighways, avoid = avoid, risk = Route.env.risk }
end

local function leg(x, y, stop, opts)
    local straight = Util.dist(x, y, stop.x, stop.y)
    local function direct(why)
        return { pts = { x, y, stop.x, stop.y }, roads = {}, edges = {}, length = straight, startGap = 0, endGap = 0, direct = true, why = why, stop = stop }
    end
    local vias, choices = {}, {}
    for _, v in ipairs(Roads.ready and Route.plan.vias or {}) do
        -- A chosen road counts once; going back to it later would be wrong.
        if v.stop == stop.id and not v.passed then
            local edge = Roads.fromKey(v.key)
            if edge then
                vias[#vias + 1] = edge
                choices[#choices + 1] = v
            else Log.step("chosen road missing", { road = v.key }) end
        end
    end
    if not Route.env.driving() and #vias == 0 and straight < Route.DIRECT then return direct("close") end
    if not Roads.ready then return direct("roads not ready") end
    local found, why = Roads.route(x, y, stop.x, stop.y, opts, vias)
    if not found then return direct(why) end
    -- Walking two sides of a field to use a road nobody needs.
    if not Route.env.driving() and #vias == 0 and found.length + found.startGap + found.endGap > straight * 2.2 then return direct("shorter on foot") end
    found.stop, found.vias = stop, choices
    return found
end

-- Rebuilds every remaining leg. `x, y` defaults to the player.
function Route.calculate(reason)
    Route.legs, Route.length = {}, 0
    Route.version = Route.version + 1
    if not Route.exists() then return end
    local began = getTimestampMs and getTimestampMs() or 0
    local x, y = Route.env.position()
    Route.originX, Route.originY = x, y
    local opts = options()
    for _, stop in ipairs(Route.plan.stops) do
        if not stop.done then
            local l = leg(x, y, stop, opts)
            Route.legs[#Route.legs + 1] = l
            Route.length = Route.length + l.length + l.startGap + l.endGap
            x, y = stop.x, stop.y
        end
    end
    local rows = {}
    for i, l in ipairs(Route.legs) do
        local names = {}
        for _, r in ipairs(l.roads) do if names[#names] ~= r.street.name then names[#names + 1] = r.street.name end end
        rows[i] = { to = l.stop.name, length = Util.round(l.length), direct = l.direct and l.why or nil, roads = names, gapStart = Util.round(l.startGap), gapEnd = Util.round(l.endGap) }
    end
    Log.step("route calculated", { reason = reason, ms = (getTimestampMs and getTimestampMs() or 0) - began, from = { math.floor(Route.originX), math.floor(Route.originY) }, legs = rows })
    if Route.onChange then Route.onChange(reason) end
end

local function remember()
    Route.undo[#Route.undo + 1] = Route.plan and copy(Route.plan) or false
    if #Route.undo > 20 then table.remove(Route.undo, 1) end
end

local function changed(reason)
    Route.dirty = true
    if Route.plan and #Route.plan.stops == 0 then Route.plan = nil end
    Route.calculate(reason)
end

function Route.undoLast()
    local last = table.remove(Route.undo)
    if last == nil then return false end
    Route.plan = last or nil
    changed("undo")
    return true
end

local function ensure()
    if not Route.plan then
        Route.plan = { stops = {}, vias = {}, avoid = {}, objective = Route.objective or "fast", avoidHighways = Route.avoidHighways or false, nextId = 1, active = false }
    end
    return Route.plan
end

local function newStop(target)
    local plan = ensure()
    local stop = { id = plan.nextId, name = target.name, x = target.x, y = target.y, z = target.z or 0, box = target.box, building = target.building }
    plan.nextId = plan.nextId + 1
    return stop
end

-- target = { name, x, y, z, box = {x,y,x2,y2} or nil, building = id or nil }
function Route.goTo(target)
    remember()
    Route.plan = nil
    local stop = newStop(target)
    Route.plan.stops[1] = stop
    Route.plan.active = true
    changed("go to")
    return stop
end

-- where = "next", "last" or "best" (cheapest place in the order)
function Route.addStop(target, where)
    remember()
    local stop = newStop(target)
    local stops = Route.plan.stops
    local first = #stops + 1
    for i = #stops, 1, -1 do if not stops[i].done then first = i end end
    local at = #stops + 1
    if where == "next" then at = first
    elseif where == "best" then
        local bestCost, px, py = nil, Route.env.position()
        for i = first, #stops + 1 do
            local a, b = stops[i - 1], stops[i]
            local ax, ay = px, py
            if a and not a.done then ax, ay = a.x, a.y end
            local cost = Util.dist(ax, ay, stop.x, stop.y)
            if b then cost = cost + Util.dist(stop.x, stop.y, b.x, b.y) - Util.dist(ax, ay, b.x, b.y) end
            if not bestCost or cost < bestCost then bestCost, at = cost, i end
        end
    end
    table.insert(stops, at, stop)
    changed("add stop " .. tostring(where))
    return stop
end

function Route.removeStop(stop)
    local i = Route.indexOf(stop)
    if not i then return false end
    remember()
    table.remove(Route.plan.stops, i)
    for v = #Route.plan.vias, 1, -1 do if Route.plan.vias[v].stop == stop.id then table.remove(Route.plan.vias, v) end end
    changed("remove stop")
    return true
end

function Route.moveStop(stop, to)
    local i = Route.indexOf(stop)
    if not i or i == to then return false end
    remember()
    if not Util.move(Route.plan.stops, i, to) then table.remove(Route.undo) return false end
    changed("move stop")
    return true
end

function Route.setDone(stop, done)
    local i = Route.indexOf(stop)
    if not i then return false end
    remember()
    Route.plan.stops[i].done = done or nil
    if not done then for _, v in ipairs(Route.plan.vias) do if v.stop == stop.id then v.passed = nil end end end
    changed(done and "stop done" or "stop reopened")
    return true
end

function Route.reverse()
    remember()
    local out, pending = {}, {}
    for _, s in ipairs(Route.plan.stops) do if s.done then out[#out + 1] = s else table.insert(pending, 1, s) end end
    for _, s in ipairs(pending) do out[#out + 1] = s end
    Route.plan.stops = out
    changed("reverse")
end

-- Nearest-neighbour order improved by 2-opt, on straight-line distances. Good
-- enough to untangle a list; not claimed to be optimal.
function Route.optimise()
    local plan = Route.plan
    local done, rest = {}, {}
    for _, s in ipairs(plan.stops) do if s.done then done[#done + 1] = s else rest[#rest + 1] = s end end
    if #rest < 3 then return false end
    local px, py = Route.env.position()
    local function total(list)
        local x, y, sum = px, py, 0
        for _, s in ipairs(list) do sum = sum + Util.dist(x, y, s.x, s.y) x, y = s.x, s.y end
        return sum
    end
    local before = total(rest)
    local order, x, y, pool = {}, px, py, {}
    for i, s in ipairs(rest) do pool[i] = s end
    while #pool > 0 do
        local best, bestD = 1, nil
        for i, s in ipairs(pool) do
            local d = Util.dist(x, y, s.x, s.y)
            if not bestD or d < bestD then best, bestD = i, d end
        end
        local s = table.remove(pool, best)
        order[#order + 1] = s
        x, y = s.x, s.y
    end
    local current, improved, passes = total(order), true, 0
    while improved and passes < 12 do
        improved, passes = false, passes + 1
        for i = 1, #order - 1 do
            for j = i + 1, #order do
                local try = {}
                for k = 1, #order do try[k] = order[(k >= i and k <= j) and (i + j - k) or k] end
                local t = total(try)
                if t < current - 0.5 then order, current, improved = try, t, true end
            end
        end
    end
    Log.step("order optimised", { before = Util.round(before), after = Util.round(math.min(before, current)), stops = #rest })
    if current >= before - 0.5 then return false end
    remember()
    for _, s in ipairs(order) do done[#done + 1] = s end
    plan.stops = done
    changed("optimise")
    return true
end

function Route.setObjective(objective)
    Route.objective = objective
    if Route.plan then
        remember()
        Route.plan.objective = objective
        changed("objective " .. objective)
    end
end

function Route.setHighways(avoid)
    Route.avoidHighways = avoid
    if Route.plan then
        remember()
        Route.plan.avoidHighways = avoid
        changed("highways")
    end
end

local function sameRoad(a, b) return a.street == b.street and Util.dist(a.x, a.y, b.x, b.y) < 3 end

-- What the player has decided about a stretch of road: nil, "use" or "avoid".
function Route.roadChoice(edge)
    if not Route.plan then return nil end
    local k = Roads.keyOf(edge)
    for _, v in ipairs(Route.plan.vias) do if sameRoad(v.key, k) then return "use" end end
    for _, v in ipairs(Route.plan.avoid) do if sameRoad(v, k) then return "avoid" end end
    return nil
end

function Route.chooseRoad(edge, choice)
    if not Route.exists() then return false end
    remember()
    local k = Roads.keyOf(edge)
    for i = #Route.plan.vias, 1, -1 do if sameRoad(Route.plan.vias[i].key, k) then table.remove(Route.plan.vias, i) end end
    for i = #Route.plan.avoid, 1, -1 do if sameRoad(Route.plan.avoid[i], k) then table.remove(Route.plan.avoid, i) end end
    if choice == "use" then
        -- The leg that passes closest to the road is the one it belongs to.
        local best, bestD = Route.nextStop(), nil
        for _, l in ipairs(Route.legs) do
            for i = 1, #l.pts / 2 - 1 do
                local o = i * 2
                local d = Util.project(k.x, k.y, l.pts[o - 1], l.pts[o], l.pts[o + 1], l.pts[o + 2])
                if not bestD or d < bestD then best, bestD = l.stop, d end
            end
        end
        if not best then table.remove(Route.undo) return false end
        Route.plan.vias[#Route.plan.vias + 1] = { key = k, stop = best.id }
    elseif choice == "avoid" then
        Route.plan.avoid[#Route.plan.avoid + 1] = k
    end
    changed("road " .. tostring(choice))
    return true
end

function Route.clearRoads()
    remember()
    Route.plan.vias, Route.plan.avoid = {}, {}
    changed("roads cleared")
end

function Route.start()
    if not Route.exists() then return false end
    if not Route.nextStop() then
        for _, s in ipairs(Route.plan.stops) do s.done = nil end
        for _, v in ipairs(Route.plan.vias) do v.passed = nil end
    end
    Route.plan.active = true
    changed("start")
    return true
end

function Route.pause()
    if Route.plan then Route.plan.active = false end
    Route.dirty = true
    if Route.onChange then Route.onChange("pause") end
end

function Route.clear()
    remember()
    Route.plan = nil
    changed("clear")
end

function Route.load(plan)
    remember()
    Route.plan = copy(plan)
    Route.plan.vias, Route.plan.avoid = Route.plan.vias or {}, Route.plan.avoid or {}
    Route.plan.active = false
    for _, s in ipairs(Route.plan.stops) do s.done = nil end
    for _, v in ipairs(Route.plan.vias) do v.passed = nil end
    changed("load")
end

function Route.export() return copy(Route.plan) end

-- Seconds to cover a distance at the pace learned from this player.
function Route.seconds(tiles)
    return tiles / (Route.env.driving() and Route.pace.drive or Route.pace.walk)
end

return Route
