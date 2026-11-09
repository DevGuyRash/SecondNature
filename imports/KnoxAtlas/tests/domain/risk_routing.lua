local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path end
local Risk = require "KnoxAtlas/Risk"
local Routing = require "KnoxAtlas/Routing"
local passed = 0

local function near(actual, expected)
    assert(type(actual) == "number" and math.abs(actual - expected) < 0.000001,
        "expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    run(); passed = passed + 1; print("PASS " .. name)
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}; for key, item in pairs(value) do result[key] = copy(item) end; return result
end

local function point(x, y, z) return {x=x, y=y or 0, z=z or 0} end
local function finish(job)
    for _=1, 1000000 do
        local state = job.step(17)
        if state.done then assert(not state.error, state.error); return state.result end
    end
    error("fixture exceeded its operation limit")
end

local function road(id, points)
    return {id=id, points=points, width=4, properties={direction="forward"}}
end

local options = {scopeId="fixture-world", mapSignature="fixture-map", rulesSignature="fixture-rules",
    gameHours=100, cellTiles=8, observedRisk=true, staticRisk=false, riskLifetime=24}

local function sightings(risk, points, hour, extra)
    local sample = copy(options)
    sample.source, sample.sightings, sample.gameHours = "native_player_spotted_list", points, hour or 100
    for key, value in pairs(extra or {}) do sample[key] = value end
    return risk:observe(sample, options)
end

local function calculate(graph, context, objective, start, target, extra)
    local settings = {objective=objective, alternativeCount=0, maxSnapDistance=0.1}
    for key, value in pairs(extra or {}) do settings[key] = value end
    local plan, failure = Routing.newPlan({target}, {mode="fixed", point=start}, settings, {id="fixture-world"})
    assert(plan, failure)
    return finish(Routing.calculateJob(graph, plan, context))
end

test("static population propensity changes exposure routes without making a live population claim", function()
    local graph = finish(Routing.graphJob({road("direct", {point(0, 4), point(24, 4)}),
        road("detour", {point(0, 4), point(0, 12), point(24, 12), point(24, 4)})}))
    local settings = copy(options); settings.staticRisk, settings.observedRisk = true, false
    settings.staticAt = function(_, y) return y < 8 and 255 or 51 end
    local context = finish(Risk.new():edgeCostsJob(graph, settings))
    local shortest = calculate(graph, context, "distance", point(0, 4), point(24, 4))
    local exposure = calculate(graph, context, "risk", point(0, 4), point(24, 4))
    assert(shortest.feasible and exposure.feasible)
    near(shortest.distanceTiles, 24); near(shortest.risk, 3)
    near(exposure.distanceTiles, 40); near(exposure.risk, 1.8)
    assert(context.coverage.noSafetyClaim and context.coverage.staticEvidence == "map_population_propensity")
end)

test("partial-edge stops integrate only the actual traveled exposure", function()
    local changing = road("changing", {point(0, 4), point(16, 4)})
    changing.properties.direction = nil
    local graph = finish(Routing.graphJob({changing}))
    local settings = copy(options); settings.staticRisk = true
    settings.staticAt = function(x) return x < 8 and 255 or 51 end
    local context = Risk.new():edgeCosts(graph, settings)
    local first = calculate(graph, context, "risk", point(0, 4), point(4, 4))
    local second = calculate(graph, context, "risk", point(8, 4), point(16, 4))
    assert(first.feasible and second.feasible)
    near(first.risk, 0.5); near(second.risk, 0.2)
    local reverse = calculate(graph, context, "risk", point(16, 4), point(8, 4))
    assert(reverse.feasible); near(reverse.risk, 0.2)
end)

test("manual closures override every exposure preference until explicitly disabled", function()
    local graph = finish(Routing.graphJob({road("direct", {point(0, 4), point(24, 4)}),
        road("detour", {point(0, 4), point(0, 12), point(24, 12), point(24, 4)})}))
    local settings = copy(options); settings.staticRisk, settings.observedRisk = true, false
    settings.staticAt = function(_, y) return y < 8 and 51 or 255 end
    local context = Risk.new():edgeCosts(graph, settings)
    local plan = assert(Routing.newPlan({point(24, 4)}, {mode="fixed", point=point(0, 4)},
        {objective="risk", alternativeCount=0, maxSnapDistance=0.1}, {id="fixture-world"}))
    plan.blocks = {{x1=8, y1=3, x2=16, y2=5, z=0}}
    local blocked = finish(Routing.calculateJob(graph, plan, context))
    assert(blocked.feasible); near(blocked.distanceTiles, 40); near(blocked.risk, 4.2)
    plan.settings.respectManualBlocks = false
    local allowed = finish(Routing.calculateJob(graph, plan, context))
    assert(allowed.feasible); near(allowed.distanceTiles, 24); near(allowed.risk, 0.6)
end)

test("empty scans and hidden-actor sources never create a clear-area model", function()
    local graph = finish(Routing.graphJob({road("unknown", {point(0, 4), point(8, 4)})}))
    local risk = Risk.new()
    assert(not sightings(risk, {}).changed)
    assert(not sightings(risk, {point(1, 4)}, 100, {source="loaded_zombie_list"}).changed)
    assert(risk:serialize() == nil)
    local context = risk:edgeCosts(graph, options)
    assert(context.coverage.unknownEdges == 1)
    local result = calculate(graph, context, "risk", point(0, 4), point(8, 4))
    assert(not result.feasible and result.conflicts[1].code == "objective_unavailable")
end)

test("correlated positive sightings age in game hours without repeated-frame accumulation", function()
    local graph = finish(Routing.graphJob({road("seen", {point(0, 4), point(8, 4)})}))
    local risk = Risk.new()
    local visible = {point(1, 4), point(2, 4), point(3, 4), point(4, 4)}
    assert(sightings(risk, visible).changed)
    for _=1, 60 do sightings(risk, visible) end
    local context = risk:edgeCosts(graph, options)
    local now = calculate(graph, context, "risk", point(0, 4), point(8, 4))
    assert(now.feasible); near(now.risk, 4)
    local aged = copy(options); aged.gameHours = 112
    local later = calculate(graph, risk:edgeCosts(graph, aged), "risk", point(0, 4), point(8, 4))
    assert(later.feasible); near(later.risk, 2.4261226388505337)
    local expired = copy(options); expired.gameHours = 125
    assert(not calculate(graph, risk:edgeCosts(graph, expired), "risk", point(0, 4), point(8, 4)).feasible)
    local longer = copy(expired); longer.riskLifetime = 48
    assert(calculate(graph, risk:edgeCosts(graph, longer), "risk", point(0, 4), point(8, 4)).feasible)
end)

test("unknown parts remain unknown unless the user explicitly supplies a prior", function()
    local graph = finish(Routing.graphJob({road("partial", {point(0, 4), point(16, 4)})}))
    local risk = Risk.new(); sightings(risk, {point(1, 4), point(2, 4)})
    local context = risk:edgeCosts(graph, options)
    assert(not calculate(graph, context, "risk", point(0, 4), point(16, 4)).feasible)
    near(context.edgeCosts[graph.edgeIds[1]].observedExposure, 2)
    local settings = copy(options); settings.unknownPerTile = 0.5
    context = risk:edgeCosts(graph, settings)
    local assumed = calculate(graph, context, "risk", point(0, 4), point(16, 4))
    assert(assumed.feasible); near(assumed.risk, 6)
    assert(context.coverage.state == "includes_user_prior"); near(context.coverage.assumedTiles, 8)
    assert(not context.edgeCosts[graph.edgeIds[1]].riskKnown)
end)

test("layer switches, floors, map rules and world identity bound private evidence", function()
    local graph = finish(Routing.graphJob({road("scope", {point(0, 4), point(8, 4)})}))
    local risk = Risk.new(); sightings(risk, {point(1, 4)})
    for _, change in ipairs({{observedRisk=false}, {scopeId="other-world"}, {mapSignature="other-map"},
        {rulesSignature="other-rules"}, {gameHours=99}, {cellTiles=16}}) do
        local settings = copy(options); for key, value in pairs(change) do settings[key] = value end
        assert(not calculate(graph, risk:edgeCosts(graph, settings), "risk", point(0, 4), point(8, 4)).feasible)
    end
    assert(not sightings(risk, {point(1, 4)}, 101, {scopeId="other-world"}).changed)
    local upper = finish(Routing.graphJob({road("upper", {point(0, 4, 1), point(8, 4, 1)})}))
    local settings = copy(options); settings.staticRisk = true; settings.staticAt = function() return 255 end
    assert(risk:edgeCosts(upper, settings).coverage.completeEdges == 0)
    local restored = Risk.new(risk:serialize())
    near(calculate(graph, restored:edgeCosts(graph, options), "risk", point(0, 4), point(8, 4)).risk, 1)
    restored:reset(); assert(restored:serialize() == nil)
end)

test("static reads are cached and long graph work yields before publication", function()
    local roads = {}
    for index=1, 300 do roads[index] = road("road-" .. index, {point(0, index * 16), point(16, index * 16)}) end
    local graph = finish(Routing.graphJob(roads))
    local risk, calls = Risk.new(), 0
    local settings = copy(options); settings.staticRisk, settings.observedRisk = true, false
    settings.staticAt = function() calls = calls + 1; return 255 end
    local job = risk:edgeCostsJob(graph, settings)
    assert(not job.step(1).done)
    local first = finish(job); assert(first.coverage.completeEdges == 300)
    local initialCalls = calls
    assert(risk:edgeCosts(graph, settings) == first and calls == initialCalls)
    settings.gameHours = 101
    assert(risk:edgeCosts(graph, settings).coverage.completeEdges == 300 and calls == initialCalls)
    local cancelled = risk:edgeCostsJob(graph, settings); cancelled.cancel()
    assert(cancelled.step(1).error == "Cancelled")
end)

test("transient missing metadata and explicit unknown-grade inference remain honest", function()
    local graph = finish(Routing.graphJob({road("loading", {point(0, 4), point(8, 4)})}))
    local settings = copy(options); settings.staticRisk, settings.observedRisk = true, false
    local available = false
    settings.staticAt = function() if available then return 255 end end
    local risk = Risk.new()
    assert(risk:edgeCosts(graph, settings).coverage.completeEdges == 0)
    available = true; settings.gameHours = 101
    assert(risk:edgeCosts(graph, settings).coverage.completeEdges == 1)
    local unknown = road("unknown-grade", {{x=0, y=4}, {x=8, y=4}})
    graph = finish(Routing.graphJob({unknown}, {inferCrossings=true}))
    assert(risk:edgeCosts(graph, settings).coverage.completeEdges == 0)
    settings.inferGround = true
    local context = risk:edgeCosts(graph, settings)
    assert(context.coverage.completeEdges == 1 and context.edgeCosts[graph.edgeIds[1]].inferredLevel)
    assert(context.coverage.noSafetyClaim)
end)

test("private retention and incoming sighting counts have hard limits", function()
    local risk = Risk.new()
    for index=1, 9 do
        local visible = {}
        for cell=1, 256 do visible[cell] = point(((index - 1) * 256 + cell) * 8, 4) end
        assert(sightings(risk, visible, index).accepted == 256)
    end
    local saved = risk:serialize(); assert(#saved.cells == 2048)
    local visible = {}; for index=1, 300 do visible[index] = point(1, 4) end
    local result = sightings(risk, visible, 1000)
    assert(result.accepted == 256 and result.discarded == 44)
    saved = risk:serialize(); assert(#saved.cells == 1 and saved.cells[1].count == 256)
    assert(saved.cells[1].actors == nil and saved.cells[1].ids == nil)
end)

print("Risk routing fixtures. " .. passed .. " passed. Native visibility binding and actual SP/MP sightings require live game verification.")
