package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near
local Roads = require "KnoxAtlas/Roads"
local Route = require "KnoxAtlas/Route"
T.quietLog()
local function read(path) local f = assert(io.open(path)) local s = f:read("*a") f:close() return s end
local source = read("Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Roads.lua")
local a = assert(source:find("local function searcher(", 1, true))
local b = assert(source:find("\nlocal function emit(", a, true))
local baseline = assert(loadstring(source:sub(1, a - 1) .. read("tests/fixtures/junction_search.lua") .. source:sub(b)))()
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
test("directed search matches exhaustive walks on 200 small random graphs", function()
    for i = 1, 200 do
        Roads.build(graph(3))
        local f, t = Roads.nodes[1], Roads.nodes[#Roads.nodes]
        local turns = { straight = random(5), slight = random(15), turn = random(90), sharp = random(150), uturn = random(200), noUturn = i % 2 == 0 }
        local r = Roads.route(f.x, f.y, t.x, t.y, { objective = "short", turns = turns })
        local want = oracle(f, t, turns)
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
        local want = oracle(f, t, turns, nil, nil, via, dir)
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
    local Log, logs = require("KnoxAtlas/Log"), {}
    Log.sink = function(line) logs[#logs + 1] = line end
    Route.recalculate(Route.plan.stops[1], false)
    eq(Route.busy, true) eq(Route.legs[2].waiting, nil)
    while not advance() do end
    finish()
    eq(Route.busy, false)
    assert(table.concat(logs, "\n"):find("leg arriving heading changed", 1, true))
    T.quietLog()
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
test("a heading that does not arrive at the seed junction is unknown", function()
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
    local copy = require("KnoxAtlas/Util").copy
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
test("a road entry with an unknown kept-boundary heading never borrows the leg start", function()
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
    local ok, info = Route.recalculateRoadApproach(b)
    Roads.routeJob = original
    eq(ok, true) eq(info.whole, false)
    eq(captured, true) eq(incoming, nil)
    eq(Route.legs[2].input, nil)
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

T.finish()
