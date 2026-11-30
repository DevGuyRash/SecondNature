-- NAV-02: the router against an independent oracle, for every objective and constraint the
-- planner hands to Roads: shortest, fastest, fewest zombies, least fuel, never roads, hard
-- areas (and, as costs, soft areas, avoid highways, avoid-if-possible and prefer roads).
--   lua5.1 tests/spec/route_oracle.lua
--
-- The oracle is a plain Dijkstra over the junction graph written here. Each objective's cost of
-- driving one stretch is written out below from PRD section 8 (Objectives and constraints) and
-- the modelling constants the mod states in the route panel and README; it never calls the
-- router's cost code. What it takes from the router is the graph only (Roads.nodes, Roads.edges:
-- the "correct state graph" is built by Roads.build and tested elsewhere), so the question
-- asked here is: does the route the search returns cost exactly what the cheapest path costs?
--
-- Cost of one stretch of length L on a street of width w (tiles, tiles per second):
--   shortest   L
--   fastest    time = L / v(w) + delay, v = 22 on w >= 13, 16 on w >= 8, 12 on w >= 5, else 8;
--              delay = 6 / 22 s per stretch entered. The router counts in units of the time a
--              car takes at 22 tiles per second, so its figure is 22 times the seconds.
--   fewest     L * (1 + 6 r), r the stretch's risk: the mean of the map's danger sampled at
--   zombies    N + 1 evenly spaced points (N = the whole of L / 60, at least 1), a point whose
--              danger cannot be read counting 0.5 ("unknown is not safe"); with the player's
--              own sightings (aged, 0 where none) r = 1 - (1 - map) (1 - seen). With sightings
--              only, the map's part is the unknown 0.5.
--   least fuel fuel per tile (a constant of the vehicle) times L. Route turns this objective
--              into the shortest way because per-tile fuel is the only thing measured.
-- Constraints: a never road, or a stretch touching a hard area, is not there at all; touching a
-- soft area, an avoid-if-possible road or a highway under "avoid highways" costs 4 times as
-- much; a preferred road costs half.
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end
local function near(got, want, tolerance, what)
    if not got or math.abs(got - want) > (tolerance or 1e-6) then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Roads = require "KnoxAtlas/Roads"

local function street(name, width, ...) return { name = name, width = width, pts = { ... } } end

-- The oracle -----------------------------------------------------------------------
local FUEL_PER_TILE = 0.013
local function speed(width) if width >= 13 then return 22 elseif width >= 8 then return 16 elseif width >= 5 then return 12 end return 8 end
local function highway(s) return s.width >= 13 or s.name:find("^KY%-%d") ~= nil end

local function segmentDistance(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = len2 == 0 and 0 or math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2))
    local cx, cy = ax + t * dx, ay + t * dy
    return math.sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
end

-- "hard", "soft" or false: how a stretch stands with the circles of the player's areas.
local function areaOf(e, areas)
    local found = false
    for _, a in ipairs(areas or {}) do
        for i = 1, #e.pts / 2 - 1 do
            if segmentDistance(a.x, a.y, e.pts[i * 2 - 1], e.pts[i * 2], e.pts[i * 2 + 1], e.pts[i * 2 + 2]) <= a.r then
                if a.hard then return "hard" end
                found = "soft"
            end
        end
    end
    return found
end

local function meanAlong(e, field, unknown)
    local n = math.max(1, math.floor(e.length / 60))
    local sum = 0
    for i = 0, n do
        local v = field(e.a.x + (e.b.x - e.a.x) * i / n, e.a.y + (e.b.y - e.a.y) * i / n)
        sum = sum + (v == nil and unknown or v)
    end
    return sum / (n + 1)
end

-- What it costs to drive the stretch, or nil where the rules shut it.
local function cost(e, r)
    if r.avoid and r.avoid[e.id] then return nil end
    local area = areaOf(e, r.areas)
    if area == "hard" then return nil end
    local c = e.length
    if r.objective == "fast" then
        c = (e.length / speed(e.street.width) + 6 / 22) * 22
    elseif r.objective == "quiet" and (r.risk or r.sighted) then
        local risk = r.risk and meanAlong(e, r.risk, 0.5) or 0.5
        if r.sighted then risk = 1 - (1 - risk) * (1 - meanAlong(e, r.sighted, 0)) end
        c = e.length * (1 + 6 * risk)
    elseif r.objective == "fuel" then
        c = e.length * FUEL_PER_TILE
    end
    if r.avoidHighways and highway(e.street) then c = c * 4 end
    if r.soft and r.soft[e.id] then c = c * 4 end
    if area == "soft" then c = c * 4 end
    if r.prefer and r.prefer[e.id] then c = c * 0.5 end
    return c
end

-- Dijkstra from one junction to another over the graph the rules leave; math.huge if none.
local function cheapest(from, to, r)
    local dist, done = {}, {}
    for _, n in ipairs(Roads.nodes) do dist[n.id] = math.huge end
    dist[from.id] = 0
    while true do
        local best
        for _, n in ipairs(Roads.nodes) do
            if not done[n.id] and dist[n.id] < math.huge and (not best or dist[n.id] < dist[best.id]) then best = n end
        end
        if not best then break end
        done[best.id] = true
        for _, e in ipairs(Roads.edges) do
            if e.a ~= e.b and (e.a == best or e.b == best) then
                local other, c = e.a == best and e.b or e.a, cost(e, r)
                if c and dist[best.id] + c < dist[other.id] then dist[other.id] = dist[best.id] + c end
            end
        end
    end
    return dist[to.id]
end

-- The stretches of a returned route form one path from `from` to `to`, and what they cost.
local function priced(route, from, to, r)
    local degree, total, length = {}, 0, 0
    for id in pairs(route.edges) do
        local e = Roads.edges[id]
        degree[e.a.id], degree[e.b.id] = (degree[e.a.id] or 0) + 1, (degree[e.b.id] or 0) + 1
        local c = cost(e, r)
        assert(c, "the route drives stretch " .. id .. ", which the rules shut")
        total, length = total + c, length + e.length
    end
    for id, d in pairs(degree) do
        local want = (id == from.id or id == to.id) and 1 or 2
        if from == to then want = 0 end
        eq(d, want, "the route's stretches make one path: junction " .. id)
    end
    return total, length
end

-- Towns -----------------------------------------------------------------------------
-- Five west-east and five north-south streets, each wandering a little, in widths that give
-- every speed class, one of them a numbered highway.
local widths = { 4, 6, 9, 14 }
local function town()
    local raw = {}
    for i = 0, 4 do
        raw[#raw + 1] = street(i == 2 and "KY-60" or "H" .. i, widths[math.random(4)], -50, i * 100 + math.random(0, 30), 450, i * 100 + math.random(0, 30))
        raw[#raw + 1] = street("V" .. i, widths[math.random(4)], i * 100 + math.random(0, 30), -50, i * 100 + math.random(0, 30), 480)
    end
    Roads.build(raw)
end

-- How many cases compared and how many left out (an end whose junction has more than three
-- stretches, some shut: the router's start snaps to its nearest three, which may all be shut).
local compared, skipped, noway = 0, 0, 0

local function run(rules, label, pairsPerTown, towns)
    math.randomseed(label:byte(1) * 97 + #label)
    for t = 1, towns do
        town()
        local r = rules(t)
        for _, e in ipairs(Roads.edges) do e.risk = nil end
        -- Ends are junctions of the biggest connected part: a destination snaps to that one
        -- ("never only to an isolated track").
        local ends = {}
        for _, node in ipairs(Roads.nodes) do if node.part == Roads.main then ends[#ends + 1] = node end end
        for _ = 1, pairsPerTown do
            local a, b = ends[math.random(#ends)], ends[math.random(#ends)]
            local ambiguous = false
            for _, node in ipairs({ a, b }) do
                local open, shut = 0, 0
                for _, e in ipairs(node.edges) do if cost(e, r) then open = open + 1 else shut = shut + 1 end end
                if #node.edges > 3 and open > 0 and shut > 0 then ambiguous = true end
                -- A point snaps to any stretch within 12 tiles of the nearest, off the road at 3 a
                -- tile: a junction with another stretch that close is not one place to start from.
                for _, e in ipairs(Roads.edges) do
                    if e.a ~= node and e.b ~= node then
                        for i = 1, #e.pts / 2 - 1 do
                            if segmentDistance(node.x, node.y, e.pts[i * 2 - 1], e.pts[i * 2], e.pts[i * 2 + 1], e.pts[i * 2 + 2]) <= 13 then ambiguous = true end
                        end
                    end
                end
            end
            if a ~= b and not ambiguous then
                local want = cheapest(a, b, r)
                local opts = { objective = r.objective == "fuel" and "short" or r.objective, avoidHighways = r.avoidHighways, avoid = r.avoid, soft = r.soft,
                    prefer = r.prefer, areas = r.areas, risk = r.risk, sighted = r.sighted }
                local route, why = Roads.route(a.x, a.y, b.x, b.y, opts)
                local where = label .. " town " .. t .. " from " .. a.id .. " to " .. b.id
                if want == math.huge then
                    -- Shut by the rules: no route, never a route through what is shut.
                    if route then priced(route, a, b, r) end
                    eq(route, nil, where .. ": the rules disconnect it, and the search must say so (" .. tostring(why) .. ")")
                    noway = noway + 1
                else
                    assert(route, where .. ": a route exists at cost " .. want .. ", the search found none: " .. tostring(why))
                    local total, length = priced(route, a, b, r)
                    near(total, want, 1e-6 * math.max(1, want), where .. ": cost of the stretches driven")
                    near(length, route.length, 0.05, where .. ": length driven")
                    if r.objective == "fuel" then near(route.cost * FUEL_PER_TILE, want, 1e-6 * math.max(1, want), where .. ": fuel")
                    else near(route.cost, want, 1e-6 * math.max(1, want), where .. ": the cost the search reports") end
                    compared = compared + 1
                end
            else
                skipped = skipped + 1
            end
        end
    end
end

local function edgesWhere(f)
    local out = {}
    for _, e in ipairs(Roads.edges) do if e.a ~= e.b and f(e) then out[#out + 1] = e end end
    return out
end
local function some(list, k, rng)
    local set = {}
    for _ = 1, k do if #list > 0 then set[list[rng(#list)].id] = true end end
    return set
end

-- Worked by hand first, so the oracle itself is not trusted on its own word.
test("oracle by hand: a slow short way against a fast long one", function()
    -- A slow 300 along the south (width 4, 8 tiles/s); a fast way round it: 100 up, 300 along,
    -- 100 down, all width 14 (22 tiles/s).
    Roads.build({ street("Slow", 4, 0, 0, 300, 0), street("Up", 14, 0, 0, 0, 100), street("Over", 14, 0, 100, 300, 100), street("Down", 14, 300, 100, 300, 0) })
    local a, b
    for _, n in ipairs(Roads.nodes) do
        if n.x == 0 and n.y == 0 then a = n end
        if n.x == 300 and n.y == 0 then b = n end
    end
    assert(a and b and #Roads.edges == 4, "four stretches, " .. #Roads.edges)
    -- Shortest: 300. Fastest: 300/8 + 6/22 = 37.77 s slow; 500/22 + 3 * 6/22 = 23.55 s fast.
    near(cheapest(a, b, { objective = "short" }), 300, 1e-9)
    near(cheapest(a, b, { objective = "fast" }), (500 / 22 + 3 * 6 / 22) * 22, 1e-9)
    near((500 / 22 + 18 / 22), 23.55, 0.01)
    near(300 / 8 + 6 / 22, 37.77, 0.01)
    local short = Roads.route(0, 0, 300, 0, { objective = "short" })
    local fast = Roads.route(0, 0, 300, 0, { objective = "fast" })
    near(short.length, 300, 0.01) near(fast.length, 500, 0.01)
    -- Highways cost 4 times: the fast way is all highway, so avoiding them goes the slow way.
    near(cheapest(a, b, { objective = "short", avoidHighways = true }), 300, 1e-9)
    eq(cheapest(a, b, { objective = "short", avoidHighways = true, soft = { [Roads.edges[1].id] = true } }) > 300, true)
    -- A hard area on the slow road shuts it; one on the fast way's far corner leaves the slow.
    near(cheapest(a, b, { objective = "short", areas = { { x = 150, y = 0, r = 5, hard = true } } }), 500, 1e-9)
    eq(cheapest(a, b, { objective = "short", areas = { { x = 150, y = 0, r = 5, hard = true }, { x = 150, y = 100, r = 5, hard = true } } }), math.huge)
    -- Fewest zombies: risk 1 at the four inside points of the slow road's six samples (every 60
    -- tiles), 0 on the others: 300 * (1 + 6 * 4 / 6) = 1500 against 500 for the long way.
    local risk = function(x, y) return y < 1 and x > 1 and x < 299 and 1 or 0 end
    near(cheapest(a, b, { objective = "quiet", risk = risk }), 500, 1e-9)
    local viaRisk = Roads.route(0, 0, 300, 0, { objective = "quiet", risk = risk })
    near(viaRisk.length, 500, 0.01)
    -- Fuel is the length times the fuel per tile.
    near(cheapest(a, b, { objective = "fuel" }), 300 * FUEL_PER_TILE, 1e-9)
end)

test("shortest matches the oracle on random towns", function() run(function() return { objective = "short" } end, "short", 6, 25) end)
test("fastest matches the oracle on random towns", function() run(function() return { objective = "fast" } end, "fast", 6, 25) end)
test("least fuel matches the oracle on random towns", function() run(function() return { objective = "fuel" } end, "fuel", 6, 25) end)

test("fewest zombies matches the oracle: the map's danger, then also the player's sightings, then sightings alone", function()
    run(function() return { objective = "quiet", risk = function(x, y) return (x + y) / 1000 end } end, "quiet-map", 6, 20)
    -- A part of the map where the danger cannot be read counts as half, not as nothing.
    run(function() return { objective = "quiet", risk = function(x, y) if x > 200 and y > 150 then return nil end return (x + y) / 2000 end } end, "quiet-unknown", 6, 20)
    run(function() return { objective = "quiet", risk = function(x, y) return y / 800 end, sighted = function(x, y) if x < 180 then return 0.8 end return nil end } end, "quiet-sighted", 6, 20)
    run(function() return { objective = "quiet", sighted = function(x, y) if y > 200 then return 0.9 end return nil end } end, "quiet-seenonly", 6, 20)
end)

test("never roads are not driven, and a destination they cut off has no route", function()
    run(function(t)
        local rng = function(n) return math.random(n) end
        return { objective = "short", avoid = some(edgesWhere(function() return true end), 4 + t % 5, rng) }
    end, "never-short", 6, 30)
    run(function(t)
        local rng = function(n) return math.random(n) end
        return { objective = "fast", avoid = some(edgesWhere(function() return true end), 6 + t % 6, rng) }
    end, "never-fast", 6, 30)
    eq(noway > 0, true, "some cases were cut off entirely: " .. noway)
end)

test("hard areas are not entered, soft ones cost more, and the two are not confused", function()
    run(function(t)
        local x, y = math.random(0, 400), math.random(0, 430)
        return { objective = "short", areas = { { x = x, y = y, r = 25 + math.random(0, 40), hard = true } } }
    end, "hard-area", 6, 30)
    run(function(t)
        return { objective = "fast", areas = { { x = math.random(0, 400), y = math.random(0, 430), r = 40, hard = true }, { x = math.random(0, 400), y = math.random(0, 430), r = 60 } } }
    end, "hard-and-soft", 6, 30)
    run(function(t) return { objective = "short", areas = { { x = math.random(0, 400), y = math.random(0, 430), r = 70 } } } end, "soft-area", 6, 20)
end)

test("highways avoided, roads avoided if possible and roads preferred are costs the oracle prices the same way", function()
    run(function() return { objective = "short", avoidHighways = true } end, "highways", 6, 25)
    run(function(t) return { objective = "fast", avoidHighways = true, soft = some(edgesWhere(function() return true end), 6, math.random) } end, "soft-roads", 6, 25)
    run(function(t) return { objective = "short", prefer = some(edgesWhere(function() return true end), 5, math.random) } end, "prefer", 6, 25)
end)

test("everything together: every objective with never roads, hard and soft areas and avoided highways", function()
    for _, objective in ipairs({ "short", "fast", "fuel", "quiet" }) do
        run(function(t)
            return { objective = objective, avoidHighways = t % 2 == 0, avoid = some(edgesWhere(function() return true end), 3, math.random),
                areas = { { x = math.random(0, 400), y = math.random(0, 430), r = 45, hard = true }, { x = math.random(0, 400), y = math.random(0, 430), r = 50 } },
                risk = objective == "quiet" and function(x, y) return x / 900 end or nil }
        end, "all-" .. objective, 6, 25)
    end
end)

test("the comparison was not hollow: most cases were compared", function()
    io.write(string.format("route oracle: %d routes compared, %d cut off by the rules and refused, %d left out\n", compared, noway, skipped))
    eq(compared > 1500, true, "compared " .. compared)
    eq(skipped < compared / 4, true, "left out " .. skipped)
end)

io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
