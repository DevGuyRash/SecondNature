
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near
local Roads = require "SecondNature/Map/Roads"
local Route = require "SecondNature/Map/Route"
T.quietLog()
-- The frozen reference search (tests/map/fixtures/junction_search.lua) is spliced into this module's own source in place of
-- its search: that needs the file system and loadstring, so plain Lua only.
local baseline
if T.isPlain then
    local function read(path) local f = assert(io.open(path)) local s = f:read("*a") f:close() return s end
    local source = read("mods/SecondNature/common/media/lua/client/SecondNature/Map/Roads.lua")
    local a = assert(source:find("local function searcher(", 1, true))
    local b = assert(source:find("\nlocal function emit(", a, true))
    baseline = assert(loadstring(source:sub(1, a - 1) .. read("tests/map/fixtures/junction_search.lua") .. source:sub(b)))()
end
local seed = 9231
local function random(n) seed = seed * 16807 % 2147483647 return seed % n + 1 end
local function graph(n)
    local raw = {}
    for y = 0, n - 1 do for x = 0, n - 1 do
        if x < n - 1 and (y == 0 or random(4) > 1) then raw[#raw + 1] = T.street("h" .. x .. "/" .. y, 6, x * 100, y * 100, (x + 1) * 100, y * 100) end
        if y < n - 1 and (x == n - 1 or random(4) > 1) then raw[#raw + 1] = T.street("v" .. x .. "/" .. y, 6, x * 100, y * 100, x * 100, (y + 1) * 100) end
    end end
    return raw
end
local function bytes(r)
    if not r then return "nil" end
    local out = { string.format("%.17g/%.17g/%.17g/%.17g", r.cost, r.length, r.startGap, r.endGap), table.concat(r.pts, ","), table.concat(r.driven, ",") }
    for _, road in ipairs(r.roads) do out[#out + 1] = road.street.name .. "/" .. road.from .. "/" .. road.to end
    return table.concat(out, "|")
end
test("zero policy is byte-identical to frozen junction search on 300 random graphs", function()
    if not T.isPlain then T.skip("splices the module's source into the frozen search: plain Lua only") end
    for i = 1, 300 do
        local raw = graph(random(4) + 2)
        Roads.build(raw) baseline.build(raw)
        local n = #Roads.nodes
        local f, t = Roads.nodes[random(n)], Roads.nodes[random(n)]
        local opts = { objective = i % 2 == 0 and "fast" or "short", avoid = {}, prefer = {} }
        for _, e in ipairs(Roads.edges) do if random(12) == 1 then opts.avoid[e.id] = true elseif random(9) == 1 then opts.prefer[e.id] = true end end
        local old, why = baseline.route(f.x, f.y, t.x, t.y, opts)
        opts.turns = { straight = 0, slight = 0, turn = 0, sharp = 0, uturn = 0, noUturn = false }
        local now, reason = Roads.route(f.x, f.y, t.x, t.y, opts)
        eq(bytes(now), bytes(old), "graph " .. i) eq(reason, why)
    end
    print("default equivalence: 300 random graphs, identical cost and serialized route")
end)

-- Exhaust every path without a repeated directed edge. With nonnegative costs an
-- optimal walk never needs a repeated directed state; junction revisits ARE allowed.
local function oracle(start, goal, turns, incoming, avoid, required, requiredDir, outgoing, perTile)
    local best, used = math.huge, {}
    local function visit(n, previous, cost, passed)
        if cost >= best then return end
        if n == goal and (not required or passed) then
            if not outgoing then best = cost return end
            local e, dir = outgoing.edge, outgoing.dir
            if not (previous and previous.edge == e and previous.dir ~= dir and turns.noUturn) then
                local extra = 0
                if previous then
                    local p = previous.edge
                    local ax, ay = (p.b.x - p.a.x) * (previous.dir == 1 and 1 or -1), (p.b.y - p.a.y) * (previous.dir == 1 and 1 or -1)
                    local bx, by = (e.b.x - e.a.x) * (dir == 1 and 1 or -1), (e.b.y - e.a.y) * (dir == 1 and 1 or -1)
                    local angle = math.acos(math.max(-1, math.min(1, (ax * bx + ay * by) / math.sqrt((ax*ax+ay*ay)*(bx*bx+by*by))))) * 180 / math.pi
                    extra = turns[angle <= 15 and "straight" or angle <= 45 and "slight" or angle <= 120 and "turn" or angle <= 165 and "sharp" or "uturn"]
                end
                best = math.min(best, cost + extra)
            end
        end
        for _, e in ipairs(n.edges) do
            local dir, other = e.a == n and 1 or 2, e.a == n and e.b or e.a
            local id = e.id .. "/" .. dir .. tostring(passed)
            if not used[id] and not (avoid and avoid[e.id]) then
                local extra = 0
                local banned = previous and previous.edge == e and previous.dir ~= dir and turns.noUturn
                if previous then
                    local p = previous.edge
                    local prevNode = previous.dir == 1 and p.a or p.b
                    local dx, dy = n.x - prevNode.x, n.y - prevNode.y
                    local ex, ey = other.x - n.x, other.y - n.y
                    local angle = math.acos(math.max(-1, math.min(1, (dx * ex + dy * ey) / math.sqrt((dx * dx + dy * dy) * (ex * ex + ey * ey))))) * 180 / math.pi
                    local class = angle <= 15 and "straight" or angle <= 45 and "slight" or angle <= 120 and "turn" or angle <= 165 and "sharp" or "uturn"
                    extra = turns[class]
                end
                if not banned then used[id] = true visit(other, { edge = e, dir = dir }, cost + e.length * (perTile or 1) + extra, passed or (e == required and dir == requiredDir)) used[id] = nil end
            end
        end
    end
    visit(start, incoming, 0, false)
    return best
end
-- Every way between two points as the PRD's rules state them: off the road to a stretch near each (3 a tile; the router's
-- own list of stretches near a point, Roads.near), along it to a junction, then the exhaustive walk. A point exactly on a
-- junction begins or ends the walk there with no stretch arrived by (a stop is not a junction: nothing is charged leaving
-- or reaching it), and two points on one stretch may also go straight along it.
local function connected(fx, fy, tx, ty, turns, required, requiredDir)
    local want = math.huge
    for _, a in ipairs(Roads.near(fx, fy)) do for _, b in ipairs(Roads.near(tx, ty)) do
        if not required and a.edge == b.edge and math.abs(a.at - b.at) > 0.01 then want = math.min(want, 3 * (a.d + b.d) + math.abs(a.at - b.at)) end
        for dir = 1, 2 do for exit = 1, 2 do
            local n = dir == 1 and a.edge.b or a.edge.a
            local g = exit == 1 and b.edge.a or b.edge.b
            local first = dir == 1 and a.edge.length - a.at or a.at
            local last = exit == 1 and b.at or b.edge.length - b.at
            local c = oracle(n, g, turns, first > 0.01 and { edge = a.edge, dir = dir } or nil, nil, required, requiredDir, last > 0.01 and { edge = b.edge, dir = exit } or nil)
            want = math.min(want, first + last + 3 * (a.d + b.d) + c)
        end end
    end end
    return want
end
test("directed search matches exhaustive walks on 200 small random graphs", function()
    for i = 1, 200 do
        Roads.build(graph(3))
        local f, t = Roads.nodes[1], Roads.nodes[#Roads.nodes]
        local turns = { straight = random(5), slight = random(15), turn = random(90), sharp = random(150), uturn = random(200), noUturn = i % 2 == 0 }
        local r = Roads.route(f.x, f.y, t.x, t.y, { objective = "short", turns = turns })
        -- Both ends are junctions; a road near either end that is not joined to it is reached off the road.
        local want = connected(f.x, f.y, t.x, t.y, turns)
        if want == math.huge then eq(r, nil) else near(assert(r, "graph " .. i).cost, want, 1e-6) end
    end
    print("turn oracle: 200 random graphs, exhaustive directed-state walks agree")
end)
test("required-road joins match exhaustive constrained walks", function()
    for i = 1, 60 do
        Roads.build(graph(3))
        local f, t, via = Roads.nodes[1], Roads.nodes[#Roads.nodes], Roads.edges[random(#Roads.edges)]
        local dir = random(2)
        local turns = { straight = 0, slight = 7, turn = 53, sharp = 89, uturn = 131, noUturn = i % 2 == 0 }
        local step, out = Roads.routeJob(f.x, f.y, t.x, t.y, { objective = "short", turns = turns }, { via }, { dir })
        while not step() do end
        -- A required stretch is driven whole, between its junctions (a part of it on the way off or onto the road is not it).
        local want = connected(f.x, f.y, t.x, t.y, turns, via, dir)
        if want == math.huge then eq(out.route, nil) else near(assert(out.route).cost, want, 1e-6) end
    end
    print("required-road oracle: 60 random graphs, exhaustive constrained walks agree")
end)
test("required reversal at a junction is refused, not silently relaxed", function()
    Roads.build({ T.street("dead end", 6, 0, 0, 100, 0) })
    local e = Roads.edges[1]
    local step, out = Roads.routeJob(0, 0, 0, 0, { turns = { noUturn = true } }, { e }, { 1 })
    while not step() do end
    eq(out.route, nil) eq(out.why, "no route under turn rules")
    local r = Roads.route(0, 0, 0, 0, { turns = { uturn = 37 } }, { e })
    near(assert(r).cost, 237)
end)
test("previous arrival changes invalidate the next leg; unchanged arrivals reuse", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0), T.street("side", 6, 100, -100, 100, 100) })
    local x, y = 0, 0
    Route.env = { position = function() return x, y end, driving = function() return true end }
    Route.turns = { turn = 40, noUturn = true }
    Route.goTo({ name = "join", x = 100, y = 0 })
    Route.addStop({ name = "end", x = 200, y = 0 }, "last")
    Route.plan.objective = "short" Route.calculate("short")
    local old = Route.legs[2]
    Route.calculate("same") eq(Route.legs[2], old)
    x, y = 100, -100
    Route.calculate("changed arrival")
    assert(Route.legs[2] ~= old)
    near(Route.legs[2].cost, 140)
    near(Route.rework(Route.legs[2]).cost, 140)
    local preview
    Route.preview(function() Route.plan.objective = "fast" return true end, function(p) preview = p end)
    near(assert(preview).legs[2].cost, 100 * 22 / 12 + 6 + 40, 1e-6)
    Route.cancelPreview()
end)
test("scoped recalculation recomputes the selected leg even with identical inputs", function()
    for _, turns in ipairs({ {}, { turn = 40, noUturn = true } }) do
        Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0) })
        local x = 0
        Route.env = { position = function() return x, 0 end, driving = function() return true end }
        Route.turns = turns
        Route.goTo({ name = "join", x = 100, y = 0 })
        Route.addStop({ name = "end", x = 200, y = 0 }, "last")
        Route.plan.objective = "short" Route.calculate("short")
        local first, second = Route.legs[1], Route.legs[2]
        eq(Route.recalculate(Route.plan.stops[1], false), true)
        assert(Route.legs[1] ~= first, "the selected leg must be searched again")
        near(Route.legs[1].cost, 100)
        eq(Route.legs[2], second, "unchanged incoming heading keeps the downstream leg")
        local kept = Route.legs[1]
        x = 200
        Route.recalculate(Route.plan.stops[2], false)
        eq(Route.legs[1], kept, "an unselected earlier leg stays as it was despite the moved origin")
        assert(Route.legs[2] ~= second, "a selected later leg must also be searched again")
        near(Route.legs[2].cost, 100)
    end
end)
test("scoped changed arrival allows a stop reversal just as full recalculation does", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0) })
    local x = 0
    Route.env = { position = function() return x, 0 end, driving = function() return true end }
    Route.turns = { noUturn = true, uturn = 37 }
    Route.goTo({ name = "join", x = 100, y = 0 })
    Route.addStop({ name = "end", x = 200, y = 0 }, "last")
    Route.addStop({ name = "beyond", x = 300, y = 0 }, "last")
    Route.plan.objective = "short" Route.calculate("short")
    near(Route.legs[1].cost, 100) near(Route.legs[2].cost, 100)
    local second, third = Route.legs[2], Route.legs[3]
    x = 200
    Route.recalculate(Route.plan.stops[1], false)
    near(Route.legs[1].cost, 100)
    assert(Route.legs[2] ~= second)
    -- Stops permit a reversal, including under the junction-only ban.
    near(Route.legs[2].cost, 137)
    eq(Route.legs[3], third)
    Route.calculate("full")
    near(Route.legs[2].cost, 137)
    near(Route.legs[3].cost, 100)
end)
test("scoped side arrival charges the downstream turn and stops propagating at unchanged headings", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0), T.street("side", 6, 100, -100, 100, 100) })
    local x, y = 0, 0
    Route.env = { position = function() return x, y end, driving = function() return true end }
    Route.turns = { turn = 40, noUturn = true }
    Route.goTo({ name = "join", x = 100, y = 0 })
    Route.addStop({ name = "end", x = 200, y = 0 }, "last")
    Route.addStop({ name = "beyond", x = 300, y = 0 }, "last")
    Route.plan.objective = "short" Route.calculate("short")
    local second, third = Route.legs[2], Route.legs[3]
    near(second.cost, 100)
    local advance, finish
    Route.env.later = function(step, done) advance, finish = step, done end
    x, y = 100, -100
    local logger = T.quietLog()
    logger:setLevel("normal")
    Route.recalculate(Route.plan.stops[1], false)
    eq(Route.busy, true) eq(Route.legs[2].waiting, nil)
    while not advance() do end
    finish()
    eq(Route.busy, false)
    assert(#logger:recent(50, "leg.arriving.heading.changed") > 0, "the heading change is logged")
    logger:setLevel("off")
    assert(Route.legs[2] ~= second)
    -- 100 tiles east plus one right-angle turn at 40 cost units.
    near(Route.legs[2].cost, 140) near(Route.legs[2].length, 100)
    eq(Route.legs[3], third) near(third.cost, 100)
    eq(third.waiting, nil)
    Route.env.later = nil
    Route.calculate("full")
    near(Route.legs[2].cost, 140)
end)
test("scoped recalculation with turn rules off keeps downstream legs after a heading change", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0) })
    local x = 0
    Route.env = { position = function() return x, 0 end, driving = function() return true end }
    Route.turns = {}
    Route.goTo({ name = "join", x = 100, y = 0 })
    Route.addStop({ name = "end", x = 200, y = 0 }, "last")
    Route.plan.objective = "short" Route.calculate("short")
    local second = Route.legs[2]
    x = 200
    Route.recalculate(Route.plan.stops[1], false)
    eq(Route.legs[2], second) near(second.cost, 100)
end)
test("angle classes use endpoint tangents and explicit cost units", function()
    for _, case in ipairs({ { 0, 2 }, { 30, 3 }, { 90, 5 }, { 150, 7 }, { 175, 11 } }) do
        local angle = case[1] * math.pi / 180
        local x, y = 100 * math.cos(angle), 100 * math.sin(angle)
        Roads.build({ T.street("in", 6, -100, 0, 0, 0), T.street("out", 6, 0, 0, x, y) })
        local incoming
        for _, e in ipairs(Roads.edges) do if e.street.name == "in" then incoming = { edge = e, dir = 1 } end end
        local r = Roads.route(0, 0, x, y, { objective = "short", incoming = incoming,
            turns = { straight = 2, slight = 3, turn = 5, sharp = 7, uturn = 11 } })
        near(assert(r).cost, 100 + case[2], 1e-6)
    end
end)
test("curved stretch costs use the arriving tangent rather than its chord", function()
    Roads.build({ T.street("bend", 6, -100, -100, -100, 0, 0, 0), T.street("exit", 6, 0, 0, 100, 0) })
    local incoming
    for _, e in ipairs(Roads.edges) do if e.street.name == "bend" then incoming = { edge = e, dir = 1 } end end
    local r = Roads.route(0, 0, 100, 0, { objective = "short", incoming = incoming, turns = { straight = 7, slight = 71, turn = 113 } })
    near(assert(r).cost, 107, 1e-6)
end)
test("partial required stretches continue without a junction charge and reverse only at a junction", function()
    Roads.build({ T.street("line", 6, 0, 0, 100, 0) })
    local e = Roads.edges[1]
    local function run(target, turns)
        local step, out = Roads.routeJob(0, 0, target, 0, { objective = "short", turns = turns }, { e }, { 1 }, { { 20, 60 } })
        while not step() do end
        return out.route
    end
    local forward = assert(run(80, { straight = 7, noUturn = true }))
    near(forward.cost, 80) near(forward.length, 80)
    eq(run(20, { noUturn = true }), nil)
    local reverse = assert(run(20, { uturn = 37 }))
    near(reverse.cost, 217) near(reverse.length, 180)
end)
local function instructions(fn)
    if not T.isPlain then T.skip("counts instructions with debug.sethook: plain Lua only") end
    local n = 0
    debug.sethook(function() n = n + 1 end, "", 1)
    local ok, done = pcall(fn)
    debug.sethook()
    assert(ok, done)
    return n, done
end
test("directed search work steps stay bounded as the grid grows", function()
    local previous
    for _, size in ipairs({ 6, 12, 24 }) do
        local raw = {}
        for i = 0, size - 1 do
            raw[#raw + 1] = T.street("h" .. i, 6, 0, i * 100, (size - 1) * 100, i * 100)
            raw[#raw + 1] = T.street("v" .. i, 6, i * 100, 0, i * 100, (size - 1) * 100)
        end
        Roads.build(raw)
        local step, out = Roads.routeJob(0, 0, (size - 1) * 100, (size - 1) * 100,
            { objective = "short", turns = { turn = 23, noUturn = true } })
        local most, last, steps = 0, 0, 0
        while true do
            local count, done = instructions(step)
            steps = steps + 1
            if done then last = count break end
            most = math.max(most, count)
        end
        near(assert(out.route).cost, (size - 1) * 200 + 23, 1e-6)
        if previous then assert(most / previous < 1.7, "busiest step grows faster than heap depth") end
        previous = most
        print(string.format("turn steps: %d junctions, %d directed states, %d steps, busiest %d instructions, final %d", #Roads.nodes, #Roads.edges * 2, steps, most, last))
    end
end)
test("invalid turn costs fail at the boundary", function()
    eq(pcall(Roads.turnOptions, false), false)
    for _, n in ipairs({ -1, math.huge, 0 / 0, "4", false }) do eq(pcall(Roads.turnOptions, { turn = n }), false) end
end)
test("mid-road stops reverse freely with a U-turn charge, including under noUturn", function()
    Roads.build({ T.street("line", 6, 0, 0, 300, 0) })
    local e = Roads.edges[1]
    for _, ban in ipairs({ false, true }) do
        local opts = { objective = "short", incoming = { edge = e, dir = 1 }, turns = { turn = 1, uturn = 37, noUturn = ban } }
        local r = assert(Roads.route(200, 0, 100, 0, opts))
        near(r.cost, 137) near(r.length, 100)
        near(assert(Roads.route(100, 0, 200, 0, opts)).cost, 100)
    end
    Route.env = { position = function() return 0, 0 end, driving = function() return false end }
    Route.turns = { uturn = 999, noUturn = true }
    Route.goTo({ name = "far", x = 2000, y = 0 })
    eq(Route.legs[1].input.incoming, nil)
    assert(not Route.legs[1].turnAware)
end)
test("a stretch arrived by that does not end at the start junction is priced as a heading there, not as that stretch", function()
    Roads.build({ T.street("line", 6, 0, 0, 300, 0) })
    local r = assert(Roads.route(0, 0, 300, 0, { objective = "short", incoming = { edge = Roads.edges[1], dir = 1 }, turns = { noUturn = true, turn = 1 } }))
    near(r.cost, 300)
end)
test("empty allowed seed sets finish before exploring the connected network", function()
    local raw = { T.street("start", 6, 0, 0, 100, 0), T.street("end", 6, 1000, 0, 1100, 0) }
    for i = 1, 80 do raw[#raw + 1] = T.street("branch" .. i, 6, i*100, 100, (i+1)*100, 100) end
    Roads.build(raw)
    for _, x in ipairs({ 25, 1075 }) do
        local avoid = {}
        for _, h in ipairs(Roads.near(x, 0)) do avoid[h.edge.id] = true end
        local step, out = Roads.routeJob(25, 0, 1075, 0, { avoid = avoid, turns = { turn = 1 } })
        local steps = 0
        repeat steps = steps + 1 until step()
        eq(out.route, nil) assert(steps < 25, steps)
    end
end)
test("a direct mid-road incumbent cuts off distant exploration", function()
    local raw = { T.street("row", 6, 0, 0, 100, 0) }
    for i = 0, 100 do raw[#raw + 1] = T.street("long" .. i, 6, -i*100, 0, -(i+1)*100, 0) end
    Roads.build(raw)
    local step, out = Roads.routeJob(20, 0, 80, 0, { objective = "short", turns = { turn = 1 } })
    local steps = 0
    repeat steps = steps + 1 until step()
    near(assert(out.route).cost, 60)
    assert(steps < 25, steps)
end)
test("straight-line bound leaves branches pointing away from the goal unexplored", function()
    local raw = { T.street("goal", 6, 0, 0, 1000, 0) }
    for i = 1, 80 do raw[#raw + 1] = T.street("away" .. i, 6, 0, 0, -500, i * 20) end
    Roads.build(raw)
    local step, out = Roads.routeJob(0, 0, 1000, 0, { objective = "short", turns = { turn = 1 } })
    local steps = 0
    repeat steps = steps + 1 until step()
    near(assert(out.route).cost, 1000)
    assert(steps < 30, steps)
end)
test("exhaustive connectors cover mid-road endpoints, nearby roads, same road and quiet costs", function()
    for i = 1, 80 do
        Roads.build({ T.street("bottom", 6, 0, 0, 100, 0), T.street("top", 6, 0, 8, 100, 8), T.street("left", 6, 0, 0, 0, 8), T.street("right", 6, 100, 0, 100, 8) })
        local fx, fy, tx, ty = 10 + random(30), random(7), 60 + random(30), random(7)
        if i % 3 == 0 then
            Roads.build(graph(3))
            local a, b = Roads.edges[1], Roads.edges[#Roads.edges]
            fx, fy = a.a.x * 0.7 + a.b.x * 0.3, a.a.y * 0.7 + a.b.y * 0.3
            tx, ty = b.a.x * 0.3 + b.b.x * 0.7, b.a.y * 0.3 + b.b.y * 0.7
        end
        local turns = { straight = random(4), slight = 7, turn = 13, sharp = 19, uturn = 31, noUturn = i % 2 == 0 }
        local quiet, want = i % 2 == 0, math.huge
        -- Constant risk 1/4 means each driven tile costs 1 + 6/4 = 2.5.
        local per = quiet and 2.5 or 1
        for _, a in ipairs(Roads.near(fx, fy)) do for _, b in ipairs(Roads.near(tx, ty)) do
            if a.edge == b.edge then want = math.min(want, 3*(a.d+b.d) + math.abs(a.at-b.at)*per) end
            for dir = 1, 2 do for exit = 1, 2 do
                local n = dir == 1 and a.edge.b or a.edge.a
                local g = exit == 1 and b.edge.a or b.edge.b
                local first = (dir == 1 and a.edge.length-a.at or a.at)*per
                local last = (exit == 1 and b.at or b.edge.length-b.at)*per
                local c = oracle(n, g, turns, { edge = a.edge, dir = dir }, nil, nil, nil, { edge = b.edge, dir = exit }, per)
                want = math.min(want, first + last + 3*(a.d+b.d) + c)
            end end
        end end
        local r = assert(Roads.route(fx, fy, tx, ty, { objective = quiet and "quiet" or "short", risk = function() return 0.25 end, turns = turns }))
        near(r.cost, want, 1e-6)
    end
end)
test("retained and reused legs refresh plan references, totals and preparation", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0), T.street("cross", 6, 100, -100, 100, 100) })
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = { turn = 1 }
    Route.goTo({ name = "first", x = 100, y = 0 })
    Route.addStop({ name = "last", x = 200, y = 0 }, "last")
    Route.chooseRoad(Roads.at(50, 0, 5), "use", "E")
    Route.plan.objective = "short" Route.calculate("setup")
    local copy = require("SecondNature/Core/Lang/Tables").copy
    for _, scoped in ipairs({ false, true }) do
        local old = Route.legs[1]
        old.boxes, old.missing = nil, true
        Route.plan = copy(Route.plan)
        local serial = Route.legSerial
        if scoped then Route.recalculate(Route.plan.stops[2], false) else Route.calculate("copied plan") end
        eq(Route.legs[1], old)
        eq(old.stop, Route.plan.stops[1])
        eq(old.vias[1], Route.plan.vias[1])
        eq(old.missing, false)
        assert(old.boxes) assert(Route.legSerial > serial)
        near(Route.length, 200)
    end
end)
test("an approach-only leg keeps its incoming heading without whole-leg inputs", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0), T.street("cross", 6, 100, -100, 100, 100) })
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = { turn = 1 }
    Route.goTo({ name = "first", x = 200, y = 0 })
    Route.addStop({ name = "last", x = 300, y = 0 }, "last")
    Route.chooseRoad(Roads.at(50, 0, 5), "use", "E")
    eq(Route.recalculateApproach(Route.plan.stops[1]), true)
    local leg = Route.legs[1]
    eq(leg.input, nil)
    Route.recalculate(Route.plan.stops[2], false)
    eq(Route.legs[1], leg)
end)
test("a road entry whose kept boundary has no heading known is worked out whole from the leg's own start", function()
    -- Before, the way to the road was searched from the kept boundary with no heading (never the leg start's). A kept part
    -- with no arriving stretch was not worked out under the rules as they are (Opus's re-review), so now the whole leg is
    -- worked out again, from its own start with the heading it starts with.
    local raw = { T.street("row", 6, 0, 0, 500, 0) }
    for x = 100, 400, 100 do raw[#raw+1] = T.street("cross" .. x, 6, x, -100, x, 100) end
    Roads.build(raw)
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = { turn = 1 }
    Route.goTo({ name = "first", x = 100, y = 0 })
    Route.addStop({ name = "last", x = 500, y = 0 }, "last")
    local a, b = Roads.at(150, 0, 5), Roads.at(350, 0, 5)
    Route.chooseRoad(a, "use", "E") Route.chooseRoad(b, "use", "E")
    local leg = Route.legs[2]
    assert(leg.incoming)
    leg.viaArrivals = nil
    local original, captured, incoming = Roads.routeJob, false, false
    Roads.routeJob = function(x, y, tx, ty, opts, ...)
        captured, incoming = true, opts.incoming
        return original(x, y, tx, ty, opts, ...)
    end
    local ok = Route.recalculateRoadApproach(b)
    Roads.routeJob = original
    eq(ok, true)
    eq(captured, true) eq(incoming, leg.incoming, "the heading the leg starts with, not none from the boundary")
    assert(Route.legs[2].input, "made whole, from its own inputs")
    local kept = Route.legs[2]
    Route.recalculate(Route.plan.stops[1], false)
    eq(Route.legs[2], kept)
end)
test("with turn rules off, a kept leg keeps its own missing chosen road after a scoped recalculation (as before NAV-23)", function()
    -- The Opus review's case: the chosen road is lost, so leg 2 is made without it (missing); the road comes back and only
    -- stop 1 is recalculated. Leg 2 was not routed again, so it still goes without the road: missing stays true.
    local withSide = { T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0), T.street("side", 6, 200, -100, 200, 100) }
    local noSide = { T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0) }
    Roads.build(withSide)
    local env, turns = Route.env, Route.turns
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = {}
    Route.clear()
    Route.goTo({ name = "a", x = 100, y = 0 })
    Route.addStop({ name = "c", x = 300, y = 0 }, "last")
    Route.chooseRoad(Roads.at(200, 50, 5), "use", nil, nil, Route.plan.stops[2])
    Route.plan.objective = "short"
    Roads.build(noSide) Route.calculate("lost")
    eq(Route.legs[2].missing, true, "made without the lost road")
    Roads.build(withSide)
    Route.recalculate(Route.plan.stops[1], false)
    eq(Route.legs[2].missing, true, "kept, so still without it")
    Route.env, Route.turns = env, turns
    Route.clear()
end)

-- The blockers to switching the rules on (Opus review of eec7bd1, GPT review of 596a3c4) --------------------------------
local logger = T.quietLog()
-- What the module logs while `fn` runs (at the detailed level), as the text of the lines after a marker of its own.
local function logged(fn)
    logger:setLevel("detailed")
    logger:event("test.mark", {})
    local ok, err = pcall(fn)
    local lines = logger:recent(200)
    logger:setLevel("off")
    assert(ok, err)
    local from = 1
    for i, line in ipairs(lines) do if line:find(" test.mark", 1, true) then from = i + 1 end end
    return table.concat(lines, "\n", from)
end
local function edgeNamed(name, test_)
    for _, e in ipairs(Roads.edges) do if e.street.name == name and (not test_ or test_(e)) then return e end end
end
-- The direction along a stretch that arrives at the point (x, y): 1 when its end b is there.
local function toward(e, x, y) return (e.b.x == x and e.b.y == y) and 1 or 2 end
-- A row of three junctions (crossing spurs at 100, 200, 300) on one road from 0 to 400.
local function crossRow()
    Roads.build({ T.street("row", 6, 0, 0, 400, 0), T.street("c100", 6, 100, -50, 100, 50), T.street("c200", 6, 200, -50, 200, 50), T.street("c300", 6, 300, -50, 300, 50) })
end

test("a stop exactly on a junction or a road end may turn round there, charged a U-turn, even under noUturn", function()
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0), T.street("side", 6, 100, -100, 100, 100) })
    local west = edgeNamed("row", function(e) return math.max(e.a.x, e.b.x) <= 100 end)
    local turns = { turn = 5, uturn = 37, noUturn = true }
    -- At the junction (100,0), reached eastbound, back west to (0,0): no loop exists, so 100 tiles and the U-turn, 37.
    local r = assert(Roads.route(100, 0, 0, 0, { objective = "short", incoming = { edge = west, dir = toward(west, 100, 0) }, turns = turns }))
    near(r.cost, 137) near(r.length, 100)
    -- At the road end (100,100), reached going +y: back to the junction, 100, the U-turn, 37, a right angle there onto the
    -- row, 5, then 100 to (200,0): 242.
    local up = edgeNamed("side", function(e) return math.max(e.a.y, e.b.y) == 100 end)
    r = assert(Roads.route(100, 100, 200, 0, { objective = "short", incoming = { edge = up, dir = toward(up, 100, 100) }, turns = turns }))
    near(r.cost, 242) near(r.length, 200)
    -- Through the route: a stop on the junction, then back to the start. Leg 2 is 100 plus the U-turn.
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = turns
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "junction", x = 100, y = 0 })
    Route.addStop({ name = "home", x = 0, y = 0 }, "last")
    near(Route.legs[1].cost, 100) near(Route.legs[2].cost, 137)
    eq(Route.legs[2].direct, nil)
    -- A junction passed on the way is still a junction: a required stretch turned back on at its end is refused (above).
end)

test("turning round at a stop cannot be had free through a road beside it", function()
    -- A block 300 long and 8 deep. The stop (200,0) on the bottom road was reached eastbound; the next stop is (100,8) on
    -- the top road. Back along the bottom: 100, 8 off the road at the end (x3 = 24) and the U-turn 50 = 174. Onto the top
    -- road westward: 8 off the road at the start (24), 100, and the change of heading from east to west, a U-turn, 50 = 174.
    -- Round the block east: 100 + 8 + 200 and two right angles of 1 = 310. Before, the top road went free: 124.
    Roads.build({ T.street("bottom", 6, 0, 0, 300, 0), T.street("top", 6, 0, 8, 300, 8), T.street("left", 6, 0, 0, 0, 8), T.street("right", 6, 300, 0, 300, 8) })
    local bottom = edgeNamed("bottom")
    local opts = { objective = "short", incoming = { edge = bottom, dir = toward(bottom, 300, 0) }, turns = { turn = 1, uturn = 50, noUturn = true } }
    near(assert(Roads.route(200, 0, 100, 8, opts)).cost, 174)
    -- Going on eastward to (280,8) by the top road: 24 off the road, 80, straight on: 104 (no charge for going on).
    near(assert(Roads.route(200, 0, 280, 8, opts)).cost, 104)
    -- With a heading and no stretch (the vehicle's own) it is the same.
    opts.incoming = { vx = 1, vy = 0 }
    near(assert(Roads.route(200, 0, 100, 8, opts)).cost, 174)
end)

-- The class of a change of heading, worked out here from the PRD's angles, not taken from the router.
local function classOf(ax, ay, bx, by)
    local angle = math.acos(math.max(-1, math.min(1, (ax * bx + ay * by) / math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by))))) * 180 / math.pi
    return angle <= 15 and "straight" or angle <= 45 and "slight" or angle <= 120 and "turn" or angle <= 165 and "sharp" or "uturn"
end
local function along(e, dir) local s = dir == 1 and 1 or -1 return (e.b.x - e.a.x) * s, (e.b.y - e.a.y) * s end
test("exhaustive walks agree for a stop reached with a known heading, with a road beside it", function()
    for i = 1, 150 do
        Roads.build({ T.street("bottom", 6, 0, 0, 100, 0), T.street("top", 6, 0, 8, 100, 8), T.street("left", 6, 0, 0, 0, 8), T.street("right", 6, 100, 0, 100, 8) })
        local bottom = edgeNamed("bottom")
        -- Far enough from the ends that only the two long roads are near either point.
        local fx, tx, ty = 19 + random(61), 19 + random(61), random(7)
        -- Two points straight across the block from each other meet the road at one place: no stretch to drive (a
        -- straight line, "no road to follow", with the rules on or off), so they are kept apart.
        if math.abs(tx - fx) < 2 then tx = fx < 50 and fx + 20 or fx - 20 end
        local turns = { straight = random(3) - 1, slight = random(9), turn = random(40), sharp = random(80), uturn = random(120), noUturn = i % 2 == 0 }
        local inc, hx, hy
        if i % 3 == 0 then
            -- Half a degree off the whole: never on a class boundary (15, 45, 120, 165), where rounding decides.
            local a = (random(360) + 0.5) * math.pi / 180
            inc = { vx = math.cos(a), vy = math.sin(a) }
            hx, hy = inc.vx, inc.vy
        else
            inc = { edge = bottom, dir = random(2) }
            hx, hy = along(bottom, inc.dir)
        end
        -- Leaving the stop part-way along a road: back along the one arrived by is a U-turn, allowed; onto any other the
        -- change of heading from the way it arrived; going on costs nothing.
        local function depart(a, dir)
            if inc.edge and a.edge == inc.edge then return dir ~= inc.dir and turns.uturn or 0 end
            local bx, by = along(a.edge, dir)
            local class = classOf(hx, hy, bx, by)
            return class == "straight" and 0 or turns[class]
        end
        local want = math.huge
        for _, a in ipairs(Roads.near(fx, 0)) do for _, b in ipairs(Roads.near(tx, ty)) do
            if a.edge == b.edge then
                local dir = b.at >= a.at and 1 or 2
                want = math.min(want, 3 * (a.d + b.d) + math.abs(a.at - b.at) + depart(a, dir))
            end
            for dir = 1, 2 do for exit = 1, 2 do
                local n = dir == 1 and a.edge.b or a.edge.a
                local g = exit == 1 and b.edge.a or b.edge.b
                local first = (dir == 1 and a.edge.length - a.at or a.at) + depart(a, dir)
                local last = exit == 1 and b.at or b.edge.length - b.at
                local c = oracle(n, g, turns, { edge = a.edge, dir = dir }, nil, nil, nil, { edge = b.edge, dir = exit })
                want = math.min(want, first + last + 3 * (a.d + b.d) + c)
            end end
        end end
        local r = assert(Roads.route(fx, 0, tx, ty, { objective = "short", incoming = inc, turns = turns }), "case " .. i)
        near(r.cost, want, 1e-6, "case " .. i)
    end
    print("stop heading oracle: 150 cases, exhaustive walks agree")
end)

test("the first leg starts with the vehicle's heading when driving, and with none on foot or standing", function()
    Roads.build({ T.street("line", 6, 0, 0, 300, 0) })
    local heading = nil
    local driving = true
    Route.env = { position = function() return 200, 0 end, driving = function() return driving end, heading = function() return heading and heading[1], heading and heading[2] end }
    Route.turns = { turn = 7, uturn = 50 }
    Route.objective = "short"
    local function leg1(h)
        heading = h
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "east end", x = 300, y = 0 })
        return Route.legs[1]
    end
    -- Travelling east: 100 straight on. Travelling west: turned round, 100 + 50. Across the road (+y): a right angle, 100 + 7.
    near(leg1({ 3, 0 }).cost, 100)
    local back = leg1({ -2, 0 })
    near(back.cost, 150) eq(back.input.incoming.deg, 180)
    assert(back.sig:find("|arrival:v180", 1, true), back.sig)
    near(leg1({ 0, 5 }).cost, 107)
    -- Not known (standing, or no reading): no charge, and said so in what the leg depends on.
    local none = leg1(nil)
    near(none.cost, 100) eq(none.input.incoming, nil)
    assert(none.sig:find("|arrival:none", 1, true), none.sig)
    -- On foot no turn rule applies.
    driving = false
    local walk = leg1({ -2, 0 })
    eq(walk.input.incoming, nil) eq(walk.turnAware, nil)
end)

test("the turn rules are blamed only when the same question without the ban has a way", function()
    -- The ban is the cause: a required stretch to a dead end and back (above, "no route under turn rules").
    Roads.build({ T.street("dead end", 6, 0, 0, 100, 0) })
    local step, out = Roads.routeJob(0, 0, 0, 0, { turns = { noUturn = true, turn = 3 } }, { Roads.edges[1] }, { 1 })
    while not step() do end
    eq(out.why, "no route under turn rules")
    -- No stretch near the end may be driven: no connected road, ban or not.
    Roads.build({ T.street("one", 6, 0, 0, 100, 0), T.street("two", 6, 100, 0, 200, 0) })
    step, out = Roads.routeJob(10, 0, 190, 0, { objective = "short", avoid = { [Roads.at(150, 0, 5).id] = true }, turns = { noUturn = true } })
    while not step() do end
    eq(out.route, nil) eq(out.why, "no connected road")
    -- The only way uses a road the player said never to use: "avoided roads", as with the rules off.
    Roads.build({ T.street("near", 6, 0, 0, 1000, 0), T.street("far", 6, 1000, 0, 2000, 0) })
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = { noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "beyond", x = 2000, y = 0 })
    Route.chooseRoad(Roads.at(1500, 0, 5), "avoid")
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads")
end)

test("legs to be searched again are not steered by, and a scoped run does not keep a leg queued for replacement", function()
    -- GPT's case: the objective changes (every leg queued), then only stop 1 is recalculated before the first run reaches
    -- the later legs. Those legs were made for the shortest way and must not be kept for the fastest.
    crossRow()
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = { turn = 40, noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "one", x = 100, y = 0 })
    Route.addStop({ name = "two", x = 200, y = 0 }, "last")
    Route.addStop({ name = "three", x = 300, y = 0 }, "last")
    local before = { Route.legs[1], Route.legs[2], Route.legs[3] }
    for k = 1, 3 do near(before[k].cost, 100) end
    local advance, finish
    Route.env.later = function(step, done) advance, finish = step, done end
    Route.setObjective("fast")
    for k = 1, 3 do eq(Route.legs[k].waiting, true, "leg " .. k .. " waits for its new search") end
    eq(Route.working(), true)
    Route.recalculate(Route.plan.stops[1], false)
    while not advance() do end
    finish()
    -- Fastest on a road 6 wide (12 tiles a second): 100 * 22 / 12 + 6 a stretch, straight on through each junction.
    for k = 1, 3 do
        assert(Route.legs[k] ~= before[k], "leg " .. k .. " searched again")
        near(Route.legs[k].cost, 100 * 22 / 12 + 6, 1e-6) eq(Route.legs[k].waiting, nil)
    end
    Route.env.later = nil
end)

test("a failed step keeps each leg that had one to keep or reuse, and makes only the others straight lines", function()
    crossRow()
    local x = 0
    Route.env = { position = function() return x, 0 end, driving = function() return true end }
    Route.turns = { turn = 40 }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "one", x = 100, y = 0 })
    Route.addStop({ name = "two", x = 200, y = 0 }, "last")
    Route.addStop({ name = "three", x = 300, y = 0 }, "last")
    local second, third = Route.legs[2], Route.legs[3]
    local advance, finish, fail
    Route.env.later = function(step, done, failed) advance, finish, fail = step, done, failed end
    -- Moved along the road: leg 1 is asked again; legs 2 and 3 only wait to see that they start the same way.
    x = 20
    Route.calculate("moved")
    eq(second.waiting, true) eq(third.waiting, true)
    local said = logged(function() fail() end)
    eq(Route.legs[1].why, "failed")
    eq(Route.legs[2], second) eq(Route.legs[3], third)
    eq(second.waiting, nil) eq(third.waiting, nil) eq(Route.busy, false)
    assert(said:find("legs.kept.after.a.failed.step", 1, true))
    -- The same for legs kept by a scoped recalculation.
    Route.env.later = nil
    Route.calculate("again")
    second, third = Route.legs[2], Route.legs[3]
    Route.env.later = function(step, done, failed) advance, finish, fail = step, done, failed end
    Route.recalculate(Route.plan.stops[1], false)
    fail()
    eq(Route.legs[2], second) eq(Route.legs[3], third)
    Route.env.later = nil
end)

test("the best leg for a road is the one whose whole route then costs least, each later leg starting the way it then would", function()
    -- The oracle: the whole route worked out once for each place the road could go (and once without it), each leg in turn
    -- by the planner; the chooser's pick must cost no more than the cheapest of them.
    local checked = 0
    for i = 1, 60 do
        Roads.build(graph(3))
        local nodes = Roads.nodes
        local stops = {}
        for k = 1, 3 do local n = nodes[random(#nodes)] stops[k] = { name = "s" .. k, x = n.x, y = n.y } end
        local start = nodes[random(#nodes)]
        Route.env = { position = function() return start.x, start.y end, driving = function() return true end,
            heading = i % 2 == 0 and function() return 0, 1 end or nil }
        Route.turns = { slight = 5, turn = 20 + random(60), sharp = 70, uturn = 60 + random(120), noUturn = i % 3 == 0 }
        Route.objective = "short"
        local road = Roads.edges[random(#Roads.edges)]
        local function plan()
            Route.clear() Route.resetUndo()
            Route.goTo(stops[1]) Route.addStop(stops[2], "last") Route.addStop(stops[3], "last")
        end
        local function total(k)
            plan()
            if k then Route.chooseRoad(road, "use", nil, nil, Route.plan.stops[k]) end
            local sum = 0
            for _, l in ipairs(Route.legs) do
                if l.direct and l.why ~= "close" then return nil end
                sum = sum + (l.cost or l.length)
            end
            return sum
        end
        local base = total(nil)
        local extras, best = {}, nil
        for k = 1, 3 do
            local t = base and total(k)
            if t then extras[k] = t - base best = math.min(best or math.huge, extras[k]) end
        end
        if best then
            plan()
            local got
            Route.previewBestVia(road, {}, function(p) got = p end)
            assert(got, "a place was found in case " .. i)
            local k = Route.indexOf(got.stop)
            assert(extras[k], "case " .. i .. ": the pick has a way")
            near(extras[k], best, 1e-6, "case " .. i .. ": the pick costs the least")
            Route.cancelPreview()
            checked = checked + 1
        end
    end
    assert(checked >= 20, checked)
    print("best via under turn rules: " .. checked .. " cases agree with whole routes")
end)

test("turn rules that cannot be read are refused before any search, with why, and the legs for another question let go whole", function()
    crossRow()
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = {}
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "one", x = 100, y = 0 })
    for _, bad in ipairs({ false, { turn = false }, { uturn = -1 }, { noUturn = "yes" }, { sharp = 0 / 0 } }) do
        -- A leg worked out under readable rules first, then the rules made unreadable: nothing is thrown, the leg (for
        -- other rules) is let go with the run in progress (GPT's re-review: no leg rather than a stale one), and why is said.
        Route.plan.turns = nil
        Route.calculate("readable")
        eq(#Route.legs, 1)
        local version = Route.version
        Route.plan.turns = bad
        local result
        local said = logged(function() result = Route.calculate("bad rules") end)
        eq(result, false) eq(#Route.legs, 0) eq(Route.busy, false) eq(Route.length, 0)
        assert(Route.version > version, "a run for the old rules is stopped")
        assert(said:find("route.not.calculated", 1, true), said)
        local ok, why = Route.preview(function() return Route.setRule(Route.plan.stops[1], "locked", true) end, function() end)
        eq(ok, false) assert(why)
    end
    Route.plan.turns = nil
    -- Asked to set them: refused, nothing changed, nothing to undo.
    local undos = #Route.undo
    local ok, why = Route.setTurns({ turn = -1 })
    eq(ok, false) eq(why, "invalid") eq(Route.plan.turns, nil) eq(#Route.undo, undos)
    eq(select(2, Route.setTurns({})), "same", "the same rules again change nothing")
    -- What a new plan starts with, when it cannot be read: none, and said.
    Route.turns = false
    local said = logged(function() Route.clear() Route.goTo({ name = "one", x = 100, y = 0 }) end)
    eq(Route.plan.turns, nil)
    assert(said:find("turn.rules.not.carried.to.a.new.plan", 1, true), said)
    -- A saved route whose rules cannot be read is kept, with them as they were (Opus review: the player's data is kept and
    -- flagged, not dropped; Route refuses to work it out and says so); rules that ask nothing are none; good ones are kept,
    -- every field there.
    local Places = require "SecondNature/Map/Places"
    local function row(turns) return { stops = { { id = 1, name = "a", x = 1, y = 2 } }, turns = turns } end
    local bad = assert(Places.aRoute(row({ turn = -1, noUturn = true })))
    eq(bad.turns.turn, -1) eq(bad.turns.noUturn, true)
    eq(assert(Places.aRoute(row(false))).turns, false)
    eq(Places.aRoute(row({ turn = 0, noUturn = false })).turns, nil)
    local kept = Places.aRoute(row({ turn = 30, noUturn = true }))
    eq(kept.turns.turn, 30) eq(kept.turns.uturn, 0) eq(kept.turns.noUturn, true)
    local clean = Places.cleanRoute({ stops = {}, turns = { turn = 30, uturn = 120, noUturn = true, secret = "x" } })
    eq(clean.turns.turn, 30) eq(clean.turns.uturn, 120) eq(clean.turns.noUturn, true) eq(clean.turns.secret, nil)
    Route.turns = {}
end)

test("a leg kept as it is keeps the chosen roads it was made with, so driving one never ticks off another", function()
    -- GPT's case: of two roads chosen for stop 1, the first is not on the map when leg 1 is made (made with the second only,
    -- one span). The first comes back and only stop 2 is recalculated: leg 1 is kept, and must still say it goes without
    -- the first and map its one span to the second road.
    local with = { T.street("row", 6, 0, 0, 500, 0), T.street("sx", 6, 150, -50, 150, 50), T.street("sy", 6, 250, -50, 250, 50) }
    local without = { T.street("row", 6, 0, 0, 500, 0), T.street("sy", 6, 250, -50, 250, 50) }
    for _, turns in ipairs({ {}, { slight = 1 } }) do
        Roads.build(with)
        Route.env = { position = function() return 0, 0 end, driving = function() return true end }
        Route.turns = turns
        Route.objective = "short"
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "one", x = 400, y = 0 })
        Route.addStop({ name = "two", x = 500, y = 0 }, "last")
        Route.chooseRoad(Roads.at(150, -25, 5), "use", nil, nil, Route.plan.stops[1])
        Route.chooseRoad(Roads.at(250, -25, 5), "use", nil, nil, Route.plan.stops[1])
        local y = Route.plan.vias[2]
        eq(y.key.street, "sy")
        Roads.build(without) Route.calculate("first road lost")
        local leg = Route.legs[1]
        eq(leg.missing, true) eq(#leg.viaSpans, 1)
        Roads.build(with)
        Route.recalculate(Route.plan.stops[2], false)
        eq(Route.legs[1], leg, "kept")
        eq(#leg.vias, 1) eq(leg.vias[1], Route.plan.vias[2], "its one span is the second road's")
        eq(leg.missing, true, "still made without the first road")
    end
end)

test("a required part that begins at a stop is reached in the direction it is driven, from either side of the stop", function()
    -- GPT's case: a road 0..200, the stop at 100 reached westbound, the part 100 -> 30 to be driven westward, then on to
    -- 10. Westbound on: 70 + 20 = 90. Before, the zero-length join was taken as eastbound and the part could not be reached.
    Roads.build({ T.street("road", 6, 0, 0, 200, 0) })
    local e = Roads.edges[1]
    local west = e.a.x == 0 and 2 or 1
    local function run(incoming, turns)
        local step, out = Roads.routeJob(100, 0, 10, 0, { objective = "short", incoming = incoming, turns = turns }, { e }, { west }, { { 30, 100 } })
        while not step() do end
        return out.route, out.why
    end
    local r = assert(run({ edge = e, dir = west }, { noUturn = true, uturn = 37 }))
    near(r.cost, 90) near(r.length, 90)
    near(assert(run({ vx = -1, vy = 0 }, { noUturn = true, uturn = 37 })).cost, 90)
    -- Reached eastbound: turned round at the stop, which is allowed, 37: 127.
    near(assert(run({ edge = e, dir = 3 - west }, { noUturn = true, uturn = 37 })).cost, 127)
end)

test("with turn rules off, applying a preview keeps the label of a leg made without a chosen road (it still goes without it)", function()
    -- GPT's low finding: a two-stop route whose first leg is made without its chosen road (not on the map), the player moves,
    -- and the second stop is removed through a preview. The leg worked out for the copy goes without the road as the one on
    -- screen did: the label is right to stay (before NAV-23 it was dropped, though nothing about the leg had changed).
    local withSide = { T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0), T.street("side", 6, 200, -100, 200, 100) }
    local noSide = { T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0) }
    Roads.build(withSide)
    local x = 0
    Route.env = { position = function() return x, 0 end, driving = function() return true end }
    Route.turns = {}
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "a", x = 100, y = 0 })
    Route.addStop({ name = "c", x = 300, y = 0 }, "last")
    Route.chooseRoad(Roads.at(200, 50, 5), "use", nil, nil, Route.plan.stops[1])
    Roads.build(noSide) Route.calculate("lost")
    eq(Route.legs[1].missing, true)
    x = 10
    local got
    Route.preview(function() return Route.removeStop(Route.plan.stops[2]) end, function(p) got = p end)
    eq(Route.apply(assert(got)), true)
    eq(#Route.legs, 1) eq(Route.legs[1].missing, true, "still made without the chosen road")
    eq(#Route.legs[1].vias, 0)
end)

-- GPT's review of 067a30e ------------------------------------------------------------------------------------------------
test("approach only, from the end of a road kept as it was, never turns back along it where the rules forbid it", function()
    -- The road to use for the stop, (0,0) to (100,0), is driven east; the stop (-100,0) lies back to the west. Turning back
    -- at (100,0), a junction, is refused, as it is at the dead end of the spur there; the legal way round is the block:
    -- start (-200,0) to (0,0) 200, the road 100, on to (200,0) 100, up 100, along the top 200, down 100, west to the stop
    -- 100: 200 + 100 + 100 + 100 + 200 + 100 + 100 = 900. Approach only keeps the leg up to (100,0) (300) and works out the
    -- rest from there: 600 again, 900 in all. Before, the search from there took (100,0) for a stop and turned round:
    -- 300 + 200 = 500.
    Roads.build({ T.street("row", 6, -200, 0, 200, 0), T.street("spur", 6, 100, -50, 100, 0), T.street("west", 6, 0, 0, 0, 100),
        T.street("east", 6, 200, 0, 200, 100), T.street("top", 6, 0, 100, 200, 100) })
    Route.env = { position = function() return -200, 0 end, driving = function() return true end }
    Route.turns = { noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "back west", x = -100, y = 0 })
    eq(Route.chooseRoad(Roads.at(50, 0, 5), "use", "E", nil, Route.plan.stops[1]), true)
    near(Route.legs[1].length, 900) near(Route.legs[1].cost, 900)
    local ok, info = Route.recalculateApproach(Route.plan.stops[1])
    eq(ok, true) eq(info.whole, false)
    near(Route.legs[1].length, 900, 1e-6, "the way round, not back along the road")
    -- Allowed (no ban, U-turns weighed 37): turning back at (100,0) costs 300 + 37 + 200 = 537 < 900.
    Route.setTurns({ uturn = 37 })
    near(Route.legs[1].cost, 537)
    Route.recalculateApproach(Route.plan.stops[1])
    near(Route.legs[1].length, 500)
end)

test("the way to a chosen road from the end of the road before it never turns back along that road where the rules forbid it", function()
    -- Opus's wider case: two roads chosen for the stop, A (0,0) to (100,0) driven east, then D (0,0) to (0,100) driven
    -- from (0,0). From the start (-50,0): 50 to (0,0), A 100, then the only legal way to enter D at (0,0) is round both
    -- blocks: B 100, C 100, G 100, F 100, E 100; D 100; G to the stop (-50,100) 50: 800. Working out only the way to D
    -- keeps the leg up to A's end (100,0) and must find the same 500 from there; before, it took (100,0) for a stop and
    -- turned back along A (100), 50 + 100 + 100 + 100 + 50 = 400.
    Roads.build({ T.street("E", 6, -100, 0, 0, 0), T.street("A", 6, 0, 0, 100, 0), T.street("B", 6, 100, 0, 100, 100), T.street("C", 6, 100, 100, 0, 100),
        T.street("G", 6, 0, 100, -100, 100), T.street("F", 6, -100, 100, -100, 0), T.street("D", 6, 0, 0, 0, 100) })
    local Geom = require "SecondNature/Core/Lang/Geom"
    Route.env = { position = function() return -50, 0 end, driving = function() return true end }
    Route.turns = { turn = 1, noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "beside G", x = -50, y = 102 })
    local a, d = Roads.at(50, 0, 5), Roads.at(0, 50, 5)
    eq(Route.chooseRoad(a, "use", Geom.compass(0, 0, 100, 0), nil, Route.plan.stops[1]), true)
    eq(Route.chooseRoad(d, "use", Geom.compass(0, 0, 0, 100), nil, Route.plan.stops[1]), true)
    near(Route.legs[1].length, 800)
    local ok, info = Route.recalculateRoadApproach(d)
    eq(ok, true) eq(info.whole, false)
    near(Route.legs[1].length, 800, 1e-6, "round the blocks, not back along A")
end)

test("a start at the end of a road keeps the road beside it, so the rules are not blamed for a way that does not turn back", function()
    -- The start (0,8) is the east end of a road joined to nothing; a road 8 tiles away runs to the end (300,0): 8 off the
    -- road (x3 = 24) and 300 along it, 324, straight. Before, the start was snapped to the road end alone, nothing was
    -- found, and the question without the ban (the old router) found this way and blamed the U-turn ban.
    Roads.build({ T.street("stub", 6, -100, 8, 0, 8), T.street("main", 6, 0, 0, 300, 0) })
    local step, out = Roads.routeJob(0, 8, 300, 0, { objective = "short", turns = { noUturn = true } })
    while not step() do end
    near(assert(out.route, out.why).cost, 324) eq(out.route.uturn, nil)
    -- A way found says whether it turns back along a stretch at a junction (what the ban refuses).
    Roads.build({ T.street("dead end", 6, 0, 0, 100, 0) })
    local back = assert(Roads.route(0, 0, 0, 0, { turns = { uturn = 37 } }, { Roads.edges[1] }))
    eq(back.uturn, true) near(back.cost, 237)
    eq(assert(Roads.route(0, 0, 100, 0, { turns = { uturn = 37 } })).uturn, nil)
end)

test("the question asked again without the ban works in steps whose size does not grow with the way", function()
    -- A grid with a dead-end spur at its far corner to be driven outward and back to the start: refused under the ban (it
    -- turns back at the spur's end), found without it. Every step of the whole job, both questions, is counted.
    local previous
    for _, size in ipairs({ 6, 12, 24 }) do
        local raw, far = {}, (size - 1) * 100
        for i = 0, size - 1 do
            raw[#raw + 1] = T.street("h" .. i, 6, 0, i * 100, far, i * 100)
            raw[#raw + 1] = T.street("v" .. i, 6, i * 100, 0, i * 100, far)
        end
        raw[#raw + 1] = T.street("spur", 6, far, far, far + 50, far)
        Roads.build(raw)
        local spur = edgeNamed("spur")
        local out_ = toward(spur, far + 50, far)
        local step, out = Roads.routeJob(0, 0, 0, 0, { objective = "short", turns = { noUturn = true } }, { spur }, { out_ })
        local most = 0
        while true do
            local count, done = instructions(step)
            most = math.max(most, count)
            if done then break end
        end
        eq(out.route, nil) eq(out.why, "no route under turn rules")
        if previous then assert(most / previous < 1.7, "busiest step " .. most .. " after " .. previous) end
        previous = most
        print(string.format("ban retry: %d stretches, busiest step %d instructions", #Roads.edges, most))
    end
end)

test("an edit that moves nothing keeps the label of a leg made without a chosen road that has come back since", function()
    -- GPT's case: of two roads chosen for stop 1 the first is not on the map when leg 1 is made; it comes back and only stop
    -- 2 is recalculated, so leg 1 is kept and still goes without it (labelled). A lock, applied through a preview that moves
    -- nothing, put the copy's label (the road there now) on the kept leg and cleared it.
    local with = { T.street("row", 6, 0, 0, 500, 0), T.street("sx", 6, 150, -50, 150, 50), T.street("sy", 6, 250, -50, 250, 50) }
    local without = { T.street("row", 6, 0, 0, 500, 0), T.street("sy", 6, 250, -50, 250, 50) }
    for _, turns in ipairs({ {}, { slight = 1 } }) do
        Roads.build(with)
        Route.env = { position = function() return 0, 0 end, driving = function() return true end }
        Route.turns = turns
        Route.objective = "short"
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "one", x = 400, y = 0 })
        Route.addStop({ name = "two", x = 500, y = 0 }, "last")
        Route.chooseRoad(Roads.at(150, -25, 5), "use", nil, nil, Route.plan.stops[1])
        Route.chooseRoad(Roads.at(250, -25, 5), "use", nil, nil, Route.plan.stops[1])
        Roads.build(without) Route.calculate("first road lost")
        Roads.build(with)
        Route.recalculate(Route.plan.stops[2], false)
        local leg = Route.legs[1]
        eq(leg.missing, true)
        local got
        Route.preview(function() return Route.setRule(Route.plan.stops[1], "locked", true) end, function(p) got = p end)
        eq(assert(got).keep ~= nil, true, "a change that moves nothing keeps the legs on screen")
        eq(Route.apply(got), true)
        eq(Route.legs[1], leg) eq(leg.missing, true, "still made without the first road")
        eq(Route.plan.stops[1].locked, true)
    end
end)

-- GPT's re-review of 10e8323 -----------------------------------------------------------------------------------------------
test("approach only starts on the kept road itself, never joined off the road through a no-go area to a road beside it", function()
    -- The block of the approach-only probe above (whole leg 900), with a road joined to nothing 8 tiles south of the kept
    -- road's end, (100,-8) west to (-150,-8), and a circle never to be entered, 2 across, halfway over the gap at (100,-4).
    -- The whole leg cannot reach that road (it is joined to nothing), so it is 900; working out the way in from (100,0)
    -- must find the same. Before, it joined the road off the road through the circle: 300 + 8 across + 200 along it = 508
    -- (the last 8 tiles to the stop are the leg's end gap).
    -- The kept road ends where two streets meet end to end at (100,0), so that two stretches and the south road are the
    -- three nearest to it.
    Roads.build({ T.street("row", 6, -200, 0, 100, 0), T.street("row on", 6, 100, 0, 200, 0), T.street("west", 6, 0, 0, 0, 100),
        T.street("east", 6, 200, 0, 200, 100), T.street("top", 6, 0, 100, 200, 100), T.street("south", 6, 100, -8, -150, -8) })
    Route.env = { position = function() return -200, 0 end, driving = function() return true end }
    Route.turns = { noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "back west", x = -100, y = 0 })
    eq(Route.chooseRoad(Roads.at(50, 0, 5), "use", "E", nil, Route.plan.stops[1]), true)
    eq(Route.addArea(100, -4, 2, true), true)
    near(Route.legs[1].length, 900)
    local ok, info = Route.recalculateApproach(Route.plan.stops[1])
    eq(ok, true) eq(info.whole, false)
    near(Route.legs[1].length, 900, 1e-6, "the way round, not through the no-go area")
    near(Route.legs[1].endGap, 0)
end)

-- Opus's re-review of 10e8323 -----------------------------------------------------------------------------------------------
test("a way in worked out again under turn rules never keeps a part planned without them", function()
    -- Opus's case: the leg was planned on foot (no turn rules): lead E (-100,0)-(0,0), the road A (0,0)-(100,0) chosen
    -- eastward, then back along A to the stop beside it at (50,-2): 100 + 100 + 50 = 250, turning back at (100,0) freely.
    -- Then, driving east with U-turns at junctions refused, "way in again" kept the part up to (100,0) with no stretch
    -- arrived by and turned back there again (250, and reused after). Worked out whole instead: E 100, A 100, round the
    -- block B 100, C 100, D 100, and A again to (50,0) 50: 550.
    Roads.build({ T.street("E", 6, -100, 0, 0, 0), T.street("A", 6, 0, 0, 100, 0), T.street("B", 6, 100, 0, 100, 100), T.street("C", 6, 100, 100, 0, 100), T.street("D", 6, 0, 100, 0, 0) })
    local driving = false
    Route.env = { position = function() return -100, 0 end, driving = function() return driving end, heading = function() return 1, 0 end }
    Route.turns = { turn = 1, uturn = 37, noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "beside A", x = 50, y = -2 })
    Route.chooseRoad(Roads.at(50, 0, 5), "use", require("SecondNature/Core/Lang/Geom").compass(0, 0, 100, 0), nil, Route.plan.stops[1])
    near(Route.legs[1].length, 250)
    driving = true
    -- Said as what happens (Opus's round 3): the whole leg, for the rules, not "approach only".
    local ok, info = Route.recalculateApproach(Route.plan.stops[1])
    eq(ok, true) eq(info.whole, true) eq(info.rules, true)
    near(Route.legs[1].length, 550, 1e-6, "worked out whole under the rules")
    Route.calculate("moved")
    near(Route.legs[1].length, 550, 1e-6, "and stays so")
    Route.env.heading = nil
end)

test("a way to a chosen road worked out again under turn rules never keeps parts planned without them", function()
    -- The two-road leg of the road-entry probe above (800 under the rules), planned on foot: A east, back along A to (0,0)
    -- freely, D north, G to the stop: 50 + 100 + 100 + 100 + 50 = 400. Driving with the ban, "way to this road again" for D
    -- kept the part up to A's end with no stretch arrived by and turned back again (400). Worked out whole: 800.
    Roads.build({ T.street("E", 6, -100, 0, 0, 0), T.street("A", 6, 0, 0, 100, 0), T.street("B", 6, 100, 0, 100, 100), T.street("C", 6, 100, 100, 0, 100),
        T.street("G", 6, 0, 100, -100, 100), T.street("F", 6, -100, 100, -100, 0), T.street("D", 6, 0, 0, 0, 100) })
    local Geom = require "SecondNature/Core/Lang/Geom"
    local driving = false
    Route.env = { position = function() return -50, 0 end, driving = function() return driving end }
    Route.turns = { turn = 1, noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "beside G", x = -50, y = 102 })
    local d = Roads.at(0, 50, 5)
    Route.chooseRoad(Roads.at(50, 0, 5), "use", Geom.compass(0, 0, 100, 0), nil, Route.plan.stops[1])
    Route.chooseRoad(d, "use", Geom.compass(0, 0, 0, 100), nil, Route.plan.stops[1])
    near(Route.legs[1].length, 400)
    driving = true
    local ok, info = Route.recalculateRoadApproach(d)
    eq(ok, true) eq(info.whole, true) eq(info.rules, true)
    near(Route.legs[1].length, 800, 1e-6, "worked out whole under the rules")
    Route.calculate("moved")
    near(Route.legs[1].length, 800)
end)

-- Opus's round 3 on 531eb9a -------------------------------------------------------------------------------------------------
test("a scoped recalculation never keeps a leg planned without the turn rules, even when the heading it starts with matches", function()
    -- Opus's case: the leg to stop 1 was planned on foot and turns back at (100,0) freely (250, the probe above); stop 2
    -- (beside D at (2,50)) is recalculated alone while driving with the ban and no heading known, so leg 1 starts with none,
    -- as it did on foot ("none" = "none"). It must not be kept: worked out again under the rules it is 550.
    Roads.build({ T.street("E", 6, -100, 0, 0, 0), T.street("A", 6, 0, 0, 100, 0), T.street("B", 6, 100, 0, 100, 100), T.street("C", 6, 100, 100, 0, 100), T.street("D", 6, 0, 100, 0, 0) })
    local driving = false
    Route.env = { position = function() return -100, 0 end, driving = function() return driving end }
    Route.turns = { turn = 1, uturn = 37, noUturn = true }
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "beside A", x = 50, y = -2 })
    Route.addStop({ name = "beside D", x = 2, y = 50 }, "last")
    Route.chooseRoad(Roads.at(50, 0, 5), "use", require("SecondNature/Core/Lang/Geom").compass(0, 0, 100, 0), nil, Route.plan.stops[1])
    near(Route.legs[1].length, 250)
    local onFoot = Route.legs[1]
    driving = true
    Route.recalculate(Route.plan.stops[2], false)
    assert(Route.legs[1] ~= onFoot, "not kept")
    near(Route.legs[1].length, 550)
end)

test("way in again reads the plan's rules once for its own check: a lost road is logged once there, once by the calculation", function()
    -- Opus's final check: options() ran twice in Route.recalculateApproach, each time logging a lost road choice (and reading
    -- the sightings). One read for the check and one by the calculation it starts: 2 lines, where there were 3.
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0), T.street("side", 6, 200, -100, 200, 100), T.street("gone", 6, 0, 50, 300, 50), T.street("link", 6, 300, 0, 300, 50) })
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
    Route.turns = {}
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "end", x = 300, y = 0 })
    Route.chooseRoad(Roads.at(100, 50, 5), "avoid")
    Route.chooseRoad(Roads.at(250, 0, 5), "use", nil, nil, Route.plan.stops[1])
    Roads.build({ T.street("row", 6, 0, 0, 100, 0, 200, 0, 300, 0), T.street("side", 6, 200, -100, 200, 100) })
    Route.calculate("the avoided road is gone")
    local said = logged(function() eq((Route.recalculateApproach(Route.plan.stops[1])), true) end)
    local n = 0
    for _ in said:gmatch("road.choice.missing") do n = n + 1 end
    eq(n, 2)
end)

T.finish()
