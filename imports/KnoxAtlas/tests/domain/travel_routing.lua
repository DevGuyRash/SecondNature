local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path end
local Tracker = require "KnoxAtlas/TravelTracker"
local Routing = require "KnoxAtlas/Routing"
local passed = 0

local function near(actual, expected)
    assert(type(actual) == "number" and math.abs(actual - expected) < 0.00001,
        "expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    run(); passed = passed + 1; print("PASS " .. name)
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}; for name, item in pairs(value) do result[name] = copy(item) end; return result
end

local function point(x, y) return {x=x, y=y or 0, z=0} end
local vehicle = {id="fixture-car", definition="Base.FixtureCar", mass=1000, engineCondition=100,
    engineRunning=true, fuelCapacity=20, fuelUnits="litre", fuelSynchronization="local",
    tankId="fixture-tank", towing=false, towed=false, parts={Engine=100, GasTank=100}}
local options = {scopeId="fixture-world", rulesSignature="fixture-rules", mapSignature="fixture-map"}

local function drive(tracker, class, seconds, fuelRate, extra, firstTrip, count)
    for index=firstTrip or 1, (firstTrip or 1) + (count or 5) - 1 do
        local start = (index - 1) * seconds
        for second=index == (firstTrip or 1) and 0 or 1, seconds do
            local elapsed = start + second
            local telemetry = {position=point(elapsed * 100 / seconds), sessionId="session-" .. class, vehicle=copy(vehicle)}
            telemetry.vehicle.fuel = 20 - elapsed * 100 / seconds * fuelRate
            local clock = {sessionMs=elapsed * 1000, activeSeconds=elapsed, multiplier=1, quality="verified_active_wall"}
            local context = copy(options)
            context.roadId, context.roadClass, context.roadPositionTiles = "training-" .. class, class, telemetry.position.x
            context.mapMatchVerified, context.ambiguous = true, false
            context.fuelUnitsVerified, context.fuelQuantum, context.fuelActionsKnown = true, 0.01, true
            context.refueled, context.removed, context.completed = 0, 0, second == seconds
            for name, value in pairs(extra or {}) do context[name] = value end
            tracker:sample(telemetry, clock, context)
        end
    end
end

local function finish(job)
    for _=1, 1000000 do
        local state = job.step(31)
        if state.done then assert(not state.error, state.error); return state.result end
    end
    error("routing job exceeded fixture limit")
end

local function road(id, points, class)
    return {id=id, points=points, width=4, properties={class=class, direction="forward"}}
end

local function graph(roads) return finish(Routing.graphJob(roads)) end
local function route(g, context, objective, target, settings)
    settings = copy(settings or {}); settings.objective, settings.alternativeCount = objective, 0
    settings.maxSnapDistance = 1
    local plan, failure = Routing.newPlan({target or point(100)}, {mode="fixed", point=point(0)}, settings, {id="fixture-world"})
    assert(plan, failure)
    return finish(Routing.calculateJob(g, plan, context))
end

local trained = Tracker.new()
drive(trained, "direct", 50, 0.02)
drive(trained, "fast", 10, 0.01)
drive(trained, "efficient", 20, 0.001)
local g = graph({road("direct", {point(0), point(100)}, "direct"),
    road("fast", {point(0), point(0, 50), point(100, 50), point(100)}, "fast"),
    road("efficient", {point(0), point(0, -100), point(100, -100), point(100)}, "efficient")})
local telemetry = {vehicle=copy(vehicle)}

test("completed traversals produce distinct shortest, fastest, and fuel routes", function()
    local context = trained:routeContext(g, telemetry, options)
    local shortest = route(g, context, "distance"); assert(shortest.feasible)
    near(shortest.distanceTiles, 100); near(shortest.expectedSeconds, 50); near(shortest.fuel, 2)
    local fastest = route(g, context, "time"); assert(fastest.feasible)
    near(fastest.distanceTiles, 200); near(fastest.expectedSeconds, 20); near(fastest.fuel, 2)
    local efficient = route(g, context, "fuel"); assert(efficient.feasible)
    near(efficient.distanceTiles, 300); near(efficient.expectedSeconds, 60); near(efficient.fuel, 0.3)
    assert(context.coverage.fuelUnits == "litre")
end)

test("time and fuel options independently control prediction and recording", function()
    local timeOnly = copy(options); timeOnly.learnFuel = false
    local context = trained:routeContext(g, telemetry, timeOnly)
    assert(route(g, context, "time").feasible)
    assert(not route(g, context, "fuel").feasible)
    local fuelOnly = copy(options); fuelOnly.learnTime = false
    context = trained:routeContext(g, telemetry, fuelOnly)
    assert(route(g, context, "fuel").feasible)
    assert(not route(g, context, "time").feasible)
    local fuelTracker = Tracker.new(); drive(fuelTracker, "direct", 10, 0.01, {learnTime=false})
    context = fuelTracker:routeContext(g, telemetry, options)
    assert(context.edgeCosts.direct.secondsPerTile == nil); near(context.edgeCosts.direct.fuelPerTile, 0.01)
    local timeTracker = Tracker.new(); drive(timeTracker, "direct", 10, 0.01, {learnFuel=false})
    context = timeTracker:routeContext(g, telemetry, options)
    near(context.edgeCosts.direct.secondsPerTile, 0.1); assert(context.edgeCosts.direct.fuelPerTile == nil)
    local disabled = Tracker.new(); drive(disabled, "direct", 10, 0.01, {learnTime=false, learnFuel=false})
    assert(disabled:serialize() == nil)
end)

test("inclusive rates omit ordinary turns while explicit transition costs remain", function()
    local bend = graph({road("bend", {point(0), point(10), point(10, 10)}, "direct")})
    local context = trained:routeContext(bend, telemetry, options)
    local settings = {turnSeconds=9, turnFuel=0.7}
    local result = route(bend, context, "time", point(10, 10), settings); assert(result.feasible)
    near(result.expectedSeconds, 10); near(result.fuel, 0.4)
    local incoming, outgoing = bend.edgeIds[1], bend.edgeIds[2]
    context = copy(context)
    context.turnRestrictions = {[incoming]={[outgoing]={seconds=7, fuel=0.2, cost=3}}}
    result = route(bend, context, "time", point(10, 10), settings); assert(result.feasible)
    near(result.expectedSeconds, 17); near(result.fuel, 0.6); near(result.cost, 20)
    context.turnRestrictions[incoming][outgoing] = false
    assert(not route(bend, context, "time", point(10, 10), settings).feasible)
    local mixed = {edgeCosts={bend={secondsPerTile=0.5, timeIncludesOrdinaryTurns=true}}}
    result = route(bend, mixed, "time", point(10, 10), settings); assert(result.feasible)
    near(result.expectedSeconds, 10); assert(result.fuel == nil)
    local explicit = road("explicit", {point(10), point(10, 10)}, "direct")
    explicit.properties.secondsPerTile = 0.3
    local blended = graph({road("learned", {point(0), point(10)}, "direct"), explicit})
    result = route(blended, {edgeCosts={learned={secondsPerTile=0.5, timeIncludesOrdinaryTurns=true}}},
        "time", point(10, 10), settings)
    assert(result.feasible); near(result.expectedSeconds, 17)
end)

test("current telemetry and model revisions invalidate cached costs", function()
    local first = trained:routeContext(g, telemetry, options)
    assert(trained:routeContext(g, telemetry, copy(options)) == first)
    local changed = copy(telemetry); changed.vehicle.mass = 1100
    assert(not route(g, trained:routeContext(g, changed, options), "time").feasible)
    changed = copy(telemetry); changed.vehicle.parts.Engine = 50
    assert(not route(g, trained:routeContext(g, changed, options), "time").feasible)
    changed = copy(telemetry); changed.vehicle.towing = true
    assert(not route(g, trained:routeContext(g, changed, options), "time").feasible)
    local other = copy(options); other.scopeId = "different-world"
    assert(not route(g, trained:routeContext(g, telemetry, other), "time").feasible)
    drive(trained, "direct", 50, 0.02, nil, 6, 1)
    assert(trained:routeContext(g, telemetry, options).signature ~= first.signature)
    local restored = Tracker.new(trained:serialize())
    near(route(g, restored:routeContext(g, telemetry, options), "time").expectedSeconds, 20)
    restored:reset()
    assert(not route(g, restored:routeContext(g, telemetry, options), "time").feasible)
end)

test("unresolved native street matching cannot train contextual traversal", function()
    local tracker = Tracker.new()
    drive(tracker, "direct", 10, 0.01, {mapMatchVerified=false})
    assert(tracker:serialize() == nil)
    local model = trained:serialize()
    local restored = Tracker.new(model)
    drive(restored, "direct", 10, 0.01, {mapMatchVerified=false})
    assert(restored:serialize().revision == model.revision)
    near(route(g, restored:routeContext(g, telemetry, options), "time").expectedSeconds, 20)
end)

print("Travel and routing fixtures. " .. passed .. " passed. Native driving and fuel units remain unverified.")
