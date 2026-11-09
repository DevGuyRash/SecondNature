local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json = require "KnoxAtlas/Json"
local Text = require "KnoxAtlas/Text"
local Catalog = {}

local LIMITS = {entities = 80000, records = 160000, relations = 400000, sources = 128,
    claims = 128, aliases = 64, tokens = 128, postings = 2000000, points = 240000,
    textPostings = 2000000, textGrams = 8192, textValues = 256, textBytes = 16384}
local evidenceTypes = {definition = true, placement = true, possible_source = true,
    conditional_spawn = true, observation = true, annotation = true, inference = true}
local applicabilityTypes = {matched = true, unknown = true, incompatible = true}

local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
local function identifier(value)
    return type(value) == "string" and #value > 0 and #value <= 256 and not value:find("[%z\1-\31]")
end

local function arraySize(value, label, work)
    if not Json.isDataTable(value) then JobBoundary.fail(label .. " must be an array", 0) end
    local count, largest = 0, 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then JobBoundary.fail(label .. " must be an array", 0) end
        count, largest = count + 1, math.max(largest, key)
        if work then work() end
    end
    if count ~= largest then JobBoundary.fail(label .. " cannot be sparse", 0) end
    return count
end

local function point(value)
    if type(value) ~= "table" or not finite(value.x) or not finite(value.y)
        or math.abs(value.x) > 10000000 or math.abs(value.y) > 10000000
        or not finite(value.z) or value.z ~= math.floor(value.z) or value.z < -32 or value.z > 64
        or not identifier(value.mapId) then return nil end
    return {x = value.x, y = value.y, z = value.z, mapId = value.mapId}
end

local function copyData(value, work, depth, seen, budget)
    if value == Json.null then return Json.null end
    local kind = type(value)
    budget.count = budget.count + 1
    if budget.count > 100000 or depth > 24 then JobBoundary.fail("catalog record data limit exceeded", 0) end
    work()
    if kind == "nil" or kind == "boolean" then return value end
    if kind == "number" then
        if not finite(value) then JobBoundary.fail("non-finite catalog value", 0) end
        return value
    end
    if kind == "string" then
        if #value > 262144 then JobBoundary.fail("catalog string limit exceeded", 0) end
        return value
    end
    if not Json.isDataTable(value) then JobBoundary.fail("catalog records must contain data only", 0) end
    if seen[value] then JobBoundary.fail("cyclic catalog record", 0) end
    seen[value] = true
    local out = Json.isArray(value) and Json.array() or {}
    for key, item in pairs(value) do
        if type(key) ~= "string" and (type(key) ~= "number" or key < 1 or key ~= math.floor(key)) then
            JobBoundary.fail("invalid catalog data key", 0)
        end
        out[key] = copyData(item, work, depth + 1, seen, budget)
    end
    seen[value] = nil
    return out
end

local function copy(value, work) return copyData(value, work, 1, {}, {count = 0}) end

local function normalizeClaim(raw, sourceId, lineageId, fallbackId, work, budget)
    if type(raw) ~= "table" then JobBoundary.fail("claim must be a record", 0) end
    local evidence = raw.evidence or raw.evidenceClass
    if not evidenceTypes[evidence] then JobBoundary.fail("unsupported evidence class", 0) end
    local applicability = raw.applicability or "unknown"
    if not applicabilityTypes[applicability] then JobBoundary.fail("invalid claim applicability", 0) end
    local id = raw.id or raw.claimId or fallbackId
    if not identifier(id) then JobBoundary.fail("invalid claim ID", 0) end
    lineageId = raw.lineageId or lineageId
    if not identifier(lineageId) then JobBoundary.fail("invalid claim lineage ID", 0) end
    local out = {id = id, sourceId = sourceId, lineageId = lineageId,
        evidence = evidence, applicability = applicability, certainty = raw.certainty or "unknown",
        conditions = copyData(raw.conditions or {}, work, 1, {}, budget or {count = 0})}
    if type(out.certainty) ~= "string" or #out.certainty > 128 then JobBoundary.fail("invalid claim certainty", 0) end
    local locationId = raw.locationId or raw.locationRef
    if locationId ~= nil and locationId ~= Json.null then
        if not identifier(locationId) then JobBoundary.fail("invalid location ID", 0) end
        out.locationId = locationId
    end
    if raw.point ~= nil and raw.point ~= Json.null then
        out.point = point(raw.point)
        if not out.point then JobBoundary.fail("unsupported claim coordinates", 0) end
    end
    for _, key in ipairs({"observedGameHours", "effectiveDate", "fetchedAtUtc", "ageSeconds", "scopeId"}) do
        local value = raw[key]
        if value ~= nil and value ~= Json.null then
            if type(value) ~= "string" and not finite(value) then JobBoundary.fail("invalid claim " .. key, 0) end
            out[key] = value
        end
    end
    if out.observedGameHours == nil and finite(raw.observedAtGameHours) then out.observedGameHours = raw.observedAtGameHours end
    return out
end

local function sourceRank(manifest, domain)
    local class = manifest.sourceClass or manifest.kind or manifest.type
    local native = class == "local" or class == "game" or class == "runtime" or class == "local_game"
        or manifest.localGame == true
    local explicit = type(manifest.fieldPrecedence) == "table" and manifest.fieldPrecedence[domain]
    if finite(explicit) and math.abs(explicit) <= 100000 then return explicit end
    if domain == "definition" then return native and 3000 or 1000 end
    if domain == "placement" then return native and 3000 or 1000 end
    if domain == "labels" then return native and 2000 or 1000 end
    return native and 2000 or 1000
end

local function normalizeRecord(raw, source, index, work, limits)
    if type(raw) ~= "table" then JobBoundary.fail("entity must be a record", 0) end
    local id = raw.id or raw.entityId
    if not identifier(id) or not id:find(":", 1, true) then JobBoundary.fail("entity requires a namespaced strong ID", 0) end
    if not identifier(raw.kind) then JobBoundary.fail("entity requires a kind", 0) end
    local budget = {count = 0}
    local properties = copyData(raw.properties or {}, work, 1, {}, budget)
    if type(properties) ~= "table" or properties == Json.null then JobBoundary.fail("entity properties must be an object", 0) end
    for key, value in pairs(properties) do if value == Json.null then properties[key] = nil end end
    local name = raw.name
    if name == nil and type(raw.displayNames) == "table" then name = raw.displayNames.en end
    name = name or id
    if type(name) ~= "string" or #name > 4096 then JobBoundary.fail("invalid entity name", 0) end
    local out = {id = id, kind = raw.kind, name = name, aliases = {}, properties = properties,
        claims = {}, relationIds = {}, definitionSignature = raw.definitionSignature or raw.definitionFingerprint,
        _sourceId = source.id, _rank = sourceRank(source.manifest, "definition"),
        _labelRank = sourceRank(source.manifest, "labels"), _pointRank = sourceRank(source.manifest, "placement")}
    local aliasSeen = {}
    arraySize(raw.aliases or {}, "entity aliases", work)
    for _, alias in ipairs(raw.aliases or {}) do
        if type(alias) ~= "string" or #alias > 4096 then JobBoundary.fail("invalid alias", 0) end
        if #out.aliases >= limits.aliases then JobBoundary.fail("entity alias limit exceeded", 0) end
        if not aliasSeen[alias] then out.aliases[#out.aliases + 1], aliasSeen[alias] = alias, true end
        work()
    end
    if raw.point ~= nil and raw.point ~= Json.null then
        out.point = point(raw.point)
        if not out.point then JobBoundary.fail("unsupported entity coordinates", 0) end
    end
    if raw.approach ~= nil and raw.approach ~= Json.null then
        out.approach = point(raw.approach)
        if not out.approach then JobBoundary.fail("unsupported approach coordinates", 0) end
    end
    arraySize(raw.claims or {}, "entity claims", work)
    for i, claim in ipairs(raw.claims or {}) do
        if i > limits.claims then JobBoundary.fail("entity claim limit exceeded", 0) end
        out.claims[#out.claims + 1] = normalizeClaim(claim, source.id, source.lineageId, id .. ":claim:" .. i, work, budget)
    end
    if #out.claims == 0 then
        out.claims[1] = {id = id .. ":claim:" .. source.id, sourceId = source.id, lineageId = source.lineageId,
            evidence = source.manifest.evidence or "definition", applicability = source.manifest.applicability or "unknown",
            certainty = "unknown", point = out.point, conditions = {}}
        if not evidenceTypes[out.claims[1].evidence] or not applicabilityTypes[out.claims[1].applicability] then
            JobBoundary.fail("invalid default evidence or applicability", 0)
        end
    end
    if raw.relationIds ~= nil then
        arraySize(raw.relationIds, "entity relation IDs", work)
        for i, relationId in ipairs(raw.relationIds) do
            if i > 1024 or not identifier(relationId) then JobBoundary.fail("invalid relation ID", 0) end
            out.relationIds[#out.relationIds + 1] = relationId; work()
        end
    end
    return out
end

local function normalizeRelation(raw, source, index, work)
    if type(raw) ~= "table" or not identifier(raw.id) or not identifier(raw.from)
        or not identifier(raw.to) or not identifier(raw.kind) then JobBoundary.fail("invalid relation", 0) end
    return {id = raw.id, from = raw.from, to = raw.to, kind = raw.kind,
        conditions = copy(raw.conditions or {}, work),
        claim = raw.claim and normalizeClaim(raw.claim, source.id, source.lineageId, raw.id .. ":claim", work)
            or {id = raw.id .. ":claim", sourceId = source.id, lineageId = source.lineageId,
                evidence = "possible_source", applicability = source.manifest.applicability or "unknown",
                certainty = "conditional", conditions = {}}}
end

local function partitionSignature(partition)
    local manifest = partition.manifest or {}
    local encoded, err = Json.encode({manifest = manifest, coverage = partition.coverage or {}},
        {maxBytes = 131072, maxNodes = 8192, maxContainer = 2048})
    if not encoded then return nil, err end
    local version = partition.signature or manifest.contentHash or manifest.signature
    if version == nil then version = tostring(partition.records) .. ":" .. tostring(partition.relations) end
    return tostring(version) .. ":" .. #encoded .. ":" .. Json.checksum(encoded)
end

Catalog.partitionSignature=partitionSignature

local function sortedKeys(value, work)
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key; work() end
    local width, scratch = 1, {}
    while width < #keys do
        for first = 1, #keys, width * 2 do
            local a, b = first, first + width
            local aEnd, bEnd = math.min(first + width - 1, #keys), math.min(first + width * 2 - 1, #keys)
            for target = first, bEnd do
                if a <= aEnd and (b > bEnd or keys[a] < keys[b]) then scratch[target] = keys[a]; a = a + 1
                else scratch[target] = keys[b]; b = b + 1 end
                work()
            end
        end
        keys, scratch, width = scratch, keys, width * 2
    end
    return keys
end

function Catalog.textFits(value, maxBytes, work)
    if #value > maxBytes then return false end
    if not Text.nativeUtf16 or #value * 3 <= maxBytes then return true end
    return Text.toBytes(value, maxBytes, work) ~= nil
end

function Catalog.textValues(entity, maxValues, work, includeAliases)
    local values = {}
    maxValues = maxValues or 256
    local function append(value)
        if #values >= 256 then values.truncated, values.unknown = true, true; return end
        local kind = type(value)
        if kind == "string" or kind == "number" or kind == "boolean" then
            values[#values + 1] = {value = value}
        elseif kind == "table" and value.known ~= false then
            if value.value ~= nil then append(value.value)
            else
                for i = 1, math.min(#value, 256) do append(value[i]) end
                if #value > 256 then values.truncated, values.unknown = true, true end
            end
        end
    end
    append(entity.id); append(entity.name)
    if includeAliases ~= false then append(entity.aliases) end
    local properties = entity.properties or {}
    append(properties.canonicalId); append(properties.itemId)
    if type(properties.displayNames) == "table" then
        for _, value in pairs(properties.displayNames) do
            if work then work() end
            if #values >= maxValues then values.truncated, values.unknown = true, true; break end
            append(value)
        end
    end
    for _, key in ipairs({"contents", "counts", "rememberedContents"}) do
        if type(properties[key]) == "table" then
            for id, value in pairs(properties[key]) do
                if work then work() end
                if #values >= maxValues then
                    values.truncated, values.unknown, values.rememberedTruncated = true, true, true; break
                end
                if type(id) == "string" then append(id) end
                if type(value) == "table" then append(value.name); append(value.id)
                elseif type(value) == "string" then append(value) end
            end
        end
    end
    while #values > maxValues do
        if work then work() end
        table.remove(values); values.truncated, values.unknown = true, true
    end
    return values
end

function Catalog.postingCount(bucket) return bucket.count or #bucket end

function Catalog.postingId(catalog, bucket, position)
    if bucket.count == nil then return bucket[position] end
    if position > bucket.count then return nil end
    local size = catalog.postings.text.chunkSize
    local chunk = bucket[math.floor((position - 1) / size) + 1]
    local offset = (position - 1) % size * 3 + 1
    local a, b, c = chunk:byte(offset, offset + 2)
    return catalog.ids[a * 65536 + b * 256 + c + 1]
end

function Catalog.newEntity(record)
    return {id = record.id, kind = record.kind, name = record.name, aliases = {}, properties = {},
        claims = {}, relationIds = {}, sourceIds = {}, lineageIds = {},
        _aliasSet = {}, _claimSet = {}, _relationSet = {}, _ranks = {}, _sourceSet = {}, _lineageSet = {}}
end

function Catalog.mergeRecord(entity, record, source, limits, coverage, gap, work)
    local sourceId=source.id
    if entity.kind ~= record.kind then gap("strong ID has conflicting entity kinds", sourceId); return end
    if not entity._sourceSet[sourceId] then
        entity.sourceIds[#entity.sourceIds + 1], entity._sourceSet[sourceId] = sourceId, true
    end
    if not entity._lineageSet[source.lineageId] then
        entity.lineageIds[#entity.lineageIds + 1], entity._lineageSet[source.lineageId] = source.lineageId, true
    end
    if not entity._ranks.name or record._labelRank > entity._ranks.name then
        entity.name, entity._ranks.name = record.name, record._labelRank
    end
    if not entity._ranks.definition or record._rank > entity._ranks.definition then
        entity.definitionSignature, entity._ranks.definition = record.definitionSignature, record._rank
    end
    for key, value in pairs(record.properties) do
        local rankKey = "property:" .. tostring(key)
        if not entity._ranks[rankKey] or record._rank > entity._ranks[rankKey] then
            entity.properties[key], entity._ranks[rankKey] = value, record._rank
        end
        work()
    end
    if record.point and (not entity._ranks.point or record._pointRank > entity._ranks.point) then
        entity.point, entity.approach, entity._ranks.point = record.point, record.approach, record._pointRank
    end
    for _, alias in ipairs(record.aliases) do
        if not entity._aliasSet[alias] and #entity.aliases < limits.aliases then
            entity.aliases[#entity.aliases + 1], entity._aliasSet[alias] = alias, true
        elseif not entity._aliasSet[alias] then
            coverage.truncatedAliases = coverage.truncatedAliases + 1
        end
        work()
    end
    for _, claim in ipairs(record.claims) do
        local claimKey = claim.sourceId .. "\0" .. claim.id
        if not entity._claimSet[claimKey] and #entity.claims < limits.claims then
            entity.claims[#entity.claims + 1], entity._claimSet[claimKey] = claim, true
        elseif not entity._claimSet[claimKey] then gap("entity claim limit exceeded", sourceId) end
        work()
    end
    for _, id in ipairs(record.relationIds) do
        if not entity._relationSet[id] then entity.relationIds[#entity.relationIds + 1], entity._relationSet[id] = id, true end
        work()
    end
end

function Catalog.finishEntity(entity)
    entity.independentLineageCount = #entity.lineageIds
    entity._aliasSet, entity._claimSet, entity._relationSet, entity._ranks = nil, nil, nil, nil
    entity._sourceSet, entity._lineageSet = nil, nil
end

function Catalog.buildJob(partitions, previous, options)
    local metadataMiB = 96
    if type(options) == "table" and options.metadataMiB ~= nil then metadataMiB = options.metadataMiB end
    local limits = {}
    local scaled = {entities=true, records=true, relations=true, postings=true, points=true, textPostings=true}
    for name, value in pairs(LIMITS) do
        limits[name] = scaled[name] and finite(metadataMiB) and math.max(1, math.floor(value * math.min(1, metadataMiB / 96))) or value
    end
    if type(options) == "table" and options.textBytes ~= nil then limits.textBytes = options.textBytes end
    local cancelled, done, result, failure, progress = false, false, nil, nil, 0
    local job = {key = "catalog", priority = 3, signature = "catalog-pending"}
    local thread = JobBoundary.create(function()
        if options ~= nil and type(options) ~= "table" then JobBoundary.fail("catalog options must be a table", 0) end
        if not finite(metadataMiB) or metadataMiB < 32 or metadataMiB > 128 then
            JobBoundary.fail("metadata budget must be between 32 and 128 MiB", 0)
        end
        if not finite(limits.textBytes) or limits.textBytes ~= math.floor(limits.textBytes)
            or limits.textBytes < 128 or limits.textBytes > 16384 then
            JobBoundary.fail("text byte limit must be an integer between 128 and 16384", 0)
        end
        arraySize(partitions, "catalog partitions")
        local ticks = 0
        local function work()
            ticks = ticks + 1
            if ticks >= 32 then ticks = 0; coroutine.yield() end
        end
        local byteAllowance=options and options.byteAllowance or math.floor(metadataMiB * 1048576)
        if not finite(byteAllowance) or byteAllowance < 4096 or byteAllowance > math.floor(metadataMiB * 1048576) then
            JobBoundary.fail("internal catalog byte allowance is outside the metadata budget", 0)
        end
        local resources = {model="retained-metadata-v1",
            accounting="96 per table, 48 per entry or string header, 2 per string unit, 16 per scalar; staged data charged twice plus merge and index allowances",
            metadataMiB=metadataMiB, budgetBytes=math.floor(byteAllowance),
            accountedBytes=4096, components={structure=4096, sources=0, records=0, relations=0, indexes=0}, exhausted=false,
            excludes="caller-owned input partitions, previous snapshots, transient work, allocator overhead, and JVM heap"}
        resources.indexReserveBytes = math.floor(resources.budgetBytes / 6)
        resources.admissionBudgetBytes = resources.budgetBytes - resources.indexReserveBytes
        local function reserve(component, bytes)
            local capacity = component == "indexes" and resources.budgetBytes or resources.admissionBudgetBytes
            if resources.accountedBytes + bytes > capacity then resources.exhausted = true; return false end
            resources.accountedBytes = resources.accountedBytes + bytes
            resources.components[component] = resources.components[component] + bytes
            return true
        end
        local function estimate(value, seen)
            local kind = type(value)
            if kind == "string" then return 48 + #value * 2 end
            if kind ~= "table" or value == Json.null then return 16 end
            seen = seen or {}
            if seen[value] then return 16 end
            seen[value] = true
            local bytes = 96
            for key, item in pairs(value) do bytes = bytes + 48 + estimate(key, seen) + estimate(item, seen); work() end
            return bytes
        end
        local configuration = assert(Json.encode({metadataMiB=metadataMiB, limits=limits,
            byteAllowance=resources.budgetBytes, indexReserveBytes=resources.indexReserveBytes, textEncoding="ordinal24-chunks64"}))
        local compatiblePrevious = previous and previous.resources and previous.resources.configuration == configuration
        resources.configuration = configuration
        local coverage = {partial = false, gaps = {}, rejectedSources = {}, changedPartitions = 0,
            reusedPartitions = 0, unresolvedRelations = 0, droppedEntities = 0, droppedRelations = 0,
            truncatedTokens = 0, truncatedAliases = 0, limits = limits, performance = "unmeasured"}
        local function gap(reason, sourceId)
            coverage.partial = true
            if #coverage.gaps < 256 then coverage.gaps[#coverage.gaps + 1] = {reason = reason, sourceId = sourceId} end
        end
        local staged, sourceIds, signatures, stagedRecords, stagedRelations = {}, {}, {}, 0, 0
        local ordered = {}
        local function private(partition)
            return type(partition) == "table" and type(partition.manifest) == "table" and partition.manifest.sourceClass == "private"
        end
        for pass = 1, 2 do
            for _, partition in ipairs(partitions) do
                if private(partition) == (pass == 1) then ordered[#ordered + 1] = partition end
                work()
            end
        end
        for i, partition in ipairs(ordered) do
            if i > limits.sources then gap("source limit exceeded"); break end
            local sourceId = partition.sourceId
            if not identifier(sourceId) then JobBoundary.fail("invalid partition source ID", 0) end
            if staged[sourceId] then JobBoundary.fail("duplicate partition source ID", 0) end
            local signature, err = partitionSignature(partition)
            if not signature then JobBoundary.fail(err, 0) end
            local manifest = copy(partition.manifest or {}, work)
            local lineage = manifest.lineageId or sourceId
            if not identifier(lineage) then JobBoundary.fail("invalid source lineage ID", 0) end
            sourceIds[#sourceIds + 1] = sourceId
            signatures[sourceId] = signature
            local sourceCoverage = copy(partition.coverage or {}, work)
            if not reserve("sources", 2048 + 2 * estimate(manifest) + 2 * estimate(sourceCoverage)) then
                gap("metadata accounting budget reached", sourceId); break
            end
            local old = compatiblePrevious and previous._partitions and previous._partitions[sourceId]
            if old and old.signature == signature and stagedRecords + #old.records <= limits.records
                and stagedRelations + #old.relations <= limits.relations
                and old.accountedBytes and resources.accountedBytes + old.accountedBytes <= resources.admissionBudgetBytes then
                reserve("records", old.accountedBytes)
                staged[sourceId] = old
                stagedRecords = stagedRecords + #old.records
                stagedRelations = stagedRelations + #old.relations
                coverage.reusedPartitions = coverage.reusedPartitions + 1
            else
                coverage.changedPartitions = coverage.changedPartitions + 1
                local source = {id = sourceId, lineageId = lineage, manifest = manifest,
                    signature = signature, records = {}, relations = {}, coverage = sourceCoverage, accountedBytes = 0}
                if manifest.enabled == false or manifest.applicability == "incompatible" then
                    source.disabled = true
                    if manifest.applicability == "incompatible" then gap("source is incompatible", sourceId) end
                else
                    arraySize(partition.records or {}, "partition records", work)
                    arraySize(partition.relations or {}, "partition relations", work)
                    for n, raw in ipairs(partition.records or {}) do
                        if n > limits.entities then
                            source.coverage.partial = true; gap("source entity limit exceeded", sourceId); break
                        end
                        if stagedRecords >= limits.records then
                            source.coverage.partial = true; gap("global contribution limit exceeded", sourceId); break
                        end
                        local record = normalizeRecord(raw, source, n, work, limits)
                        local bytes = 2048 + 2 * estimate(record)
                        if not reserve("records", bytes) then
                            source.coverage.partial = true; gap("metadata accounting budget reached", sourceId); break
                        end
                        source.accountedBytes = source.accountedBytes + bytes
                        source.records[#source.records + 1] = record
                        stagedRecords = stagedRecords + 1
                        work()
                    end
                    for n, raw in ipairs(partition.relations or {}) do
                        if stagedRelations >= limits.relations then
                            source.coverage.partial = true; gap("global relation contribution limit exceeded", sourceId); break
                        end
                        local relation = normalizeRelation(raw, source, n, work)
                        local bytes = 256 + 2 * estimate(relation)
                        if not reserve("relations", bytes) then
                            source.coverage.partial = true; gap("metadata accounting budget reached", sourceId); break
                        end
                        source.accountedBytes = source.accountedBytes + bytes
                        source.relations[#source.relations + 1] = relation
                        stagedRelations = stagedRelations + 1
                        work()
                    end
                end
                staged[sourceId] = source
            end
            progress = 0.3 * i / math.max(1, #partitions)
            work()
        end
        sourceIds = sortedKeys(staged, work)
        ordered = {}
        for pass = 1, 2 do
            for _, id in ipairs(sourceIds) do
                if private(staged[id]) == (pass == 1) then ordered[#ordered + 1] = id end
                work()
            end
        end
        sourceIds = ordered
        local sigParts = {}
        for _, id in ipairs(sourceIds) do sigParts[#sigParts + 1] = id .. "=" .. signatures[id]; work() end
        local signatureText = table.concat(sigParts, "\n")
        local signature = "catalog:2:" .. #signatureText .. ":" .. Json.checksum(signatureText .. configuration)
        job.signature = signature
        if previous and previous.signature == signature then return previous end
        local out = {revision = (previous and previous.revision or 0) + 1, signature = signature,
            entitiesById = {}, ids = {}, postings = {tokens = {}, facets = {},
                text = {grams = {{}, {}, {}}, fallbackIds = {}, complete = true, chunkSize = 64,
                    maxValues = limits.textValues, maxBytes = limits.textBytes}},
            spatial = {cellSize = 128, cells = {}, pointsById = {}, maps = {}, floors = {}},
            relationsByFrom = {}, relationsById = {}, coverage = coverage, resources = resources, sources = {}, _partitions = staged}
        local entityCount, relationCount, postingCount, pointCount = 0, 0, 0, 0
        for sourceIndex, sourceId in ipairs(sourceIds) do
            local source = staged[sourceId]
            out.sources[sourceId] = {id = sourceId, lineageId = source.lineageId, manifest = source.manifest,
                signature = source.signature, disabled = source.disabled, coverage = source.coverage}
            if source.coverage.partial then gap("source reports incomplete coverage", sourceId) end
            for domain, state in pairs(source.coverage) do
                if type(state) == "table" and (state.state == "unavailable" or state.state == "partial" or state.state == "unsupported") then
                    gap(tostring(domain) .. ": " .. tostring(state.reason or state.state), sourceId)
                end
                work()
            end
            for _, record in ipairs(source.records) do
                local entity = out.entitiesById[record.id]
                if not entity and entityCount < limits.entities then
                    entity = Catalog.newEntity(record)
                    entityCount = entityCount + 1; out.entitiesById[record.id] = entity
                end
                if not entity then coverage.droppedEntities = coverage.droppedEntities + 1
                else Catalog.mergeRecord(entity, record, source, limits, coverage, gap, work) end
                work()
            end
            for _, relation in ipairs(source.relations) do
                if relationCount >= limits.relations then coverage.droppedRelations = coverage.droppedRelations + 1
                else
                    local key = sourceId .. "\0" .. relation.id
                    if not out.relationsById[key] then
                        local bucket = out.relationsByFrom[relation.from] or {}
                        out.relationsByFrom[relation.from] = bucket
                        bucket[#bucket + 1] = relation
                        out.relationsById[key] = relation
                        if not out.relationsById[relation.id] then out.relationsById[relation.id] = relation end
                        relationCount = relationCount + 1
                        local entity = out.entitiesById[relation.from]
                        if entity and not entity._relationSet[relation.id] then
                            entity.relationIds[#entity.relationIds + 1], entity._relationSet[relation.id] = relation.id, true
                        end
                    end
                end
                work()
            end
            progress = 0.3 + 0.3 * sourceIndex / math.max(1, #sourceIds)
        end
        if coverage.droppedEntities > 0 then gap("global entity limit exceeded") end
        if coverage.droppedRelations > 0 then gap("global relation limit exceeded") end
        if coverage.truncatedAliases > 0 then gap("merged entity alias limit exceeded") end
        for from, relations in pairs(out.relationsByFrom) do
            local entity = out.entitiesById[from]
            if entity then
                for _, relation in ipairs(relations) do
                    if not entity._relationSet[relation.id] then
                        entity.relationIds[#entity.relationIds + 1], entity._relationSet[relation.id] = relation.id, true
                    end
                    work()
                end
            end
        end
        out.ids = sortedKeys(out.entitiesById, work)
        local postingBudgetPartial, pointBudgetPartial = false, false
        local function post(index, value, id)
            if value == nil or value == Json.null then return end
            value = tostring(value):lower()
            if postingCount >= limits.postings then return end
            local bucket = index[value]
            if bucket and bucket[#bucket] == id then return end
            if not reserve("indexes", 64 + (bucket and 0 or 128 + #value * 2)) then postingBudgetPartial = true; return end
            bucket = bucket or {}; index[value] = bucket
            bucket[#bucket + 1] = id; postingCount = postingCount + 1
        end
        local function facet(name, value, id)
            local index = out.postings.facets[name] or {}
            out.postings.facets[name] = index
            if type(value) == "table" and value ~= Json.null then
                for _, item in ipairs(value) do post(index, item, id); work() end
            else post(index, value, id) end
        end
        local textPostingCount = 0
        local function indexText(entity, ordinal)
            local text = out.postings.text
            local values = Catalog.textValues(entity, limits.textValues, work)
            local fallback, full = values.unknown or false, false
            local seen, count = {{}, {}, {}}, 0
            local encoded = string.char(math.floor(ordinal / 65536), math.floor(ordinal / 256) % 256, ordinal % 256)
            for _, entry in ipairs(values) do
                local value = entry.value
                if type(value) == "string" then
                    if not Catalog.textFits(value, limits.textBytes, work) then fallback = true
                    else
                        value = value:gsub("[A-Z]", function(char) return string.char(char:byte() + 32) end)
                        for at = 1, #value do
                            for width = 1, math.min(3, #value - at + 1) do
                                local gram = value:sub(at, at + width - 1)
                                if not seen[width][gram] then
                                    if count >= limits.textGrams or textPostingCount >= limits.textPostings then
                                        fallback = true; break
                                    end
                                    local bucket = text.grams[width][gram]
                                    local nextCount = bucket and bucket.count or 0
                                    local newChunk = nextCount % text.chunkSize == 0
                                    local bytes = 6 + (newChunk and 128 or 0) + (bucket and 0 or 320 + #gram * 2)
                                    if not reserve("indexes", bytes) then fallback, full = true, true; break end
                                    seen[width][gram], count = true, count + 1
                                    bucket = bucket or {count = 0}; text.grams[width][gram] = bucket
                                    local chunk = math.floor(nextCount / text.chunkSize) + 1
                                    bucket[chunk] = (bucket[chunk] or "") .. encoded
                                    bucket.count, textPostingCount = nextCount + 1, textPostingCount + 1
                                end
                            end
                            work()
                            if full or count >= limits.textGrams or textPostingCount >= limits.textPostings then break end
                        end
                    end
                end
                if full or count >= limits.textGrams or textPostingCount >= limits.textPostings then fallback = true; break end
            end
            if fallback then text.fallbackIds[#text.fallbackIds + 1] = entity.id end
        end
        for index, id in ipairs(out.ids) do
            local entity = out.entitiesById[id]
            if entity.kind == "remembered_item" and type(entity.properties.itemId) == "string" then
                local definition = out.entitiesById["item:" .. entity.properties.itemId]
                if definition then
                    entity.name = definition.name
                    for _, alias in ipairs(definition.aliases) do
                        if not entity._aliasSet[alias] and #entity.aliases < limits.aliases then
                            entity.aliases[#entity.aliases + 1], entity._aliasSet[alias] = alias, true
                        end
                        work()
                    end
                end
            end
            local tokenSet, tokenCount = {}, 0
            local function tokens(text)
                for token in text:lower():gmatch("[%w_\128-\255]+") do
                    if not tokenSet[token] and #token <= 128 and tokenCount < limits.tokens then
                        tokenSet[token], tokenCount = true, tokenCount + 1
                        post(out.postings.tokens, token, id)
                    elseif not tokenSet[token] then
                        coverage.truncatedTokens = coverage.truncatedTokens + 1
                    end
                    work()
                end
            end
            tokens(id); tokens(entity.name)
            for _, alias in ipairs(entity.aliases) do tokens(alias) end
            indexText(entity, index - 1)
            facet("kind", entity.kind, id)
            facet("category", entity.properties.category, id)
            facet("tags", entity.properties.tags, id)
            facet("mod", entity.properties.mod, id)
            facet("region", entity.properties.region, id)
            if type(entity.properties.memory) == "table" then facet("memory.state", entity.properties.memory.state, id) end
            facet("floor", entity.properties.floor, id)
            facet("map", entity.properties.map, id)
            for _, sourceId in ipairs(entity.sourceIds) do facet("source", sourceId, id); work() end
            local pointSeen, points = {}, {}
            local function addPoint(p)
                if not p or pointCount >= limits.points then return end
                local pkey = p.mapId .. "|" .. p.z .. "|" .. p.x .. "|" .. p.y
                if pointSeen[pkey] then return end
                if not reserve("indexes", 384 + #p.mapId * 4 + #pkey * 2) then pointBudgetPartial = true; return end
                pointSeen[pkey] = true; points[#points + 1] = p; pointCount = pointCount + 1
                local key = p.mapId .. "|" .. p.z .. "|" .. math.floor(p.x / 128) .. "|" .. math.floor(p.y / 128)
                local bucket = out.spatial.cells[key] or {}
                out.spatial.cells[key] = bucket
                if bucket[#bucket] ~= id then bucket[#bucket + 1] = id end
                out.spatial.maps[p.mapId], out.spatial.floors[p.z] = true, true
                facet("floor", p.z, id); facet("map", p.mapId, id)
            end
            addPoint(entity.point)
            for _, claim in ipairs(entity.claims) do
                facet("evidence", claim.evidence, id)
                facet("applicability", claim.applicability, id)
                if claim.applicability ~= "incompatible" then addPoint(claim.point) end
                work()
            end
            if #points > 0 then out.spatial.pointsById[id] = points end
            Catalog.finishEntity(entity)
            progress = 0.6 + 0.35 * index / math.max(1, #out.ids)
            work()
        end
        for from, relations in pairs(out.relationsByFrom) do
            for _, relation in ipairs(relations) do
                if not out.entitiesById[from] or not out.entitiesById[relation.to] then coverage.unresolvedRelations = coverage.unresolvedRelations + 1 end
                work()
            end
        end
        if coverage.unresolvedRelations > 0 then gap("unresolved relation endpoints") end
        if postingCount >= limits.postings then gap("posting limit reached") end
        if pointCount >= limits.points then gap("spatial point limit reached") end
        if coverage.truncatedTokens > 0 then gap("entity token limit exceeded") end
        coverage.entityCount, coverage.relationCount, coverage.postingCount, coverage.pointCount = entityCount, relationCount, postingCount, pointCount
        coverage.textPostingCount, coverage.textFallbackCount = textPostingCount, #out.postings.text.fallbackIds
        if resources.exhausted then gap("metadata accounting budget reached") end
        out.postings.partial = postingBudgetPartial or postingCount >= limits.postings
        out.spatial.partial = pointBudgetPartial or pointCount >= limits.points
        return out
    end)
    job.cancel = function() cancelled = true end
    job.step = function(maxOps, frameBudget)
        if cancelled then return {done = true, progress = progress, error = "cancelled"} end
        if not done then
            local ops = math.max(1, math.min(100000, math.floor(tonumber(maxOps) or 128)))
            for _ = 1, ops do
                local ok, value = JobBoundary.resume(thread)
                if not ok then done, failure = true, tostring(value); break end
                if coroutine.status(thread) == "dead" then done, result, progress = true, value, 1; break end
                if frameBudget and frameBudget.clock() >= frameBudget.deadline then break end
            end
        end
        return {done = done, progress = progress, result = result, error = failure}
    end
    return job
end

function Catalog.resolve(catalog, id)
    return catalog and catalog.entitiesById and catalog.entitiesById[id] or nil
end

function Catalog.pointCandidates(catalog, rect, floor, limit)
    if not catalog or not catalog.spatial or type(rect) ~= "table" then return {}, false end
    local minX, minY = rect.minX or rect.x1, rect.minY or rect.y1
    local maxX, maxY = rect.maxX or rect.x2, rect.maxY or rect.y2
    if not finite(minX) or not finite(minY) or not finite(maxX) or not finite(maxY)
        or minX > maxX or minY > maxY then return {}, false end
    limit = math.max(1, math.min(10000, math.floor(tonumber(limit) or 1000)))
    local spatial, seen, ids, partial, visits = catalog.spatial, {}, {}, false, 0
    local x1, y1, x2, y2 = math.floor(minX / spatial.cellSize), math.floor(minY / spatial.cellSize), math.floor(maxX / spatial.cellSize), math.floor(maxY / spatial.cellSize)
    local function candidate(id)
        if seen[id] then return false end
        seen[id] = true
        for _, p in ipairs(spatial.pointsById[id] or {}) do
            if (floor == nil or p.z == floor) and (rect.mapId == nil or p.mapId == rect.mapId)
                and p.x >= minX and p.x <= maxX and p.y >= minY and p.y <= maxY then
                if #ids >= limit then partial = true; return true end
                ids[#ids + 1] = id; return false
            end
        end
        return false
    end
    local maps = rect.mapId and {[rect.mapId] = true} or spatial.maps
    local floors = floor ~= nil and {[floor] = true} or spatial.floors
    local cellCount = (x2 - x1 + 1) * (y2 - y1 + 1)
    local stop = false
    if cellCount <= 4096 then
        for mapId in pairs(maps) do
            if stop then break end
            for z in pairs(floors) do
                if stop then break end
                for x = x1, x2 do
                    if stop then break end
                    for y = y1, y2 do
                        for _, id in ipairs(spatial.cells[mapId .. "|" .. z .. "|" .. x .. "|" .. y] or {}) do
                            visits = visits + 1
                            if visits > 50000 or candidate(id) then stop, partial = true, true; break end
                        end
                        if stop then break end
                    end
                end
            end
        end
    else
        for _, id in ipairs(catalog.ids) do
            visits = visits + 1
            if visits > 50000 or candidate(id) then partial = true; break end
        end
    end
    table.sort(ids)
    return ids, partial or spatial.partial
end

Catalog.limits = LIMITS
return Catalog
