local Scheduler = require "KnoxAtlas/Scheduler"
local Risk = {}
Risk.__index = Risk

local MAX_CELLS, MAX_SIGHTINGS, MAX_EDGE_CELLS = 2048, 256, 4096
local MAX_GRAPH_CELLS, MAX_STATIC_CACHE = 1000000, 32768
local ENCOUNTER_HOURS, RETENTION_HOURS = 0.25, 720
local SOURCE = "native_player_spotted_list"

local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function text(value)
    return type(value) == "string" and #value > 0 and #value <= 4096 and value or nil
end

local function positive(value)
    return finite(value) and value > 0
end

local function identity(value)
    if type(value) ~= "table" then return nil end
    local scope, map, rules = text(value.scopeId), text(value.mapSignature), text(value.rulesSignature)
    if scope and map and rules then return {scopeId=scope, mapSignature=map, rulesSignature=rules} end
end

local function sameScope(a, b)
    return a and b and a.scopeId == b.scopeId and a.mapSignature == b.mapSignature
        and a.rulesSignature == b.rulesSignature
end

local function resolution(value)
    return finite(value) and value == math.floor(value) and value >= 1 and value <= 64 and value or nil
end

local function cellKey(x, y, z)
    return tostring(x) .. "," .. tostring(y) .. "," .. tostring(z)
end

local function point(value)
    return type(value) == "table" and finite(value.x) and finite(value.y) and finite(value.z)
        and math.abs(value.x) <= 10000000 and math.abs(value.y) <= 10000000
        and value.z == math.floor(value.z) and value.z >= -32 and value.z <= 64
end

local function enabled(options, name)
    local value = options[name]
    if value == nil then value = options["route." .. name] end
    return value == true
end

local function sort(values, less, pulse)
    local width, buffer = 1, {}
    while width < #values do
        for start=1, #values, width * 2 do
            local left, right = start, start + width
            local leftEnd, rightEnd = math.min(start + width - 1, #values), math.min(start + width * 2 - 1, #values)
            for index=start, rightEnd do
                if left <= leftEnd and (right > rightEnd or less(values[left], values[right])) then
                    buffer[index] = values[left]; left = left + 1
                else buffer[index] = values[right]; right = right + 1 end
                if pulse and index % 32 == 0 then pulse() end
            end
        end
        for index=1, #values do values[index] = buffer[index] end
        width = width * 2
    end
end

local function sortedCells(cells)
    local result = {}
    for _, cell in pairs(cells) do result[#result + 1] = cell end
    sort(result, function(a, b)
        if a.lastSeen ~= b.lastSeen then return a.lastSeen > b.lastSeen end
        return cellKey(a.cx, a.cy, a.z) < cellKey(b.cx, b.cy, b.z)
    end)
    return result
end

function Risk.new(saved)
    local self = setmetatable({cells={}, count=0, revision=0, staticCache={}, staticCount=0}, Risk)
    if type(saved) ~= "table" or saved.schema ~= 1 then return self end
    local scope, tiles = identity(saved.scope), resolution(saved.cellTiles)
    if not scope or not tiles or type(saved.cells) ~= "table" then return self end
    self.scope, self.cellTiles = scope, tiles
    self.revision = finite(saved.revision) and math.max(0, math.floor(saved.revision)) or 0
    for index=1, math.min(#saved.cells, MAX_CELLS) do
        local cell = saved.cells[index]
        if type(cell) == "table" and finite(cell.cx) and finite(cell.cy)
            and cell.cx == math.floor(cell.cx) and cell.cy == math.floor(cell.cy)
            and point({x=cell.cx * tiles, y=cell.cy * tiles, z=cell.z})
            and positive(cell.count) and cell.count == math.floor(cell.count) and cell.count <= MAX_SIGHTINGS
            and finite(cell.firstSeen) and finite(cell.lastSeen) and cell.firstSeen >= 0
            and cell.lastSeen >= cell.firstSeen then
            local key = cellKey(cell.cx, cell.cy, cell.z)
            if not self.cells[key] then
                self.cells[key] = {cx=cell.cx, cy=cell.cy, z=cell.z, count=cell.count,
                    firstSeen=cell.firstSeen, lastSeen=cell.lastSeen}
                self.count = self.count + 1
            end
        end
    end
    return self
end

function Risk:observe(sample, options)
    options = options or {}
    if not enabled(options, "observedRisk") then return {changed=false, reason="sightings_disabled"} end
    local scope = identity(sample)
    if not scope or not finite(sample.gameHours) or sample.gameHours < 0
        or not resolution(sample.cellTiles) or sample.source ~= SOURCE or type(sample.sightings) ~= "table" then
        return {changed=false, reason="visible_sighting_evidence_unavailable"}
    end
    if self.scope and (not sameScope(self.scope, scope) or self.cellTiles ~= sample.cellTiles) then
        return {changed=false, reason="sighting_scope_mismatch"}
    end
    local groups, accepted, discarded = {}, 0, math.max(0, #sample.sightings - MAX_SIGHTINGS)
    for index=1, math.min(#sample.sightings, MAX_SIGHTINGS) do
        local sighting = sample.sightings[index]
        if point(sighting) then
            local cx, cy = math.floor(sighting.x / sample.cellTiles), math.floor(sighting.y / sample.cellTiles)
            local key = cellKey(cx, cy, sighting.z)
            local group = groups[key] or {cx=cx, cy=cy, z=sighting.z, count=0}
            groups[key] = group; group.count = group.count + 1; accepted = accepted + 1
        else discarded = discarded + 1 end
    end
    if accepted == 0 then return {changed=false, accepted=0, discarded=discarded, reason="no_positive_sightings"} end
    self.scope, self.cellTiles = scope, sample.cellTiles
    local changed = false
    for key, cell in pairs(self.cells) do
        if sample.gameHours - cell.lastSeen > RETENTION_HOURS then
            self.cells[key] = nil; self.count = self.count - 1; changed = true
        end
    end
    for key, group in pairs(groups) do
        local previous = self.cells[key]
        if not previous or sample.gameHours >= previous.lastSeen then
            local continuing = previous and sample.gameHours - previous.lastSeen <= ENCOUNTER_HOURS
            local count = continuing and math.max(previous.count, group.count) or group.count
            local first = continuing and previous.firstSeen or sample.gameHours
            if not previous then self.count = self.count + 1 end
            if not previous or previous.count ~= count or previous.lastSeen ~= sample.gameHours then changed = true end
            self.cells[key] = {cx=group.cx, cy=group.cy, z=group.z, count=count,
                firstSeen=first, lastSeen=sample.gameHours}
        end
    end
    if self.count > MAX_CELLS then
        local cells = sortedCells(self.cells)
        for index=MAX_CELLS + 1, #cells do
            local cell = cells[index]
            self.cells[cellKey(cell.cx, cell.cy, cell.z)] = nil
        end
        self.count = MAX_CELLS
    end
    if changed then self.revision = self.revision + 1; self.routingCache = nil end
    return {changed=changed, accepted=accepted, discarded=discarded}
end

local function optionsFor(options)
    options = options or {}
    local lifetime = options.riskLifetime or options["route.riskLifetime"] or 24
    local prior = options.unknownPerTile
    if prior == nil then prior = options.unknownRiskPerTile end
    return {scope=identity(options), gameHours=finite(options.gameHours) and options.gameHours >= 0 and options.gameHours or nil,
        cellTiles=resolution(options.cellTiles), observedRisk=enabled(options, "observedRisk"),
        staticRisk=enabled(options, "staticRisk"), riskLifetime=positive(lifetime) and math.min(lifetime, RETENTION_HOURS) or 24,
        unknownPerTile=finite(prior) and prior >= 0 and prior or nil,
        staticAt=type(options.staticAt) == "function" and options.staticAt or nil,
        inferGround=options.inferGround == true}
end

local function signature(self, graph, options)
    local scope = options.scope or {}
    return table.concat({tostring(graph and graph.signature), tostring(self.revision), scope.scopeId or "unknown",
        scope.mapSignature or "unknown", scope.rulesSignature or "unknown", tostring(options.cellTiles),
        tostring(options.staticRisk), tostring(options.observedRisk), tostring(options.riskLifetime), tostring(options.inferGround),
        tostring(options.unknownPerTile), tostring(options.gameHours and math.floor(options.gameHours * 60))}, "|")
end

local function cutsFor(edge, tiles, inferGround, pulse)
    local az = edge.a.z == nil and inferGround and 0 or edge.a.z
    local bz = edge.b.z == nil and inferGround and 0 or edge.b.z
    if not point({x=edge.a.x, y=edge.a.y, z=az}) or not point({x=edge.b.x, y=edge.b.y, z=bz}) or az ~= bz then return nil end
    local cuts = {0, 1}
    for _, axis in ipairs({"x", "y"}) do
        local start, finish = edge.a[axis], edge.b[axis]
        if start ~= finish then
            local first = math.floor(math.min(start, finish) / tiles) + 1
            local last = math.ceil(math.max(start, finish) / tiles) - 1
            if last - first + #cuts > MAX_EDGE_CELLS then return nil end
            for index=first, last do
                cuts[#cuts + 1] = (index * tiles - start) / (finish - start)
                pulse()
            end
        end
    end
    sort(cuts, function(a, b) return a < b end, pulse)
    local result = {0}
    for index=2, #cuts do
        if cuts[index] - result[#result] > 0.000000001 then result[#result + 1] = cuts[index] end
    end
    return result, az
end

function Risk:edgeCostsJob(graph, requested)
    local options = optionsFor(requested)
    options.cellTiles = options.cellTiles or self.cellTiles
    local stamp = signature(self, graph, options)
    local snapshot = {scope=self.scope, cellTiles=self.cellTiles, cells={}}
    for key, cell in pairs(self.cells) do snapshot.cells[key] = cell end
    local revision = self.revision
    return Scheduler.job("risk-costs", 3, stamp, function(pulse)
        local cached = self.routingCache
        if cached and cached.graph == graph and cached.signature == stamp then return cached.value end
        local coverage = {state="unknown", edges=0, completeEdges=0, unknownEdges=0, observedTiles=0,
            staticTiles=0, unknownTiles=0, assumedTiles=0, staleCells=0, cells=self.count,
            staticEnabled=options.staticRisk, observedEnabled=options.observedRisk,
            staticEvidence="map_population_propensity", observationEvidence=SOURCE,
            units="exposure_score", noSafetyClaim=true,
            model="Sum raw map intensity / 255 and exponentially aged visible counts, divided by area width in tiles. This is a routing penalty, not a population or encounter probability.",
            aging="exp(-ageGameHours / sightingLifetimeGameHours)", ageResolutionGameHours=1 / 60,
            unknown="No sighting does not establish that an area is clear."}
        local result = {edgeCosts={}, coverage=coverage, signature=stamp}
        local compatible = sameScope(snapshot.scope, options.scope) and snapshot.cellTiles == options.cellTiles
        local spent, stale, staticCacheKey = 0, {}, options.scope and options.scope.mapSignature
        local function staticAt(cx, cy, z)
            if not options.staticRisk or not options.staticAt or z ~= 0 or not staticCacheKey then return nil end
            local key = staticCacheKey .. ":" .. tostring(options.cellTiles) .. ":" .. cellKey(cx, cy, z)
            local value = self.staticCache[key]
            if value ~= nil then return value end
            local ok, raw = pcall(options.staticAt, (cx + 0.5) * options.cellTiles, (cy + 0.5) * options.cellTiles, z)
            value = ok and finite(raw) and raw >= 0 and raw <= 255 and raw or nil
            if value ~= nil and self.staticCount < MAX_STATIC_CACHE then
                self.staticCache[key] = value
                self.staticCount = self.staticCount + 1
            end
            return value
        end
        for _, id in ipairs(graph and graph.edgeIds or {}) do
            pulse(); coverage.edges = coverage.edges + 1
            local edge = graph.edges[id]
            local cost = {riskKnown=false, sourceS0=edge.s0, sourceS1=edge.s1,
                riskSegments={}, evidence="exposure_model", unknownTiles=0, observedTiles=0, staticTiles=0,
                observedExposure=0, staticExposure=0, assumedExposure=0}
            result.edgeCosts[id] = cost
            local cuts, floor
            if options.scope and options.cellTiles then cuts, floor = cutsFor(edge, options.cellTiles, options.inferGround, pulse) end
            cost.inferredLevel = cuts and (edge.a.z == nil or edge.b.z == nil) or false
            if not cuts or not positive(edge.distance) or spent >= MAX_GRAPH_CELLS then
                cost.reason = not cuts and "risk_geometry_or_scope_unavailable" or "risk_work_limit"
                cost.unknownTiles = edge.distance or 0
            else
                local total, known, youngest, oldest = 0, true, nil, nil
                for index=1, #cuts - 1 do
                    pulse(); spent = spent + 1
                    local t0, t1 = cuts[index], cuts[index + 1]
                    local middle = (t0 + t1) / 2
                    local x = edge.a.x + (edge.b.x - edge.a.x) * middle
                    local y = edge.a.y + (edge.b.y - edge.a.y) * middle
                    local cx, cy, z = math.floor(x / options.cellTiles), math.floor(y / options.cellTiles), floor
                    local length = (t1 - t0) * edge.distance
                    local raw = spent <= MAX_GRAPH_CELLS and staticAt(cx, cy, z) or nil
                    local cell = compatible and options.observedRisk and snapshot.cells[cellKey(cx, cy, z)] or nil
                    local age = cell and options.gameHours and options.gameHours - cell.lastSeen
                    local observed = age and age >= 0 and age <= options.riskLifetime
                        and cell.count * math.exp(-age / options.riskLifetime) / options.cellTiles or nil
                    local static = raw and raw / 255 / options.cellTiles or nil
                    local rate = static or observed and 0 or nil
                    if rate ~= nil then rate = rate + (observed or 0) end
                    if static ~= nil then cost.staticTiles = cost.staticTiles + length; cost.staticExposure = cost.staticExposure + static * length end
                    if observed ~= nil then
                        cost.observedTiles = cost.observedTiles + length; cost.observedExposure = cost.observedExposure + observed * length
                        youngest = youngest and math.min(youngest, age) or age; oldest = oldest and math.max(oldest, age) or age
                    end
                    local key = cellKey(cx, cy, z)
                    if cell and age and age > options.riskLifetime and not stale[key] then
                        stale[key] = true; coverage.staleCells = coverage.staleCells + 1
                    end
                    local assumed = false
                    if rate == nil then
                        cost.unknownTiles = cost.unknownTiles + length
                        rate, assumed = options.unknownPerTile, options.unknownPerTile ~= nil
                        if assumed then cost.assumedExposure = cost.assumedExposure + rate * length end
                    end
                    cost.riskSegments[#cost.riskSegments + 1] = {t0=t0, t1=t1, riskPerTile=rate,
                        observed=observed ~= nil, static=static ~= nil, assumed=assumed,
                        ageGameHours=observed and age or nil}
                    if rate == nil then known = false else total = total + rate * length end
                end
                cost.youngestAgeGameHours, cost.oldestAgeGameHours = youngest, oldest
                if known then cost.risk, cost.riskPerTile = total, total / edge.distance end
                cost.riskKnown = known and cost.unknownTiles == 0
            end
            coverage.observedTiles = coverage.observedTiles + cost.observedTiles
            coverage.staticTiles = coverage.staticTiles + cost.staticTiles
            coverage.unknownTiles = coverage.unknownTiles + cost.unknownTiles
            if cost.youngestAgeGameHours then
                coverage.youngestAgeGameHours = coverage.youngestAgeGameHours
                    and math.min(coverage.youngestAgeGameHours, cost.youngestAgeGameHours) or cost.youngestAgeGameHours
                coverage.oldestAgeGameHours = coverage.oldestAgeGameHours
                    and math.max(coverage.oldestAgeGameHours, cost.oldestAgeGameHours) or cost.oldestAgeGameHours
            end
            if cost.assumedExposure > 0 or cost.unknownTiles > 0 and cost.riskPerTile ~= nil then coverage.assumedTiles = coverage.assumedTiles + cost.unknownTiles end
            if cost.riskPerTile ~= nil then coverage.completeEdges = coverage.completeEdges + 1 else coverage.unknownEdges = coverage.unknownEdges + 1 end
        end
        if not options.staticRisk and not options.observedRisk and options.unknownPerTile == nil then coverage.state = "disabled"
        elseif coverage.edges > 0 and coverage.unknownEdges == 0 then coverage.state = coverage.assumedTiles > 0 and "includes_user_prior" or "modeled"
        elseif coverage.completeEdges > 0 then coverage.state = "partial" end
        if not options.scope then coverage.reason = "explicit_scope_unavailable"
        elseif options.observedRisk and not compatible then coverage.observationReason = "sighting_scope_unavailable_or_mismatched" end
        if options.staticRisk and not options.staticAt then coverage.staticReason = "static_metadata_unavailable" end
        if self.revision == revision then self.routingCache = {graph=graph, signature=stamp, value=result} end
        return result
    end)
end

function Risk:edgeCosts(graph, options)
    local job = self:edgeCostsJob(graph, options)
    while true do
        local status = job.step(256)
        if status.done then return status.result, status.error end
    end
end

function Risk:serialize()
    if not self.scope then return nil end
    local cells = {}
    for _, cell in ipairs(sortedCells(self.cells)) do
        cells[#cells + 1] = {cx=cell.cx, cy=cell.cy, z=cell.z, count=cell.count,
            firstSeen=cell.firstSeen, lastSeen=cell.lastSeen}
    end
    return {schema=1, scope={scopeId=self.scope.scopeId, mapSignature=self.scope.mapSignature,
        rulesSignature=self.scope.rulesSignature}, cellTiles=self.cellTiles, revision=self.revision, cells=cells}
end

function Risk:reset()
    self.cells, self.count, self.scope, self.cellTiles = {}, 0, nil, nil
    self.revision = self.revision + 1
    self.staticCache, self.staticCount, self.routingCache = {}, 0, nil
end

return Risk
