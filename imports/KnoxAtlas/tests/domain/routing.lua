local root = (arg and arg[0] or ''):match('^(.*)/tests/domain/routing.lua$') or '.'
if package and package.path then package.path = root .. '/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;' .. package.path end
local Routing = require 'KnoxAtlas/Routing'
local Navigation = require 'KnoxAtlas/Navigation'
local cases, failures = 0, {}

local function check(value, message)
    if not value then error(message or 'assertion failed', 2) end
end
local function close(actual, expected, message)
    check(type(actual) == 'number' and math.abs(actual - expected) < 0.00001,
        (message or 'cost differs from independent oracle') .. '. Expected ' .. tostring(expected) .. ', got ' .. tostring(actual))
end
local function test(name, body)
    cases = cases + 1
    local ok, err = pcall(body)
    if ok then print('PASS ' .. name) else failures[#failures + 1] = name .. '. ' .. tostring(err); print('FAIL ' .. failures[#failures]) end
end
local function finish(task, budget)
    for _ = 1, 2000000 do
        local state = task.step(budget or 17)
        if state.done then check(not state.error, state.error); return state.result end
        check(state.progress >= 0 and state.progress < 1, 'unfinished progress must be bounded')
    end
    error('incremental job did not finish within the fixture limit')
end
local function p(x, y, z, roadId) return {x = x, y = y, z = z == nil and 0 or z, roadId = roadId} end
local function road(id, points, properties)
    local props = {highway = false, paved = true, surface = 'paved', secondsPerTile = 1, fuelPerTile = 1, riskPerTile = 0}
    for key, value in pairs(properties or {}) do props[key] = value end
    return {id = id, sourceId = 'fixture', mapSignature = 'fixture-map', width = 4, points = points, properties = props}
end
local function graph(roads) return finish(Routing.graphJob(roads, {spatialCellSize = 32}), 13) end
local function plan(targets, origin, settings)
    local effective = {alternativeCount = 0, maxSnapDistance = 2, arrivalRadiusTiles = 0.5}
    for key, value in pairs(settings or {}) do effective[key] = value end
    local value, err = Routing.newPlan(targets, {mode = 'fixed', point = origin}, effective, {id = 'fixture-world'})
    check(value, err); return value
end
local function calculate(g, value, context, scope, previous) return finish(Routing.calculateJob(g, value, context, scope, previous), 11) end
local function feasible(result)
    local conflict = result.conflicts and result.conflicts[1]
    check(result.feasible, conflict and conflict.code .. '. ' .. conflict.message or 'route is infeasible')
    return result
end
local function conflict(result, code)
    check(result.feasible == false, 'the route must fail closed')
    for _, item in ipairs(result.conflicts or {}) do if item.code == code then return item end end
    error('missing conflict ' .. code .. ', got ' .. tostring(result.conflicts and result.conflicts[1] and result.conflicts[1].code))
end
local function choice(value, id, entry, exit, direction, toIndex, fromIndex, mode)
    local nextPlan, err = Routing.edit(value, {type = 'addRoad', road = {
        id = id, mode = mode or 'must', direction = direction or 'forward', order = #value.roads + 1,
        fromStopId = fromIndex and value.stops[fromIndex].id or 'origin', toStopId = value.stops[toIndex or 1].id,
        anchor = {sourceId = 'fixture', mapSignature = 'fixture-map', z = entry.z, entry = entry, exit = exit,
            geometry = {entry, p((entry.x + exit.x) / 2, (entry.y + exit.y) / 2, entry.z), exit}, tolerance = 0.01}}})
    check(nextPlan, err); return nextPlan
end
local function originalEdge(g, roadId, fromX, fromY, toX, toY)
    for _, id in ipairs(g.edgeIds) do
        local edge = g.edges[id]
        if edge.roadId == roadId and edge.a.x == fromX and edge.a.y == fromY and edge.b.x == toX and edge.b.y == toY then return id end
    end
    error('fixture directed edge is missing')
end
local function roadNames(leg)
    local names = {}
    for _, edge in ipairs(leg.edges) do if names[#names] ~= edge.roadId then names[#names + 1] = edge.roadId end end
    return table.concat(names, ',')
end

local function arc(id, from, to, length, seconds, fuel, dx, dy)
    return {id = id, from = from, to = to, length = length, seconds = seconds or 1, fuel = fuel or 1, dx = dx, dy = dy}
end
local function oracle(arcs, start, stages, objective, turns, forbidUTurns, outgoing)
    local byId = {}; for _, edge in ipairs(arcs) do byId[edge.id] = edge end
    local function transition(incoming, edge)
        if not incoming then return 0 end
        local previous = byId[incoming]
        local rule = turns and turns[incoming] and turns[incoming][edge.id]
        if rule == false then return nil end
        if forbidUTurns and previous.dx and edge.dx and previous.dx * edge.dx + previous.dy * edge.dy < 0
            and math.abs(previous.dx * edge.dy - previous.dy * edge.dx) < 0.000001 then return nil end
        return type(rule) == 'number' and rule or 0
    end
    local open = {{node = start, incoming = nil, stage = 1, prefix = 0, cost = 0}}
    local settled, bestGoal = {}, math.huge
    while #open > 0 do
        local best = 1
        for i = 2, #open do if open[i].cost < open[best].cost then best = i end end
        local current = table.remove(open, best)
        if current.cost >= bestGoal then return bestGoal end
        while stages[current.stage] and stages[current.stage].node == current.node do current.stage = current.stage + 1; current.prefix = 0 end
        local key = table.concat({current.node, current.incoming or '', current.stage, current.prefix}, '|')
        if not settled[key] then
            settled[key] = true
            if not stages[current.stage] then
                local extra = outgoing and transition(current.incoming, byId[outgoing]) or 0
                if extra ~= nil then bestGoal = math.min(bestGoal, current.cost + extra) end
            else
                for _, edge in ipairs(arcs) do
                    if edge.from == current.node then
                        local turn = transition(current.incoming, edge)
                        if turn ~= nil then
                            local amount = objective == 'time' and edge.length * edge.seconds or objective == 'fuel' and edge.length * edge.fuel or edge.length
                            local stage, prefix = current.stage, current.prefix
                            local required = stages[stage].sequence
                            if required then
                                if required[prefix + 1] == edge.id then prefix = prefix + 1
                                elseif required[1] == edge.id then prefix = 1 else prefix = 0 end
                                if prefix == #required then stage = stage + 1; prefix = 0 end
                            end
                            open[#open + 1] = {node = edge.to, incoming = edge.id, stage = stage, prefix = prefix, cost = current.cost + amount + turn}
                        end
                    end
                end
            end
        end
    end
    return bestGoal
end

test('T10 distance, time, and fuel agree with an independent directed-arc oracle', function()
    local roads = {
        road('short', {p(0, 0), p(20, 0)}, {direction = 'forward', secondsPerTile = 3, fuelPerTile = 1}),
        road('fast', {p(0, 0), p(0, 10), p(20, 10), p(20, 0)}, {direction = 'forward', secondsPerTile = 0.1, fuelPerTile = 0.2}),
        road('efficient', {p(0, 0), p(10, -10), p(20, 0)}, {direction = 'forward', secondsPerTile = 0.5, fuelPerTile = 0.01})}
    local arcs = {arc('short', 'O', 'T', 20, 3, 1), arc('fast', 'O', 'T', 40, 0.1, 0.2), arc('efficient', 'O', 'T', math.sqrt(200) * 2, 0.5, 0.01)}
    local g = graph(roads)
    for _, objective in ipairs({'distance', 'time', 'fuel'}) do
        local result = feasible(calculate(g, plan({p(20, 0)}, p(0, 0), {objective = objective})))
        close(result.cost, oracle(arcs, 'O', {{node = 'T'}}, objective))
        check(result.exactness == 'optimal_within_graph_for_fixed_stop_order', 'exactness scope must be stated')
    end
    conflict(calculate(g, plan({p(0, 0)}, p(20, 0))), 'no_route')
end)

test('T10 different floors, unknown grades, and disconnected regions never join', function()
    local g = graph({road('ground', {p(-10, 0), p(10, 0)}), road('bridge', {p(0, -10, 1), p(0, 10, 1)}),
        road('isolated', {p(100, 0), p(110, 0)})})
    conflict(calculate(g, plan({{target = p(0, 10, 1), approach = p(0, 10, 1)}}, p(-10, 0))), 'no_route')
    conflict(calculate(g, plan({p(110, 0)}, p(-10, 0))), 'no_route')
    conflict(calculate(g, plan({p(0, 10, 1)}, p(-10, 0))), 'approach_required')
    local unknown = graph({road('a', {{x = -10, y = 0}, {x = 10, y = 0}}), road('b', {{x = 0, y = -10}, {x = 0, y = 10}})})
    conflict(calculate(unknown, plan({{x = 0, y = 10}}, {x = -10, y = 0})), 'no_route')
end)

test('T11 hard exclusions cannot relax to a road or bearing fallback', function()
    local g = graph({road('highway', {p(0, 0), p(10, 0)}, {highway = true}), road('local', {p(0, 0), p(0, 10), p(10, 10), p(10, 0)})})
    local value = plan({p(10, 0)}, p(0, 0), {avoidHighways = 'exclude'})
    close(feasible(calculate(g, value)).distanceTiles, 30)
    conflict(calculate(g, value, {restrictions = {closedRoads = {'local'}}}), 'no_route')
    value = choice(value, 'required-highway', p(2, 0), p(8, 0), 'forward')
    local result = calculate(g, value)
    conflict(result, 'required_road_conflict')
    check(#value.roads == 1, 'the conflicting road intent must remain present')
end)

test('T10 turn-dependent arrivals match the independent expanded-state oracle', function()
    local g = graph({road('direct', {p(-10, 0), p(0, 0)}, {direction = 'forward'}),
        road('detour', {p(-10, 0), p(-10, -10), p(0, -10), p(0, 0)}, {direction = 'forward'}),
        road('required', {p(0, 0), p(10, 0)}, {direction = 'forward'})})
    local value = choice(plan({p(10, 0)}, p(-10, 0)), 'must', p(0, 0), p(10, 0), 'forward')
    local direct = originalEdge(g, 'direct', -10, 0, 0, 0); local required = originalEdge(g, 'required', 0, 0, 10, 0)
    local arcs = {arc('direct', 'O', 'A', 10), arc('down', 'O', 'X', 10), arc('east', 'X', 'Y', 10), arc('up', 'Y', 'A', 10), arc('required', 'A', 'T', 10)}
    local expected = oracle(arcs, 'O', {{sequence = {'required'}}, {node = 'T'}}, 'distance', {direct = {required = false}})
    local result = feasible(calculate(g, value, {turnRestrictions = {[direct] = {[required] = false}}}))
    close(result.cost, expected)
    check(roadNames(result.legs[1]) == 'detour,required', 'the illegal cheap arrival must not win')
end)

test('T21 either direction jointly evaluates entry and exit costs', function()
    local g = graph({road('near', {p(0, -2), p(0, 0)}, {direction = 'forward'}),
        road('far', {p(0, -2), p(10, -2), p(10, 0)}, {direction = 'forward'}),
        road('required', {p(0, 0), p(10, 0)}), road('near-exit', {p(0, 0), p(0, 2)}, {direction = 'forward'}),
        road('far-exit', {p(10, 0), p(20, 0), p(20, 2), p(0, 2)}, {direction = 'forward'})})
    local value = choice(plan({p(0, 2)}, p(0, -2), {allowUTurns = false}), 'either', p(0, 0), p(10, 0), 'either')
    local arcs = {arc('near', 'O', 'A', 2, 1, 1, 0, 2), arc('far1', 'O', 'X', 10, 1, 1, 10, 0), arc('far2', 'X', 'B', 2, 1, 1, 0, 2),
        arc('forward', 'A', 'B', 10, 1, 1, 10, 0), arc('reverse', 'B', 'A', 10, 1, 1, -10, 0), arc('near-exit', 'A', 'T', 2, 1, 1, 0, 2),
        arc('exit1', 'B', 'C', 10, 1, 1, 10, 0), arc('exit2', 'C', 'D', 2, 1, 1, 0, 2), arc('exit3', 'D', 'T', 20, 1, 1, -20, 0)}
    local expected = math.min(oracle(arcs, 'O', {{sequence = {'forward'}}, {node = 'T'}}, 'distance', nil, true),
        oracle(arcs, 'O', {{sequence = {'reverse'}}, {node = 'T'}}, 'distance', nil, true))
    local result = feasible(calculate(g, value))
    close(result.cost, expected)
    close(expected, 24)
    check(roadNames(result.legs[1]) == 'far,required,near-exit', 'the globally better far entry must win')
end)

test('T21 selected-leg search includes the retained outgoing turn and updates suffix estimates', function()
    local g = graph({road('direct', {p(-10, 0), p(0, 0)}, {direction = 'forward'}),
        road('detour', {p(-10, 0), p(-10, -5), p(0, 0)}, {direction = 'forward'}), road('suffix', {p(0, 0), p(10, 0)}, {direction = 'forward'})})
    local value = plan({p(0, 0), p(10, 0)}, p(-10, 0), {objective = 'time'})
    value.origin.mode = 'current'
    local direct = originalEdge(g, 'direct', -10, 0, 0, 0); local suffix = originalEdge(g, 'suffix', 0, 0, 10, 0)
    local context = {position = p(-10, 0), turnRestrictions = {[direct] = {[suffix] = {seconds = 50}}}}
    local before = feasible(calculate(g, value, context))
    check(roadNames(before.legs[1]) == 'detour', 'the whole-route optimum must account for arrival state')
    local scoped = feasible(calculate(g, value, context, {kind = 'selectedLeg', stopId = value.stops[1].id}, before))
    local arcs = {arc('direct', 'O', 'J', 10), arc('down', 'O', 'X', 5), arc('diagonal', 'X', 'J', math.sqrt(125)), arc('suffix', 'J', 'T', 10)}
    local scopedExpected = oracle(arcs, 'O', {{node = 'J'}}, 'time', {direct = {suffix = 50}}, false, 'suffix') + 10
    close(scoped.cost, scopedExpected)
    check(roadNames(scoped.legs[1]) == 'detour', 'scoped search must include the downstream turn when choosing its arrival')
    context.position = p(-1, 0)
    local after = feasible(calculate(g, value, context, {kind = 'selectedLeg', stopId = value.stops[1].id}, before))
    local expected = oracle({arc('direct', 'O', 'J', 1), arc('suffix', 'J', 'T', 10)}, 'O', {{node = 'J'}}, 'time', {direct = {suffix = 50}}, false, 'suffix') + 10
    close(after.cost, expected)
    close(after.expectedSeconds, 61)
    close(after.legs[2].expectedSeconds, 60)
    check(after.legs[2].reused and after.legs[2].boundaryRevalidated, 'retained geometry must receive the new boundary estimate')
    check(roadNames(after.legs[2]) == roadNames(before.legs[2]), 'retained suffix geometry must survive')
    check(after.exactness == 'best_within_retained_route', 'scoped exactness must remain limited')
    context.turnRestrictions[direct][suffix] = false
    local invalid = calculate(g, value, context, {kind = 'selectedLeg', stopId = value.stops[1].id}, before)
    conflict(invalid, 'stale_retained_costs')
    context.position = p(-10, 0)
    local forbiddenBefore = feasible(calculate(g, value, context))
    context.position = p(-1, 0)
    conflict(calculate(g, value, context, {kind = 'selectedLeg', stopId = value.stops[1].id}, forbiddenBefore), 'no_route')
end)

test('T21 approach-only keeps its fixed arrival state and required retained suffix', function()
    local g = graph({road('main', {p(0, 0), p(10, 0), p(20, 0)}, {direction = 'forward'})})
    local value = choice(plan({p(20, 0)}, p(0, 0)), 'suffix-road', p(12, 0), p(18, 0))
    value.origin.mode = 'current'
    local before = feasible(calculate(g, value, {position = p(0, 0)}))
    local boundary = before.legs[1].edges[1]
    local scope = {kind = 'approach', stopId = value.stops[1].id, retainedJoin = {
        point = boundary.b, incomingEdge = boundary.id, suffixSignature = before.legs[1].signature}}
    local after = feasible(calculate(g, value, {position = p(1, 0)}, scope, before))
    close(after.cost, 19)
    check(after.boundaries.joinIncoming ~= nil and after.boundaries.join.x == 10, 'the named retained arrival state must be explicit')
    check(#after.obligations == 1 and after.obligations[1].id == 'suffix-road', 'the retained obligation must survive')
    conflict(calculate(g, value, {position = p(11, 0)}, scope, before), 'no_route')
end)

test('T21 required intervals cannot be replaced by an endpoint or proximity', function()
    local g = graph({road('main', {p(0, 0), p(10, 0), p(20, 0), p(30, 0), p(40, 0)}),
        road('bypass', {p(10, 0), p(10, 5), p(30, 5), p(30, 0)})})
    local value = choice(plan({p(10, 0)}, p(0, 0)), 'whole-interval', p(10, 0), p(30, 0))
    local result = feasible(calculate(g, value))
    close(result.distanceTiles, 50)
    check(result.obligations[1].bound.startS == 10 and result.obligations[1].bound.endS == 30, 'the whole interval must remain declared')
    local closed = calculate(g, value, {restrictions = {closedRoads = {'main'}}})
    conflict(closed, 'required_road_conflict')
end)

test('T21 approach-only joins can split an already retained directed obligation', function()
    local g = graph({road('main', {p(0, 0), p(10, 0), p(20, 0)}, {direction = 'forward'})})
    local value = choice(plan({p(20, 0)}, p(0, 0)), 'crossing-join', p(5, 0), p(15, 0))
    value.origin.mode = 'current'
    local before = feasible(calculate(g, value, {position = p(0, 0)}))
    local boundary
    for _, edge in ipairs(before.legs[1].edges) do if edge.b.x == 10 then boundary = edge end end
    check(boundary, 'the fixture has the retained join boundary')
    local after = feasible(calculate(g, value, {position = p(1, 0)}, {kind = 'approach', stopId = value.stops[1].id,
        retainedJoin = {point = boundary.b, incomingEdge = boundary.id, suffixSignature = before.legs[1].signature}}, before))
    close(after.cost, 19)
    check(#after.obligations == 1, 'the obligation remains visible across the retained join')
end)

test('T11 edits preserve locked positions, dependencies, and orphaned road intent', function()
    local value = plan({p(10, 0), p(20, 0), p(30, 0)}, p(0, 0))
    value.stops[2].locked = true
    local moved = Routing.edit(value, {type = 'moveStop', stopId = value.stops[1].id, index = 3})
    check(moved == nil, 'a move cannot displace a locked row')
    value.stops[2].locked = false; value.stops[3].dependsOn = {value.stops[1].id}
    check(Routing.edit(value, {type = 'moveStop', stopId = value.stops[1].id, index = 3}) == nil, 'dependency order cannot reverse')
    check(Routing.edit(value, {type = 'removeStop', stopId = value.stops[1].id}) == nil, 'a referenced dependency cannot disappear')
    value = choice(value, 'retained-intent', p(12, 0), p(18, 0), 'forward', 2, 1)
    local reversed = Routing.edit(value, {type = 'reverse'})
    check(reversed == nil, 'reversal must revalidate directional dependencies')
    value.stops[3].dependsOn = {}
    reversed = assert(Routing.edit(value, {type = 'reverse'}))
    check(#reversed.roads == 1 and reversed.roads[1].binding == 'needs_review', 'reverse must retain road intent for review')
    local removed = assert(Routing.edit(value, {type = 'removeStop', stopId = value.stops[2].id}))
    check(#removed.roads == 1 and removed.roads[1].binding == 'needs_review', 'removing an owner cannot discard or transfer its road')
    conflict(calculate(graph({road('main', {p(0, 0), p(40, 0)})}), removed), 'road_relation_needs_review')
end)

test('T11 bounded order optimization is feasible and honestly labeled against exhaustive permutations', function()
    local g = graph({road('main', {p(0, 0), p(40, 0)})})
    local value = plan({p(30, 0), p(10, 0), p(20, 0)}, p(0, 0), {maxOptimizeAttempts = 30, optimizeSweeps = 3})
    local best = math.huge
    local positions = {10, 20, 30}
    for i = 1, 3 do for j = 1, 3 do for k = 1, 3 do
        if i ~= j and j ~= k and i ~= k then best = math.min(best, positions[i] + math.abs(positions[j] - positions[i]) + math.abs(positions[k] - positions[j])) end
    end end end
    local optimized = finish(Routing.optimizeJob(g, value, {}))
    check(optimized.feasible and optimized.calculation.feasible, 'optimization must return a feasible itinerary')
    close(optimized.calculation.cost, best)
    check(optimized.provenOptimal == false and optimized.exactness == 'heuristic_relocation', 'a heuristic cannot claim a global optimum')
    value.stops[2].locked = true; value.stops[3].dependsOn = {value.stops[2].id}
    local constrained = finish(Routing.optimizeJob(g, value, {}))
    check(constrained.plan.stops[2].id == value.stops[2].id, 'optimization cannot move a locked row')
    check(Routing.validatePlan(constrained.plan), 'optimization must preserve dependency feasibility')
end)

local function navigationFixture(choices, targets, roads)
    local g = graph(roads or {road('main', {p(0, 0), p(10, 0), p(20, 0), p(30, 0), p(40, 0), p(50, 0), p(100, 0)})})
    local value = plan(targets or {p(100, 0)}, p(0, 0), {maxMatchedEdgeJump = 20, maxTelemetryGapSeconds = 3})
    for _, item in ipairs(choices or {}) do value = choice(value, item.id, p(item.first, 0), p(item.last, 0), item.direction, item.toIndex, item.fromIndex) end
    local result = feasible(calculate(g, value))
    local execution, err = Navigation.start(value, result, {id = 'fixture-world'}, 'new')
    check(execution, err)
    return value, result, execution
end
local function sample(execution, result, x, at, extra)
    local telemetry = {position = p(x, 0), inVehicle = true, roadId = 'main', roadIdentityVerified = true}
    for key, value in pairs(extra or {}) do telemetry[key] = value end
    return Navigation.update(execution, result, telemetry, {sessionMs = at, gameHours = at / 3600000})
end

test('T12 valid continuous traversal credits a required interval, endpoint-only does not', function()
    local _, result, execution = navigationFixture({{id = 'must', first = 10, last = 30}})
    execution = sample(execution, result, 0, 0); execution = sample(execution, result, 10, 1000); execution = sample(execution, result, 30, 2000)
    check(execution.roadProgress.must.satisfied, 'a valid directed interval must be credited')
    local _, endpointResult, endpoint = navigationFixture({{id = 'must', first = 10, last = 30}})
    endpoint = sample(endpoint, endpointResult, 30, 0); endpoint = sample(endpoint, endpointResult, 31, 1000)
    check(not endpoint.roadProgress.must.satisfied, 'touching only the exit cannot satisfy the interval')
end)

test('T12 traversal on an earlier leg cannot satisfy a future-leg road', function()
    local _, result, execution = navigationFixture({{id = 'future', first = 20, last = 30, toIndex = 2, fromIndex = 1}}, {p(50, 0), p(100, 0)})
    execution = sample(execution, result, 0, 0); execution = sample(execution, result, 20, 1000); execution = sample(execution, result, 30, 2000)
    check(not execution.roadProgress.future.satisfied, 'a future-leg requirement cannot receive earlier traversal credit')
end)

test('T12 ordered overlaps cannot reuse already traversed interval portions', function()
    local _, result, execution = navigationFixture({{id = 'first', first = 10, last = 30}, {id = 'second', first = 20, last = 40}})
    for i, x in ipairs({0, 10, 20, 30, 40}) do execution = sample(execution, result, x, (i - 1) * 1000) end
    check(execution.roadProgress.first.satisfied, 'the first directed interval was traversed')
    check(not execution.roadProgress.second.satisfied, 'the second overlap requires returning to its own entry after the first exit')
end)

test('T12 low-confidence parallel-road matches cannot satisfy road obligations', function()
    local roads = {road('main', {p(0, 0), p(100, 0)}), road('parallel', {p(0, 0.4), p(100, 0.4)})}
    local _, result, execution = navigationFixture({{id = 'must', first = 10, last = 30}}, nil, roads)
    local guidance
    for i, x in ipairs({0, 10, 30}) do
        execution, guidance = sample(execution, result, x, (i - 1) * 1000, {position = p(x, 0.2), roadIdentityVerified = false})
    end
    check(guidance.mapMatch.confidence == 'ambiguous', 'parallel geometry must expose an ambiguous match')
    check(not execution.roadProgress.must.satisfied, 'uncertain map matching cannot credit required traversal')
end)

test('T22 new and resumed round trips retain distinct origin semantics', function()
    local g = graph({road('main', {p(0, 0), p(100, 0)})})
    local value = plan({p(100, 0)}, p(0, 0), {returnToOrigin = true}); value.origin.mode = 'current'
    local first = feasible(calculate(g, value, {position = p(0, 0)}))
    local execution = assert(Navigation.start(value, first, {id = 'fixture-world'}, 'new'))
    close(execution.tripOrigin.x, 0)
    local resumed = feasible(calculate(g, value, {position = p(40, 0), execution = execution}, {kind = 'remaining'}))
    close(resumed.resolvedOrigin.x, 40); close(resumed.returnStop.target.x, 0)
    local restored = assert(Navigation.start(value, resumed, {id = 'fixture-world'}, 'resume', execution))
    close(restored.tripOrigin.x, 0)
    local fresh = feasible(calculate(g, value, {position = p(40, 0)}))
    close(fresh.returnStop.target.x, 40)
    local newTrip = assert(Navigation.start(value, fresh, {id = 'fixture-world'}, 'new', execution))
    close(newTrip.tripOrigin.x, 40)
    check(Navigation.start(value, resumed, {id = 'other-world'}, 'resume', execution) == nil, 'progress cannot cross worlds')
end)

test('T22 resumed progress starts at the current position and returns to the original trip origin', function()
    local g = graph({road('main', {p(0, 0), p(100, 0)})})
    local value = plan({p(50, 0), p(100, 0)}, p(0, 0), {returnToOrigin = true}); value.origin.mode = 'current'
    local first = feasible(calculate(g, value, {position = p(0, 0)}))
    local execution = assert(Navigation.start(value, first, {id = 'fixture-world'}, 'new'))
    execution.reached[value.stops[1].id] = {kind = 'arrival', objectiveComplete = false}
    execution.currentStopId = value.stops[2].id
    local resumed = feasible(calculate(g, value, {position = p(60, 0), execution = execution}, {kind = 'remaining'}, first))
    close(resumed.boundaries.start.x, 60)
    close(resumed.legs[2].startPoint.x, 60)
    close(resumed.legs[2].distanceTiles, 40)
    close(resumed.returnStop.target.x, 0)
    local restored = assert(Navigation.start(value, resumed, {id = 'fixture-world'}, 'resume', execution))
    check(restored.reached[value.stops[1].id] and restored.currentStopId == value.stops[2].id, 'resume must preserve navigation progress')
    check(restored.objectives[value.stops[1].id] == nil, 'arrival cannot claim the loot objective')
end)

test('T22 unique geographic rebinding survives changed graph and road IDs while ambiguity needs review', function()
    local value = choice(plan({p(30, 0)}, p(0, 0)), 'saved', p(10, 0), p(20, 0))
    local a = graph({road('original', {p(0, 0), p(30, 0)})})
    local b = graph({road('unrelated', {p(100, 100), p(120, 100)}), road('renamed', {p(0, 0), p(15, 0), p(30, 0)})})
    feasible(calculate(a, value)); local rebound = feasible(calculate(b, value))
    check(rebound.choices[1].bound.roadId == 'renamed', 'unique geography must bind independently of transient IDs')
    local ambiguous = graph({road('one', {p(0, 0), p(30, 0)}), road('two', {p(0, 0), p(30, 0)})})
    conflict(calculate(ambiguous, value), 'road_needs_review')
    check(#value.roads == 1, 'ambiguous rebinding must not delete intent')
    local missing = graph({road('split-left', {p(0, 0), p(15, 0)}), road('split-right', {p(15, 0), p(30, 0)})})
    conflict(calculate(missing, value), 'road_needs_review')
end)

test('T22 choosing an alternative persists directed geographic intent through a graph rebuild', function()
    local roads = {road('direct', {p(0, 0), p(20, 0)}), road('detour', {p(0, 0), p(0, 10), p(20, 10), p(20, 0)})}
    local g = graph(roads)
    local value = plan({p(20, 0)}, p(0, 0), {alternativeCount = 1})
    local result = feasible(calculate(g, value))
    check(#result.alternatives == 1, 'a feasible distinct alternative must be offered in this fixture')
    local selected, err = Routing.chooseAlternative(value, result, 1)
    check(selected, err); check(#selected.roads > 0, 'selection must save road intent')
    local rebuilt = graph({roads[2], roads[1]})
    local restored = feasible(calculate(rebuilt, selected))
    close(restored.distanceTiles, result.alternatives[1].distanceTiles)
    check(roadNames(restored.legs[1]) == 'detour', 'saved selection must restore the chosen geometry')
end)

test('T10 negative or missing objective costs cannot produce an exact route', function()
    local g = graph({road('main', {p(0, 0), p(10, 0), p(20, 0)})})
    conflict(calculate(g, plan({p(20, 0)}, p(0, 0), {objective = 'time'}), {edgeCosts = {main = {secondsPerTile = -1}}}), 'negative_cost')
    local missing = road('missing', {p(0, 0), p(20, 0)}); missing.properties.fuelPerTile = nil
    conflict(calculate(graph({missing}), plan({p(20, 0)}, p(0, 0), {objective = 'fuel'})), 'objective_unavailable')
    local invalid, reason = Routing.newPlan({p(20, 0)}, {mode='fixed',point=p(0,0)}, {turnPenaltyCost=-1,uTurnPenaltyCost=-1})
    check(not invalid and type(reason)=='string', 'negative saved transition penalties must reject before activation')
    local task = Routing.calculateJob(g, plan({p(20, 0)}, p(0, 0)), {
        turnRestrictions = {[originalEdge(g, 'main', 0, 0, 10, 0)] = {[originalEdge(g, 'main', 10, 0, 20, 0)] = {cost = -1}}}})
    local ended
    for _ = 1, 10000 do local state = task.step(7); if state.done then ended = state; break end end
    check(ended and (ended.error or ended.result and ended.result.feasible == false), 'negative transition costs must fail closed')
end)

test('T19 coroutine jobs finish with tiny budgets and cancellation preserves original intent', function()
    local roads = {}
    for i = 1, 40 do roads[i] = road('road-' .. i, {p(i * 100, 0), p(i * 100 + 20, 0)}) end
    local task = Routing.graphJob(roads)
    local first = task.step(1)
    check(not first.done, 'one operation cannot consume an entire nontrivial graph job')
    task.cancel(); local cancelled = task.step(1)
    check(cancelled.done and cancelled.error == 'cancelled', 'graph cancellation must finish on the next step')
    local g = graph({road('main', {p(0, 0), p(40, 0)})})
    local value = plan({p(30, 0), p(10, 0), p(20, 0)}, p(0, 0))
    local routeTask = Routing.calculateJob(g, value); check(not routeTask.step(1).done, 'routing must yield'); routeTask.cancel()
    check(routeTask.step(1).error == 'cancelled', 'routing cancellation must finish on the next step')
    local optimization = Routing.optimizeJob(g, value); optimization.cancel()
    local stopped = optimization.step(1)
    check(stopped.done and stopped.result.cancelled and stopped.result.exactness == 'unchanged', 'early optimization cancellation returns the original feasible intent')
    for i, stop in ipairs(value.stops) do check(stopped.result.plan.stops[i].id == stop.id, 'cancel cannot lose the original order') end
    local completed = finish(Routing.calculateJob(g, value), 1)
    feasible(completed)
    close(completed.cost, 60)
end)

test('T22 a reconnect can omit completed and explicitly skipped targets without a prior calculation', function()
    local g=graph({road('main',{p(0,0),p(100,0)})})
    local value=plan({p(10000,10000),p(50,0),p(100,0)},p(0,0)); value.origin.mode='current'
    local execution={currentStopId=value.stops[2].id,reached={[value.stops[1].id]=true},skipped={[value.stops[2].id]=true},roadProgress={}}
    local result=feasible(calculate(g,value,{position=p(60,0),execution=execution},{kind='remaining'}))
    close(result.distanceTiles,40)
    check(result.legs[1].completed and result.legs[2].completed,'Historical targets require no new path or floor snap')
    close(result.legs[3].startPoint.x,60)
    execution.reached[value.stops[3].id]=true
    result=feasible(calculate(g,value,{position=p(60,0),execution=execution},{kind='remaining'}))
    close(result.distanceTiles,0)
    check(#result.geometry==0,'A finished trip must not route back to completed destinations')
end)

test('NAV-15 stable road updates retain one intent and fail closed on invalid edits',function()
    local g=graph({road('main',{p(0,0),p(100,0)})})
    local value=choice(plan({p(100,0)},p(0,0)),'section',p(10,0),p(20,0),'forward')
    local updated,why=Routing.edit(value,{type='updateRoad',roadId='section',changes={mode='prefer',direction='either',anchor={entry=p(15,0),exit=p(25,0)}}})
    check(updated,why); check(#updated.roads==1 and updated.roads[1].id=='section','An edit must keep the same intent identity')
    check(updated.roads[1].mode=='prefer' and value.roads[1].mode=='must','The original plan is immutable')
    feasible(calculate(g,updated))
    check(not Routing.edit(value,{type='updateRoad',roadId='section',changes={direction='sideways'}}),'Invalid direction must reject')
    check(not Routing.edit(value,{type='updateRoad',roadId='section',changes={anchor={entry=p(5,0),exit={x='bad',y=0}}}}),'Invalid interval must reject')
    check(not Routing.edit(value,{type='updateRoad',roadId='missing',changes={mode='avoid'}}),'Unknown identity must reject')
    check(not Routing.edit(value,{type='updateRoad',roadId='section',changes={anchor={entry=p(5,0),exit=p(5,0)}}}),'A zero-length interval must reject')
    check(not Routing.edit(value,{type='updateRoad',roadId='section',changes={exception='approved'}}),'A malformed exception must reject')
    check(not Routing.edit(value,{type='updateRoad',roadId='section',changes=false}),'Malformed changes must reject')
    updated=assert(Routing.edit(value,{type='updateRoad',roadId='section',changes={mode='must'}}))
    conflict(calculate(g,updated,{restrictions={closedRoads={'main'}}}),'required_road_conflict')
    check(#updated.roads==1 and updated.roads[1].mode=='must','An infeasible route retains its pending road obligation')
end)

test('NAV-23 changed incoming state revalues retained suffix using the independent turn oracle',function()
    local g=graph({road('direct',{p(-10,0),p(0,0)},{direction='forward'}),
        road('detour',{p(-10,0),p(-10,-5),p(0,0)},{direction='forward'}),road('suffix',{p(0,0),p(10,0)},{direction='forward'})})
    local value=plan({p(0,0),p(10,0)},p(-10,0),{objective='time'}); value.origin.mode='current'
    local direct=originalEdge(g,'direct',-10,0,0,0); local suffix=originalEdge(g,'suffix',0,0,10,0)
    local context={position=p(-10,0),turnRestrictions={[direct]={[suffix]={seconds=50}}}}
    local before=feasible(calculate(g,value,context)); context.position=p(-1,0)
    local after=feasible(calculate(g,value,context,nil,before))
    local expected=oracle({arc('direct','O','J',1),arc('suffix','J','T',10)},'O',{{node='J'}},'time',{direct={suffix=50}},false,'suffix')+10
    close(after.cost,expected); close(after.expectedSeconds,61); close(after.legs[2].expectedSeconds,60)
    check(after.legs[2].reused and after.legs[2].boundaryRevalidated,'A changed join must revalue the retained next leg')
    check(#after.changedLegIds==2,'A material downstream turn estimate is an actual changed dependency')
    check(after.exactness=='best_within_retained_route','Retaining a downstream path narrows the exactness claim')
end)

test('NAV-23 metadata reuse retains road obligations and exactness but material costs require search',function()
    local g=graph({road('main',{p(0,0),p(100,0)})})
    local value=choice(plan({p(30,0),p(60,0),p(100,0)},p(0,0)),'required',p(40,0),p(50,0),'forward',2,1)
    local before=feasible(calculate(g,value))
    local edited=assert(Routing.edit(value,{type='updateStop',stopId=value.stops[1].id,changes={note='Supplies',durationSeconds=12}}))
    local after=feasible(calculate(g,edited,{},nil,before))
    check(after.search.states==0 and #after.changedLegIds==0,'Metadata cannot invalidate a compatible path')
    check(after.exactness==before.exactness,'Unchanged paths keep their exactness contract')
    check(#after.obligations==1 and after.legs[2].obligations[1].id=='required','Reuse cannot satisfy or drop a required road')
    close(after.distanceTiles,100); close(after.expectedSeconds,100); close(after.includingDwellSeconds,112)
    local changed=feasible(calculate(g,edited,{vehicle={mass=1000}},nil,after))
    check(changed.search.states>0,'Changed vehicle dependency must not reuse the previous cost snapshot')
    for _,leg in ipairs(changed.legs) do check(not leg.reused,'All legs depend on the changed vehicle profile') end
    check(changed.exactness=='optimal_within_graph_for_fixed_stop_order','A full search restores full fixed-order exactness')
end)

test('NAV-23 reuse follows material vehicle inputs and current road obligation progress',function()
    local g=graph({road('main',{p(0,0),p(100,0)})})
    local value=choice(plan({p(100,0)},p(0,0)),'reverse-section',p(20,0),p(80,0),'reverse')
    local before=feasible(calculate(g,value,{vehicle={mass=1000,speedKmHour=10,fuel=30}})); close(before.distanceTiles,220)
    local edited=assert(Routing.edit(value,{type='updateStop',stopId=value.stops[1].id,changes={note='Directions'}}))
    local unchanged=feasible(calculate(g,edited,{vehicle={mass=1000,speedKmHour=20,fuel=29}},nil,before))
    check(unchanged.search.states==0,'Transient telemetry cannot invalidate a frozen unchanged path model')
    local progressed=feasible(calculate(g,edited,{vehicle={mass=1000},execution={roadProgress={['reverse-section']={satisfied=true}}}},nil,unchanged))
    close(progressed.distanceTiles,100); check(progressed.search.states>0,'Newly satisfied road obligations change path feasibility inputs')
    check(#progressed.obligations==1 and progressed.obligations[1].id=='reverse-section','Execution progress never removes the saved road intent')
end)

test('NAV-23 a removed stop projection cannot invalidate an unrelated retained path',function()
    local g=graph({road('main',{p(0,0),p(100,0)})})
    local value=plan({p(20,0),p(80,0),p(10,0),p(100,0)},p(0,0))
    local before=feasible(calculate(g,value))
    local edited=assert(Routing.edit(value,{type='updateStop',stopId=value.stops[2].id,changes={target=p(75,0)}}))
    local after=feasible(calculate(g,edited,{},nil,before))
    close(after.distanceTiles,230); check(after.legs[1].reused and after.legs[4].reused,'Unchanged endpoints retain their geometry across removed query splits')
    check(#after.changedLegIds==2,'Only the moved endpoint adjacent paths change')
end)

test('NAV-20 imported route arrays and metadata reject malformed shapes without losing legacy empty arrays',function()
    local value=plan({},p(0,0)); check(Routing.validatePlan(value),'Legacy empty tables are valid arrays')
    value.stops={hidden={id='unread-stop'}}; check(not Routing.validatePlan(value),'Object-shaped stops must reject')
    value.stops={}; value.roads={hidden={id='unread-road'}}; check(not Routing.validatePlan(value),'Object-shaped road choices must reject')
    value.roads={}; value.tags={hidden='unread-tag'}; check(not Routing.validatePlan(value),'Object-shaped tags must reject')
    value.tags={}; value.name={}; check(not Routing.validatePlan(value),'Invalid route text must reject')
    value.name='Valid'; value.stops={false}; check(not Routing.validatePlan(value),'Scalar stop entries must reject')
    value.stops={}; value.roads={false}; check(not Routing.validatePlan(value),'Scalar road entries must reject')
end)

test('NAV-23 retained stationary stops preserve the last directed arrival for every retained scope',function()
    local g=graph({road('east',{p(0,0),p(10,0),p(20,0)},{direction='forward'}),
        road('north',{p(10,0),p(10,10)},{direction='forward'}),
        road('detour-north',{p(20,0),p(20,10)},{direction='forward'}),
        road('detour-west',{p(20,10),p(10,10)},{direction='forward'})})
    local incoming=originalEdge(g,'east',0,0,10,0)
    local outgoing=originalEdge(g,'north',10,0,10,10)
    for _,stationary in ipairs({false,true}) do
        local context={turnRestrictions={[incoming]={[outgoing]=false}},incomingEdge=stationary and incoming or nil}
        local value=plan({p(10,0),p(10,0),p(20,0)},stationary and p(10,0) or p(0,0))
        local before=feasible(calculate(g,value,context))
        local edited=assert(Routing.edit(value,{type='updateStop',stopId=value.stops[3].id,changes={target=p(10,10)}}))
        local expected=stationary and 30 or 40
        close(feasible(calculate(g,edited,context,{kind='all'})).distanceTiles,expected)
        for _,scope in ipairs({{kind='selectedLeg',stopId=value.stops[3].id},{kind='fromStop',stopId=value.stops[2].id},{}}) do
            local after=feasible(calculate(g,edited,context,scope.kind and scope or nil,before))
            close(after.distanceTiles,expected,'A stationary retained stop cannot erase a forbidden turn')
            check(after.boundaries.startIncoming~=nil,'The retained boundary publishes its incoming edge')
            check(roadNames(after.legs[3])=='east,detour-north,detour-west','The final leg must take the directed detour')
        end
    end
end)

test('NAV-23 retained suffix publishes the actual join point',function()
    local g=graph({road('main',{p(0,0),p(10,0),p(20,0)})})
    local value=plan({p(10,0),p(20,0)},p(0,0))
    local before=feasible(calculate(g,value))
    local after=feasible(calculate(g,value,{}, {kind='selectedLeg',stopId=value.stops[1].id},before))
    check(after.boundaries.retainedOutgoing~=nil,'The selected leg retains a suffix edge')
    close(after.boundaries.join.x,10); close(after.boundaries.join.y,0)
end)

test('stop priorities prefer earlier feasible visits before route distance without changing manual order',function()
    local g=graph({road('main',{p(0,0),p(100,0)})})
    local value=plan({{id='low',target=p(10,0),priority=0},{id='high',target=p(80,0),priority=100}},p(0,0),{objective='shortest'})
    local manual=feasible(calculate(g,value))
    close(manual.cost,80)
    local optimized=finish(Routing.optimizeJob(g,value,{}))
    feasible(optimized.calculation)
    check(value.stops[1].targetId=='low','Optimization must leave the caller manual plan untouched')
    check(optimized.plan.stops[1].targetId=='high','Higher priority should be visited first even when it increases distance')
    close(optimized.calculation.cost,150)
    close(optimized.priorityScore,100)
    check(optimized.provenOptimal==false and optimized.constraintsPreserved==true)
    local locked=assert(Routing.edit(value,{type='updateStop',stopId=value.stops[1].id,changes={locked=true}}))
    local constrained=finish(Routing.optimizeJob(g,locked,{}))
    check(constrained.plan.stops[1].targetId=='low','Priorities cannot move locked positions')
    local dependent=assert(Routing.edit(value,{type='updateStop',stopId=value.stops[2].id,changes={dependsOn={value.stops[1].id}}}))
    constrained=finish(Routing.optimizeJob(g,dependent,{}))
    check(constrained.plan.stops[1].targetId=='low','Priorities cannot violate required dependencies')
    local disconnected=graph({road('near',{p(0,0),p(20,0)}),road('far',{p(70,0),p(100,0)})})
    check(finish(Routing.optimizeJob(disconnected,value,{})).feasible==false,'Priorities cannot create a missing path')
    local excluded=plan({{target=p(80,0),priority=100}},p(0,0),{objective='shortest',avoidHighways='exclude'})
    local highway=graph({road('highway',{p(0,0),p(100,0)},{highway=true})})
    check(finish(Routing.optimizeJob(highway,excluded,{})).feasible==false,'Priorities cannot violate hard highway exclusion')
    for _,priority in ipairs({-1,101,1.5,10^308,math.huge,0/0}) do
        local edited=Routing.edit(value,{type='updateStop',stopId=value.stops[2].id,changes={priority=priority}})
        check(edited==nil,'The public edit API must reject priorities outside integer0..100')
        value.stops[2].priority=priority
        check(not Routing.validatePlan(value),'Invalid persisted priorities cannot activate')
        local invalid=finish(Routing.optimizeJob(g,value,{}))
        check(invalid.feasible==false and invalid.conflicts[1].code=='invalid_plan','Optimization must refuse invalid priorities before scoring')
        value.stops[2].priority=100
    end
end)

print(string.format('Routing domain fixtures. %d passed, %d failed. Native driving and UI remain unverified.', cases - #failures, #failures))
if #failures > 0 then os.exit(1) end
