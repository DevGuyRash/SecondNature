-- The route being planned or followed: stops in order, road choices, and the
-- calculated legs. Intent (stops, choices) is separate from the calculation,
-- which is thrown away and rebuilt whenever the intent changes.
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Random = require "SecondNature/Map/Random"
local Tables = require "SecondNature/Core/Lang/Tables"
local Roads = require "SecondNature/Map/Roads"
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local log = Log.module("map")
local Order = require "SecondNature/Map/Order"
local Route = { plan = nil, legs = {}, undo = {}, redo = {}, pace = { drive = 11, walk = 1.6, plain = 11, prior = 1 }, version = 0 }

-- Supplied by the game glue: where the player is, whether they drive, and how
-- dangerous a place is expected to be (0..1). `sightings()`, if given, returns a function
-- of where giving how dangerous the zombies the player saw say it is (nil where none were
-- seen) and a mark of the evidence it is made from, or nothing when they are not used.
-- `later(step, done)` runs a job over the next frames; without it everything is worked
-- out at once.
-- `heading()`, if given, is the way the vehicle is travelling, dx, dy (nil when not known: on foot, standing).
Route.env = { position = function() return 0, 0 end, driving = function() return false end, risk = nil, priorOn = nil, later = nil, sightings = nil, heading = nil }

-- Turn rules (NAV-23): explicit angle policy in the objective's cost units, the player's choice; no measured
-- turn delay is implied. Each plan carries its own (`plan.turns`, nil is none); this is what a new plan
-- starts with, the player's last choice, saved with the preferences (Game).
Route.turns = { straight = 0, slight = 0, turn = 0, sharp = 0, uturn = 0, noUturn = false }
-- The choices the route's menu offers, in cost units of the objective (a tile of road for the shortest).
-- They are weights the player picks, not measured delays; straight on through a junction is free in all.
Route.TURN_COSTS = {
    off = { straight = 0, slight = 0, turn = 0, sharp = 0, uturn = 0 },
    some = { straight = 0, slight = 10, turn = 30, sharp = 60, uturn = 120 },
    strong = { straight = 0, slight = 30, turn = 90, sharp = 180, uturn = 360 },
}

Route.DIRECT = 140 -- on foot, closer than this is a straight line
Route.FOOT_WAY = 2.2 -- on foot, a way by road longer than this many times the straight line is a straight line

local copy = Tables.copy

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
    for i, s in ipairs(Route.plan.stops) do names[i] = (s.done and (s.skipped and "[skipped] " or "[done] ") or "") .. s.name .. " @" .. tostring(math.floor(s.x)) .. "," .. tostring(math.floor(s.y)) end
    return { stops = names, active = Route.plan.active or false, objective = Route.plan.objective, avoidHighways = Route.plan.avoidHighways or false,
        roads = #Route.plan.vias, avoid = #Route.plan.avoid, length = Route.length and Num.round(Route.length), legs = #Route.legs, name = Route.plan.name, turns = Route.plan.turns }
end

-- Road choices that no longer match a road on this map. They are kept and shown for
-- the player to deal with, never dropped or moved to another road.
function Route.lostRoads()
    local out = {}
    if Route.plan and Roads.ready then
        for _, v in ipairs(Route.plan.vias) do if v.lost then out[#out + 1] = v.key end end
        for _, k in ipairs(Route.plan.avoid) do if k.lost then out[#out + 1] = k end end
        for _, k in ipairs(Route.plan.prefer or {}) do if k.lost then out[#out + 1] = k end end
    end
    return out
end

-- Roads the player said something about, by edge: never (a hard rule), avoid if
-- possible and prefer (costs). A choice that matches no road is kept and marked lost.
-- nil and why when the plan's turn rules cannot be read: nothing is worked out under rules not known.
-- The turn rules apply only while driving.
local function options()
    local plan = Route.plan
    local turns, turnActive, turnKey = Roads.checkTurns(plan.turns)
    if not turns then return nil, turnActive end
    if not Route.env.driving() then turns, turnActive, turnKey = Roads.checkTurns(nil) end
    local avoid, soft, prefer, list = {}, {}, {}, {}
    local function bind(k, into, mark)
        local edge = Roads.fromKey(k)
        k.lost = edge == nil or nil
        if edge then
            into[edge.id] = true
            list[#list + 1] = mark .. edge.id
        else log:event("road.choice.missing", { road = k, kind = mark }) end
    end
    for _, k in ipairs(Roads.ready and plan.avoid or {}) do bind(k, k.soft and soft or avoid, k.soft and "s" or "a") end
    for _, k in ipairs(Roads.ready and plan.prefer or {}) do bind(k, prefer, "p") end
    Sort.sort(list, Sort.lower, nil)
    local hard = false
    for _ in pairs(avoid) do hard = true end
    local areas = {}
    for _, a in ipairs(plan.areas or {}) do
        areas[#areas + 1] = a
        list[#list + 1] = (a.hard and "H" or "S") .. a.x .. "," .. a.y .. "," .. a.r
    end
    -- A road shut by an area never entered is as much the player's doing as one never driven.
    for _, a in ipairs(areas) do if a.hard then hard = true end end
    -- Least fuel: the only thing measured is fuel per tile for each vehicle, so it is the
    -- shortest way; said as such, not dressed up as more.
    local objective = plan.objective == "fuel" and "short" or plan.objective
    -- Zombies the player saw, a layer of their own for the quiet objective: a function of
    -- where, and a mark of what it was made from, so a leg worked out from other evidence
    -- (or the same evidence aged another hour) is not taken for this one.
    local sighted, evidence = nil, ""
    if objective == "quiet" and Route.env.sightings then sighted, evidence = Route.env.sightings() end
    -- The map's own danger is a layer of its own too, and can be switched off.
    local prior = Route.env.risk
    if prior and Route.env.priorOn and not Route.env.priorOn() then prior = nil end
    evidence = (prior and "p" or "-") .. (evidence or "")
    return { turns = turns, turnActive = turnActive, objective = objective, avoidHighways = plan.avoidHighways, avoid = avoid, soft = soft, prefer = prefer, avoiding = hard, risk = prior,
        sighted = sighted, sightMemo = {}, areas = areas, areaMemo = {},
        key = plan.objective .. tostring(plan.avoidHighways) .. table.concat(list, ",") .. tostring(Route.env.driving()) .. (evidence or "") .. (turnActive and ("|turns:" .. turnKey) or "") }
end

-- What a leg depends on. An earlier leg with the same signature is still right.
local function inputs(x, y, stop, opts)
    local vias, choices, ids, dirs, intervals, missing = {}, {}, {}, {}, {}, false
    for _, v in ipairs(Roads.ready and Route.plan.vias or {}) do
        -- A chosen road counts once; going back to it later would be wrong.
        if v.stop == stop.id and not v.passed then
            local edge = Roads.fromKey(v.key)
            v.lost = edge == nil or nil
            if edge then
                -- A direction is kept as the compass heading it was chosen with, so it
                -- means the same if the road's ends are numbered the other way next time.
                local dir = v.heading and Route.dirOf(edge, v.heading) or false
                -- A part of the stretch is kept as two points on the map, found on the road again.
                local from, to = nil, nil
                if v.part then from, to = Route.partOn(edge, v.part) end
                if v.heading and not dir then
                    -- The road no longer runs that way: kept, shown as lost, not driven any way.
                    v.lost, missing = true, true
                    log:event("chosen.heading.missing", { road = v.key, heading = v.heading })
                elseif v.part and not from then
                    -- The points are no longer on the road, or too close to be a part of it.
                    v.lost, missing = true, true
                    log:event("chosen.part.missing", { road = v.key, part = v.part })
                else
                    vias[#vias + 1] = edge
                    choices[#choices + 1] = v
                    dirs[#vias] = dir
                    intervals[#vias] = from and { from, to } or false
                    ids[#ids + 1] = edge.id .. (dir and ("/" .. dir) or "") .. (from and string.format("@%.1f-%.1f", from, to) or "")
                end
            else
                missing = true
                log:event("chosen.road.missing", { road = v.key })
            end
        end
    end
    -- A vehicle goes to where it can be left for this stop, when one was given; the rest
    -- is on foot. A stop indoors or upstairs never gets a road of its own.
    local tx, ty = Route.target(stop)
    local sig = table.concat({ tostring(x), tostring(y), tostring(tx), tostring(ty), opts.key, table.concat(ids, ","), tostring(Roads.ready) }, "|")
    return { x = x, y = y, tx = tx, ty = ty, stop = stop, vias = vias, dirs = dirs, intervals = intervals, choices = choices, missing = missing, sig = sig }
end

-- How a leg's start is travelled, as a key: a stretch and direction, the vehicle's heading in whole degrees, or none.
local function incomingKey(incoming)
    if not incoming then return "none" end
    if incoming.vx then return "v" .. tostring(incoming.deg) end
    return incoming.edge.id .. "/" .. incoming.dir
end

-- With turn rules, the heading a leg starts with is one of the things it depends on.
local function arriving(input, incoming)
    input.incoming = incoming
    input.baseSig = input.baseSig or input.sig
    input.sig = input.baseSig .. "|arrival:" .. incomingKey(incoming)
end

-- What a leg was asked, leaving out the heading it started with.
local function baseOf(leg) return leg.baseSig or leg.sig end

-- Whether a leg, or the part of it kept, was worked out under turn rules as they are now: with rules in force, a leg made
-- without them (on foot, or before they were chosen) has no arriving stretch and may turn back at any junction, and one
-- that turned back at a junction cannot be kept under a ban (Opus reviews: such a leg turned back and was then kept or
-- reused as if worked out under the rules). Such a leg is worked out again, whole. A straight line keeps no road.
local function keepable(old, opts)
    if not opts.turnActive or old.direct then return true end
    if not (old.turnAware and old.viaArrivals) then return false end
    return not (opts.turns.noUturn and old.uturn)
end

-- The chosen roads a leg kept as it is was made with, in the order it was made with them (its spans are indexes into
-- them), each as the plan has it now: never the plan's list for the stop now, which may hold a road the leg was made
-- without (lost then, back since), so that driving one road would tick off another (GPT's review). A road no longer in
-- the plan stays the leg's own.
local function rebind(vias)
    if not vias then return nil end
    local out = {}
    for i, v in ipairs(vias) do
        out[i] = v
        for _, w in ipairs(Route.plan and Route.plan.vias or {}) do
            if w.stop == v.stop and w.key and v.key and w.key.street == v.key.street and w.key.x == v.key.x and w.key.y == v.key.y then out[i] = w break end
        end
    end
    return out
end

-- The way the vehicle is travelling now, for the first leg under turn rules, to the whole degree (the
-- search is given the rounded one, so a leg and its signature say the same); nil on foot, standing or
-- when the game glue gives none: not known, so no turn is charged at the start.
local function startHeading()
    if not (Route.env.heading and Route.env.driving()) then return nil end
    local dx, dy = Route.env.heading()
    if not Num.finite(dx, -math.huge, math.huge) or not Num.finite(dy, -math.huge, math.huge) or (dx == 0 and dy == 0) then return nil end
    -- 0 to 359 written out: Kahlua's % keeps the sign of the left side, so -90 % 360 would stay -90.
    local deg = math.floor(math.atan2(dy, dx) * 180 / math.pi + 0.5)
    deg = deg - 360 * math.floor(deg / 360)
    local r = deg * math.pi / 180
    return { vx = math.cos(r), vy = math.sin(r), deg = deg }
end

-- `keptEnd`: the search starts at the end of a road kept as it was (approach only, a way to a road from where the road
-- before it ends), which goes on as a junction does, not as a stop.
local function searchOptions(opts, incoming, keptEnd)
    if not opts.turnActive then return opts end
    local out = {}
    Tables.assign(out, opts)
    out.incoming, out.keptEnd = incoming, keptEnd or nil
    return out
end

-- Where a leg to a stop ends: its approach when driving, else the stop.
function Route.target(stop)
    if stop.approach and Route.env.driving() then return stop.approach.x, stop.approach.y end
    return stop.x, stop.y
end

local function direct(input, why)
    return { pts = { input.x, input.y, input.tx, input.ty }, roads = {}, edges = {}, length = Geom.dist(input.x, input.y, input.tx, input.ty),
        startGap = 0, endGap = 0, direct = true, why = why, stop = input.stop, sig = input.sig, baseSig = input.baseSig, input = input, incoming = input.incoming, madeMissing = input.missing }
end

local function rawLegJob(input, opts)
    local out = {}
    local straight = Geom.dist(input.x, input.y, input.tx, input.ty)
    local onFoot = not Route.env.driving() and #input.vias == 0
    local function only(why)
        out.leg = direct(input, why)
        return function() return true end, out
    end
    local crossesArea = false
    for _, a in ipairs(opts.areas or {}) do
        if a.hard and Geom.project(a.x, a.y, input.x, input.y, input.tx, input.ty) <= a.r then crossesArea = true end
    end
    if onFoot and straight < Route.DIRECT and not crossesArea then return only("close") end
    if not Roads.ready then return only("roads not ready") end
    -- An end inside an area never to be entered cannot be reached by road; said so.
    for _, a in ipairs(opts.areas or {}) do
        if a.hard and (Geom.dist(a.x, a.y, input.tx, input.ty) <= a.r or Geom.dist(a.x, a.y, input.x, input.y) <= a.r) then return only("inside a no-go area") end
    end
    local jobOpts = searchOptions(opts, input.incoming)
    local step, result = Roads.routeJob(input.x, input.y, input.tx, input.ty, jobOpts, input.vias, input.dirs, input.intervals, nil)
    return function()
        if not step() then return false end
        local found = result.route
        if not found then out.leg = direct(input, result.why == "no connected road" and opts.avoiding and "avoided roads" or result.why)
        -- Walking two sides of a field to use a road nobody needs.
        elseif onFoot and found.length + found.startGap + found.endGap > straight * Route.FOOT_WAY then out.leg = direct(input, "shorter on foot")
        else
            found.stop, found.vias, found.sig, found.baseSig = input.stop, input.choices, input.sig, input.baseSig
            -- Whether it was made without a road chosen for it (one not on the map then): its own, whatever is chosen later.
            found.madeMissing = input.missing
            -- What it was made from (its own start and target, road choices): Route.rework asks the router again with it.
            found.input, found.incoming = input, input.incoming
            out.leg = found
        end
        return true
    end, out
end

-- A leg's cumulative length and cumulative length as the time takes it (a road's tiles scaled by the
-- reference speed over its speed, Roads.speed; the gaps and a straight line as they are), taken a
-- few segments at a time: `leg.timed` = { pts, roads, i, cum, wcum, done } is made for the points and
-- roads the leg has, so a leg changed by a new way is made again. Returns true when done. A leg is
-- weighed inside the routing steps (`weighed`), so no step walks a whole leg.
Route.WEIGH = 300 -- segments in a step
Route.COMPARE = 400 -- points of the line to go looked at in a step (areas, Route.preview)
-- Whether two legs are the same way, a fixed number of points a call: the same stop, the same reachability (a straight line
-- has its reason: "close", "inside a no-go area", "avoided roads", ...), the same gaps, points and roads. `comparer(a, b)` gives
-- a function of a budget that answers nil while there is more to look at, then true or false.
function Route.comparer(a, b)
    local started, verdict, k, rk = false, nil, 1, 1
    return function(budget)
        if verdict ~= nil then return verdict end
        if not started then
            started = true
            local differs = (a.stop ~= nil and b.stop ~= nil and a.stop.id ~= b.stop.id) or (a.direct or false) ~= (b.direct or false) or a.why ~= b.why
                or (a.missing or false) ~= (b.missing or false) or math.abs(a.length - b.length) > 0.01
                or math.abs(a.startGap - b.startGap) > 0.01 or math.abs(a.endGap - b.endGap) > 0.01 or #a.pts ~= #b.pts or #a.roads ~= #b.roads
            if differs then verdict = false return false end
        end
        local used = 0
        while k <= #a.pts and used < budget do
            if math.abs(a.pts[k] - b.pts[k]) > 0.01 then verdict = false return false end
            k, used = k + 1, used + 1
        end
        while k > #a.pts and rk <= #a.roads and used < budget do
            local r, o = a.roads[rk], b.roads[rk]
            if r.street ~= o.street or r.from ~= o.from or r.to ~= o.to then verdict = false return false end
            rk, used = rk + 1, used + 1
        end
        if k > #a.pts and rk > #a.roads then verdict = true return true end
        return nil
    end
end

-- Both whole, for a caller that does not need steps (the tests).
function Route.sameLeg(a, b)
    if not a or not b then return false end
    local compare = Route.comparer(a, b)
    local v = nil
    while v == nil do v = compare(math.huge) end
    return v
end

function Route.weigh(leg, budget)
    local t = leg.timed
    if not (t and t.pts == leg.pts and t.roads == leg.roads) then
        t = { pts = leg.pts, roads = leg.roads, i = 1, r = 1, cum = { 0 }, wcum = { 0 }, sp = {} }
        leg.timed = t
    end
    if t.done then return true end
    local pts, roads = leg.pts, leg.roads or {}
    local n, steps = #pts / 2, 0
    while t.i < n and steps < budget do
        local i = t.i
        local len = Geom.dist(pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
        while roads[t.r] and roads[t.r].to <= i do t.r = t.r + 1 end
        local road, w = roads[t.r], 1
        if road and road.from <= i then
            local speed = Roads.speed(road.street)
            w = Roads.REFERENCE_SPEED / speed
            -- The tiles of the leg on each speed (TEL-05), added up in the steps that walk it anyway (Route.mix).
            t.sp[speed] = (t.sp[speed] or 0) + len
        end
        t.cum[i + 1], t.wcum[i + 1] = t.cum[i] + len, t.wcum[i] + len * w
        t.i, steps = i + 1, steps + 1
    end
    if t.i >= n then t.done = true end
    return t.done == true
end

-- A job in steps whose result is a leg, followed by the weighing of that leg a few segments a step.
local function weighed(step, out)
    local ran = false
    return function()
        if not ran then
            if not step() then return false end
            ran = true
            return false
        end
        local leg = out.leg
        if not leg or leg.direct then return true end
        return Route.weigh(leg, Route.WEIGH)
    end, out
end

local function legJob(input, opts) return weighed(rawLegJob(input, opts)) end

-- A leg worked out again, to the end, under the plan as it is now, from exactly the inputs it was made from (its own start,
-- target or approach point, road choices and chosen parts), not from where the player is: what the router says of it. nil when
-- they are not known (a leg made from an older one with a part kept). For the tests, which compare it with the leg shown.
function Route.rework(leg)
    if not leg.input then return nil end
    local opts = options()
    if not opts then return nil end
    local step, out = legJob(leg.input, opts)
    while not step() do end
    if out.leg then out.leg.missing = leg.input.missing end
    return out.leg
end

local function measure()
    Route.length = 0
    for _, l in ipairs(Route.legs) do Route.length = Route.length + l.length + l.startGap + l.endGap end
end

-- Defined with the scoped recalculations below.
local approachJob, entryJob, rawApproachJob, rawEntryJob
approachJob = function(...) return weighed(rawApproachJob(...)) end
entryJob = function(...) return weighed(rawEntryJob(...)) end

-- Rebuilds the remaining legs, starting from the player. Legs that nothing has changed
-- for are kept; the others keep showing what they had until the new one is ready.
-- `scope.only`, a set of stop ids, works out just those legs again and keeps every other
-- leg exactly as it was, even one that would now come out differently: the player asked
-- for no more, except under active turn rules, where a leg is searched again when the heading
-- it starts with changed, and also when it was not worked out under the rules as they are now
-- (made without them, or turning back at a junction under a ban: `keepable`), every such leg of
-- the plan, selected or not. Without a scope, a leg is kept only when nothing it depends on changed.
function Route.calculate(reason, scope)
    -- `scope.approach`, { [stop id] = { j, length } }, works out only the way in to those
    -- stops (Route.recalculateApproach): from point j of their leg, which is `length` along it.
    -- `scope.entry`, { [stop id] = span }, works out only the way to one chosen road of the
    -- leg (Route.recalculateRoadApproach). `scope.link`, the plan undo holds for the change,
    -- ties each leg worked out to the one it replaces, so undo can put that one back.
    local approach = scope and (scope.approach or scope.entry)
    local only = scope and (scope.only or approach and {})
    -- The plan's rules are read first: a plan whose turn rules cannot be read is not worked out, with why. The legs on
    -- screen and any run in progress were for another question (an older plan, or the one just replaced: GPT's review
    -- found the last trip's leg guiding the new one), so they are let go, all at once and nothing half done: no leg
    -- is shown rather than a wrong one.
    local opts = nil
    if Route.exists() then
        local bad
        opts, bad = options()
        if not opts then
            -- Said once for the plan and reason (the trip asks again a few times a second while there is no leg).
            local again = Route.refused and Route.refused.plan == Route.plan and Route.refused.why == bad
            Route.refused = { plan = Route.plan, why = bad }
            local had, busy = #Route.legs, Route.busy
            if had > 0 or busy then
                Route.legs, Route.length, Route.busy, Route.runningScope = {}, 0, false, nil
                Route.legSerial = (Route.legSerial or 0) + 1
                if Route.onCleared then Route.onCleared() end
            end
            -- Another plan or reason refused is another route on screen (its stops, its row): what shows it is made again,
            -- or a second unreadable route would keep the first one's stops on the panel.
            if had > 0 or busy or not again then Route.version = Route.version + 1 end
            if not again or had > 0 then
                log:event("route.not.calculated", { reason = reason, why = bad, legsLetGo = had })
                if not again and Route.onRefuse then Route.onRefuse(bad) end
            end
            return false
        end
        Route.refused = nil
    end
    local before = Route.legs
    Route.legs, Route.length, Route.busy = {}, 0, false
    Route.version = Route.version + 1
    local run = Route.version
    -- What it was asked, while it is worked out: asked again as it was if it is cancelled.
    Route.runningScope = scope
    -- No route any more: whoever holds work for the old legs (the map's drawing) lets it go.
    if not Route.exists() then
        if Route.onCleared then Route.onCleared() end
        return
    end
    local began = Clock.wallMs()
    local x, y = Route.env.position()
    Route.originX, Route.originY = x, y
    -- With turn rules the first leg starts with the way the vehicle is going (not known on foot or standing).
    local start = opts.turnActive and startHeading() or nil
    -- `baseSame`: the same legs by what they were asked leaving out the heading they start with (turn rules).
    local same, old, todo, baseSame = {}, {}, {}, {}
    for _, l in ipairs(before) do
        if not l.pending then
            -- One that was itself waiting to be replaced answers an older question.
            if not l.waiting and l.why ~= "failed" then same[l.sig] = l baseSame[baseOf(l)] = l end
            old[l.stop.id] = l
        end
    end
    for _, stop in ipairs(Route.plan.stops) do
        if not stop.done then
            local input = inputs(x, y, stop, opts)
            local n = #Route.legs + 1
            local l = not opts.turnActive and same[input.sig]
            local keep
            if only then
                l = nil
                if not only[stop.id] and not (approach and approach[stop.id]) and old[stop.id] and not old[stop.id].waiting then
                    if opts.turnActive then keep = old[stop.id]
                    else l = old[stop.id] end
                    -- Kept as it was; the next stop's leg starts from this stop (where it leaves
                    -- the vehicle, if it has a place for that), as it would when all are worked
                    -- out: not from where this leg's road ends, which would drop the walk between.
                    if l then input.sig = l.sig end
                    input.tx, input.ty = Route.target(stop)
                end
            end
            if l then
                same[input.sig] = nil -- going the same way twice takes two legs
                -- Its `missing` stays its own (Opus review): it was not routed again, so a chosen road found since does not
                -- make it go via that road; the line below adds a road missing now.
                l.stop, l.vias, l.waiting = stop, rebind(l.vias), nil
            else
                -- With turn rules, a leg kept for this stop (scope) or one asked the same leaving out the heading it starts with:
                -- kept or reused once that heading is known (and kept as it was should a later step fail).
                local candidate = keep or (opts.turnActive and not scope and baseSame[input.sig]) or nil
                if candidate and candidate ~= keep then baseSame[input.sig] = nil end
                todo[#todo + 1] = { n = n, input = input, keep = keep, candidate = candidate, approach = approach and approach[stop.id], old = approach and old[stop.id],
                    link = scope and scope.link, replaced = scope and scope.link and old[stop.id] or nil }
                l = old[stop.id]
                if l and Geom.dist(l.stop.x, l.stop.y, stop.x, stop.y) < 1 then l.stop = stop
                else
                    l = direct(input, "calculating")
                    l.pending = true
                end
                -- Shown meanwhile, but not something to steer by: unless it is the leg kept for this stop with its own inputs as
                -- they were, which only the heading it arrives with can still change. Cleared when it is kept or replaced.
                l.waiting = not (keep and l == keep and baseOf(keep) == input.sig and keepable(keep, opts)) or nil
            end
            l.missing = l.missing or input.missing
            Route.legs[n] = l
            x, y = input.tx, input.ty
        end
    end
    measure()
    -- The legs on show changed (some only for now): drawings of the old ones are stale.
    Route.legSerial = (Route.legSerial or 0) + 1
    local kept = #Route.legs - #todo
    -- Legs get the boxes a distance from them is found by (Route.prepareLeg) in steps of their own,
    -- so a search does not make them: each leg worked out here, and any kept without them (one
    -- finished by a run that something newer took over before its next step).
    local prepare = {}
    for _, l in ipairs(Route.legs) do if not l.waiting and not l.boxes then prepare[#prepare + 1] = l end end
    local function retained(leg, input, n)
        leg.stop, leg.vias, leg.missing, leg.waiting = input.stop, rebind(leg.vias), leg.madeMissing or input.missing, nil
        Route.legs[n] = leg
        Route.legSerial = (Route.legSerial or 0) + 1
        measure()
        if not leg.boxes then prepare[#prepare + 1] = leg end
    end
    local i, step, out = 1, nil, nil
    local function advance()
        if run ~= Route.version then return true end -- something newer took over
        if #prepare > 0 then
            Route.prepareLeg(table.remove(prepare))
            return false
        end
        local item = todo[i]
        if not item then return true end
        if not step and opts.turnActive and not item.headingSet then
            item.headingSet = true
            -- The first leg starts with the vehicle's heading; every other with the way the leg before arrives.
            local previous = Route.legs[item.n - 1]
            local incoming = item.n == 1 and start or (previous and previous.arrival) or nil
            local prior = item.keep and item.keep.incoming
            if item.keep and keepable(item.keep, opts) and incomingKey(incoming) == incomingKey(prior) then
                retained(item.keep, item.input, item.n)
                kept = kept + 1
                i = i + 1
                return false
            end
            if item.keep and not keepable(item.keep, opts) then log:event("kept.leg.worked.out.again", { stop = item.input.stop.name, why = Route.WHOLE_FOR_RULES })
            elseif item.keep then log:event("leg.arriving.heading.changed", { stop = item.input.stop.name, before = incomingKey(prior), after = incomingKey(incoming) }) end
            arriving(item.input, incoming)
            local reuse = same[item.input.sig]
            if reuse and not scope then
                retained(reuse, item.input, item.n)
                same[item.input.sig] = nil
                kept = kept + 1
                i = i + 1
                return false
            end
        end
        if not step then
            Route.legs[item.n].waiting = true
            if item.approach and item.old and item.approach.entry then step, out = entryJob(item.input, opts, item.old, item.approach)
            elseif item.approach and item.old then step, out = approachJob(item.input, opts, item.old, item.approach.j, item.approach.length)
            else step, out = legJob(item.input, opts) end
        end
        if step() then
            Route.legs[item.n] = out.leg
            Route.legSerial = (Route.legSerial or 0) + 1
            out.leg.waiting = nil
            if item.link and item.replaced then
                -- The leg it replaces, as it stood, is what undo puts back.
                item.replaced.waiting = nil
                out.leg.undoTo, out.leg.prev, out.leg.redoTo, out.leg.next = item.link, item.replaced, nil, nil
                local depth, older = 0, out.leg
                while older and depth < 20 do older, depth = older.prev, depth + 1 end
                if older then older.prev = nil end
            end
            if item.approach and item.approach.entry then
                log:event(out.failed and "way.to.road.whole.leg.again" or "way.to.road.recalculated", { stop = item.input.stop.name, road = item.approach.street, why = out.failed })
                if Route.onEntry then Route.onEntry(item.input.stop, out.failed) end
            elseif item.approach then
                log:event(out.failed and "approach.whole.leg.again" or "approach.recalculated", { stop = item.input.stop.name, why = out.failed })
                if Route.onApproach then Route.onApproach(item.input.stop, out.failed) end
            end
            out.leg.missing = item.input.missing
            measure()
            i, step = i + 1, nil
            prepare[#prepare + 1] = out.leg
        end
        return false
    end
    local function finished()
        if run ~= Route.version then return end
        Route.busy, Route.runningScope = false, nil
        local rows = {}
        for n, l in ipairs(Route.legs) do
            local names = {}
            for _, r in ipairs(l.roads) do if names[#names] ~= r.street.name then names[#names + 1] = r.street.name end end
            rows[n] = { to = l.stop.name, length = Num.round(l.length), direct = l.direct and l.why or nil, roads = names, gapStart = Num.round(l.startGap), gapEnd = Num.round(l.endGap) }
        end
        log:event("route.calculated", { reason = reason, ms = Clock.wallMs() - began, from = { math.floor(Route.originX), math.floor(Route.originY) }, kept = kept, lost = #Route.lostRoads(), legs = rows })
        -- No leg left to go (every stop reached): as good as no route for whoever holds work for the old legs.
        if #Route.legs == 0 and Route.onCleared then Route.onCleared() end
        if Route.onChange then Route.onChange(reason) end
    end
    Route.busy = #todo > 0
    local function failed()
        if run ~= Route.version then return end
        local held = {}
        for k = i, #todo do
            local item = todo[k]
            -- A leg kept for its stop, or asked the same but for the heading it starts with, stays as it was (turn
            -- rules): it answers its own question, and a failed step says nothing against it. The rest are straight lines.
            local c = item.candidate
            if c then
                c.stop, c.vias, c.missing, c.waiting = item.input.stop, rebind(c.vias), c.madeMissing or item.input.missing, nil
                Route.legs[item.n] = c
                held[#held + 1] = item.input.stop.name
            else
                Route.legs[item.n] = direct(item.input, "failed")
                Route.legs[item.n].missing = item.input.missing
            end
        end
        if #held > 0 then log:event("legs.kept.after.a.failed.step", { stops = held, why = "each was worked out for its own start and rules; only the heading it starts with was not checked" }) end
        Route.legSerial = (Route.legSerial or 0) + 1
        Route.busy, Route.runningScope = false, nil
        measure()
    end
    if Route.env.later and #todo > 0 then Route.env.later(advance, finished, failed)
    else
        while not advance() do end
        finished()
    end
end

-- The order rules live in Order; these names stay for the callers.
Route.orderProblem, Route.wouldCycle, Route.repairOrder = Order.problem, Order.wouldCycle, Order.repair

-- While a change is tried out on a copy for a preview, nothing is remembered or worked out.
local quiet = false

-- Undo and redo hold plans; beside each entry, in the same place of a second stack, is
-- the list of recent plans as it was then. Undo and redo bring both back, so a step that
-- kept a plan as a draft, pushed an old one out or restored one is taken back whole. The
-- two stacks move together, through undo, redo, trimming and clearing.
Route.undoDrafts, Route.redoDrafts = {}, {}
-- What remember() let go of, so a change refused after all (forgetLast) leaves undo and
-- redo as they were; let go once the change is made (changed) or the stacks are reset.
local before = nil
function Route.resetUndo()
    Route.undo, Route.redo, Route.undoDrafts, Route.redoDrafts = {}, {}, {}, {}
    before = nil
    -- The legs held for undo and redo (Route.recalculateRoadApproach) go with them.
    for _, l in ipairs(Route.legs) do l.undoTo, l.prev, l.redoTo, l.next = nil, nil, nil, nil end
end
local function remember()
    if quiet then return end
    before = { redo = Route.redo, redoDrafts = Route.redoDrafts }
    Route.undo[#Route.undo + 1] = Route.plan and copy(Route.plan) or false
    local list = {}
    for i, d in ipairs(Route.drafts) do list[i] = d end
    Route.undoDrafts[#Route.undo] = list
    if #Route.undo > 20 then
        before.oldest, before.oldestDrafts = table.remove(Route.undo, 1), table.remove(Route.undoDrafts, 1)
    end
    -- A new change is a new branch: what was undone cannot be redone onto it.
    Route.redo, Route.redoDrafts = {}, {}
end
-- A change that came to nothing after all: its undo entry goes, and what remember() let
-- go of comes back.
local function forgetLast()
    -- On a preview's copy nothing was remembered, so there is nothing to take back.
    if quiet then return end
    table.remove(Route.undo)
    local list = Route.undoDrafts[#Route.undo + 1]
    if list then Route.drafts = list end
    while #Route.undoDrafts > #Route.undo do table.remove(Route.undoDrafts) end
    if before then
        Route.redo, Route.redoDrafts = before.redo, before.redoDrafts
        if before.oldest ~= nil then
            table.insert(Route.undo, 1, before.oldest)
            table.insert(Route.undoDrafts, 1, before.oldestDrafts or {})
        end
        before = nil
    end
end

-- Two plans that say the same: stops, their rules and progress, road choices, areas and
-- the objective; what only describes the trip or the draft itself is left out.
local IGNORED = { trip = true, active = true, draftWhy = true }
local function sameValue(a, b, depth)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" or depth > 6 then return false end
    for k, v in pairs(a) do
        if not (depth == 0 and IGNORED[k]) and not sameValue(v, b[k], depth + 1) then return false end
    end
    for k, v in pairs(b) do
        if not (depth == 0 and IGNORED[k]) and a[k] == nil and v ~= nil then return false end
    end
    return true
end
local function samePlan(a, b)
    return a ~= nil and b ~= nil and #a.stops == #b.stops and sameValue(a, b, 0)
end

local function changed(reason)
    -- The way back means last, whatever else moved (reached stops go first in Shorter order).
    if Route.plan then Order.backLast(Route.plan.stops) end
    if quiet then return end
    before = nil
    Route.dirty = true
    if Route.plan and #Route.plan.stops == 0 then Route.plan = nil end
    Route.previewing = nil -- a preview of an older route is not applied over this one
    Route.calculate(reason, nil)
end

-- Reaching a stop is not an edit: undo and redo bring back the plan, not the trip, so
-- stops reached since stay reached (and roads driven, driven). A stop passed over (skipped)
-- is not a stop reached: it is a change of the plan, so undo puts it back.
local function keepProgress(restored, live)
    -- Only within one trip: another route's stop 1 is not this one's.
    if not restored or not live or restored.trip == nil or restored.trip ~= live.trip then return false end
    local changedAny = false
    -- The name it is saved under now, if it was renamed since.
    restored.name, restored.from = live.name, live.from
    local reached, passed = {}, {}
    -- A stop marked reached by hand (Route.setDone, `byHand` on the stop itself, so that every
    -- plan kept in undo and redo knows it) is an edit, which undo takes back: only a stop the trip
    -- reached is progress.
    for _, s in ipairs(live.stops) do if s.done and not s.skipped and not s.byHand then reached[s.id] = s end end
    for _, v in ipairs(live.vias or {}) do if v.passed then passed[v.stop .. ":" .. v.key.x .. "," .. v.key.y] = true end end
    for _, s in ipairs(restored.stops) do
        local r = reached[s.id]
        -- Open, or only skipped in the plan restored: it was reached since, and that stays.
        if r and (not s.done or s.skipped) then s.done, s.skipped, s.withoutRoad, changedAny = true, nil, r.withoutRoad, true end
    end
    for _, v in ipairs(restored.vias or {}) do
        if passed[v.stop .. ":" .. v.key.x .. "," .. v.key.y] and not v.passed then v.passed, changedAny = true, true end
    end
    return changedAny
end

-- The list of recent plans as a step left it, and the one to put in its place.
local function swapDrafts(list)
    local now = Route.drafts
    if list then Route.drafts, Route.Drafts.dirty = list, true end
    return now
end

-- A leg worked out for one change (a way to a chosen road) carries the plan undo holds for
-- that change and the leg it replaced. Undoing the change puts that leg back, and redoing it
-- the new one, so they come back as they were instead of being worked out afresh. The leg put
-- back stood for this very plan and start, so it counts as worked out for what they are now.
-- `at` is the plan being restored, `then_` the copy of the plan now left for the other way.
local function swapLegs(at, then_, tag, other, backTag, backOther)
    if not at then return end
    for i, l in ipairs(Route.legs) do
        local o = l[tag] == at and l[other] or nil
        if o then
            o.sig = l.sig
            o[backTag], o[backOther] = then_, l
            Route.legs[i] = o
            Route.legSerial = (Route.legSerial or 0) + 1
        end
    end
end

function Route.undoLast()
    local list = Route.undoDrafts[#Route.undo]
    local last = table.remove(Route.undo)
    if last == nil then return false end
    while #Route.undoDrafts > #Route.undo do table.remove(Route.undoDrafts) end
    local left = Route.plan and copy(Route.plan) or false
    Route.redo[#Route.redo + 1] = left
    Route.redoDrafts[#Route.redo] = swapDrafts(list)
    swapLegs(last, left, "undoTo", "prev", "redoTo", "next")
    keepProgress(last, Route.plan)
    Route.plan = last or nil
    changed("undo")
    return true
end

function Route.redoLast()
    local list = Route.redoDrafts[#Route.redo]
    local nextPlan = table.remove(Route.redo)
    if nextPlan == nil then return false end
    while #Route.redoDrafts > #Route.redo do table.remove(Route.redoDrafts) end
    local left = Route.plan and copy(Route.plan) or false
    Route.undo[#Route.undo + 1] = left
    Route.undoDrafts[#Route.undo] = swapDrafts(list)
    swapLegs(nextPlan, left, "redoTo", "next", "undoTo", "prev")
    keepProgress(nextPlan, Route.plan)
    Route.plan = nextPlan or nil
    changed("redo")
    return true
end

-- Tries a change on a copy of the route and works out its legs, without touching the
-- route itself; `change()` is one of the Route functions that change the order or stops
-- (it sees the copy as Route.plan). `done(preview)` gets { plan, legs, length, before,
-- revision } or nil when the change does nothing. Legs that nothing changed for are
-- reused. Route.apply puts a preview in place only if the route has not changed since.
Route.previewSerial = 0
-- `how.sameRoad`: once the copy's legs are worked out, each is compared with the leg on screen for the same stop, a few
-- points a step (Route.comparer): `p.sameRoad` when every one is the same way (an edit of weights that moves nothing on the
-- road, the Turns menu).
function Route.preview(change, done, serial, how)
    if not Route.exists() then return false, "no route" end
    -- Each preview asked for is numbered; one finishing after a newer one was asked for
    -- is for an older question and is dropped.
    if not serial then Route.previewSerial = Route.previewSerial + 1 serial = Route.previewSerial end
    local saved, trial = Route.plan, copy(Route.plan)
    quiet = true
    Route.plan = trial
    Route.areaAdded = false
    local opts, list = nil, {}
    -- Whatever happens on the copy, the route and the quiet mode are put back.
    local ok, result, why = pcall(function()
        local r, w = change()
        if r then
            -- A copy whose turn rules cannot be read is not worked out (as Route.calculate refuses it).
            opts, w = options()
            if not opts then return false, w end
            local x, y = Route.env.position()
            for _, stop in ipairs(trial.stops) do
                if not stop.done then
                    local input = inputs(x, y, stop, opts)
                    list[#list + 1] = input
                    x, y = input.tx, input.ty
                end
            end
        end
        return r, w
    end)
    Route.plan = saved
    quiet = false
    local areaAdded = Route.areaAdded
    Route.areaAdded = false
    if not ok then error(result, 0) end
    if not result then return false, why end
    -- The route as it is, from the same position, for comparing: legs that match are
    -- reused, the rest worked out with the copy's.
    local base, bopts = {}, nil
    do
        local bad
        bopts, bad = options()
        if not bopts then
            log:event("route.preview.not.made", { why = bad })
            return false, bad
        end
        local x, y = Route.env.position()
        for _, stop in ipairs(saved.stops) do
            if not stop.done then
                local input = inputs(x, y, stop, bopts)
                base[#base + 1] = input
                x, y = input.tx, input.ty
            end
        end
    end
    -- Whether the change leaves the route as it was: the same stops in the same order, and
    -- every leg depending on the same things (where it starts and ends, the roads chosen
    -- for it, the rules and the objective). Such a change moves nothing on the road.
    local unchanged = #list == #base
    for k = 1, unchanged and #list or 0 do
        if list[k].stop.id ~= base[k].stop.id or list[k].sig ~= base[k].sig then unchanged = false break end
    end
    -- Whether the stops that are in both come in another order.
    local reordered = false
    do
        local now, then_ = {}, {}
        for _, b in ipairs(base) do now[b.stop.id] = true end
        local after = {}
        for _, l in ipairs(list) do if now[l.stop.id] then after[#after + 1] = l.stop.id then_[l.stop.id] = true end end
        local before = {}
        for _, b in ipairs(base) do if then_[b.stop.id] then before[#before + 1] = b.stop.id end end
        for k = 1, #before do if before[k] ~= after[k] then reordered = true break end end
    end
    local same = {}
    for _, l in ipairs(Route.legs) do if not l.pending and not l.waiting then same[l.sig] = l end end
    -- When legs were still being worked out, the length now is only rough.
    local unsure = Route.busy or false
    for _, l in ipairs(Route.legs) do if l.pending or l.waiting then unsure = true end end
    local ox, oy = Route.env.position()
    -- Where the legs are worked out from, put in place with them.
    local p = { plan = trial, legs = {}, revision = Route.version, length = 0, before = 0, unsure = unsure, originX = ox, originY = oy, shown = (Route.remaining and Route.remaining()) or Route.length, shownRemaining = (Route.remaining and Route.remaining()) ~= nil,
        unchanged = unchanged, reordered = reordered, timed = 0, turns = 0, beforeTimed = 0, beforeTurns = 0 }
    -- The legs on screen are for these stops, in this order (the copy's stops are the same, and none is being worked out):
    -- what a change that moves nothing is put on without touching them (Route.apply).
    local aligned = not unsure and #Route.legs == #list
    for k = 1, aligned and #list or 0 do
        local cur = Route.legs[k]
        if not (cur.stop and cur.stop.id == list[k].stop.id) then aligned = false break end
    end
    -- An edit that is the saved plan and areas added to it, and nothing else (Route.addArea set the flag; the plan without its areas
    -- is the same, and its areas are the saved ones and the new): whether it changes the route on screen is for the router to say.
    -- Each leg on screen is worked out again under the edited plan from exactly the inputs it was made from (its own start and
    -- target, road choices: leg.input), a leg a step as the legs of a preview are, and compared with the leg shown a few points a
    -- step. If every one comes out the same, the edit moves nothing: it is applied and the legs on screen kept (p.far), and "the
    -- route did not change" is the router's own answer. If one differs, or the inputs of one are not known, it is asked as ever.
    local onlyAreas = areaAdded and #(trial.areas or {}) > #(saved.areas or {})
    if onlyAreas then
        local function plain(plan) local c = {} for k, v in pairs(plan) do if k ~= "areas" then c[k] = v end end return c end
        onlyAreas = samePlan(plain(saved), plain(trial))
        for k, o in ipairs(saved.areas or {}) do
            local n = trial.areas[k]
            if not (n and n.x == o.x and n.y == o.y and n.r == o.r and (n.hard or false) == (o.hard or false)) then onlyAreas = false end
        end
    end
    -- A hard area that holds the player's own position: the router makes a leg from here a straight line "inside a no-go area", which
    -- the legs on screen (from where they began) do not show: asked, with the question that says a leg is left without a road.
    for k = #(saved.areas or {}) + 1, onlyAreas and #trial.areas or 0 do
        local a = trial.areas[k]
        if a.hard and Geom.dist(a.x, a.y, ox, oy) <= a.r then onlyAreas = false end
    end
    -- A walking leg shown as a straight line ("close") that the player has since left: rawLegJob reads the player's position, not
    -- the leg's stored start, for whether a hard area is across the short way. From more than 2 tiles from where the first leg
    -- began (a sway is less), a new hard area across the straight line from the player to the first leg's target is asked about.
    local first = Route.legs[1] and Route.legs[1].input
    if onlyAreas and first and Geom.dist(ox, oy, first.x, first.y) > 2 then
        for k = #(saved.areas or {}) + 1, #trial.areas do
            local a = trial.areas[k]
            if a.hard and Geom.project(a.x, a.y, ox, oy, first.tx, first.ty) <= a.r then onlyAreas = false end
        end
    end
    -- (No legs, as when every stop has been reached: nothing to ask the router about, the ordinary way.)
    local far = { on = not opts.turnActive and aligned and onlyAreas and Roads.ready and #Route.legs > 0, k = 1 }
    for k = 1, far.on and #Route.legs or 0 do if not Route.legs[k].input then far.on = false end end
    local function askRouter()
        local leg = Route.legs[far.k]
        -- A leg gone (a stop reached, the route cleared) or the route changed while this was looking: it is for another route.
        -- Ended as changed, which finished() says.
        if not leg or Route.version ~= p.revision then far.lost, far.on = true, false return true end
        if not far.step then far.step, far.out = legJob(leg.input, opts) end
        if not far.compare then
            if not far.step() then return false end
            local again = far.out.leg
            if not again then far.on = false return true end
            again.missing = leg.input.missing
            far.compare = Route.comparer(leg, again)
            return false
        end
        local same = far.compare(Route.COMPARE)
        if same == nil then return false end
        if not same then far.on = false return true end
        far.k, far.step, far.compare = far.k + 1, nil, nil
        return far.k > #Route.legs
    end
    local i, step, out = 1, nil, nil
    local b, bstep, bout = 1, nil, nil
    -- With turn rules the first leg of each starts with the vehicle's heading, as Route.calculate does it.
    local start = startHeading()
    local baseArrival = start
    local function advance()
        if far.lost then return true end
        if far.on then
            if askRouter() and far.on then p.far = true return true end
            return false
        end
        -- First the route as it is, then the copy.
        local binput = base[b]
        if binput then
            if bopts.turnActive then arriving(binput, baseArrival) end
            local reuse = same[binput.sig]
            if reuse then
                baseArrival = reuse.arrival
                p.before = p.before + reuse.length + reuse.startGap + reuse.endGap
                p.beforeTimed, p.beforeTurns = p.beforeTimed + Route.legTime(reuse), p.beforeTurns + #(reuse.roads or {})
                if b == 1 then p.beforeStartGap = reuse.startGap end
                b = b + 1
                return false
            end
            -- The route as it is, with its own rules, not the copy's.
            if not bstep then bstep, bout = legJob(binput, bopts) end
            if bstep() then
                baseArrival = bout.leg.arrival
                p.before = p.before + bout.leg.length + bout.leg.startGap + bout.leg.endGap
                same[binput.sig] = bout.leg
                p.beforeTimed, p.beforeTurns = p.beforeTimed + Route.legTime(bout.leg), p.beforeTurns + #(bout.leg.roads or {})
                if b == 1 then p.beforeStartGap = bout.leg.startGap end
                b, bstep = b + 1, nil
            end
            return false
        end
        local input = list[i]
        if not input then
            -- The road the copy gives against the road on screen, when asked and the legs on screen are for these stops.
            if not (how and how.sameRoad and aligned and not p.unchanged and #p.legs == #Route.legs) then return true end
            if Route.version ~= p.revision then return true end
            local k = p.sameK or 1
            local leg = Route.legs[k]
            if not leg then p.sameRoad = true return true end
            p.sameCompare = p.sameCompare or Route.comparer(leg, p.legs[k])
            local verdict = p.sameCompare(Route.COMPARE)
            if verdict == nil then return false end
            if not verdict then return true end
            p.sameK, p.sameCompare = k + 1, nil
            return false
        end
        if opts.turnActive then arriving(input, i == 1 and start or (p.legs[i - 1] and p.legs[i - 1].arrival) or nil) end
        local reuse = same[input.sig]
        if reuse then
            local l = {}
            Tables.assign(l, reuse)
            -- The copy's own stop and road choices, so ticking a road off marks the plan's.
            l.stop, l.vias, l.missing = input.stop, input.choices, input.missing
            p.legs[i], i = l, i + 1
            return false
        end
        if not step then step, out = legJob(input, opts) end
        if step() then
            out.leg.missing = input.missing
            p.legs[i], i, step = out.leg, i + 1, nil
        end
        return false
    end
    local function finished()
        -- The route changed while the legs were worked out: the comparison is for another route.
        if far.lost or p.revision ~= Route.version then
            log:event("route.preview.dropped", { why = "the route changed meanwhile", revision = p.revision, now = Route.version })
            done(nil, "changed")
            return
        end
        if serial ~= Route.previewSerial then
            log:event("route.preview.dropped", { why = "a newer preview was asked for" })
            done(nil, "superseded")
            return
        end
        -- Legs the route has now, by stop, to tell which straight lines the change made.
        -- A straight line for a reason the change cannot have caused (close by, shorter on foot)
        -- is not one already broken: a road the change adds can still leave such a leg without one.
        local wasStraight = {}
        for _, l in ipairs(Route.legs) do
            if l.stop and l.direct and l.why ~= "close" and l.why ~= "shorter on foot" then wasStraight[l.stop.id] = true end
        end
        for _, l in ipairs(p.legs) do
            p.length = p.length + l.length + l.startGap + l.endGap
            -- A leg without roads (not ready, none near) is measured in a straight line.
            if l.direct and l.why ~= "close" and l.why ~= "shorter on foot" then
                p.straight = true
                -- One the change itself left without a road (a chosen road out of reach):
                -- said in the question, before anything is applied.
                if not (l.stop and wasStraight[l.stop.id]) then
                    p.broke = p.broke or {}
                    p.broke[#p.broke + 1] = { stop = l.stop and l.stop.name, why = l.why }
                end
            end
        end
        for _, l in ipairs(p.legs) do
            p.timed, p.turns = p.timed + Route.legTime(l), p.turns + #(l.roads or {})
        end
        -- A change that moves nothing the router reads (`unchanged`), or an area added that the router, asked again for each leg on
        -- screen with its own inputs, leaves the same (`far`), is put on the legs on screen, which are kept as they are; the copy's
        -- stops and its road choices are put on them (Route.apply). Not when legs are being worked out, or are not for these stops.
        p.sameCompare, p.sameK = nil, nil
        p.keep = ((p.unchanged or p.far) and aligned) and list or nil
        Route.previewing = p
        if p.far then
            -- The copy's legs were not worked out: no lengths to say, the one shown is.
            log:event("route.preview", { far = true, shown = Num.round(p.shown or 0), revision = p.revision, keep = p.keep and true or nil })
        else
            log:event("route.preview", { before = Num.round(p.before), after = Num.round(p.length), revision = p.revision, unchanged = p.unchanged or nil,
                keep = p.keep and true or nil, unsure = unsure or nil })
        end
        done(p)
    end
    if Route.env.background then Route.env.background(advance, finished, function() done(nil) end)
    else
        while not advance() do end
        finished()
    end
    return true
end

-- Puts a preview in place, as one change that undo takes back; refused when the route
-- changed after the preview was made.
function Route.apply(p)
    if Route.previewing ~= p then return false, "gone" end
    Route.previewing = nil
    if p.revision ~= Route.version then return false, "changed" end
    remember()
    before = nil -- applied: nothing to take back
    -- Following or paused is as it is now, not as it was when the preview began; and
    -- stops reached and roads driven while it was worked out stay so.
    p.plan.active = Route.plan and Route.plan.active or false
    local progressed = Route.plan and keepProgress(p.plan, Route.plan)
    Route.plan = p.plan
    Route.dirty = true
    Route.version = Route.version + 1
    if p.keep then
        -- The legs on screen are kept as they are (a change that moves nothing the router reads, or an area added that the router,
        -- asked again for each leg with its own inputs, gives the same legs for); the copy's stops and road choices are put on them, so ticking a road off marks
        -- the plan's, and the length and the way shown do not move.
        for k, l in ipairs(Route.legs) do
            local n = p.keep[k]
            -- The chosen roads the leg was made with, in the order it was made with them (its spans and the road it is on are
            -- indexes into them), each as the copied plan has it: not the copy's list, which leaves out roads already passed.
            local chosen = nil
            if l.vias then
                chosen = {}
                for i, v in ipairs(l.vias) do
                    chosen[i] = v
                    for _, w in ipairs(p.plan.vias or {}) do
                        if w.stop == v.stop and w.key.street == v.key.street and w.key.x == v.key.x and w.key.y == v.key.y then chosen[i] = w break end
                    end
                end
            end
            -- Its label stays its own as well: a leg made without a chosen road still goes without it (GPT's review: the copy's
            -- input, with the road back, cleared it).
            l.stop, l.vias, l.missing = n.stop, chosen, l.madeMissing or n.missing
            if l.input then l.input.stop, l.input.choices = n.stop, chosen end
        end
        log:event("route.preview.applied", { length = Num.round(Route.length or 0), revision = Route.version, kept = "the legs on screen" })
        if Route.onChange then Route.onChange("preview applied") end
        -- Reached or driven while the preview was worked out: the legs on screen were for the way before.
        if progressed then Route.calculate("progress while previewing", nil) end
        return true
    end
    Route.legs = p.legs
    Route.originX, Route.originY = p.originX or Route.originX, p.originY or Route.originY
    Route.legSerial = (Route.legSerial or 0) + 1
    for _, l in ipairs(Route.legs) do l.waiting, l.pending = nil, nil end
    Route.length = p.length
    log:event("route.preview.applied", { length = Num.round(p.length), revision = Route.version, progressed = progressed or nil })
    if Route.onChange then Route.onChange("preview applied") end
    -- Reached or driven while the preview was worked out: its legs were for the way before.
    if progressed then Route.calculate("progress while previewing", nil) end
    return true
end

function Route.cancelPreview() Route.previewing = nil end

-- Works out again only the leg to one stop, or every leg from it on.
function Route.recalculate(stop, onward)
    if not Route.exists() then return false end
    local only, from = {}, false
    for _, s in ipairs(Route.plan.stops) do
        if s.id == stop.id then from = true only[s.id] = true
        elseif onward and from then only[s.id] = true end
    end
    if not from then return false end
    Route.calculate(onward and "from here on" or "this leg", { only = only })
    return true
end

-- Works out again only the way in to a stop (PRD 8, "Approach only"): the last part of its
-- leg, from where the roads chosen for the leg end. What is kept, as it was: everything of
-- the leg up to there (the way to the chosen roads and the roads themselves), the stops
-- after it and their legs. It is the best way in within what is kept, which is not the best
-- whole leg. A leg with no road chosen has nothing to keep up to: its whole leg is worked
-- out again, which is said (`whole`).
-- Returns false when there is nothing to work out, else true and { whole, street } where
-- `street` is the street the kept part ends on, for saying where the new way in begins.
-- The first point of a leg that is `at` along it or past it, and how far along that is.
local function pointAt(leg, at)
    local sum = 0
    local n = #leg.pts / 2
    for i = 1, n do
        if i > 1 then sum = sum + Geom.dist(leg.pts[i * 2 - 3], leg.pts[i * 2 - 2], leg.pts[i * 2 - 1], leg.pts[i * 2]) end
        if sum >= at - 0.01 then return i, sum end
    end
    return nil
end

local function joinOf(leg)
    if not leg or leg.direct or leg.pending or leg.waiting or not leg.viaSpans or #leg.viaSpans == 0 then return nil end
    -- The point of the leg where the last chosen road ends.
    return pointAt(leg, leg.viaSpans[#leg.viaSpans][2])
end

-- The leg with its way in from the end of the last chosen road worked out again: a job in
-- steps like legJob, whose result is { leg }.
-- Worked out whole, said as such (`out.failed`, Route.onApproach and Route.onEntry).
Route.WHOLE_FOR_RULES = "the part kept was not worked out under the turn rules"
local function wholeJob(input, opts, why)
    local step, wholeOut = legJob(input, opts)
    local out = {}
    return function()
        if not step() then return false end
        out.leg, out.failed = wholeOut.leg, why
        return true
    end, out
end

rawApproachJob = function(input, opts, old, j, joinLength)
    if not keepable(old, opts) then return wholeJob(input, opts, Route.WHOLE_FOR_RULES) end
    local out = {}
    local jx, jy = old.pts[j * 2 - 1], old.pts[j * 2]
    -- The way the leg was going at the join: the new way in leaves it in that direction, never
    -- turning round in the middle of the road (both reviews found a reversal there).
    local heading = nil
    if j > 1 then
        local hx, hy = jx - old.pts[j * 2 - 3], jy - old.pts[j * 2 - 2]
        if hx ~= 0 or hy ~= 0 then heading = { hx, hy } end
    end
    local incoming = old.viaArrivals and old.viaArrivals[#old.viaArrivals]
    local step, result = Roads.routeJob(jx, jy, input.tx, input.ty, searchOptions(opts, incoming, true), {}, {}, {}, heading)
    local whole, wholeOut = nil, nil
    return function()
        if whole then
            if not whole() then return false end
            out.leg, out.failed = wholeOut.leg, "no way in from the road kept"
            return true
        end
        if not step() then return false end
        local found = result.route
        if not found then
            -- No way in from there under the rules as they are. The leg is not left with
            -- the way it had (that may be through what is now never to be driven): its whole
            -- leg is worked out again, which says what is wrong with it, and that is said.
            whole, wholeOut = legJob(input, opts)
            return false
        end
        local leg = {}
        Tables.assign(leg, old)
        local pts, length = {}, 0
        for i = 1, j * 2 do pts[i] = old.pts[i] end
        for i = 2, j do length = length + Geom.dist(pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2]) end
        local first = found.pts
        local skip = (Geom.dist(first[1], first[2], jx, jy) < 0.01) and 1 or 0
        local shift = #pts / 2 - skip
        local last = #pts / 2
        for i = skip + 1, #first / 2 do
            local x, y = first[i * 2 - 1], first[i * 2]
            if #pts >= 2 then length = length + Geom.dist(pts[#pts - 1], pts[#pts], x, y) end
            pts[#pts + 1], pts[#pts + 2] = x, y
        end
        local roads = {}
        for _, r in ipairs(old.roads) do
            if r.from < j then roads[#roads + 1] = { street = r.street, from = r.from, to = math.min(r.to, j) } end
        end
        for _, r in ipairs(found.roads) do
            local from, to = math.max(r.from + shift, last), r.to + shift
            local prev = roads[#roads]
            if prev and prev.street == r.street then prev.to = math.max(prev.to, to)
            else roads[#roads + 1] = { street = r.street, from = from, to = to } end
        end
        local edges = {}
        for id, first in pairs(old.firstDriven or {}) do if first <= joinLength + 0.01 then edges[id] = true end end
        for id in pairs(found.edges) do edges[id] = true end
        leg.pts, leg.roads, leg.edges, leg.length, leg.endGap = pts, roads, edges, length, found.endGap
        leg.uturn = (old.uturn or found.uturn) or nil
        if opts.turnActive then leg.arrival = found.arrival end
        -- What was worked out for the whole of it is no longer one cost; the parts kept are
        -- not repriced here.
        leg.cost, leg.cum, leg.boxes, leg.groups, leg.at, leg.index, leg.onVia = nil, nil, nil, nil, nil, nil, nil
        leg.undoTo, leg.prev, leg.redoTo, leg.next = nil, nil, nil, nil
        -- What the map worked out from the old points (its stretches, known or not, and the box around them) is not this
        -- leg's: kept, the map drew the old way, or left the new one out as off the panel.
        leg.runs, leg.runsAll, leg.runsAt, leg.runsDone, leg.mapBox = nil, nil, nil, nil, nil
        -- The stretches driven: those up to the join as they were, then the new ones.
        if old.driven and found.driven then
            local driven = {}
            for i = 1, #old.driven, 2 do
                if old.driven[i + 1] <= joinLength + 0.01 then driven[#driven + 1], driven[#driven + 2] = old.driven[i], old.driven[i + 1] end
            end
            for i = 1, #found.driven, 2 do driven[#driven + 1], driven[#driven + 2] = found.driven[i], joinLength + found.driven[i + 1] end
            leg.driven = driven
        else leg.driven = nil end
        -- The chosen roads it keeps are those the old leg was made with (its spans are theirs), as the plan has them now.
        leg.sig, leg.baseSig, leg.stop, leg.vias = input.sig, input.baseSig, input.stop, rebind(old.vias)
        leg.madeMissing = old.madeMissing or input.missing
        -- Made from the old leg with a part kept as it was: not from these inputs alone, so none are said.
        leg.input, leg.incoming = nil, input.incoming
        out.leg = leg
        return true
    end, out
end

-- The leg with only its way to one chosen road worked out again (PRD 8, "Approach only" for
-- a road entry): a job in steps, whose result is { leg }. `span` says what is kept (see
-- Route.recalculateRoadApproach): the leg before the way (up to point `jA`, `A` along it, when
-- an earlier road ends there), the road from its entry (point `jB`, `B` along) to its end
-- (point `jE`), and all that follows, which are copied as they are. The way is searched from
-- the start of the leg, or from where the earlier road ends going on the way it was going,
-- to the road driven in the one direction it was, so it arrives going that way. The road is
-- driven in the search only to make it arrive so; what is left of that search is dropped.
rawEntryJob = function(input, opts, old, span)
    if not keepable(old, opts) then return wholeJob(input, opts, Route.WHOLE_FOR_RULES) end
    local out = {}
    local sx, sy = input.x, input.y
    if span.jA then sx, sy = old.pts[span.jA * 2 - 1], old.pts[span.jA * 2] end
    local ex, ey = old.pts[span.jE * 2 - 1], old.pts[span.jE * 2]
    local intervals = {}
    if span.from then intervals[1] = { span.from, span.to } end
    local incoming = input.incoming
    if span.jA then incoming = old.viaArrivals and old.viaArrivals[span.k - 1] end
    local step, result = Roads.routeJob(sx, sy, ex, ey, searchOptions(opts, incoming, span.jA ~= nil), { span.via }, { span.dir }, intervals, span.heading)
    local whole, wholeOut = nil, nil
    return function()
        if whole then
            if not whole() then return false end
            out.leg, out.failed = wholeOut.leg, "no way to the road from where the part before it ends"
            return true
        end
        if not step() then return false end
        local found = result.route
        if not found or not found.viaSpans[1] or not found.driven then
            -- No way there under the rules as they are: the whole leg is worked out again, which
            -- says what is wrong, and that is said.
            whole, wholeOut = legJob(input, opts)
            return false
        end
        local entry = found.viaSpans[1][1]
        local pts = {}
        local before = span.jA or 0
        for i = 1, before * 2 do pts[i] = old.pts[i] end
        -- The way, up to the point where the road is entered; that point is the road's own.
        local skip = (before > 0 and Geom.dist(found.pts[1], found.pts[2], old.pts[span.jA * 2 - 1], old.pts[span.jA * 2]) < 0.01) and 1 or 0
        local cut, sum = #found.pts / 2, 0
        for i = 1, #found.pts / 2 do
            if i > 1 then sum = sum + Geom.dist(found.pts[i * 2 - 3], found.pts[i * 2 - 2], found.pts[i * 2 - 1], found.pts[i * 2]) end
            if sum >= entry - 0.01 then cut = i break end
        end
        for i = skip + 1, cut - 1 do pts[#pts + 1], pts[#pts + 2] = found.pts[i * 2 - 1], found.pts[i * 2] end
        local ox, oy = old.pts[span.jB * 2 - 1], old.pts[span.jB * 2]
        if #pts / 2 > before and Geom.dist(pts[#pts - 1], pts[#pts], ox, oy) < 0.01 then pts[#pts], pts[#pts - 1] = nil, nil end
        -- Where the road is entered in the new leg: its first point is the old one's.
        local nE = #pts / 2 + 1
        local shift = nE - span.jB
        for i = span.jB * 2 - 1, #old.pts do pts[#pts + 1] = old.pts[i] end
        local length, entered = 0, 0
        for i = 2, #pts / 2 do
            length = length + Geom.dist(pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2])
            if i == nE then entered = length end
        end
        local delta = entered - span.B
        local roads = {}
        local function add(street, from, to)
            local prev = roads[#roads]
            if prev and prev.street == street and from <= prev.to then prev.to = math.max(prev.to, to)
            else roads[#roads + 1] = { street = street, from = from, to = to } end
        end
        for _, r in ipairs(old.roads) do
            if r.from < before then add(r.street, r.from, math.min(r.to, before)) end
        end
        for _, r in ipairs(found.roads) do
            local from, to = before + r.from - skip, math.min(before + r.to - skip, nE)
            if from < nE and to > from then add(r.street, math.max(from, 1), to) end
        end
        for _, r in ipairs(old.roads) do
            if r.to > span.jB then add(r.street, math.max(r.from, span.jB) + shift, r.to + shift) end
        end
        local driven, first, edges = {}, {}, {}
        local function drove(id, at)
            driven[#driven + 1], driven[#driven + 2] = id, at
            if not first[id] then first[id] = at end
            edges[id] = true
        end
        for i = 1, #old.driven, 2 do if old.driven[i + 1] <= span.A + 0.01 then drove(old.driven[i], old.driven[i + 1]) end end
        for i = 1, #found.driven, 2 do if found.driven[i + 1] <= entry + 0.01 then drove(found.driven[i], span.A + found.driven[i + 1]) end end
        for i = 1, #old.driven, 2 do if old.driven[i + 1] > span.B + 0.01 then drove(old.driven[i], old.driven[i + 1] + delta) end end
        local spans = {}
        for i, v in ipairs(old.viaSpans) do spans[i] = i < span.k and v or { v[1] + delta, v[2] + delta } end
        local leg = {}
        Tables.assign(leg, old)
        leg.pts, leg.roads, leg.edges, leg.firstDriven, leg.driven, leg.viaSpans, leg.length = pts, roads, edges, first, driven, spans, length
        leg.uturn = (old.uturn or found.uturn) or nil
        if span.k == 1 then leg.startGap = found.startGap end
        -- Only the parts that are kept are as they were, so what was worked out for the whole of
        -- it is no longer one cost.
        leg.cost, leg.cum, leg.boxes, leg.groups, leg.at, leg.index, leg.onVia = nil, nil, nil, nil, nil, nil, nil
        leg.undoTo, leg.prev, leg.redoTo, leg.next = nil, nil, nil, nil
        -- What the map worked out from the old points (its stretches, known or not, and the box around them) is not this
        -- leg's: kept, the map drew the old way, or left the new one out as off the panel.
        leg.runs, leg.runsAll, leg.runsAt, leg.runsDone, leg.mapBox = nil, nil, nil, nil, nil
        -- The chosen roads it keeps are those the old leg was made with (its spans are theirs), as the plan has them now.
        leg.sig, leg.baseSig, leg.stop, leg.vias = input.sig, input.baseSig, input.stop, rebind(old.vias)
        leg.madeMissing = old.madeMissing or input.missing
        -- Made from the old leg with a part kept as it was: not from these inputs alone, so none are said.
        leg.input, leg.incoming = nil, input.incoming
        out.leg = leg
        return true
    end, out
end

function Route.recalculateApproach(stop)
    if not Route.exists() or stop.done then return false end
    local leg = nil
    for _, l in ipairs(Route.legs) do if l.stop and l.stop.id == stop.id then leg = l end end
    if not leg then return false end
    local j, joinLength = joinOf(leg)
    local info = { whole = j == nil }
    -- The rules as they are, read once (a lost road is logged once, the sightings read once).
    local opts, bad = options()
    if not opts then
        log:event("approach.not.recalculated", { stop = stop.name, why = bad })
        return false
    end
    -- A leg not worked out under the turn rules as they are now keeps nothing: the whole leg, said so (`rules`).
    if j and not keepable(leg, opts) then j, info.whole, info.rules = nil, true, true end
    -- A road kept for this leg that is now never to be driven is not kept: the player's own
    -- rule comes before keeping what was worked out.
    if j then
        for id, first in pairs(leg.firstDriven or {}) do
            if first <= joinLength + 0.01 and not Roads.allowed(Roads.edges[id], opts) then j, info.whole, info.blocked = nil, true, true break end
        end
    end
    if not j then
        -- No road chosen to keep up to: the whole leg is the approach.
        Route.calculate("approach only (whole leg)", { only = { [stop.id] = true } })
        return true, info
    end
    local road = nil
    for _, r in ipairs(leg.roads) do if not road and r.from <= j and j <= r.to then road = r.street.name end end
    info.street = road
    Route.calculate("approach only", { approach = { [stop.id] = { j = j, length = joinLength } } })
    return true, info
end

-- The stops still to be reached, each with how far, and how long: the two meanings of the
-- time (PRD 8, 12) and, apart from both, the planned stays at the stops before it. `remaining`
-- is what is left of the first leg while it is being followed; `speed` the steady speed or nil.
function Route.etas(remaining, speed)
    local out, distance, timed, turns, stay = {}, 0, 0, 0, 0
    for i, leg in ipairs(Route.legs) do
        local d = leg.length + leg.startGap + leg.endGap
        if i == 1 and remaining then d = remaining end
        distance = distance + d
        timed = timed + Route.timeOf(leg, d)
        turns = turns + #(leg.roads or {})
        local expected, steady = Route.estimates(distance, turns, speed, timed)
        out[#out + 1] = { stop = leg.stop, distance = distance, expected = expected, steady = steady, stay = stay, working = leg.pending or leg.waiting or nil }
        stay = stay + (leg.stop.dwell or 0) * 60
    end
    return out
end

-- The whole route's distance as the time takes it (Route.timeOf), with `remaining` for what
-- is left of the first leg while it is being followed.
function Route.timeTotal(remaining)
    local sum = 0
    for i, leg in ipairs(Route.legs) do
        local d = leg.length + leg.startGap + leg.endGap
        if i == 1 and remaining then d = remaining end
        sum = sum + Route.timeOf(leg, d)
    end
    return sum
end

-- A road to be used, put on whichever leg it costs least to add it to (PRD 8, "Best
-- remaining route via this road"). Every stop still to be reached is tried: the leg to it is
-- worked out as it is and with the road on it, and the cheapest addition (by the objective
-- in force) wins, the first of equals. The stop order is kept unless `how.reorder`, which
-- first looks for a shorter order by straight lines (the heuristic of Shorter order, not
-- proven best) and tries the stops in it. Then the whole change is previewed like any
-- other, so the player sees before and after. `how` = { heading, part, reorder }.
-- done(preview, why) as for previewOrder; a preview has `tried` (legs worked out twice),
-- `stop` (the one the road went to) and `reordered`.
function Route.previewBestVia(edge, how, done)
    if not Route.exists() then return false, "no route" end
    local version = Route.version
    Route.previewSerial = Route.previewSerial + 1
    local serial = Route.previewSerial
    local px, py = Route.env.position()
    local plan = Route.plan
    local list = {}
    for k, s in ipairs(plan.stops) do list[k] = s end
    local ostep, oout = nil, nil
    if how.reorder then ostep, oout = Route.orderJob(list, { x = px, y = py }) end
    local key = Roads.keyOf(edge)
    -- Priced under the rules as Apply leaves them: using this stretch takes any avoid or
    -- prefer on it away (Route.chooseRoad), so a stretch now never to be driven is not barred
    -- from the candidates (GPT's review).
    local function notThis(list2)
        local out2 = {}
        for _, k in ipairs(list2 or {}) do
            if not (k.street == key.street and Geom.dist(k.x, k.y, key.x, key.y) < 3) then out2[#out2 + 1] = k end
        end
        return out2
    end
    local real = Route.plan
    local rules = {}
    Tables.assign(rules, real)
    rules.avoid, rules.prefer = notThis(real.avoid), notThis(real.prefer)
    Route.plan = rules
    local okOpts, opts, bad = pcall(options)
    Route.plan = real
    if not okOpts then error(opts, 0) end
    if not opts then
        log:event("best.via.not.worked.out", { why = bad })
        return false, bad
    end
    -- With turn rules each leg starts with the way the one before arrives (the first with the vehicle's heading).
    local start = opts.turnActive and startHeading() or nil
    local stage, pending, i, step, out, found = "order", nil, 1, nil, nil, {}
    local candidates, chain = {}, nil
    local result = { tried = 0 }

    -- The legs the stops have, in the order tried, each from where the one before ends.
    local function prepare()
        local order = {}
        if oout and oout.order then
            for _, s in ipairs(list) do if s.done then order[#order + 1] = s end end
            for _, s in ipairs(oout.order) do order[#order + 1] = s end
            result.reordered = true
        else order = list end
        pending = {}
        for _, s in ipairs(order) do if not s.done then pending[#pending + 1] = s end end
        chain = {}
        local x, y = px, py
        local saved = Route.plan
        -- Applying puts the road on one stop and takes it off any other: each candidate is
        -- priced as that same edit, with the road taken out of every stop's choices for the
        -- base and given only to the candidate for the leg with it (both reviews found the
        -- road counted twice where it was already chosen).
        local others = {}
        for _, v in ipairs(plan.vias) do
            local same = v.key and v.key.street == key.street and Geom.dist(v.key.x, v.key.y, key.x, key.y) < 3
            if not same then others[#others + 1] = v end
        end
        for _, s in ipairs(pending) do
            Route.plan = { vias = others }
            local okb, base = pcall(inputs, x, y, s, opts)
            local vias = {}
            for _, v in ipairs(others) do vias[#vias + 1] = v end
            vias[#vias + 1] = { key = key, stop = s.id, heading = how.heading, part = how.part }
            Route.plan = { vias = vias }
            local ok, with = pcall(inputs, x, y, s, opts)
            Route.plan = saved
            if not okb then error(base, 0) end
            if not ok then error(with, 0) end
            chain[#chain + 1] = { stop = s, base = base, with = with }
            x, y = base.tx, base.ty
        end
        result.order = order
    end

    -- A leg's cost to compare: a straight line because the stop is close is priced by its length; another straight
    -- line has none.
    local function costOf(leg) return leg.cost or (leg.direct and leg.why == "close" and leg.length) or nil end
    local function consider(item, extra)
        if not result.best or extra < result.best.extra - 1e-9 then result.best = { stop = item.stop, extra = extra } end
    end
    -- Stages: "order"; "base", each leg as it is, in order, so that each knows the heading it starts with; "with", each
    -- leg with the road, and, under turn rules, the legs after it again while the way they start differs.
    local function work()
        if stage == "order" then
            if ostep and not ostep() then return false end
            prepare()
            stage, i = "base", 1
            return false
        end
        local item = chain[i]
        if stage == "base" then
            if not item then stage, i = "with", 1 return false end
            if not step then
                if opts.turnActive then arriving(item.base, i == 1 and start or (i > 1 and chain[i - 1].baseArrival) or nil) end
                -- A leg as it is already worked out for the same start, heading and rules is not worked out twice.
                if not how.reorder then
                    for _, l in ipairs(Route.legs) do
                        if l.stop and l.stop.id == item.stop.id and not l.pending and not l.waiting and l.sig == item.base.sig and l.cost then
                            item.baseCost, item.baseArrival = l.cost, l.arrival
                            i = i + 1
                            return false
                        end
                    end
                end
                step, out = legJob(item.base, opts)
            end
            if step() then
                item.baseCost, item.baseArrival = costOf(out.leg), out.leg.arrival
                i, step = i + 1, nil
            end
            return false
        end
        if not item then return true end
        if not item.phase then
            if opts.turnActive then arriving(item.with, i == 1 and start or (i > 1 and chain[i - 1].baseArrival) or nil) end
            item.phase = "with"
            step, out = legJob(item.with, opts)
            return false
        end
        -- Under turn rules, the legs after it worked out again from the way the one before now arrives, one after another
        -- while that way differs from the way it arrives without the road: what they cost then is part of putting the road
        -- here (`item.at` is the leg being worked out again, `item.extra` the sum so far).
        local function onward(arrival, baseArrival)
            local nextItem = chain[item.at + 1]
            if not (opts.turnActive and nextItem and incomingKey(arrival) ~= incomingKey(baseArrival)) then
                consider(item, item.extra)
                i, step = i + 1, nil
                return false
            end
            item.at = item.at + 1
            local again = {}
            Tables.assign(again, nextItem.base)
            arriving(again, arrival)
            item.phase = "next"
            step, out = legJob(again, opts)
            return false
        end
        if item.phase == "with" then
            if not step() then return false end
            result.tried = result.tried + 1
            -- A leg with no way along roads has no cost to compare: not a place for the road.
            local cost = (not out.leg.direct) and out.leg.cost or nil
            if item.baseCost and cost then
                item.extra, item.at = cost - item.baseCost, i
                return onward(out.leg.arrival, item.baseArrival)
            end
            i, step = i + 1, nil
            return false
        end
        if not step() then return false end
        local later = chain[item.at]
        local now, was = costOf(out.leg), later.baseCost
        -- A later leg the road leaves without a way (or gives one it did not have) cannot be compared: not a place for it.
        if (now == nil) ~= (was == nil) then
            i, step = i + 1, nil
            return false
        end
        item.extra = item.extra + (now or 0) - (was or 0)
        return onward(out.leg.arrival, later.baseArrival)
    end

    local function finished()
        if Route.version ~= version then done(nil, "changed") return end
        if serial ~= Route.previewSerial then
            log:event("best.via.dropped", { why = "a newer preview was asked for" })
            done(nil, "superseded")
            return
        end
        log:event("best.leg.for.a.road.worked.out", { road = key, tried = result.tried, stop = result.best and result.best.stop.name, extra = result.best and Num.round(result.best.extra),
            reordered = result.reordered or nil })
        if not result.best then done(nil, "nowhere") return end
        local best = result.best.stop
        local order = result.reordered and result.order or nil
        local ok, why = Route.preview(function()
            if order then
                local stops = {}
                for _, s in ipairs(Route.plan.stops) do if s.done then stops[#stops + 1] = s end end
                local byId = {}
                for _, s in ipairs(Route.plan.stops) do byId[s.id] = s end
                for _, s in ipairs(order) do if not s.done then stops[#stops + 1] = byId[s.id] end end
                Route.plan.stops = stops
            end
            return Route.chooseRoad(edge, "use", how.heading, how.part, best)
        end, function(p, problem)
            if p then p.tried, p.stop, p.reordered = result.tried, best, result.reordered or false end
            done(p, problem)
        end, serial, nil)
        if not ok then done(nil, why) end
    end
    local function failed() done(nil, "failed") end
    if Route.env.background then Route.env.background(work, finished, failed, "routePreview")
    else
        while not work() do end
        finished()
    end
    return true
end

-- Each trip gets its own mark, so progress and timings are never carried to another.
function Route.newTrip() return Random.uid() end

local function ensure()
    if not Route.plan then
        Route.plan = { stops = {}, vias = {}, avoid = {}, prefer = {}, areas = {}, objective = Route.objective or "fast", avoidHighways = Route.avoidHighways or false, nextId = 1, active = false, trip = Route.newTrip(), floorsKnown = true }
        -- The turn rules the player last chose, when there are any (none is no field: a plan from before them is the same).
        local turns, active = Roads.checkTurns(Route.turns)
        if not turns then log:event("turn.rules.not.carried.to.a.new.plan", { why = active, turns = Route.turns })
        elseif active then Route.plan.turns = turns end
    end
    return Route.plan
end

local function newStop(target)
    local plan = ensure()
    -- A target that does not know its floor (a listed place) gives a stop without one.
    local stop = { id = plan.nextId, name = target.name, x = target.x, y = target.y, z = target.z, box = target.box, building = target.building }
    plan.nextId = plan.nextId + 1
    return stop
end

-- target = { name, x, y, z, box = {x,y,x2,y2} or nil, building = id or nil }
function Route.goTo(target)
    remember()
    Route.keepDraft(Route.plan, "replaced")
    Route.plan = nil
    local stop = newStop(target)
    Route.plan.stops[1] = stop
    Route.plan.active = true
    changed("go to")
    return stop
end

-- Many stops at once, in order, as one change that one undo takes back: a new plan, or
-- added at the end of this one. A new plan is not started; it is only planned.
local MOST_STOPS = 100
function Route.addMany(targets, replace)
    if #targets == 0 then return 0 end
    remember()
    if replace then Route.keepDraft(Route.plan, "replaced") Route.plan = nil end
    local plan = ensure()
    if replace then plan.active = false end
    local n = 0
    -- Added before the way back, which stays last; it does not count against the most stops.
    local at = #plan.stops + 1
    if plan.stops[#plan.stops] and plan.stops[#plan.stops].back then at = #plan.stops end
    local room = MOST_STOPS - #plan.stops + (at <= #plan.stops and 1 or 0)
    for i = 1, math.min(#targets, room) do
        table.insert(plan.stops, at, newStop(targets[i]))
        at, n = at + 1, n + 1
    end
    changed(replace and "new from many" or "added many")
    return n
end

-- where = "next", "last" or "best" (cheapest place in the order). A route holds at most
-- MOST_STOPS stops besides the way back.
function Route.addStop(target, where)
    local count = 0
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do if not s.back then count = count + 1 end end
    if count >= MOST_STOPS then
        log:event("stop.not.added", { why = "the route is full", stops = count, name = target and target.name })
        return false, "full"
    end
    remember()
    local stop = newStop(target)
    local stops = Route.plan.stops
    local first = #stops + 1
    for i = #stops, 1, -1 do if not stops[i].done then first = i end end
    local at = #stops + 1
    -- The way back stays last.
    if stops[#stops] and stops[#stops].back then at = #stops end
    local last = at
    if where == "next" then at = math.min(first, last)
    elseif where == "best" then
        local bestCost, px, py = nil, Route.env.position()
        for i = math.min(first, last), last do
            local a, b = stops[i - 1], stops[i]
            local ax, ay = px, py
            if a and not a.done then ax, ay = a.x, a.y end
            local cost = Geom.dist(ax, ay, stop.x, stop.y)
            if b then cost = cost + Geom.dist(stop.x, stop.y, b.x, b.y) - Geom.dist(ax, ay, b.x, b.y) end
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
    -- "After this stop" means nothing once it is gone.
    for _, s in ipairs(Route.plan.stops) do
        if s.after == stop.id then
            s.after = nil
            log:event("order.rule.ended", { stop = s.name, after = stop.name, why = "that stop was removed" })
        end
    end
    changed("remove stop")
    return true
end

-- A move that would put a stop before one it has to come after, or move a stop that is
-- locked, is refused and the reason given.
function Route.moveStop(stop, to)
    local i = Route.indexOf(stop)
    if not i or i == to then return false end
    if stop.locked then return false, "locked" end
    local stops = Route.plan.stops
    local trial = {}
    for k, s in ipairs(stops) do trial[k] = s end
    if not Tables.move(trial, i, to) then return false end
    for k, s in ipairs(trial) do if s.locked and stops[k] ~= s then return false, "locked" end end
    if Route.orderProblem(trial) then return false, "after" end
    remember()
    Route.plan.stops = trial
    changed("move stop")
    return true
end

-- Rules for one stop: locked = keeps its place when the order is changed for it,
-- optional = may be skipped, after = the id of a stop it has to come after.
function Route.setRule(stop, rule, value)
    local i = Route.indexOf(stop)
    if not i then return false end
    if rule == "after" and value ~= nil then
        local other = nil
        for _, s in ipairs(Route.plan.stops) do if s.id == value then other = s end end
        if not other or other.id == stop.id then return false, "no such stop" end
        -- Nothing comes after the way back, and two stops cannot each come after the other
        -- (directly or through others): no order could keep such rules.
        if not Order.allowed(Route.plan.stops, stop.id, value) then return false, "after" end
        -- A rule the order already breaks is not taken; the player moves one first.
        local trial = {}
        for k, s in ipairs(Route.plan.stops) do trial[k] = s end
        local was = stop.after
        stop.after = value
        local bad = Route.orderProblem(trial)
        stop.after = was
        if bad then return false, "after" end
    end
    remember()
    local s = Route.plan.stops[i]
    if rule == "locked" then s.locked = value and true or nil
    elseif rule == "optional" then s.optional = value and true or nil
    elseif rule == "after" then s.after = value
    elseif rule == "z" then s.z = value
    elseif rule == "approach" then s.approach = value
    elseif rule == "dwell" then s.dwell = value
    else forgetLast() return false end
    changed("stop " .. rule)
    return true
end

-- Optional stops not yet reached, passed over at once.
function Route.skipOptional()
    local n = 0
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do if s.optional and not s.done then n = n + 1 end end
    if n == 0 then return 0 end
    remember()
    for _, s in ipairs(Route.plan.stops) do if s.optional and not s.done then s.done, s.skipped = true, true end end
    changed("optional skipped")
    return n
end

-- A last stop back where the trip is planned from, kept last.
function Route.setReturn(on)
    local plan = Route.plan
    if not plan then return false end
    local at = nil
    for i, s in ipairs(plan.stops) do if s.back then at = i end end
    if on and at then return false end
    if not on and not at then return false end
    remember()
    if on then
        local x, y = Route.env.position()
        local stop = newStop({ name = Route.backName or "Back", x = x, y = y })
        stop.back, stop.locked = true, true
        plan.stops[#plan.stops + 1] = stop
    else
        table.remove(plan.stops, at)
    end
    changed(on and "return on" or "return off")
    return true
end

-- `skipped` tells a stop passed over from one that was reached.
function Route.setDone(stop, done, skipped)
    local i = Route.indexOf(stop)
    if not i then return false end
    if not done then
        -- Visiting a stop again must not leave one that comes after it before it.
        local was, wasSkipped = stop.done, stop.skipped
        Route.plan.stops[i].done, Route.plan.stops[i].skipped = nil, nil
        local bad = Route.orderProblem(Route.plan.stops)
        Route.plan.stops[i].done, Route.plan.stops[i].skipped = was, wasSkipped
        if bad then return false, "after" end
    end
    remember()
    Route.plan.stops[i].byHand = (done and not skipped) and true or nil
    Route.plan.stops[i].done = done or nil
    Route.plan.stops[i].skipped = done and skipped or nil
    if not done then
        for _, v in ipairs(Route.plan.vias) do if v.stop == stop.id then v.passed = nil end end
        Route.plan.stops[i].withoutRoad = nil
    end
    changed(done and (skipped and "stop skipped" or "stop done") or "stop reopened")
    return true
end

-- The stops not yet reached in the other order; locked ones stay where they are.
function Route.reverse()
    local stops = Route.plan.stops
    local slots, free = {}, {}
    for i, s in ipairs(stops) do if not s.done and not s.locked then slots[#slots + 1] = i free[#free + 1] = s end end
    local out = {}
    for i, s in ipairs(stops) do out[i] = s end
    for k, i in ipairs(slots) do out[i] = free[#free + 1 - k] end
    if Route.orderProblem(out) then return false, "after" end
    remember()
    Route.plan.stops = out
    changed("reverse")
    return true
end

-- Nearest-neighbour order improved by 2-opt, on straight-line distances. Good
-- enough to untangle a list; not claimed to be optimal.
--
-- A job in steps (each a bounded number of distance comparisons, so 100 stops never hold
-- up a frame), working on the list it is given and never on Route.plan itself. The
-- result `out` gets { order, before, after } when a shorter order was found, or `why`:
-- "same" (none shorter), "after" (no order keeps the rules), "few" (too few to order).
Route.ORDER_PAIRS = 200 -- pair comparisons in one step of the 2-opt passes
function Route.orderJob(stops, here)
    local out = {}
    local done, rest = {}, {}
    for _, s in ipairs(stops) do if s.done then done[#done + 1] = s else rest[#rest + 1] = s end end
    -- The one hot distance left inline: tests/map/scale.lua counts this setup's instructions, and Geom.hypot's call adds 11% to it
    -- (busiest step at 400 stops 20474 against 18474), which breaks its 1.35 bound. It is Geom.hypot's body, listed in verify's ssot-source.
    local sqrt, memo = math.sqrt, {}
    local function between(a, b)
        local row = memo[a]
        if not row then row = {} memo[a] = row end
        local d = row[b]
        if not d then
            local dx, dy = a.x - b.x, a.y - b.y
            d = sqrt(dx * dx + dy * dy)
            row[b] = d
        end
        return d
    end
    local function total(list)
        local at, sum = here, 0
        for _, s in ipairs(list) do
            sum = sum + between(at, s)
            at = s
        end
        return sum
    end
    local function withDone(list)
        local whole = {}
        for _, s in ipairs(done) do whole[#whole + 1] = s end
        for _, s in ipairs(list) do whole[#whole + 1] = s end
        return whole
    end
    local function valid(list) return Route.orderProblem(list) == nil end
    local ids = {}
    for _, s in ipairs(stops) do ids[s.id] = true end
    -- Locked stops keep their places; the others are put in the slots between them.
    local fixed, pool = {}, {}
    for i, s in ipairs(rest) do if s.locked then fixed[i] = s else pool[#pool + 1] = s end end
    if #rest < 3 or #pool < 2 then out.why = "few" return function() return true end, out end
    local before = total(rest)
    local order, at, placed, slot = {}, here, {}, 1
    local scanK, scanBest, scanD = 1, nil, nil
    for _, s in ipairs(done) do placed[s.id] = true end
    local n, locksBefore, rules = #rest, nil, false
    local pass, i, j, improved = 1, 1, 2, false
    local phase = "near"
    local function swap(lo, hi)
        while lo < hi do
            order[lo], order[hi] = order[hi], order[lo]
            lo, hi = lo + 1, hi - 1
        end
    end
    local step = function()
        if phase == "near" then
            -- The nearest stop whose stop to come after is already in the order. A step
            -- looks at a bounded number of stops, carrying on next step where it stopped.
            local budget = Route.ORDER_PAIRS
            while slot <= n and budget > 0 do
                if fixed[slot] then
                    order[slot] = fixed[slot]
                else
                    while scanK <= #pool and budget > 0 do
                        local s = pool[scanK]
                        local ready = not s.after or placed[s.after] or not ids[s.after]
                        local d = between(at, s)
                        if ready and (not scanD or d < scanD) then scanBest, scanD = scanK, d end
                        scanK, budget = scanK + 1, budget - 1
                    end
                    if scanK <= #pool then return false end
                    if not scanBest then out.why = "after" return true end
                    order[slot] = table.remove(pool, scanBest)
                    scanK, scanBest, scanD = 1, nil, nil
                end
                at = order[slot]
                placed[at.id] = true
                slot = slot + 1
            end
            if slot <= n then return false end
            -- Locked stops never move, so how many lie before each slot is fixed: a
            -- stretch holds one when the counts at its ends differ. Order rules are
            -- checked only if there are any.
            locksBefore = { [0] = 0 }
            for k = 1, n do
                locksBefore[k] = locksBefore[k - 1] + (order[k].locked and 1 or 0)
                if order[k].after then rules = true end
            end
            phase = "turn"
            return false
        end
        if phase == "turn" then
            -- Turning a stretch round only changes the two joins at its ends.
            local budget = Route.ORDER_PAIRS
            while budget > 0 do
                if j > n then
                    i = i + 1
                    j = i + 1
                    if i > n - 1 then
                        if not improved or pass >= 12 then phase = "end" return false end
                        pass, i, j, improved = pass + 1, 1, 2, false
                    end
                else
                    budget = budget - 1
                    local a, b, c, d = order[i - 1] or here, order[i], order[j], order[j + 1]
                    local gain = between(a, b) - between(a, c)
                    if d then gain = gain + between(c, d) - between(b, d) end
                    if gain > 0.5 and locksBefore[j] - locksBefore[i - 1] == 0 then
                        swap(i, j)
                        -- A turn that breaks an order the player set is turned back.
                        if rules and not valid(withDone(order)) then swap(i, j)
                        else improved = true end
                        -- A check of the rules walks the whole list: it counts as many.
                        if rules then budget = budget - n end
                    end
                    j = j + 1
                end
            end
            return false
        end
        if not valid(withDone(order)) then out.why = "after" return true end
        local current = total(order)
        if current >= before - 0.5 then out.why = "same" out.before, out.after = before, before return true end
        out.order, out.before, out.after = order, before, current
        return true
    end
    return step, out
end

-- The order a finished job found, put in place on `plan` (one change for undo).
local function applyOrder(plan, out, version)
    if not out.order then return false, out.why end
    if version and version ~= Route.version then return false, "changed" end
    local stops = {}
    for _, s in ipairs(plan.stops) do if s.done then stops[#stops + 1] = s end end
    for _, s in ipairs(out.order) do stops[#stops + 1] = s end
    remember()
    plan.stops = stops
    changed("optimise")
    return true
end

-- The same at once (tests, the explorer): the job run to its end.
function Route.optimise()
    local plan = Route.plan
    local px, py = Route.env.position()
    local step, out = Route.orderJob(plan.stops, { x = px, y = py })
    while not step() do end
    log:event(out.order and "order.optimised" or "order.not.optimised", { why = out.why, before = out.before and Num.round(out.before), after = out.after and Num.round(out.after), stops = #plan.stops })
    return applyOrder(plan, out)
end

-- Best order worked out in the background, then previewed (Route.preview) only if the
-- route has not changed meanwhile. `done(preview)` as for Route.preview, or done(nil, why)
-- with why "same", "after", "few" or "changed".
function Route.previewOrder(done)
    if not Route.exists() then return false, "no route" end
    local version = Route.version
    Route.previewSerial = Route.previewSerial + 1
    local serial = Route.previewSerial
    local px, py = Route.env.position()
    -- On a copy of the list: the job never sees later edits, and they make it stale.
    local list = {}
    for k, s in ipairs(Route.plan.stops) do list[k] = s end
    local step, out = Route.orderJob(list, { x = px, y = py })
    local function finished()
        log:event("best.order.worked.out", { why = out.why, before = out.before and Num.round(out.before), after = out.after and Num.round(out.after), stops = #list })
        if Route.version ~= version then done(nil, "changed") return end
        if serial ~= Route.previewSerial then
            log:event("best.order.dropped", { why = "a newer preview was asked for" })
            done(nil, "superseded")
            return
        end
        if not out.order then done(nil, out.why) return end
        local ok, why = Route.preview(function() return applyOrder(Route.plan, out) end, done, serial, nil)
        if not ok then done(nil, why) end
    end
    -- The same key as other previews: asking for another stops this one.
    if Route.env.background then Route.env.background(step, finished, function() done(nil, "failed") end, "routePreview")
    else
        while not step() do end
        finished()
    end
    return true
end

-- A circle on the map to keep out of: `hard` never entered, else avoided if possible.
Route.AREAS = 30
function Route.addArea(x, y, r, hard)
    if not Route.exists() then return false end
    local plan = Route.plan
    plan.areas = plan.areas or {}
    if #plan.areas >= Route.AREAS then return false, "too many" end
    remember()
    plan.areas[#plan.areas + 1] = { x = math.floor(x), y = math.floor(y), r = r, hard = hard or nil }
    -- (A preview asks whether this was all the change was: Route.preview.)
    Route.areaAdded = true
    changed("area added")
    return true
end

function Route.removeArea(area)
    local plan = Route.plan
    for i, a in ipairs(plan and plan.areas or {}) do
        -- The same circle, as a copy of the plan (a preview) has its own.
        if a == area or (a.x == area.x and a.y == area.y and a.r == area.r and a.hard == area.hard) then
            remember()
            table.remove(plan.areas, i)
            changed("area removed")
            return true
        end
    end
    return false
end

-- The areas a point is in.
function Route.areasAt(x, y)
    local out = {}
    for _, a in ipairs(Route.plan and Route.plan.areas or {}) do if Geom.dist(a.x, a.y, x, y) <= a.r then out[#out + 1] = a end end
    return out
end

function Route.setObjective(objective)
    Route.objective = objective
    if Route.plan then
        remember()
        Route.plan.objective = objective
        changed("objective " .. objective)
    end
end

-- The plan's turn rules (NAV-23): what each class of turn costs, in the objective's units, and whether turning round
-- at a junction is never done. One change, which undo takes back. Refused, with why, when the rules cannot be read
-- or are the plan's already. The rules a new plan starts with (Route.turns) are the player's to set apart, once the
-- change is made (Actions), not here: a change tried on a copy for a preview must not reach them.
function Route.setTurns(turns)
    if not Route.plan then return false, "no route" end
    local t, active, key = Roads.checkTurns(turns)
    if not t then
        log:event("turn.rules.refused", { why = active, turns = turns })
        return false, "invalid"
    end
    local was, _, wasKey = Roads.checkTurns(Route.plan.turns)
    if was and wasKey == key then return false, "same" end
    remember()
    -- On a preview's copy it is only tried (`tried`): the preview says whether it was applied.
    log:event("turn.rules.set", { before = wasKey, after = key, driving = Route.env.driving(), tried = quiet or nil })
    Route.plan.turns = active and t or nil
    changed("turns")
    return true
end

-- The rules of the plan as they are, every field there (none is all zero, U-turns allowed); nil and why when they
-- cannot be read.
function Route.planTurns()
    if not Route.plan then return Roads.checkTurns(nil) end
    return Roads.checkTurns(Route.plan.turns)
end

function Route.setHighways(avoid)
    Route.avoidHighways = avoid
    if Route.plan then
        remember()
        Route.plan.avoidHighways = avoid
        changed("highways")
    end
end

local function sameRoad(a, b) return a.street == b.street and Geom.dist(a.x, a.y, b.x, b.y) < 3 end

-- What the player has decided about a stretch of road: nil, "use" or "avoid".
-- Which way along an edge a compass heading means: 1 from its first end to its last,
-- 2 the other way. The heading is the one from end to end, so a bend does not matter.
function Route.dirOf(edge, heading)
    if Geom.compass(edge.a.x, edge.a.y, edge.b.x, edge.b.y) == heading then return 1 end
    if Geom.compass(edge.b.x, edge.b.y, edge.a.x, edge.a.y) == heading then return 2 end
    return nil
end

-- The headings an edge can be driven in, from end to end.
function Route.headings(edge)
    return Geom.compass(edge.a.x, edge.a.y, edge.b.x, edge.b.y), Geom.compass(edge.b.x, edge.b.y, edge.a.x, edge.a.y)
end

-- A part of a stretch is kept as two points on the map, where it starts and ends. These
-- are where they lie along this stretch now (from its end a), nearer end first, or nil when
-- either point has moved off it or the two are too close to be a part of it.
Route.PART_REACH, Route.PART_LEAST = 8, 3
function Route.partOn(edge, part)
    local d1, _, _, at1 = Roads.onEdge(edge, part.x1, part.y1)
    local d2, _, _, at2 = Roads.onEdge(edge, part.x2, part.y2)
    if d1 > Route.PART_REACH or d2 > Route.PART_REACH then return nil end
    local lo, hi = math.min(at1, at2), math.max(at1, at2)
    if hi - lo < Route.PART_LEAST then return nil end
    return lo, hi
end

-- What the player chose for a road: "use" (and the heading, if one, and the part of the
-- stretch, if only a part), "prefer", "soft" (avoid if possible), "avoid" (never), or nil.
function Route.roadChoice(edge)
    if not Route.plan then return nil end
    local k = Roads.keyOf(edge)
    for _, v in ipairs(Route.plan.vias) do if sameRoad(v.key, k) then return "use", v.heading, v.part end end
    for _, v in ipairs(Route.plan.prefer or {}) do if sameRoad(v, k) then return "prefer" end end
    for _, v in ipairs(Route.plan.avoid) do if sameRoad(v, k) then return v.soft and "soft" or "avoid" end end
    return nil
end

-- `heading`, with "use", is the compass heading it has to be driven in. `part`, with
-- "use", is { x1, y1, x2, y2 }: only the part of the stretch between those two points on
-- it has to be driven. `stop` is the stop whose leg the road belongs to; without it, the
-- leg that passes closest to the road.
function Route.chooseRoad(edge, choice, heading, part, stop)
    if not Route.exists() then return false end
    remember()
    local k = Roads.keyOf(edge)
    local plan = Route.plan
    -- A part has to be on this stretch and long enough: refused, nothing has changed.
    if part and (choice ~= "use" or not Route.partOn(edge, part)) then forgetLast() return false end
    -- The leg a road to use belongs to is found first: refused, nothing has changed.
    local best = nil
    if choice == "use" then
        -- The leg that passes closest to the road is the one it belongs to.
        local bestD = nil
        best = stop or Route.nextStop()
        for _, l in ipairs(stop and {} or Route.legs) do
            for i = 1, #l.pts / 2 - 1 do
                local o = i * 2
                local d = Geom.project(k.x, k.y, l.pts[o - 1], l.pts[o], l.pts[o + 1], l.pts[o + 2])
                if not bestD or d < bestD then best, bestD = l.stop, d end
            end
        end
        if not best then forgetLast() return false end
    end
    plan.prefer = plan.prefer or {}
    for i = #plan.vias, 1, -1 do if sameRoad(plan.vias[i].key, k) then table.remove(plan.vias, i) end end
    for i = #plan.avoid, 1, -1 do if sameRoad(plan.avoid[i], k) then table.remove(plan.avoid, i) end end
    for i = #plan.prefer, 1, -1 do if sameRoad(plan.prefer[i], k) then table.remove(plan.prefer, i) end end
    if choice == "use" then
        plan.vias[#plan.vias + 1] = { key = k, stop = best.id, heading = heading, part = part }
    elseif choice == "avoid" or choice == "soft" then
        k.soft = choice == "soft" or nil
        plan.avoid[#plan.avoid + 1] = k
    elseif choice == "prefer" then
        plan.prefer[#plan.prefer + 1] = k
    end
    changed("road " .. tostring(choice) .. (heading and (" " .. heading) or "") .. (part and " part" or ""))
    return true
end

-- Every road the player said never to use becomes one to avoid if possible: the way to
-- let a chosen road be reached, when the player says so.
function Route.softenAvoided()
    local hard = 0
    for _, k in ipairs(Route.plan and Route.plan.avoid or {}) do if not k.soft then hard = hard + 1 end end
    for _, a in ipairs(Route.plan and Route.plan.areas or {}) do if a.hard then hard = hard + 1 end end
    if hard == 0 then return false end
    remember()
    for _, k in ipairs(Route.plan.avoid) do k.soft = true end
    -- Areas never entered become areas avoided if possible too.
    for _, a in ipairs(Route.plan.areas or {}) do a.hard = nil end
    changed("avoided roads softened")
    return true
end

-- Only the part of a stretch between two points on it, driven from the first to the second,
-- or either way (`either`). The points are put on the road. False when they are too close
-- to be a part of it, or not on the stretch; nothing has changed then.
function Route.choosePart(edge, x1, y1, x2, y2, either, stop)
    local _, p1x, p1y, at1 = Roads.onEdge(edge, x1, y1)
    local _, p2x, p2y, at2 = Roads.onEdge(edge, x2, y2)
    local part = { x1 = Num.round(p1x), y1 = Num.round(p1y), x2 = Num.round(p2x), y2 = Num.round(p2y) }
    local heading = nil
    if not either then
        local forward, back = Route.headings(edge)
        heading = at1 <= at2 and forward or back
    end
    return Route.chooseRoad(edge, "use", heading, part, stop)
end

-- Removes one choice, matching or not.
function Route.dropRoad(key)
    if not Route.plan then return false end
    remember()
    local removed = false
    for i = #Route.plan.vias, 1, -1 do if sameRoad(Route.plan.vias[i].key, key) then table.remove(Route.plan.vias, i) removed = true end end
    for i = #Route.plan.avoid, 1, -1 do if sameRoad(Route.plan.avoid[i], key) then table.remove(Route.plan.avoid, i) removed = true end end
    for i = #(Route.plan.prefer or {}), 1, -1 do if sameRoad(Route.plan.prefer[i], key) then table.remove(Route.plan.prefer, i) removed = true end end
    if not removed then forgetLast() return false end
    changed("road choice removed")
    return true
end

-- What a chosen road is within the leg it belongs to, for working out only the way to it
-- (PRD 8, "Approach only", applied to a road entry): the leg, which road of it (`k`), where the
-- way to it begins and ends in the leg (`A`, `B`, lengths along it; `jA`, `jB`, point numbers;
-- no `jA` when the road is the first, and the way begins at the start of the leg), where the
-- road ends (`jE`), the road as a stretch with the way it is driven in the leg (`dir`, 1 from its
-- end a to b) and the part of it driven (`from`, `to`), and `heading`, the way the leg is going
-- where the way begins when that is on a stretch's inside. `mismatch` when the leg and the plan
-- no longer say the same about the road. Returns nil and a short reason when there is no such leg.
local function entryOf(edge)
    if not Route.exists() or not Roads.ready then return nil, "no route" end
    local key = Roads.keyOf(edge)
    local via = nil
    for _, v in ipairs(Route.plan.vias) do if sameRoad(v.key, key) then via = v end end
    if not via then return nil, "no road chosen here" end
    local stop = nil
    for _, s in ipairs(Route.plan.stops) do if s.id == via.stop and not s.done then stop = s end end
    if not stop then return nil, "its stop is reached" end
    local leg = nil
    for _, l in ipairs(Route.legs) do if l.stop and l.stop.id == stop.id then leg = l end end
    if not leg or leg.direct or leg.pending or leg.waiting or not leg.viaSpans or not leg.vias then return nil, "no leg worked out" end
    local k = nil
    for i, v in ipairs(leg.vias) do if sameRoad(v.key, key) then k = i end end
    if not k or not leg.viaSpans[k] then return nil, "road not on its leg" end
    local info = { stop = stop, leg = leg, k = k, via = Roads.fromKey(via.key), street = edge.street.name }
    local jA, A = nil, 0
    if k > 1 then
        if not leg.viaSpans[k - 1] then return nil, "road not on its leg" end
        jA, A = pointAt(leg, leg.viaSpans[k - 1][2])
    end
    local jB, B = pointAt(leg, leg.viaSpans[k][1])
    local jE = pointAt(leg, leg.viaSpans[k][2])
    if not jB or not jE or (k > 1 and not jA) then info.mismatch = true return info end
    -- Where it starts is where the way before it ends: nothing to work out.
    if B - A < 0.01 then return nil, "starts where the part before it ends" end
    info.jA, info.A, info.jB, info.B, info.jE = jA, A, jB, B, jE
    -- Which way the road is driven in the leg is what its entry says; a chosen heading must agree.
    local e = info.via
    if not e or not leg.driven or #leg.driven == 0 then info.mismatch = true return info end
    local from, to = nil, nil
    if via.part then
        from, to = Route.partOn(e, via.part)
        if not from then info.mismatch = true return info end
    end
    local x, y = leg.pts[jB * 2 - 1], leg.pts[jB * 2]
    local fx, fy = Roads.pointAlong(e.pts, e.cum, from or 0)
    local tx, ty = Roads.pointAlong(e.pts, e.cum, to or e.length)
    local dir = Geom.dist(x, y, fx, fy) <= Geom.dist(x, y, tx, ty) and 1 or 2
    if via.heading and Route.dirOf(e, via.heading) ~= dir then info.mismatch = true return info end
    info.dir, info.from, info.to = dir, from, to
    -- Going on the way the earlier road was driven, not turning round on it.
    if jA and jA > 1 then
        local hx, hy = leg.pts[jA * 2 - 1] - leg.pts[jA * 2 - 3], leg.pts[jA * 2] - leg.pts[jA * 2 - 2]
        if hx ~= 0 or hy ~= 0 then info.heading = { hx, hy } end
    end
    return info
end

-- Whether a road's menu offers working out the way to it again: true, or false and why not.
function Route.roadApproachApplies(edge)
    local info, why = entryOf(edge)
    if info then return true end
    return false, why
end

-- Works out again only the way to a chosen road (PRD 8, "Approach only", for a road entry): from
-- the start of its leg, or from where the road chosen before it ends, to where it is entered,
-- in the direction it is driven. What is kept, as it was: the leg before the way, the road,
-- everything of the leg after it, and every other leg. It is the best way within what is kept,
-- which is not the best whole leg. A kept part that is now never to be driven, or one the
-- plan no longer matches, is not kept: the whole leg is worked out again, which is said (`whole`;
-- `blocked` for the first). One change, which undo takes back (the leg as it was comes back).
-- Returns false and why when there is nothing to work out (nothing has changed then), else true
-- and { whole, blocked, street } where `street` is the road the way leads to.
function Route.recalculateRoadApproach(edge)
    local info, why = entryOf(edge)
    if not info then return false, why end
    local opts, bad = options()
    if not opts then
        log:event("way.to.road.not.recalculated", { why = bad })
        return false, bad
    end
    remember()
    local stop, leg = info.stop, info.leg
    local scope = { link = Route.undo[#Route.undo] }
    local result = { whole = false, street = info.street }
    -- The parts kept are checked against the rules as they stand now: the player's own rule
    -- comes before keeping what was worked out.
    if not info.mismatch then
        for i = 1, #leg.driven, 2 do
            local at = leg.driven[i + 1]
            if at <= info.A + 0.01 or at > info.B + 0.01 then
                local e = Roads.edges[leg.driven[i]]
                if not e then info.mismatch = true break end
                if not Roads.allowed(e, opts) then result.whole, result.blocked = true, true break end
            end
        end
    end
    if info.mismatch then result.whole = true end
    if not result.whole and not keepable(leg, opts) then result.whole, result.rules = true, true end
    before = nil -- worked out: nothing to take back
    Route.dirty = true
    Route.previewing = nil
    if result.whole then
        scope.only = { [stop.id] = true }
        Route.calculate("way to road (whole leg)", scope)
    else
        info.entry = true
        scope.entry = { [stop.id] = info }
        Route.calculate("way to road", scope)
    end
    return true, result
end

function Route.clearRoads()
    remember()
    Route.plan.vias, Route.plan.avoid, Route.plan.prefer = {}, {}, {}
    changed("roads cleared")
    return true
end

function Route.start()
    if not Route.exists() then return false end
    if not Route.nextStop() then
        for _, s in ipairs(Route.plan.stops) do s.done, s.skipped, s.withoutRoad, s.byHand = nil, nil, nil, nil end
        for _, v in ipairs(Route.plan.vias) do v.passed = nil end
    end
    Route.plan.active = true
    changed("start")
    -- A route not worked out because its turn rules cannot be read is said again as the trip starts: there is no guidance.
    if Route.refused and Route.refused.plan == Route.plan and Route.onRefuse then Route.onRefuse(Route.refused.why) end
    return true
end

function Route.pause()
    if Route.plan then Route.plan.active = false end
    Route.dirty = true
    if Route.onChange then Route.onChange("pause") end
end

function Route.clear()
    remember()
    Route.keepDraft(Route.plan, "cleared")
    Route.plan = nil
    changed("clear")
end

-- A saved route as a new trip. how = nil (from the first stop), { from = stop id } (the
-- stops before it are skipped), or { resume = progress } (stops reached or skipped on an
-- earlier trip on it are so again). The way back, if there is one, comes back to where
-- this trip starts, not where the route was planned.
function Route.load(plan, how)
    remember()
    if Route.onLeave then Route.onLeave(Route.plan) end
    -- A plan of its own (not a trip on a saved route) is kept to take back.
    if Route.plan then Route.keepDraft(Route.plan, "replaced") end
    Route.plan = copy(plan)
    Route.plan.trip = Route.newTrip()
    Route.plan.from = plan.rid
    Route.plan.vias, Route.plan.avoid, Route.plan.prefer = Route.plan.vias or {}, Route.plan.avoid or {}, Route.plan.prefer or {}
    Route.plan.objective = Route.plan.objective or Route.objective or "fast"
    Route.plan.nextId = Route.plan.nextId or (#Route.plan.stops + 1)
    Route.plan.active = false
    for _, s in ipairs(Route.plan.stops) do s.done, s.skipped, s.withoutRoad, s.byHand = nil, nil, nil, nil end
    for _, v in ipairs(Route.plan.vias) do v.passed = nil end
    local x, y = Route.env.position()
    for _, s in ipairs(Route.plan.stops) do if s.back then s.x, s.y = math.floor(x), math.floor(y) end end
    if how and how.from then
        for _, s in ipairs(Route.plan.stops) do
            if s.id == how.from then break end
            if not s.back then s.done, s.skipped = true, true end
        end
    elseif how and how.resume then
        local done, skipped = {}, {}
        for _, id in ipairs(how.resume.done or {}) do done[id] = true end
        for _, id in ipairs(how.resume.skipped or {}) do skipped[id] = true end
        for _, s in ipairs(Route.plan.stops) do
            if done[s.id] then s.done = true elseif skipped[s.id] then s.done, s.skipped = true, true end
        end
        for _, p in ipairs(how.resume.passed or {}) do
            for _, v in ipairs(Route.plan.vias) do
                if v.stop == p.stop and v.key.x == p.x and v.key.y == p.y then v.passed = true end
            end
        end
    end
    -- The order the route was saved in may have held only because a stop was reached.
    local kept
    Route.lastRepair, kept = Route.repairOrder(Route.plan.stops)
    Route.lastRepairKept = kept
    if not kept then log:event("order.rule.not.kept.on.load", { why = "a locked stop is in the way", moves = Route.lastRepair }) end
    if Route.lastRepair > 0 then log:event("order.repaired.on.load", { moves = Route.lastRepair, why = "a stop came before one it has to come after once nothing was reached" }) end
    changed(how and how.from and "load from a stop" or (how and how.resume and "resume") or "load")
end

function Route.export() return copy(Route.plan) end

-- How far a place is from the route: each leg's own line, in chunks of CHUNK segments with the
-- bounding box of each, made once for a leg (a leg is never changed, only replaced, and the two
-- that are change it and drop its boxes), so a distance skips the chunks that cannot be nearer
-- than the best found and the cost does not grow with every point of a long route.
local CHUNK, GROUP = 16, 16
-- Two levels, flat, five numbers an entry: boxes, each chunk's first segment and its bounding box
-- (min x, min y, max x, max y); groups, each run of GROUP chunks' first box (an offset into boxes)
-- and the box around them. Returns them and the work it took to make them now (0 when kept).
local function boxesOf(l)
    if l.boxes then return l.boxes, l.groups, 0 end
    local pts, boxes, groups = l.pts, {}, {}
    local segments = #pts / 2 - 1
    for first = 1, segments, CHUNK do
        local o = first * 2
        local x0, y0, x1, y1 = pts[o - 1], pts[o], pts[o - 1], pts[o]
        for k = first, math.min(first + CHUNK - 1, segments) do
            local q = (k + 1) * 2
            local x, y = pts[q - 1], pts[q]
            if x < x0 then x0 = x elseif x > x1 then x1 = x end
            if y < y0 then y0 = y elseif y > y1 then y1 = y end
        end
        local n = #boxes
        boxes[n + 1], boxes[n + 2], boxes[n + 3], boxes[n + 4], boxes[n + 5] = first, x0, y0, x1, y1
    end
    for b = 0, #boxes - 5, 5 * GROUP do
        local x0, y0, x1, y1 = boxes[b + 2], boxes[b + 3], boxes[b + 4], boxes[b + 5]
        for c = b, math.min(b + 5 * (GROUP - 1), #boxes - 5), 5 do
            if boxes[c + 2] < x0 then x0 = boxes[c + 2] end
            if boxes[c + 3] < y0 then y0 = boxes[c + 3] end
            if boxes[c + 4] > x1 then x1 = boxes[c + 4] end
            if boxes[c + 5] > y1 then y1 = boxes[c + 5] end
        end
        local n = #groups
        groups[n + 1], groups[n + 2], groups[n + 3], groups[n + 4], groups[n + 5] = b, x0, y0, x1, y1
    end
    l.boxes, l.groups = boxes, groups
    -- Made once a leg; each point is looked at once, a tenth of a measured segment.
    return boxes, groups, math.ceil(segments / 10)
end

-- Makes a leg's boxes now (Route.calculate does, as each leg is worked out).
function Route.prepareLeg(l) if #l.pts >= 4 then boxesOf(l) end end

-- The route still to go as one line of flat points { x1, y1, x2, y2, ... }: the legs in order, the
-- first from where the player is on it while it is being followed (Trip keeps `at`, `index` and
-- `cum` on the leg), so road already driven is not in it. Not followed, it is the whole route.
-- A point equal to the one before it is left out (the player standing on a vertex, a leg that ends
-- where the next begins), so no segment is of no length. Made a few points at a time:
-- Route.lineStepper(limit)() gives the next table of at most `limit` points (flat), nil at the end.
function Route.lineStepper()
    local i, p, lastX, lastY = 1, nil, nil, nil
    return function(limit)
        local out = {}
        local function push(x, y)
            if x == lastX and y == lastY then return end
            out[#out + 1], out[#out + 2], lastX, lastY = x, y, x, y
        end
        while #out < limit * 2 do
            local l = Route.legs[i]
            if not l then break end
            local pts = l.pts
            local n = #pts / 2
            if not p then
                p = 1
                if n >= 2 and i == 1 and l.index and l.cum and l.at and Route.plan and Route.plan.active then
                    local bi = math.min(math.max(l.index, 1), n - 1)
                    local span = l.cum[bi + 1] - l.cum[bi]
                    local t = span > 0 and Num.clamp((l.at - l.cum[bi]) / span, 0, 1) or 0
                    push(pts[bi * 2 - 1] + t * (pts[bi * 2 + 1] - pts[bi * 2 - 1]), pts[bi * 2] + t * (pts[bi * 2 + 2] - pts[bi * 2]))
                    p = bi + 1
                end
            end
            if p > n then i, p = i + 1, nil
            else
                push(pts[p * 2 - 1], pts[p * 2])
                p = p + 1
            end
        end
        if #out == 0 then return nil end
        return out
    end
end

function Route.remainingLine()
    return Route.lineStepper()(math.huge) or {}
end

-- How far along the leg being followed the player is, in tiles: what has been driven of it. Nothing
-- when the route is not being followed. The line still to go starts here.
function Route.progress()
    local l = Route.legs[1]
    if l and l.at and Route.plan and Route.plan.active then return l.at end
    return 0
end

-- The route still to go by the class of road it is on (TEL-05): { by = { class = tiles }, total = tiles } for the `tiles` that are
-- left, which is what the caller multiplies the rates by (Trip's remaining distance, or the route's length when it is not followed),
-- and `classOf(speed)` names the class of a road speed (Roads.speed; nil: none). `total` is always `tiles`: what the legs do not
-- put on a class of road (the stretches between a stop and its road, a leg that is a straight line, a street of no class, and
-- whatever navigation counts that the legs' own lengths do not) is the rest, in no class, and if the classes would come to more
-- than `tiles` they are scaled down to it, so the weights and the distance they are applied to always agree.
-- The tiles of each leg on each speed are added up when the leg is weighed (Route.weigh keeps `timed.sp`), so a leg not being
-- followed costs a step for each of its four speeds; the leg being followed is counted from its roads, less what is driven of it
-- (Route.progress, the progress navigation itself uses), a step for each of its roads. nil when a leg has not been weighed yet:
-- nothing is said of a route not worked out.
function Route.mix(classOf, tiles)
    if #Route.legs == 0 then return nil end
    local by = {}
    local driven = Route.progress()
    for index, leg in ipairs(Route.legs) do
        if not leg.direct then
            local t = leg.timed
            if not (t and t.done and t.pts == leg.pts and t.sp) then return nil end
            if index == 1 and driven > 0 then
                for _, road in ipairs(leg.roads or {}) do
                    local from, to = t.cum[road.from], t.cum[road.to]
                    local class = from and to and classOf(Roads.speed(road.street)) or nil
                    local left = class and math.max(to - math.max(from, driven), 0) or 0
                    if left > 0 then by[class] = (by[class] or 0) + left end
                end
            else
                for speed, n in pairs(t.sp) do
                    local class = classOf(speed)
                    if class and n > 0 then by[class] = (by[class] or 0) + n end
                end
            end
        end
    end
    local sum = 0
    for _, n in pairs(by) do sum = sum + n end
    if sum > tiles and sum > 0 then
        for class, n in pairs(by) do by[class] = n * tiles / sum end
    end
    return { by = by, total = tiles }
end

-- Whether any leg is still being worked out: what the route says of the distance is not final.
function Route.working()
    if Route.busy then return true end
    for _, l in ipairs(Route.legs) do if l.pending or l.waiting then return true end end
    return false
end

-- How far a point is from the route still to go, or nil when there is none. Also the work it
-- took (boxes looked at, segments measured, boxes made), for a caller that budgets it. The
-- nearest group of chunks is looked into first, then every group and chunk nearer than the best
-- found: the work grows with the number of groups (a group is 256 segments) and with what lies
-- near the point, not with every segment.
function Route.along(x, y)
    if not Route.exists() or #Route.legs == 0 then return nil, 1 end
    local best, work = nil, 0
    local function boxDist(list, b)
        local dx = math.max(list[b + 2] - x, 0, x - list[b + 4])
        local dy = math.max(list[b + 3] - y, 0, y - list[b + 5])
        return Geom.hypot(dx, dy)
    end
    local function measure(pts, first)
        local last = math.min(first + CHUNK - 1, #pts / 2 - 1)
        for i = first, last do
            local o = i * 2
            local d = Geom.project(x, y, pts[o - 1], pts[o], pts[o + 1], pts[o + 2])
            if not best or d < best then best = d end
        end
        work = work + last - first + 1
    end
    -- The chunks of one group, nearest first, then those nearer than the best.
    local function group(l, g)
        local boxes, from = l.boxes, l.groups[g + 1]
        local to = math.min(from + 5 * (GROUP - 1), #boxes - 5)
        local nb, nd = nil, nil
        for b = from, to, 5 do
            local d = boxDist(boxes, b)
            if not nd or d < nd then nb, nd = b, d end
        end
        work = work + (to - from) / 5 + 1
        if not best or nd < best then measure(l.pts, boxes[nb + 1]) end
        for b = from, to, 5 do
            if b ~= nb and boxDist(boxes, b) < best then measure(l.pts, boxes[b + 1]) end
        end
        work = work + (to - from) / 5 + 1
    end
    local nearLeg, nearG, nearD = nil, nil, nil
    for _, l in ipairs(Route.legs) do
        local pts = l.pts
        if #pts >= 4 then
            local _, groups, made = boxesOf(l)
            work = work + made
            for g = 0, #groups - 5, 5 do
                local d = boxDist(groups, g)
                if not nearD or d < nearD then nearLeg, nearG, nearD = l, g, d end
            end
            work = work + #groups / 5
        elseif #pts >= 2 then
            local d = Geom.dist(x, y, pts[1], pts[2])
            if not best or d < best then best = d end
        end
    end
    if nearLeg and (not best or nearD < best) then group(nearLeg, nearG) end
    if best == nil then return nil, work + 1 end
    for _, l in ipairs(Route.legs) do
        local groups = #l.pts >= 4 and l.groups or nil
        if groups then
            for g = 0, #groups - 5, 5 do
                if not (l == nearLeg and g == nearG) and boxDist(groups, g) < best then group(l, g) end
            end
            work = work + #groups / 5
        end
    end
    return best, work
end

-- The two estimates of the time left (PRD 8): the expected time, at the pace learned from
-- this player plus a few seconds a turn; and the time at the speed now, only when the
-- vehicle is moving steadily (nil otherwise), which ignores stops and turns ahead.
Route.TURN_SECONDS = 3
-- The driving pace (`pace.drive`) is in tiles as the time takes them (Roads.REFERENCE_SPEED). It starts as a prior,
-- and each driving sample (weight min(seconds / 45, 0.2), so 1/45 for a one-second
-- sample) takes that share of it away: `pace.prior` is what is left of the prior's share, 1 to start, times (1 - weight)
-- for each sample. The pace is the player's own once the prior's share is at most PRIOR_MAX (5%), which by hand is
-- ln(0.05) / ln(44/45) = 133.3, so 134 one-second samples (about two minutes at the wheel); a trip expected before that is
-- not a sample for the statistics of how the estimate does (Travel.addLeg). `pace.plain` is the plain pace, the same samples
-- averaged without the prior.
Route.PRIOR_MAX = 0.05
-- `timed` is the distance as the time takes it (Route.timeOf: when driving, a slow road counts for more,
-- a fast one for less); without it the distance is taken as it is. The steady time keeps the
-- plain distance: it is the speed now held over the way.
function Route.estimates(remaining, turns, speed, timed)
    local expected = Route.seconds(timed or remaining) + (turns or 0) * Route.TURN_SECONDS
    local steady = nil
    if speed and speed > 2 then steady = remaining / speed end
    return expected, steady
end

-- Planned minutes to stay at the stops not yet reached (a stop's "stay for" rule).
function Route.dwellSeconds()
    local sum = 0
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do if not s.done and s.dwell then sum = sum + s.dwell * 60 end end
    return sum
end

-- Plans let go of (replaced by another or cleared), the last few, newest first, to take
-- back from the route menu. Only the last DRAFTS are kept: older ones are let go.
Route.DRAFTS = 5
Route.drafts = {}


function Route.keepDraft(plan, why)
    if not plan or #plan.stops == 0 then return end
    -- The same plan again (after an undo, or loaded and let go unchanged) is kept once.
    for i, d in ipairs(Route.drafts) do
        if samePlan(d, plan) then table.remove(Route.drafts, i) break end
    end
    local d = copy(plan)
    d.active, d.draftWhy = false, why
    table.insert(Route.drafts, 1, d)
    while #Route.drafts > Route.DRAFTS do table.remove(Route.drafts) end
    Route.Drafts.dirty = true
end

-- A draft back as the plan, as it was (reached stops stay reached): it leaves the list,
-- and the plan it replaces goes in. Undo takes both back (Route.undoDrafts).
function Route.restoreDraft(i)
    local d = Route.drafts[i]
    if not d then return false end
    -- Remembered first, with the list as it is: undo brings back both.
    remember()
    table.remove(Route.drafts, i)
    Route.Drafts.dirty = true
    -- Progress on a saved route's trip is kept for taking up again, as when loading another.
    if Route.onLeave then Route.onLeave(Route.plan) end
    if Route.plan then Route.keepDraft(Route.plan, "replaced") end
    Route.plan = copy(d)
    Route.plan.draftWhy, Route.plan.active = nil, false
    Route.plan.vias, Route.plan.avoid, Route.plan.prefer = Route.plan.vias or {}, Route.plan.avoid or {}, Route.plan.prefer or {}
    Route.plan.trip = Route.plan.trip or Route.newTrip()
    changed("draft restored")
    return true
end

-- Drafts as a file of their own (Game.KEPT): a line for each draft without its stops,
-- then a line for each stop, so no line is long to write or read. Read a line a step on
-- load; written in steps by the regular save and when the game saves. `valid(plan)` is
-- set by Game (Places.aRoute), and each draft put together is checked with it.
Route.Drafts = { dirty = false }
function Route.Drafts.accept(row)
    if row.t == "draft" and type(row.i) == "number" and type(row.plan) == "table" then return row end
    if row.t == "stop" and type(row.i) == "number" and type(row.s) == "table" then return row end
    return nil
end
function Route.Drafts.load(rows)
    Route.drafts = {}
    local byI, order = {}, {}
    for _, row in ipairs(rows) do
        if row.t == "draft" and not byI[row.i] then
            byI[row.i] = row.plan
            row.plan.stops = {}
            order[#order + 1] = row.i
        elseif row.t == "stop" and byI[row.i] then
            local stops = byI[row.i].stops
            stops[#stops + 1] = row.s
        end
    end
    local dropped = 0
    for _, i in ipairs(order) do
        local plan = byI[i]
        if #Route.drafts < Route.DRAFTS and Route.Drafts.valid and Route.Drafts.valid(plan) then Route.drafts[#Route.drafts + 1] = plan
        else dropped = dropped + 1 end
    end
    if dropped > 0 then log:warn("drafts.not.loaded", { dropped = dropped, why = "did not read as a route, or more than " .. Route.DRAFTS }) end
    Route.Drafts.dirty = false
end
function Route.Drafts.rows()
    local rows = {}
    for i, d in ipairs(Route.drafts) do
        local head = {}
        for k, v in pairs(d) do if k ~= "stops" then head[k] = v end end
        rows[#rows + 1] = { t = "draft", i = i, plan = head }
        for _, s in ipairs(d.stops) do rows[#rows + 1] = { t = "stop", i = i, s = s } end
    end
    return rows
end
function Route.Drafts.reset() Route.Drafts.load({}) end

-- `d` tiles still to go of a leg (counted from its end, the way Trip's `remaining` is: the way
-- from where the player is on the leg to its end, with the gap at the end) as the time takes them,
-- from the leg's own roads: the part of the leg still ahead is weighed road by road, so what is
-- left of a leg that began on a narrow road and goes on a wide one counts as the wide one. The gaps
-- to and from the roads and a straight line count as they are. Only when driving: the speeds are
-- the car's, and road width does not change how fast a person walks. A leg not yet weighed
-- (Route.weigh) counts as it is, plain.
function Route.timeOf(leg, d)
    if not Route.env.driving() then return d end
    local t = leg.timed
    if leg.direct or not (t and t.done and t.pts == leg.pts and t.roads == leg.roads) then return d end
    local n = #t.cum
    if n < 2 then return d end
    local total = t.cum[n]
    local gap = math.min(d, leg.endGap or 0)
    local along = d - gap
    local extra = math.max(along - total, 0) -- the way to the road, plain
    along = math.min(along, total)
    local at = total - along -- how far along the roads the player is
    local lo, hi = 1, n
    while hi - lo > 1 do
        local mid = math.floor((lo + hi) / 2)
        if t.cum[mid] <= at then lo = mid else hi = mid end
    end
    local span = t.cum[lo + 1] - t.cum[lo]
    local here = t.wcum[lo] + (span > 0 and (at - t.cum[lo]) / span or 0) * (t.wcum[lo + 1] - t.wcum[lo])
    return (t.wcum[n] - here) + extra + gap
end

-- A whole leg as the time takes it.
function Route.legTime(leg) return Route.timeOf(leg, leg.length + (leg.startGap or 0) + (leg.endGap or 0)) end

-- The seconds a preview adds to the route it was made against (what the header's expected time would
-- grow by when it is applied): the time distance and the turns of its legs against those of the legs
-- it was compared with; never below nothing.
function Route.previewSeconds(p)
    local d = Route.seconds((p.timed or 0) - (p.beforeTimed or 0)) + ((p.turns or 0) - (p.beforeTurns or 0)) * Route.TURN_SECONDS
    return math.max(0, d)
end

-- Seconds to cover a distance at the pace learned from this player.
function Route.seconds(tiles)
    return tiles / (Route.env.driving() and Route.pace.drive or Route.pace.walk)
end

return Route
