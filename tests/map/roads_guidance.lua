-- Roads, guidance and the game's own streets. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/roads_guidance.lua [path to the game's media folder]

local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near
local random = T.seeded(1) -- the game's Kahlua has no math.random

local Geom = require "SecondNature/Core/Lang/Geom"
local Json = require "SecondNature/Core/Lang/Json"
local Roads = require "SecondNature/Map/Roads"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
T.quietLog()

local street, town2 = T.street, T.town2

-- Roads ------------------------------------------------------------------------------
-- Main St runs west-east; A and B join it from the north ending at its edge (y=96,
-- half of width 8 short of y=100); Back St joins A and B in the north.
test("street ends join the street whose edge they touch", function()
    town2()
    local r = Roads.route(100, 10, 300, 10, { objective = "short" })
    near(r.length, 10 + 200 + 10, 0.5) eq(r.roads[2].street.name, "Back St")
end)
test("avoiding a stretch takes the other way round", function()
    town2()
    local avoid = {}
    for _, e in ipairs(Roads.edges) do if e.street.name == "Back St" then avoid[e.id] = true end end
    local r = Roads.route(100, 10, 300, 10, { objective = "short", avoid = avoid })
    near(r.length, 90 + 200 + 90, 0.5) eq(r.roads[2].street.name, "Main St")
end)
test("a chosen road is driven end to end, in the cheaper direction", function()
    town2()
    local main
    for _, e in ipairs(Roads.edges) do if e.street.name == "Main St" and e.a.x >= 99 and e.b.x <= 301 then main = e end end
    local r = Roads.route(100, 10, 300, 10, { objective = "short" }, { main })
    near(r.length, 90 + 200 + 90, 0.5) eq(r.edges[main.id], true)
end)
test("railways are not roads and islands are not shortcuts", function()
    town2()
    for _, s in ipairs(Roads.streets) do assert(s.name ~= "Old Railroad") end
    local r = Roads.route(100, 10, 950, 880, { objective = "short" })
    assert(r, "should still end on the main network") assert(r.endGap > 400)
end)
test("both ends on one stretch of road go straight along it", function()
    town2()
    local r = Roads.route(120, 102, 180, 98, { objective = "short" })
    near(r.length, 60, 0.5) near(r.startGap, 2, 0.1)
end)
test("avoiding highways accepts a detour, but not any detour", function()
    Roads.build({ street("KY-60", 16, 0, 0, 1000, 0), street("Side Rd", 6, 0, 200, 1000, 200), street("W", 6, 0, 8, 0, 197), street("E", 6, 1000, 8, 1000, 197) })
    eq(Roads.route(2, 0, 998, 0, { objective = "short" }).roads[1].street.name, "KY-60")
    local used = {}
    for _, road in ipairs(Roads.route(2, 0, 998, 0, { objective = "short", avoidHighways = true }).roads) do used[road.street.name] = true end
    eq(used["Side Rd"], true)
end)
test("fewest zombies goes round a dangerous street", function()
    town2()
    local r = Roads.route(100, 60, 300, 60, { objective = "quiet", risk = function(x, y) return y > 90 and 1 or 0 end })
    local names = {}
    for _, road in ipairs(r.roads) do names[road.street.name] = true end
    eq(names["Back St"], true) eq(names["Main St"], nil)
end)
test("a place whose danger cannot be read is not preferred as safe", function()
    town2()
    local r = Roads.route(100, 60, 300, 60, { objective = "quiet", risk = function(x, y) if y > 90 then return nil end return 0.1 end })
    local used = {}
    for _, road in ipairs(r.roads) do used[road.street.name] = true end
    eq(used["Main St"], nil) eq(used["Back St"], true)
end)
test("a stretch of road is found again after a restart", function()
    town2()
    for _, e in ipairs(Roads.edges) do
        if e.street.name ~= "Island Rd" then
            local key = Json.decode(Json.encode(Roads.keyOf(e)))
            eq(Roads.fromKey(key), e)
        end
    end
end)
test("the shortest route matches an exhaustive search on random towns", function()
    random = T.seeded(7)
    for _ = 1, 25 do
        local raw = {}
        for i = 0, 4 do
            raw[#raw + 1] = street("H" .. i, 6, 0, i * 100 + random(0, 30), 400, i * 100 + random(0, 30))
            raw[#raw + 1] = street("V" .. i, 6, i * 100 + random(0, 30), 0, i * 100 + random(0, 30), 430)
        end
        Roads.build(raw)
        -- Floyd-Warshall over junctions as the independent answer.
        local n, d = #Roads.nodes, {}
        for i = 1, n do d[i] = {} for j = 1, n do d[i][j] = i == j and 0 or math.huge end end
        for _, e in ipairs(Roads.edges) do d[e.a.id][e.b.id] = math.min(d[e.a.id][e.b.id], e.length) d[e.b.id][e.a.id] = d[e.a.id][e.b.id] end
        for k = 1, n do for i = 1, n do for j = 1, n do if d[i][k] + d[k][j] < d[i][j] then d[i][j] = d[i][k] + d[k][j] end end end end
        -- A point snaps to any stretch within 12 tiles of the nearest, so a junction with another stretch that close (a street
        -- end by the end of another) is not one place to start from: those pairs are left out, as route_oracle leaves them out.
        local function ambiguous(node)
            for _, e in ipairs(Roads.edges) do
                if e.a ~= node and e.b ~= node then
                    for i = 1, #e.pts / 2 - 1 do
                        if Geom.project(node.x, node.y, e.pts[i * 2 - 1], e.pts[i * 2], e.pts[i * 2 + 1], e.pts[i * 2 + 2]) <= 13 then return true end
                    end
                end
            end
            return false
        end
        for _ = 1, 6 do
            local a, b = Roads.nodes[random(n)], Roads.nodes[random(n)]
            if a ~= b and d[a.id][b.id] < math.huge and not ambiguous(a) and not ambiguous(b) then
                near(Roads.route(a.x, a.y, b.x, b.y, { objective = "short" }).length, d[a.id][b.id], 0.01)
            end
        end
    end
end)

-- A chosen part of a stretch (PRD 8, NAV-16): checked against Bellman-Ford over (junction,
-- part driven yet), a different algorithm with the rule written out: the part counts when
-- some traversal of the stretch, whole or begun or ended on it, covers it in an allowed way.
test("a chosen part of a stretch is driven in the chosen way and the cost matches an exhaustive oracle", function()
    random = T.seeded(11)
    local checked, mid, unreachable = 0, 0, 0
    for _ = 1, 12 do
        local raw = {}
        for i = 0, 4 do
            raw[#raw + 1] = street("H" .. i, 6, 0, i * 100 + random(0, 30), 400, i * 100 + random(0, 30))
            raw[#raw + 1] = street("V" .. i, 6, i * 100 + random(0, 30), 0, i * 100 + random(0, 30), 430)
        end
        Roads.build(raw)
        local long = {}
        for _, e in ipairs(Roads.edges) do if e.length >= 80 and e.a ~= e.b then long[#long + 1] = e end end
        local function at(e) return e.length * (0.25 + 0.5 * random()) end
        for _ = 1, 10 do
            local E = long[random(#long)]
            local lo = E.length * (0.2 + 0.25 * random())
            local hi = math.min(lo + 8 + E.length * 0.4 * random(), E.length * 0.85)
            local Es, Et = long[random(#long)], long[random(#long)]
            if random() < 0.3 then Es = E end
            if random() < 0.3 then Et = E end
            local ps, pt = at(Es), at(Et)
            local choice = random(3) -- 1: from a to b, 2: from b to a, 3: either
            local function ok(way) return choice == 3 or choice == way end
            local sx, sy = Roads.pointAlong(Es.pts, Es.cum, ps)
            local tx, ty = Roads.pointAlong(Et.pts, Et.cum, pt)
            -- The oracle.
            local inf, dist = math.huge, {}
            for _, n in ipairs(Roads.nodes) do dist[n.id] = { [false] = inf, [true] = inf } end
            local function relax(n, covered, cost) if cost < dist[n.id][covered] then dist[n.id][covered] = cost return true end return false end
            local best = inf
            local function covers(e, from, to) -- driven from position `from` to `to` along e
                if e ~= E then return false end
                if to >= from then return ok(1) and from <= lo and to >= hi end
                return ok(2) and from >= hi and to <= lo
            end
            if Es == Et then
                if covers(Es, ps, pt) then best = math.abs(pt - ps) end
            end
            relax(Es.a, covers(Es, ps, 0), ps) relax(Es.b, covers(Es, ps, Es.length), Es.length - ps)
            local changed = true
            while changed do
                changed = false
                for _, e in ipairs(Roads.edges) do
                    if e.a ~= e.b then
                        for _, c in ipairs({ false, true }) do
                            if dist[e.a.id][c] < inf and relax(e.b, c or covers(e, 0, e.length), dist[e.a.id][c] + e.length) then changed = true end
                            if dist[e.b.id][c] < inf and relax(e.a, c or covers(e, e.length, 0), dist[e.b.id][c] + e.length) then changed = true end
                        end
                    end
                end
            end
            for _, c in ipairs({ false, true }) do
                if dist[Et.a.id][c] < inf and (c or covers(Et, 0, pt)) then best = math.min(best, dist[Et.a.id][c] + pt) end
                if dist[Et.b.id][c] < inf and (c or covers(Et, Et.length, pt)) then best = math.min(best, dist[Et.b.id][c] + Et.length - pt) end
            end
            -- The search.
            local step, out = Roads.routeJob(sx, sy, tx, ty, { objective = "short" }, { E }, { choice < 3 and choice or nil }, { { lo, hi } })
            while not step() do end
            if best == inf then
                -- A stretch on its own (no street crosses it): the search may leave the road for
                -- the main network, which the oracle does not model; not compared.
                unreachable = unreachable + 1
            else
                assert(out.route, "a route: " .. tostring(out.why))
                near(out.route.length, best, 0.05, "part " .. string.format("%.0f-%.0f", lo, hi) .. " of a " .. string.format("%.0f", E.length) .. " stretch, choice " .. choice)
                -- The span the route says it drove is the part.
                local span = out.route.viaSpans[1]
                assert(span, "the part is recorded")
                near(span[2] - span[1], hi - lo, 0.05, "driven span")
                if Es == E or Et == E then mid = mid + 1 end
            end
            checked = checked + 1
        end
    end
    eq(checked, 120) eq(mid > 20, true, "the stops on the stretch itself were covered: " .. mid) eq(unreachable < 60, true, "most cases had a way: " .. unreachable)
end)
test("a part is driven in the chosen way: the way in turns round at the junction, never in the middle of the stretch", function()
    -- Main St between the side streets (x=100 to x=300) is 200 long. Start on B St near
    -- Main St, east of the part; the part is the 100 tiles from x=150 to x=250 and is to be
    -- driven eastwards. Turning round in the middle of the stretch is not a thing roads
    -- offer here, so the way in goes west along Main St past the part to the junction at
    -- x=100 (10 down B St's end, then 200), turns round there and drives 50 east to the
    -- part's start, then the 100 of the part: 10 + 200 + 50 + 100.
    Roads.build({ street("Main St", 8, 0, 100, 400, 100), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0) })
    local main
    for _, e in ipairs(Roads.edges) do if e.street.name == "Main St" and e.a.x >= 99 and e.b.x <= 301 then main = e end end
    local eastwards = main.a.x < main.b.x and 1 or 2
    -- Positions along the stretch are measured from its end a: from x=100 when that is a, else from x=300.
    local lo, hi = 50, 150
    local r = Roads.route(300, 90, 250, 90, { objective = "short" }, { main }, { eastwards }, { { lo, hi } })
    assert(r)
    near(r.length, 10 + 200 + 50 + 100, 1)
    -- Westwards instead: 10 to Main St, 50 west to the part's east end (x=250), the 100 of
    -- the part to x=150, 50 more to the junction at x=100, round, and 150 east to x=250.
    local westwards = eastwards == 1 and 2 or 1
    r = Roads.route(300, 90, 250, 90, { objective = "short" }, { main }, { westwards }, { { lo, hi } })
    assert(r)
    near(r.length, 10 + 50 + 100 + 50 + 150, 1)
end)

-- Guidance ---------------------------------------------------------------------------
local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
test("turns are named from the driver's point of view", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 40 })
    local turns = Trip.maneuvers(Route.legs[1])
    -- North on A St, then east: a right turn. East then south: another right.
    eq(turns[1].kind, "right") eq(turns[1].street, "Back St") eq(turns[2].kind, "right") eq(turns[2].street, "B St")
    px, py = 300, 10
    Route.goTo({ name = "Goal", x = 100, y = 40 })
    turns = Trip.maneuvers(Route.legs[1])
    eq(turns[1].kind, "left") eq(turns[2].kind, "left")
end)
test("a chosen road counts once: recalculating after driving it goes on, not back", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local edge = Roads.at(200, 100, 10) Route.chooseRoad(edge, "use")
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 200, 100 }, { 298, 100 }, { 300, 90 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py) end
    Route.calculate("test") near(Route.legs[1].length, 80, 1)
    Route.plan.stops[1].done = true Route.start() eq(Route.plan.vias[1].passed, nil, "a new trip uses it again")
end)
test("a chosen road that was skipped is not counted as driven", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Trip.update(px, py) px, py = 300, 80 now = 1000 Trip.update(px, py)
    eq(Route.plan.vias[1].passed, nil)
end)
test("following a route counts down, arrives and moves to the next stop", function()
    town2() px, py = 100, 60 now = 0
    Route.goTo({ name = "One", x = 300, y = 60 }) Route.addStop({ name = "Two", x = 10, y = 100 }, "last")
    local seen, last = {}, 1e9
    for _, p in ipairs({ { 100, 80 }, { 100, 98 }, { 200, 100 }, { 299, 100 }, { 300, 80 } }) do
        now = now + 1000 px, py = p[1], p[2]
        local v = Trip.update(px, py)
        assert(v.remaining < last, "remaining must fall") last = v.remaining
        eq(v.off, false) seen[#seen + 1] = v.turn and v.turn.street or "-"
    end
    eq(seen[1], "Main St") eq(seen[3], "B St") eq(seen[5], "-")
    local reached
    Trip.onArrive = function(stop, following) reached = stop.name .. ">" .. (following and following.name or "end") end
    px, py = 300, 64 now = now + 1000
    eq(Trip.update(px, py).stop.name, "Two") eq(reached, "One>Two")
    px, py = 12, 100
    eq(Trip.update(px, py), nil) eq(reached, "Two>end") eq(Route.plan.active, false)
end)
test("leaving the road reroutes after a moment, not at once", function()
    town2() px, py = 100, 20 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    Trip.update(px, py)
    px, py = 180, 50 now = 100 Trip.update(px, py)
    local version = Route.version
    now = 1500 Trip.update(px, py) eq(Route.version, version, "too soon")
    now = 9000 Trip.update(px, py) eq(Route.version, version + 1, "rerouted")
end)
test("inside the destination building counts as arriving", function()
    town2() px, py = 100, 20
    Route.goTo({ name = "Mall", x = 300, y = 300, box = { 240, 120, 360, 480 } })
    px, py = 250, 130
    eq(Trip.update(px, py), nil)
end)


-- The real map, when the game is installed -----------------------------------------------
-- The game's media folder is the argument in the plain lane (verify gives it), the reference folder in the native one.
local function gameFile(name)
    if readReference then return readReference(name) end
    local media = arg and arg[1] ~= "" and arg[1] or nil
    if not media then return nil end
    local f = assert(io.open(media .. "/" .. name))
    local text = f:read("*a")
    f:close()
    return text
end
do
    test("the game's own streets form one network that reaches everywhere", function()
        local text, raw = gameFile("maps/Muldraugh, KY/streets.xml"), {}
        if not text then T.skip("needs the game's media folder") end
        for name, w, body in text:gmatch('<street name="(.-)" width="(%d+)">(.-)</street>') do
            local p = {}
            for x, y in body:gmatch('x="([%d%.]+)" y="([%d%.]+)"') do p[#p + 1] = tonumber(x) p[#p + 1] = tonumber(y) end
            raw[#raw + 1] = { name = name, width = tonumber(w), pts = p }
        end
        Roads.build(raw)
        local all, main = 0, 0
        for _, e in ipairs(Roads.edges) do
            all = all + e.length
            if e.a.part == Roads.main then main = main + e.length end
        end
        assert(main / all > 0.99, "connected share " .. main / all)
        random = T.seeded(3)
        for _ = 1, 60 do
            local a, b = Roads.edges[random(#Roads.edges)], Roads.edges[random(#Roads.edges)]
            if a.a.part == Roads.main and b.a.part == Roads.main then
                local r = assert(Roads.route(a.a.x, a.a.y, b.a.x, b.a.y, { objective = "fast" }))
                assert(r.length >= Geom.dist(a.a.x, a.a.y, b.a.x, b.a.y) - 1, "shorter than a straight line")
                for i = 2, #r.pts / 2 do
                    local d = Roads.near(r.pts[i * 2 - 1], r.pts[i * 2], 1)[1].d
                    assert(d < 0.5, "left the road by " .. d)
                end
            end
        end
    end)
end

T.finish()
