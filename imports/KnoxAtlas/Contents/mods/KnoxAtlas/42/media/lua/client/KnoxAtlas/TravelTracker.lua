local Learning = require "KnoxAtlas/Learning"
local Tracker = {}
Tracker.__index = Tracker

local MIN_SECONDS, MIN_DISTANCE = 10, 100
local GROUP_SECONDS, LONG_STOP_SECONDS, MAX_GAP_SECONDS = 60, 12, 2
local CRUISE_SECONDS, CRUISE_INTERVALS = 4, 4

local function finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local function scalar(value)
    if type(value) == "string" or type(value) == "boolean" or finite(value) then return value end
end

local function copy(value)
    if type(value) ~= "table" then return scalar(value) end
    local result = {}
    for key, item in pairs(value) do
        if scalar(key) ~= nil then result[key] = copy(item) end
    end
    return result
end

local function key(parts)
    local result = {}
    for index, value in ipairs(parts) do
        value = tostring(value)
        result[index] = #value .. ":" .. value
    end
    return table.concat(result, "|")
end

local function partsSignature(parts)
    local names, result = {}, {}
    for name, condition in pairs(type(parts) == "table" and parts or {}) do
        if type(name) == "string" and finite(condition) then names[#names + 1] = name end
        if #names >= 128 then break end
    end
    table.sort(names)
    for _, name in ipairs(names) do result[#result + 1] = key({name, parts[name]}) end
    return table.concat(result, "|")
end

local function withoutPendingFuel(model)
    local result = copy(model)
    if not result then return nil end
    for _, groups in ipairs({result.groups or {}, result.parents or {}}) do
        for _, group in pairs(groups) do group.pendingFuel = nil end
    end
    return result
end

local function observedContext(vehicle, context)
    local definition = scalar(vehicle.definition)
    if not definition or definition == "unknown" then return nil end
    local towClass = vehicle.towed == true and "towed" or vehicle.towing == true and "towing"
        or vehicle.towing == false and vehicle.towed == false and "none" or "unknown"
    local signature = scalar(context.vehicleSignature) or key({definition, scalar(vehicle.definitionGeneration) or "unknown_generation",
        scalar(vehicle.mass) or "unknown_mass", scalar(vehicle.engineCondition) or "unknown_engine",
        scalar(vehicle.fuelCapacity) or "unknown_tank_capacity", partsSignature(vehicle.parts), towClass})
    return {vehicleClass=scalar(context.vehicleClass) or "vehicle", vehicleDefinition=definition,
        roadClass=scalar(context.roadClass), towClass=scalar(context.towClass) or towClass,
        rulesSignature=scalar(context.rulesSignature), mapSignature=scalar(context.mapSignature),
        vehicleSignature=signature, loadSignature=scalar(context.loadSignature) or "unknown",
        distanceUnit="tile"}
end

local function readSample(telemetry, clock, context)
    if type(telemetry) ~= "table" or type(clock) ~= "table" or type(context) ~= "table" then
        return nil, "telemetry_or_context_unavailable"
    end
    if clock.paused == true or telemetry.paused == true then return nil, "paused" end
    if clock.discontinuity == true or telemetry.discontinuity == true then return nil, "clock_discontinuity" end
    if clock.worldDiscontinuity == true then return nil, "game_clock_discontinuity" end
    if not finite(clock.multiplier) or math.abs(clock.multiplier - 1) > 0.001 then
        return nil, "time_acceleration_or_multiplier_unverified"
    end
    if clock.quality ~= "native_frame_delta" and clock.quality ~= "verified_active_wall" then
        return nil, "active_wall_clock_unverified"
    end
    if telemetry.teleported == true or context.teleported == true then return nil, "teleport" end
    if telemetry.reversing == true or context.reversing == true then return nil, "reversing" end
    if telemetry.recovering == true or context.recovering == true or context.collisionRecovery == true then
        return nil, "recovery"
    end
    local vehicle, position = telemetry.vehicle, telemetry.position
    if type(vehicle) ~= "table" then return nil, "vehicle_unavailable" end
    if vehicle.engineRunning ~= true then return nil, "engine_not_running" end
    if finite(vehicle.speedKmHour) and vehicle.speedKmHour < -0.1 then return nil, "reversing" end
    if type(position) ~= "table" or not finite(position.x) or not finite(position.y) or not finite(position.z)
        or not finite(clock.sessionMs) or not finite(clock.activeSeconds) then
        return nil, "position_or_clock_unavailable"
    end
    local sessionId = scalar(telemetry.sessionId or clock.sessionId)
    local vehicleId, scopeId = scalar(vehicle.id), scalar(context.scopeId)
    local modelContext = observedContext(vehicle, context)
    if not sessionId or not vehicleId or vehicleId == "unknown" or not scopeId or not modelContext
        or not modelContext.rulesSignature or not modelContext.mapSignature then
        return nil, "vehicle_or_scope_identity_unverified"
    end
    local matched = context.mapMatchVerified == true and context.ambiguous == false
        and scalar(context.roadId) ~= nil and modelContext.roadClass ~= nil
    local fuelReason
    if context.learnFuel == false then
        fuelReason = "fuel_learning_disabled"
    elseif context.fuelUnitsVerified ~= true or type(vehicle.fuelUnits) ~= "string" then
        fuelReason = "fuel_units_unverified"
    elseif vehicle.fuelSynchronization ~= "local" and vehicle.fuelSynchronization ~= "verified" then
        fuelReason = "fuel_synchronization_unverified"
    elseif not finite(context.fuelQuantum) or context.fuelQuantum < 0 then
        fuelReason = "fuel_quantization_unverified"
    elseif context.fuelActionsKnown ~= true or not finite(context.refueled) or not finite(context.removed)
        or context.refueled < 0 or context.removed < 0 then
        fuelReason = "fuel_actions_unknown"
    elseif not finite(vehicle.fuel) or scalar(vehicle.tankId) == nil then
        fuelReason = "fuel_unavailable"
    elseif context.refueled > 0 or context.removed > 0 or context.leak == true
        or context.unknownExternalChange == true or vehicle.leaking == true then
        fuelReason = "fuel_interval_contaminated"
    end
    local roadId = scalar(context.roadId)
    return {sessionId=sessionId, sessionMs=clock.sessionMs, activeSeconds=clock.activeSeconds,worldClockGeneration=clock.worldClockGeneration,
        gameHours=finite(clock.gameHours) and clock.gameHours or nil, x=position.x, y=position.y, z=position.z,
        vehicleId=vehicleId, scopeId=scopeId, modelContext=modelContext,
        contextKey=key({scopeId, sessionId, vehicleId, modelContext.rulesSignature, modelContext.mapSignature,
            modelContext.vehicleClass, modelContext.vehicleDefinition, modelContext.vehicleSignature,
            modelContext.loadSignature, modelContext.towClass, roadId or "unmatched", modelContext.roadClass or "unknown",
            context.learnTime ~= false, context.learnFuel ~= false}),
        matched=matched, roadId=roadId, roadPositionTiles=finite(context.roadPositionTiles) and context.roadPositionTiles or nil,
        speedKmHour=finite(vehicle.speedKmHour) and vehicle.speedKmHour or nil,
        fuel=finite(vehicle.fuel) and vehicle.fuel or nil, tankId=scalar(vehicle.tankId),
        fuelUnits=type(vehicle.fuelUnits) == "string" and vehicle.fuelUnits or nil,
        fuelQuantum=finite(context.fuelQuantum) and context.fuelQuantum or nil, fuelReason=fuelReason,
        fuelEvent=context.leak == true or context.unknownExternalChange == true or vehicle.leaking == true
            or finite(context.refueled) and context.refueled > 0 or finite(context.removed) and context.removed > 0,
        completed=context.completed == true, learnTime=context.learnTime ~= false, learnFuel=context.learnFuel ~= false}
end

local function startTrip(self, sample)
    if not sample.matched then return end
    local forecast = Learning.predictTravel(self.model, {scopeId=sample.scopeId, sessionMs=sample.sessionMs,
        segments={{distanceTiles=1, context=sample.modelContext}}})
    local fuel
    if not sample.fuelReason then
        fuel = {stable=true, start=sample.fuel, finish=sample.fuel, quantum=sample.fuelQuantum,
            units=sample.fuelUnits, tankIdStart=sample.tankId, tankIdEnd=sample.tankId,
            refueled=0, removed=0}
    end
    self.trip = {scopeId=sample.scopeId, sessionId=sample.sessionId, context=copy(sample.modelContext),
        roadId=sample.roadId, sessionStartMs=sample.sessionMs, sessionEndMs=sample.sessionMs,
        activeSeconds=0, distanceTiles=0, predictionRate=forecast, fuel=fuel,
        learnTime=sample.learnTime, learnFuel=sample.learnFuel,
        fuelReason=sample.fuelReason, distanceEvidence=sample.roadPositionTiles and "matched_road_progress_tiles"
            or "observed_position_polyline_tiles"}
end

local function finishTrip(self, reason, result)
    local trip = self.trip
    self.trip, self.stopCheckpoint, self.stopSeconds = nil, nil, 0
    if not trip then return end
    if trip.activeSeconds < MIN_SECONDS or trip.distanceTiles < MIN_DISTANCE then
        result.diagnostics.discarded = "traversal_below_minimum_time_or_distance"
        return
    end
    trip.id = key({"traversal", trip.sessionId, trip.sessionStartMs, trip.sessionEndMs, trip.roadId})
    trip.clusterId, trip.completed, trip.clockBasis, trip.mapMatch = trip.id, true, "active_wall", "verified"
    trip.completionReason, trip.contamination = reason, {}
    trip.prediction = trip.predictionRate
    trip.predictionRate = nil
    if trip.prediction.expectedSeconds then trip.prediction.expectedSeconds = trip.prediction.expectedSeconds * trip.distanceTiles end
    if trip.prediction.expectedFuel then trip.prediction.expectedFuel = trip.prediction.expectedFuel * trip.distanceTiles end
    trip.prediction.meaning = "pre_traversal_rate_for_realized_distance"
    local model, report = Learning.updateTravel(self.model, trip)
    if report.accepted then
        self.model = model
        result.changed, result.model, result.completed = true, self.model, trip
    end
    result.diagnostics.learning = report
    result.diagnostics.fuel = trip.fuelReason or report.fuelReason
        or report.fuelPerTile and "qualified_consumption_observed" or "fuel_unavailable"
end

local function clearContinuity(self)
    self.previous, self.trip, self.stopCheckpoint = nil, nil, nil
    self.stopSeconds, self.stopped = 0, false
end

local function updateCruise(self, dx, dy, distance, seconds)
    if seconds <= 0 or distance < 0.05 then
        self.cruise, self.cruiseTilesPerSecond = nil, nil
        return
    end
    local speed = distance / seconds
    local cruise = self.cruise
    local compatible = cruise and math.abs(speed - cruise.mean) <= cruise.mean * 0.2
        and (dx * cruise.dx + dy * cruise.dy) / (distance * cruise.distance) > 0.94
    if not compatible then cruise = {seconds=0, tiles=0, intervals=0, mean=speed} end
    cruise.seconds, cruise.tiles, cruise.intervals = cruise.seconds + seconds, cruise.tiles + distance, cruise.intervals + 1
    cruise.mean, cruise.dx, cruise.dy, cruise.distance = cruise.tiles / cruise.seconds, dx, dy, distance
    if cruise.seconds > 10 then
        cruise.seconds, cruise.tiles = 10, cruise.mean * 10
    end
    cruise.intervals = math.min(cruise.intervals, 128)
    self.cruise = cruise
    self.cruiseTilesPerSecond = cruise.seconds >= CRUISE_SECONDS and cruise.intervals >= CRUISE_INTERVALS and cruise.mean or nil
end

local function observeMotion(self, sample)
    local previous = self.motionPrevious
    self.motionPrevious = sample
    if previous and previous.sessionId == sample.sessionId and previous.worldClockGeneration==sample.worldClockGeneration and previous.vehicleId == sample.vehicleId
        and previous.modelContext.vehicleSignature == sample.modelContext.vehicleSignature and previous.z == sample.z then
        local elapsed = (sample.sessionMs - previous.sessionMs) / 1000
        local seconds = sample.activeSeconds - previous.activeSeconds
        local dx, dy = sample.x - previous.x, sample.y - previous.y
        local distance = math.sqrt(dx * dx + dy * dy)
        if elapsed == 0 and seconds == 0 and distance < 0.001 then return end
        if seconds > 0 and elapsed > 0 and elapsed <= MAX_GAP_SECONDS and seconds <= elapsed + 0.01
            and math.abs(seconds - elapsed) <= math.max(0.02, elapsed * 0.05) and distance <= 100 then
            updateCruise(self, dx, dy, distance, seconds)
            return
        end
    end
    self.cruise, self.cruiseTilesPerSecond = nil, nil
end

function Tracker.new(saved)
    local model = type(saved) == "table" and saved.kind == "travel" and saved or nil
    return setmetatable({model=withoutPendingFuel(model), stopSeconds=0}, Tracker)
end

function Tracker:sample(telemetry, clock, context)
    local result = {changed=false, diagnostics={clockBasis="active_wall", fuel="unavailable"}}
    local sample, reason = readSample(telemetry, clock, context)
    if not sample then
        finishTrip(self, reason, result)
        clearContinuity(self)
        self.motionPrevious, self.cruise, self.cruiseTilesPerSecond = nil, nil, nil
        if reason == "vehicle_unavailable" or reason == "vehicle_or_scope_identity_unverified" then self.currentContext = nil end
        result.diagnostics.status = reason
        return result
    end
    observeMotion(self, sample)
    self.currentContext, self.scopeId = copy(sample.modelContext), sample.scopeId
    result.diagnostics.fuel = sample.fuelReason or "qualified_interval_pending"
    if self.model and self.model.scopeId ~= sample.scopeId then
        self.model = nil
        clearContinuity(self)
        result.changed, result.model = true, nil
    end
    local previous = self.previous
    if not previous then
        startTrip(self, sample)
    elseif sample.worldClockGeneration~=previous.worldClockGeneration then
        finishTrip(self,"game_clock_discontinuity",result)
        clearContinuity(self)
        startTrip(self,sample)
        result.diagnostics.status="game_clock_discontinuity"
    elseif sample.sessionId ~= previous.sessionId or sample.contextKey ~= previous.contextKey then
        finishTrip(self, "context_changed", result)
        clearContinuity(self)
        startTrip(self, sample)
        result.diagnostics.status = "context_changed"
    else
        local elapsed = (sample.sessionMs - previous.sessionMs) / 1000
        local seconds = sample.activeSeconds - previous.activeSeconds
        local dx, dy = sample.x - previous.x, sample.y - previous.y
        local positionDistance = math.sqrt(dx * dx + dy * dy)
        local invalid
        if elapsed == 0 and seconds == 0 and positionDistance < 0.001 then
            result.diagnostics.status = "no_new_clock_interval"
            result.diagnostics.cruiseTilesPerSecond = self.cruiseTilesPerSecond
            result.diagnostics.modelContext = copy(self.currentContext)
            result.diagnostics.pendingSeconds = self.trip and self.trip.activeSeconds or 0
            result.diagnostics.pendingDistanceTiles = self.trip and self.trip.distanceTiles or 0
            return result
        elseif elapsed <= 0 or elapsed > MAX_GAP_SECONDS or seconds <= 0 or seconds > elapsed + 0.01
            or math.abs(seconds - elapsed) > math.max(0.02, elapsed * 0.05) then invalid = "clock_gap_or_jump"
        elseif positionDistance > 100 or sample.z ~= previous.z then invalid = "position_jump_or_floor_change"
        elseif not sample.matched or not previous.matched then invalid = "map_match_unresolved"
        elseif sample.tankId ~= previous.tankId then invalid = "fuel_tank_changed"
        elseif sample.fuelEvent then invalid = "fuel_action_or_contamination"
        elseif sample.fuel and previous.fuel and sample.fuel - previous.fuel > (sample.fuelQuantum or 0) + 0.000001 then
            invalid = "unexplained_fuel_increase"
        end
        if invalid then
            finishTrip(self, invalid, result)
            clearContinuity(self)
            startTrip(self, sample)
            result.diagnostics.status = invalid
        else
            local stopped = positionDistance < 0.05 and (not sample.speedKmHour or math.abs(sample.speedKmHour) < 1)
            if self.stopped and stopped then result.diagnostics.status = "long_stop_excluded_cause_unspecified" end
            if self.stopped and not stopped then
                self.stopped = false
                startTrip(self, sample)
            elseif not self.trip and not self.stopped then startTrip(self, previous) end
            local trip = self.trip
            if trip and not self.stopped and trip.sessionStartMs < sample.sessionMs then
                local distance = positionDistance
                if sample.roadPositionTiles and previous.roadPositionTiles then
                    distance = math.abs(sample.roadPositionTiles - previous.roadPositionTiles)
                else trip.distanceEvidence = "observed_position_polyline_tiles" end
                if stopped and not self.stopCheckpoint then self.stopCheckpoint = copy(trip) end
                self.stopSeconds = stopped and self.stopSeconds + seconds or 0
                if not stopped then self.stopCheckpoint = nil end
                trip.activeSeconds, trip.distanceTiles = trip.activeSeconds + seconds, trip.distanceTiles + distance
                trip.sessionEndMs = sample.sessionMs
                if trip.fuel then
                    if sample.fuelReason or sample.fuelUnits ~= trip.fuel.units or sample.fuelQuantum ~= trip.fuel.quantum then
                        trip.fuel, trip.fuelReason = nil, sample.fuelReason or "fuel_measurement_context_changed"
                    else trip.fuel.finish, trip.fuel.tankIdEnd = sample.fuel, sample.tankId end
                end
                if self.stopSeconds >= LONG_STOP_SECONDS then
                    self.trip = self.stopCheckpoint
                    finishTrip(self, "before_long_stop", result)
                    self.stopped = true
                    result.diagnostics.status = "long_stop_excluded_cause_unspecified"
                elseif sample.completed or not stopped and trip.activeSeconds >= GROUP_SECONDS and trip.distanceTiles >= MIN_DISTANCE then
                    if stopped then self.trip = self.stopCheckpoint end
                    finishTrip(self, sample.completed and "explicit_completion" or "grouped_subtrip", result)
                    startTrip(self, sample)
                end
            end
        end
    end
    self.previous = sample
    if not sample.matched then result.diagnostics.status = "map_match_unresolved" end
    result.diagnostics.status = result.diagnostics.status or "observing"
    result.diagnostics.cruiseTilesPerSecond = self.cruiseTilesPerSecond
    result.diagnostics.modelContext = copy(self.currentContext)
    result.diagnostics.pendingSeconds = self.trip and self.trip.activeSeconds or 0
    result.diagnostics.pendingDistanceTiles = self.trip and self.trip.distanceTiles or 0
    return result
end

function Tracker:estimate(route)
    if type(route) ~= "table" then return {status="unknown", reason="route_unavailable"} end
    local compatible = {scopeId=route.scopeId or self.scopeId, sessionMs=route.sessionMs, segments={}}
    local distance = 0
    for _, segment in ipairs(route.segments or {}) do
        local context = copy(self.currentContext or {})
        for name, value in pairs(type(segment.context) == "table" and segment.context or {}) do context[name] = copy(value) end
        compatible.segments[#compatible.segments + 1] = {distanceTiles=segment.distanceTiles, context=context}
        if finite(segment.distanceTiles) and segment.distanceTiles > 0 then distance = distance + segment.distanceTiles end
    end
    local estimate = Learning.predictTravel(self.model, compatible)
    estimate.steadyMotion = {status="unknown", reason="stable_measured_cruise_unavailable",
        clockBasis="active_wall", distanceUnit="tile", ignoresFutureStopsAndHazards=true}
    local fresh = not finite(route.sessionMs) or self.motionPrevious and route.sessionMs >= self.motionPrevious.sessionMs
        and route.sessionMs - self.motionPrevious.sessionMs <= MAX_GAP_SECONDS * 1000
    if self.cruiseTilesPerSecond and distance > 0 and fresh then
        estimate.steadyMotion = {status="estimated", seconds=distance / self.cruiseTilesPerSecond,
            cruiseTilesPerSecond=self.cruiseTilesPerSecond, clockBasis="active_wall", distanceUnit="tile",
            evidence="stable_observed_position_differences", ignoresFutureStopsAndHazards=true}
    end
    return estimate
end

function Tracker:routeContext(graph, telemetry, options)
    options = options or {}
    local vehicle = type(telemetry) == "table" and telemetry.vehicle
    local context = type(vehicle) == "table" and observedContext(vehicle, options)
    local learnTime, learnFuel = options.learnTime ~= false, options.learnFuel ~= false
    local signature = key({options.scopeId or "unknown", options.rulesSignature or "unknown",
        options.mapSignature or "unknown", context and context.vehicleSignature or "unknown",
        context and context.vehicleClass or "unknown", context and context.vehicleDefinition or "unknown",
        context and context.loadSignature or "unknown", context and context.towClass or "unknown", learnTime, learnFuel,
        self.model and self.model.revision or 0})
    local cache = self.routingContext
    if cache and cache.graph == graph and cache.graphSignature == (graph and graph.signature)
        and cache.model == self.model and cache.value.signature == signature then return cache.value end
    local result = {edgeCosts={}, signature=signature, modelContext=context,
        coverage={roads=0, timeRoads=0, fuelRoads=0, evidence="observed_completed_trips"}}
    local model = self.model
    if context and context.rulesSignature and context.mapSignature and type(graph) == "table"
        and Learning.hasTravelRates(model,context,options.scopeId,learnTime,learnFuel) then
        local classes, units, mixedUnits = {}, nil, false
        for _, road in ipairs(graph.roads or {}) do
            local properties = road.properties or {}
            local class = properties.class or properties.surface or "unclassified"
            local cost = classes[class]
            if not cost then
                local own = copy(context); own.roadClass = class
                local prediction = Learning.predictTravel(model, {scopeId=options.scopeId,
                    segments={{distanceTiles=1, context=own}}})
                cost = {secondsPerTile=learnTime and prediction.expectedSeconds or nil,
                    fuelPerTile=learnFuel and prediction.expectedFuel or nil,
                    fuelUnits=learnFuel and prediction.fuelUnits or nil,
                    timeIncludesOrdinaryTurns=learnTime and prediction.expectedSeconds ~= nil,
                    fuelIncludesOrdinaryManeuvers=learnFuel and prediction.expectedFuel ~= nil,
                    evidence=prediction.evidence, coverage=prediction.coverage and prediction.coverage[1]}
                classes[class] = cost
                if cost.fuelPerTile then
                    if units and units ~= cost.fuelUnits then mixedUnits = true else units = cost.fuelUnits end
                end
            end
            if cost.secondsPerTile or cost.fuelPerTile then result.edgeCosts[road.id] = cost end
            result.coverage.roads = result.coverage.roads + 1
            if cost.secondsPerTile then result.coverage.timeRoads = result.coverage.timeRoads + 1 end
            if cost.fuelPerTile then result.coverage.fuelRoads = result.coverage.fuelRoads + 1 end
        end
        if mixedUnits then
            for _, cost in pairs(classes) do cost.fuelPerTile, cost.fuelUnits, cost.fuelIncludesOrdinaryManeuvers = nil, nil, false end
            result.coverage.fuelRoads, result.coverage.fuelReason = 0, "incompatible_fuel_units"
        else result.coverage.fuelUnits = units end
        result.travelModel = result.coverage.timeRoads>0 and {signature=signature, featureAccounting=model.featureAccounting} or nil
        result.fuelModel = result.coverage.fuelRoads>0 and {signature=signature, units=result.coverage.fuelUnits,
            featureAccounting=model.featureAccounting} or nil
    end
    self.routingContext = {graph=graph, graphSignature=graph and graph.signature, model=model, value=result}
    return result
end

local function calculationRouteId(calculation,arrivalRadius)
    local h=5381
    local function feed(value)
        local text=tostring(value)
        for i=1,#text do h=(h*33+text:byte(i))%4294967296 end
        h=(h*33+124)%4294967296
    end
    feed(calculation.graphSignature); feed(arrivalRadius or 5)
    for _,leg in ipairs(calculation.legs or {}) do
        for _,edge in ipairs(leg.edges or {}) do
            feed(edge.roadId); feed(edge.s0); feed(edge.s1); feed(edge.a.z); feed(edge.distance)
        end
    end
    return string.format("route:%08x",h)
end

function Tracker:calculationEstimate(calculation,telemetry,options)
    options=options or {}
    if not calculation or calculation.feasible~=true then return {status="unknown",uncertaintyReason="route_unavailable"} end
    local context=telemetry and telemetry.vehicle and observedContext(telemetry.vehicle,options)
    local estimate=Learning.forecastRoute(self.model,{scopeId=options.scopeId,context=context,
        routeId=self.routeIdentityCache and self.routeIdentityCache.calculation==calculation
            and self.routeIdentityCache.arrivalRadius==options.arrivalRadius and self.routeIdentityCache.id
            or calculationRouteId(calculation,options.arrivalRadius),distanceTiles=calculation.distanceTiles,
        expectedSeconds=calculation.expectedSeconds,expectedFuel=calculation.fuel,
        fuelUnits=calculation.fuelUnits or self.routingContext and self.routingContext.value.coverage.fuelUnits,sessionMs=telemetry and telemetry.sessionMs,sessionId=telemetry and telemetry.sessionId})
    self.routeIdentityCache={calculation=calculation,arrivalRadius=options.arrivalRadius,id=estimate.routeId}
    estimate.plannedDwellSeconds=calculation.plannedDwellSeconds or 0
    estimate.includingDwellSeconds=estimate.expectedSeconds and estimate.expectedSeconds+estimate.plannedDwellSeconds or nil
    local cruise=telemetry and telemetry.chosenCruiseTilesPerSecond or self.cruiseTilesPerSecond
    estimate.steadyMotion={status="unknown",reason="chosen_or_stable_cruise_unavailable",
        assumptions="Ignores future stops and hazards.",distanceUnit="tile",clockBasis="active_wall"}
    if finite(cruise) and cruise>0 and finite(calculation.distanceTiles) then
        estimate.steadyMotion.status="estimated"; estimate.steadyMotion.seconds=calculation.distanceTiles/cruise
        estimate.steadyMotion.cruiseTilesPerSecond=cruise
    end
    return estimate
end

function Tracker:observeRoute(execution,calculation,telemetry,clock,options)
    if not execution or not calculation or not telemetry or not telemetry.vehicle then self.routeObservation=nil; return false end
    options=options or {}; clock=clock or {}
    local state=self.routeObservation
    if not state or state.executionId~=execution.id then
        if execution.status~="active" or options.learnTime==false and options.learnFuel==false then return false end
        local forecast=self:calculationEstimate(calculation,telemetry,options)
        if options.learnTime==false then forecast.expectedSeconds=nil end
        if options.learnFuel==false then forecast.expectedFuel=nil end
        local match=execution.match
        state={executionId=execution.id,calculationSignature=calculation.signature,forecast=forecast,
            startMs=clock.sessionMs,previousMs=clock.sessionMs,previousActive=clock.activeSeconds,worldClockGeneration=clock.worldClockGeneration,
            previousPosition=copy(telemetry.position),activeSeconds=0,stopSeconds=0,
            startDistance=match and match.routeDistance or 0,previousRouteDistance=match and match.routeDistance or 0,valid=match and match.confidence=="validated"
                and match.routeDistance<=2 and forecast.context~=nil,
            vehicleId=telemetry.vehicle.id,fuelStart=telemetry.vehicle.fuel,fuelValid=true}
        self.routeObservation=state
        return false
    end
    if state.completed then return false end
    local dt=finite(clock.activeSeconds) and finite(state.previousActive) and clock.activeSeconds-state.previousActive or nil
    local elapsed=finite(clock.sessionMs) and finite(state.previousMs) and (clock.sessionMs-state.previousMs)/1000 or nil
    local match=execution.match
    local p,old=telemetry.position,state.previousPosition
    local distance=p and old and math.sqrt((p.x-old.x)^2+(p.y-old.y)^2) or nil
    if not dt or not elapsed or elapsed<0 or elapsed>MAX_GAP_SECONDS or math.abs(dt-elapsed)>0.05
        or clock.multiplier~=1 or clock.paused==true or clock.discontinuity==true or clock.worldDiscontinuity==true
        or state.worldClockGeneration~=clock.worldClockGeneration
        or execution.status=="paused" or calculation.signature~=state.calculationSignature
        or telemetry.vehicle.id~=state.vehicleId or not match or match.confidence~="validated"
        or match and match.routeDistance<(state.previousRouteDistance or 0)-0.5
        or telemetry.teleported or telemetry.reversing or not distance or distance>100 then state.valid=false end
    if dt and dt>0 then
        state.activeSeconds=state.activeSeconds+dt
        state.stopSeconds=distance and distance<0.05 and state.stopSeconds+dt or 0
        if state.stopSeconds>=LONG_STOP_SECONDS then state.valid=false end
    end
    local fuel=telemetry.fuelObservation
    if not fuel or fuel.fuelActionsKnown~=true or fuel.unknownExternalChange==true or fuel.leaking==true then state.fuelValid=false end
    state.previousMs,state.previousActive,state.previousPosition=clock.sessionMs,clock.activeSeconds,copy(p)
    state.previousRouteDistance=match and match.routeDistance or state.previousRouteDistance
    if execution.status=="finished" then
        state.completed=true
        local observed=match and match.routeDistance-state.startDistance or 0
        local model,report=Learning.recordRoute(self.model,{id=key({execution.id,telemetry.sessionId or "unknown",state.startMs}),
            scopeId=options.scopeId,sessionId=telemetry.sessionId,completed=true,valid=state.valid==true,forecast=state.forecast,
            sessionStartMs=state.startMs,sessionEndMs=clock.sessionMs,activeSeconds=state.activeSeconds,
            distanceTiles=observed,arrivalToleranceTiles=options.arrivalRadius or 5,
            fuelVerified=state.fuelValid and finite(state.fuelStart) and finite(telemetry.vehicle.fuel),
            fuel=finite(state.fuelStart) and finite(telemetry.vehicle.fuel) and state.fuelStart-telemetry.vehicle.fuel or nil,
            fuelUnits=telemetry.vehicle.fuelUnits})
        self.routeDiagnostics=report
        if report.accepted then self.model=model; return true end
    end
    return false
end

function Tracker:observeAnomalies(events,context)
    local model,changed=Learning.observeTravelAnomalies(self.model,events,context)
    if changed then self.model=model end
    return changed
end
function Tracker:proposals() return Learning.travelProposals(self.model) end
function Tracker:proposalStatus()
    return {limit=32,notRetained=self.model and self.model.anomalies and self.model.anomalies.notRetained or 0,
        acceptedNotesPreserved=true}
end
function Tracker:resolveProposal(id,decision,sessionMs)
    local model,changed,failure=Learning.resolveTravelProposal(self.model,id,decision,sessionMs)
    if changed then self.model=model end
    return changed,failure
end

function Tracker:serialize()
    return withoutPendingFuel(self.model)
end

function Tracker:reset()
    self.model, self.currentContext, self.scopeId = nil, nil, nil
    self.routingContext = nil
    self.routeObservation,self.routeDiagnostics=nil,nil
    clearContinuity(self)
    self.motionPrevious, self.cruise, self.cruiseTilesPerSecond = nil, nil, nil
end

return Tracker
