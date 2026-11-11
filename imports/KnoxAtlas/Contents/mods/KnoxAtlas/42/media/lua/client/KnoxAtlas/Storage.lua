local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json = require "KnoxAtlas/Json"
local Text = require "KnoxAtlas/Text"
local NativeRoadCodec=require "KnoxAtlas/NativeRoadCodec"
local Scheduler=require "KnoxAtlas/Scheduler"
local Storage = {}
local Store = {}
Store.__index = Store

local FORMAT_VERSION = 1
local SEGMENT_BYTES = 65536
local publicOrder = {"public_catalog", "public_packs", "public_graph", "public_calculations"}
local publicKinds = {public_catalog = true, public_packs = true, public_graph = true, public_calculations = true}
local privateOrder = {"settings", "waypoints", "annotations", "library", "draft", "execution", "memory", "learning",
    "collections", "searches", "sources", "profile", "query_state", "risk"}
local privateKinds = {}
for _, kind in ipairs(privateOrder) do privateKinds[kind] = true end
local publicLimits = {maxBytes = 8388608, maxSegments = 128,
    data = {maxBytes = 8388608, maxDepth = 48, maxNodes = 500000, maxString = 262144, maxContainer = 100000},
    envelope = {maxBytes = 131072, maxDepth = 12, maxNodes = 4096, maxString = 4096, maxContainer = 1024}}
local privateLimits = {maxBytes = 67108864, maxSegments = 1024,
    data = {maxBytes = 67108864, maxDepth = 48, maxNodes = 4000000, maxString = 262144, maxContainer = 800000},
    envelope = {maxBytes = 1048576, maxDepth = 12, maxNodes = 16384, maxString = 4096, maxContainer = 1024}}

local function limitsFor(kind) return publicKinds[kind] and publicLimits or privateLimits end

local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
local function integer(n) return finite(n) and n == math.floor(n) end
local function kindValid(kind)
    return type(kind) == "string" and #kind <= 48 and kind:match("^[a-z][a-z0-9_%-]*$")
        and (kind:sub(1, 7) ~= "public_" or publicKinds[kind])
end

local function isMissing(err)
    if not err then return true end
    local text = tostring(err):lower()
    return text:find("not found", 1, true) or text:find("no such file", 1, true)
        or text == "missing" or text == "not_found"
end

local function callRead(io, path, maxBytes)
    local ok, value, err = pcall(io.read, path, maxBytes)
    if not ok then return nil, tostring(value), false end
    if value == nil then return nil, err and tostring(err), isMissing(err) end
    if type(value) ~= "string" then return nil, "reader returned non-text data", false end
    if #value > maxBytes then return nil, "stored file byte limit exceeded", false end
    return value, nil, false
end

local function callWrite(io, path, text)
    local ok, value, err = pcall(io.write, path, text)
    if not ok then return nil, tostring(value) end
    if value ~= true then return nil, tostring(err or "writer did not confirm completion") end
    return true
end

local function validateData(value, dataLimits, yield, documentKind)
    local seen, nodes, future = {}, 0, false
    local ownsMemory=documentKind=="memory" and type(value)=="table" and value.schema==2 and value.kind=="knoxatlas_memory"
        and type(value.state)=="table" and value.state.schema==2 and value.state.kind=="knoxatlas_memory_state"
    local path={}
    local function ownedPath(depth,first,second)
        return #path==depth and (depth==0 or path[1]==first) and (depth<2 or path[2]==second)
    end
    local function visit(item, depth)
        nodes=nodes+1
        if nodes>dataLimits.maxNodes or depth>dataLimits.maxDepth then JobBoundary.fail("stored data nesting or count limit exceeded",0) end
        if nodes%64==0 and yield then yield() end
        if item==Json.null then return end
        local kind=type(item)
        if kind=="number" then
            if not finite(item) then JobBoundary.fail("stored numbers must be finite",0) end
        elseif kind=="string" then
            if #item>dataLimits.maxString then JobBoundary.fail("stored string limit exceeded",0) end
        elseif kind=="table" then
            if not Json.isDataTable(item) then JobBoundary.fail("stored data cannot have metatables",0) end
            if seen[item] then JobBoundary.fail("cyclic stored data",0) end
            seen[item]=true
            local schema=item.schema
            local learningPath=documentKind=="memory" and ownedPath(2,"state","learning")
            if documentKind=="memory" and ownedPath(1,"state") and item.schema==2
                and item.kind=="knoxatlas_memory_state" and item.detectionVersion~=1 then future=true end
            if learningPath and (item.kind~="revisit" or item.schema~=(ownsMemory and 2 or 1)
                or item.version~=(ownsMemory and 2 or 1)) then future=true end
            if integer(schema) and schema>1 then
                local owned=ownsMemory and schema==2 and (
                    ownedPath(0) and item.kind=="knoxatlas_memory"
                    or ownedPath(1,"state") and item.kind=="knoxatlas_memory_state"
                    or learningPath and item.kind=="revisit" and item.version==2)
                if not owned then future=true end
            end
            local count=0
            for key,entry in pairs(item) do
                count=count+1
                if count>dataLimits.maxContainer then JobBoundary.fail("stored container limit exceeded",0) end
                if type(key)~="string" and (not integer(key) or key<1) then JobBoundary.fail("invalid stored data key",0) end
                path[#path+1]=key
                visit(entry,depth+1)
                path[#path]=nil
            end
            seen[item]=nil
        elseif kind~="boolean" and kind~="nil" then JobBoundary.fail("stored values must be data only",0) end
    end
    visit(value,1)
    if future then return true end
    local function semantics(item)
        if type(item)~="table" or item==Json.null then return end
        if yield then yield() end
        if item.schema~=nil and item.schema~=Json.null and (not integer(item.schema) or item.schema<1) then
            JobBoundary.fail("invalid stored schema",0)
        end
        if item.x~=nil and item.y~=nil then
            if not finite(item.x) or not finite(item.y) or math.abs(item.x)>10000000 or math.abs(item.y)>10000000 then
                JobBoundary.fail("stored coordinates are outside supported bounds",0)
            end
            if item.z~=nil and item.z~=Json.null and (not integer(item.z) or item.z< -32 or item.z>64) then
                JobBoundary.fail("stored floor is outside supported bounds",0)
            end
        end
        for _,child in pairs(item) do semantics(child) end
    end
    semantics(value)
    return false
end

local function stagedValidation(value, dataLimits, yield, documentKind)
    local future = validateData(value, dataLimits, yield, documentKind)
    local function plans(item)
        if type(item) ~= "table" or item == Json.null then return end
        if yield then yield() end
        if type(item.stops) == "table" then
            if #item.stops > 300 then JobBoundary.fail("plan stop limit exceeded", 0) end
            local byId = {}
            for _, stop in ipairs(item.stops) do
                if type(stop) ~= "table" or type(stop.id) ~= "string" or #stop.id > 256 or byId[stop.id] then
                    JobBoundary.fail("invalid or duplicate plan stop ID", 0)
                end
                byId[stop.id] = stop
                if yield then yield() end
            end
            local colors = {}
            local function dependency(id)
                if colors[id] == 1 then JobBoundary.fail("cyclic plan dependencies", 0) end
                if colors[id] == 2 then return end
                colors[id] = 1
                local stop = byId[id]
                if type(stop.dependsOn or {}) ~= "table" then JobBoundary.fail("invalid plan dependencies", 0) end
                for _, parent in ipairs(stop.dependsOn or {}) do
                    if type(parent) ~= "string" or not byId[parent] then JobBoundary.fail("unknown plan dependency", 0) end
                    dependency(parent)
                end
                colors[id] = 2
                if yield then yield() end
            end
            for id in pairs(byId) do dependency(id) end
            if type(item.roads or {}) ~= "table" or #(item.roads or {}) > 256 then JobBoundary.fail("plan road limit exceeded", 0) end
            local roadIds = {}
            for _, road in ipairs(item.roads or {}) do
                if type(road) ~= "table" or type(road.id) ~= "string" or roadIds[road.id]
                    or (road.direction ~= "forward" and road.direction ~= "reverse" and road.direction ~= "either")
                    or (road.mode ~= "must" and road.mode ~= "prefer" and road.mode ~= "avoid") then
                    JobBoundary.fail("invalid plan road constraint", 0)
                end
                roadIds[road.id] = true
                if yield then yield() end
            end
        end
        for _, child in pairs(item) do if type(child) == "table" and child ~= Json.null then plans(child) end end
    end
    if not future then plans(value) end
    return future
end

function Storage.new(io, scope)
    if type(io) ~= "table" or type(io.read) ~= "function" or type(io.write) ~= "function" then
        return nil, "storage requires read and write functions"
    end
    if type(scope) ~= "table" or type(scope.id) ~= "string" or #scope.id == 0 or #scope.id > 4096 then
        return nil, "storage requires an explicit profile scope ID"
    end
    local identity = {}
    for _, key in ipairs({"id", "world", "generation", "character"}) do
        if scope[key] ~= nil then identity[key] = scope[key] end
    end
    local encoded, err = Json.encode(identity, {maxBytes = 32768, maxNodes = 64, maxString = 4096})
    if not encoded then return nil, err end
    local scopeKey = Json.checksum(encoded) .. "-" .. #encoded
    return setmetatable({io = io, scope = identity, scopeText = encoded, scopeKey = scopeKey,
        readOnly = {}, loaded = {}, active = {}, privateWatermarks = {}, serial = 0, publicBudgetBytes = 256 * 1048576,
        publicResources = {state="unmeasured", budgetBytes=256 * 1048576, cacheMiB=256,
            formatCapacityBytes=2 * #publicOrder * (publicLimits.maxBytes + publicLimits.envelope.maxBytes),
            activePayloadCapacityBytes=#publicOrder * publicLimits.maxBytes, scope="this dataset scope",
            accounting="UTF-8 file content bytes, including both generations; filesystem allocation and metadata excluded", measured=false}}, Store)
end

function Store:_path(kind, slot, segment)
    local domain = publicKinds[kind] and "public" or "private"
    local base = "KnoxAtlas/" .. domain .. "/" .. self.scopeKey .. "/" .. kind .. "." .. slot
    return segment and (base .. "." .. string.format("%03d", segment) .. ".part.txt") or (base .. ".json")
end


function Store:resources()
    local out = {}
    for key, value in pairs(self.publicResources) do out[key] = value end
    out.budgetBytes, out.cacheMiB = self.publicBudgetBytes, self.publicBudgetBytes / 1048576
    return out
end

function Store:configure(options)
    if type(options) ~= "table" or not finite(options.cacheMiB) or options.cacheMiB < 1 / 1024 or options.cacheMiB > 2048 then
        return nil, "public cache budget must be between 1 KiB and 2048 MiB"
    end
    self.publicBudgetBytes = math.floor(options.cacheMiB * 1048576)
    self.publicResources.state = "pending"
    return self:resources()
end

function Store:_publicInventory(yield)
    local report = self:resources()
    report.state, report.bytes, report.measured, report.errors, report.kinds = "measured", 0, true, {}, {}
    report.maximumOrder = 0
    for _, kind in ipairs(publicOrder) do
        local entry = {kind=kind, bytes=0, order=0, generation=0, slots={}}
        report.kinds[kind] = entry
        for _, slot in ipairs({"a", "b"}) do
            local item = {bytes=0, paths={}}
            entry.slots[slot] = item
            for segment = 0, publicLimits.maxSegments do
                local path = self:_path(kind, slot, segment > 0 and segment or nil)
                local text, err, missing = callRead(self.io, path, segment > 0 and SEGMENT_BYTES or publicLimits.envelope.maxBytes)
                if not text and not missing then report.errors[#report.errors + 1] = {kind=kind, error=err}
                elseif text and #text > 0 then
                    item.paths[#item.paths + 1] = path
                    local bytes = #text
                    if Text.nativeUtf16 and text:find("[^%z\1-\127]") then
                        local encoded, conversionError = Text.toBytes(text, #text * 3, yield)
                        if encoded then bytes = #encoded
                        else report.errors[#report.errors + 1] = {kind=kind, error=conversionError} end
                    end
                    item.bytes = item.bytes + bytes
                    if segment == 0 then
                        local envelope = Json.decode(text, publicLimits.envelope)
                        if type(envelope) == "table" then
                            if envelope.scope and envelope.scope ~= self.scopeText then entry.foreign = true end
                            if integer(envelope.generation) then entry.generation = math.max(entry.generation, envelope.generation) end
                            if integer(envelope.cacheOrder) then entry.order = math.max(entry.order, envelope.cacheOrder) end
                        end
                    end
                end
                if yield then yield() end
            end
            entry.bytes = entry.bytes + item.bytes
        end
        report.bytes = report.bytes + entry.bytes
        report.maximumOrder = math.max(report.maximumOrder, entry.order)
    end
    report.state = #report.errors > 0 and "error" or "measured"
    report.withinBudget = #report.errors == 0 and report.bytes <= self.publicBudgetBytes
    self.publicResources = report
    return report
end

function Store:_removeOwned(path)
    if type(self.io.remove) == "function" then
        local ok, result, err = pcall(self.io.remove, path)
        if not ok or result ~= true then return nil, tostring(ok and err or result) end
        return true
    end
    return callWrite(self.io, path, "")
end

function Store:_clearPublic(kind, entry, yield, generation)
    if not publicKinds[kind] or entry.foreign then return nil, "public cache manifest belongs to another scope" end
    self.publicResources.state, self.publicResources.measured = "evicting", false
    for _, slot in ipairs({"a", "b"}) do
        for _, path in ipairs(entry.slots[slot].paths) do
            local ok, err = self:_removeOwned(path)
            if not ok then return nil, err end
            if yield then yield() end
        end
    end
    generation = generation or math.min(9007199254740000, entry.generation + 1)
    local text, err = Json.encode({format="knoxatlas-store", formatVersion=FORMAT_VERSION, kind=kind,
        scope=self.scopeText, generation=math.max(1, generation), deleted=true}, publicLimits.envelope)
    if not text then return nil, err end
    for _, slot in ipairs({"a", "b"}) do
        local path = self:_path(kind, slot)
        local ok, writeError = callWrite(self.io, path, text)
        if not ok then return nil, writeError end
        entry.slots[slot] = {bytes=#text, paths={path}}
        if yield then yield() end
    end
    local oldBytes = entry.bytes
    entry.bytes, entry.order, entry.generation = #text * 2, 0, math.max(1, generation)
    self.readOnly[kind] = nil
    return oldBytes - entry.bytes
end

function Store:_enforcePublic(report, yield, incoming)
    if #report.errors > 0 then return nil, "public cache usage could not be measured" end
    if incoming and incoming.bytes > self.publicBudgetBytes then return nil, "public cache value exceeds the configured budget" end
    local evicted = {}
    local function projected()
        if not incoming then return report.bytes end
        return report.bytes - report.kinds[incoming.kind].slots[incoming.slot].bytes + incoming.bytes
    end
    local candidates = {}
    for _, kind in ipairs(publicOrder) do
        if (not incoming or kind ~= incoming.kind) and report.kinds[kind].bytes > 0 then candidates[#candidates + 1] = report.kinds[kind] end
    end
    table.sort(candidates, function(a, b) return a.order == b.order and a.kind < b.kind or a.order < b.order end)
    for _, entry in ipairs(candidates) do
        if projected() <= self.publicBudgetBytes then break end
        local freed, err = self:_clearPublic(entry.kind, entry, yield)
        if not freed then return nil, err end
        report.bytes = report.bytes - freed
        evicted[#evicted + 1] = entry.kind
    end
    if incoming and projected() > self.publicBudgetBytes then
        local entry = report.kinds[incoming.kind]
        local freed, err = self:_clearPublic(incoming.kind, entry, yield, incoming.generation)
        if not freed then return nil, err end
        report.bytes = report.bytes - freed
        evicted[#evicted + 1] = incoming.kind
    end
    report.evicted, report.withinBudget = evicted, projected() <= self.publicBudgetBytes
    report.state, report.measured = report.withinBudget and "within_budget" or "over_budget", true
    self.publicResources = report
    if not report.withinBudget then return nil, "public cache value and recovery manifests exceed the configured budget" end
    return report
end

function Store:enforcePublicJob()
    self.serial = self.serial + 1
    local store, owner, serial = self, {}, self.serial
    local cancelled, done, result, failure = false, false, nil, nil
    local thread = JobBoundary.create(function()
        local function yield() coroutine.yield() end
        while store.publicOwner and store.publicOwner ~= owner do yield() end
        store.publicOwner = owner
        local report, err = store:_enforcePublic(store:_publicInventory(yield), yield)
        if not report then JobBoundary.fail(err, 0) end
        return store:resources()
    end)
    local function release()
        if store.publicOwner == owner then store.publicOwner = nil end
        if store.publicResources.state == "evicting" then store.publicResources.state, store.publicResources.measured = "unmeasured", false end
    end
    return {key="public-cache-budget", priority=2, signature=store.scopeKey .. ":budget:" .. serial,
        cancel=function() cancelled=true; release() end,
        step=function(maxOps, budget)
            if cancelled then return {done=true, error="cancelled"} end
            for op = 1, math.max(1, math.min(100000, math.floor(tonumber(maxOps) or 16))) do
                if done then break end
                if op > 1 and budget and budget.clock() >= budget.deadline then break end
                local ok, value = JobBoundary.resume(thread)
                if not ok then done, failure = true, tostring(value); release()
                elseif coroutine.status(thread) == "dead" then done, result = true, value; release() end
            end
            return {done=done, progress=done and 1 or 0, result=result, error=failure}
        end}
end

local function decode(text, limits, yield)
    if not yield then return Json.decode(text, limits) end
    local job = Json.decodeJob(text, limits)
    local budget
    while true do
        local status = job.step(1, budget)
        if status.done then return status.result, status.error end
        budget = yield()
    end
end

local function decodeNativeRoads(chunks,maximum,yield)
    local job=NativeRoadCodec.decodeJob(chunks,maximum)
    local budget
    while true do
        local state=job.step(1,budget)
        if state.done then return state.result,state.error end
        if yield then budget=yield() end
    end
end

function Store:_readSlot(kind, slot, yield)
    local limits = limitsFor(kind)
    local dataLimits, envelopeLimits = limits.data, limits.envelope
    local text, err, missing = callRead(self.io, self:_path(kind, slot), envelopeLimits.maxBytes)
    if not text then return nil, {slot = slot, missing = missing, error = err} end
    if #text == 0 then return nil, {slot = slot, missing = false, error = "empty storage manifest"} end
    local envelope, parseError = decode(text, envelopeLimits, yield)
    if not envelope or type(envelope) ~= "table" or envelope == Json.null then
        return nil, {slot = slot, error = parseError or "invalid storage envelope", raw = text}
    end
    local version = envelope.formatVersion or envelope.version
    if integer(version) and version > FORMAT_VERSION then
        return nil, {slot = slot, readOnly = true, future = true, raw = text, envelope = envelope,
            generation = integer(envelope.generation) and envelope.generation or 0, error = "unsupported future storage version"}
    end
    if envelope.format ~= "knoxatlas-store" or (version ~= 1 and version ~= 0)
        or envelope.kind ~= kind or envelope.scope ~= self.scopeText
        or not integer(envelope.generation) or envelope.generation < 1 or envelope.generation > 9007199254740000 then
        return nil, {slot = slot, error = "storage envelope identity or version mismatch", raw = text}
    end
    if envelope.deleted == true then
        return {slot = slot, generation = envelope.generation, deleted = true, envelope = envelope}, {slot = slot, valid = true}
    end
    local nativeRoads=kind=="public_graph" and envelope.encoding==NativeRoadCodec.encoding
    if envelope.encoding~=nil and not nativeRoads then
        return nil,{slot=slot,readOnly=true,future=true,envelope=envelope,generation=envelope.generation,error="unsupported public cache encoding"}
    end
    local payload
    if version == 0 then
        payload, err = Json.encode(envelope.data, dataLimits)
        if not payload then return nil, {slot = slot, error = err} end
    else
        if not integer(envelope.bytes) or envelope.bytes < 1 or envelope.bytes > limits.maxBytes
            or type(envelope.checksum) ~= "string" or type(envelope.segments) ~= "table"
            or #envelope.segments < 1 or #envelope.segments > limits.maxSegments then
            return nil, {slot = slot, error = "invalid storage segment manifest"}
        end
        local chunks, total = {}, 0
        for i, segment in ipairs(envelope.segments) do
            if type(segment) ~= "table" or segment.path ~= self:_path(kind, slot, i)
                or not integer(segment.bytes) or segment.bytes < 1 or segment.bytes > SEGMENT_BYTES
                or type(segment.checksum) ~= "string" then
                return nil, {slot = slot, error = "invalid storage segment descriptor"}
            end
            local chunk, readError = callRead(self.io, segment.path, SEGMENT_BYTES)
            if not chunk or #chunk ~= segment.bytes or (nativeRoads and NativeRoadCodec.blockChecksum(chunk,yield) or Json.checksum(chunk, yield)) ~= segment.checksum then
                return nil, {slot = slot, error = readError or "storage segment checksum mismatch"}
            end
            chunks[#chunks + 1], total = chunk, total + #chunk
            if total > limits.maxBytes then return nil, {slot = slot, error = "storage partition byte limit exceeded"} end
            if yield then yield() end
        end
        if total ~= envelope.bytes then return nil, {slot = slot, error = "storage partition length mismatch"} end
        if nativeRoads then
            if NativeRoadCodec.checksum(chunks,yield)~=envelope.checksum then return nil,{slot=slot,error="native road cache checksum mismatch"} end
            local decoded,decodeError=decodeNativeRoads(chunks,limits.maxBytes,yield)
            if not decoded then return nil,{slot=slot,error=decodeError} end
            local future=decoded.readOnly or stagedValidation(decoded.value,dataLimits,yield,kind)
            return {slot=slot,generation=envelope.generation,value=decoded.value,readOnly=future,envelope=envelope}, {slot=slot,valid=true,readOnly=future}
        end
        payload = table.concat(chunks)
    end
    if Json.checksum(payload, yield) ~= envelope.checksum then return nil, {slot = slot, error = "storage payload checksum mismatch"} end
    local value, decodeError = decode(payload, dataLimits, yield)
    if value == nil then return nil, {slot = slot, error = decodeError} end
    local future
    if yield then
        local validator = JobBoundary.create(function()
            return stagedValidation(value, dataLimits, function() coroutine.yield() end, kind)
        end)
        while true do
            local ok, checked = JobBoundary.resume(validator)
            if not ok then return nil, {slot = slot, error = tostring(checked)} end
            if coroutine.status(validator) == "dead" then future = checked; break end
            yield()
        end
    else
        local ok, checked = pcall(stagedValidation, value, dataLimits, nil, kind)
        if not ok then return nil, {slot = slot, error = tostring(checked)} end
        future = checked
    end
    return {slot = slot, generation = envelope.generation, value = value, readOnly = future, raw = future and payload or nil,
        migrated = version == 0, envelope = envelope}, {slot = slot, valid = true, readOnly = future}
end

function Store:_scan(kind, yield)
    local a, aStatus = self:_readSlot(kind, "a", yield)
    local b, bStatus = self:_readSlot(kind, "b", yield)
    local best = a
    if b and (not best or b.generation > best.generation) then best = b end
    local future = aStatus.future and aStatus or bStatus.future and bStatus
    if a and a.readOnly then future = {readOnly = true, future = true, generation = a.generation, value = a.value, raw = a.raw} end
    if b and b.readOnly and (not future or b.generation > future.generation) then
        future = {readOnly = true, future = true, generation = b.generation, value = b.value, raw = b.raw}
    end
    return best, {a = aStatus, b = bStatus, future = future, first = a, second = b}
end

function Store:load(kind)
    if not kindValid(kind) then return nil, {state = "error", error = "invalid storage kind"} end
    local best, scan = self:_scan(kind)
    self.readOnly[kind] = scan.future ~= nil
    if scan.future and (not best or scan.future.generation >= best.generation) then
        local value = scan.future.value or scan.future.envelope or (best and best.value)
        return value, {state = "future", readOnly = true, error = "unsupported future schema; export is available", raw = scan.future.raw}
    end
    if not best then
        local missing = scan.a.missing and scan.b.missing
        return nil, {state = missing and "missing" or "corrupt", readOnly = scan.future ~= nil,
            error = not missing and "no valid storage generation" or nil, generations = {scan.a, scan.b}}
    end
    self.loaded[kind] = best.generation
    local recovered = (scan.a.error ~= nil and not scan.a.missing) or (scan.b.error ~= nil and not scan.b.missing)
    return best.value, {state = best.deleted and "purged" or recovered and "recovered" or best.migrated and "migrated" or "loaded",
        generation = best.generation, readOnly = self.readOnly[kind], raw = scan.future and scan.future.raw, recovered = recovered,
        migrated = best.migrated, generations = {scan.a, scan.b}}
end

function Store:loadPublicGraphJob()
    local store=self
    return Scheduler.job("load:public_graph",4,self.scopeKey,function(pulse,budget)
        local kind="public_graph"
        local best,scan=store:_scan(kind,function()pulse();return budget()end)
        store.readOnly[kind]=scan.future~=nil
        if scan.future and (not best or scan.future.generation>=best.generation) then
            return {value=scan.future.value,status={state="future",readOnly=true}}
        end
        if not best then
            local missing=scan.a.missing and scan.b.missing
            return {status={state=missing and "missing" or "corrupt",readOnly=store.readOnly[kind],error=not missing and "no valid storage generation" or nil}}
        end
        store.loaded[kind]=best.generation
        return {value=best.value,status={state=best.deleted and "purged" or "loaded",generation=best.generation,readOnly=store.readOnly[kind]}}
    end)
end

function Store:saveJob(kind, value)
    self.serial = self.serial + 1
    local serial, store = self.serial, self
    local cancelled, done, result, failure, progress = false, false, nil, nil, 0
    local owner, workBudget = {}, nil
    local thread = JobBoundary.create(function()
        if not kindValid(kind) then JobBoundary.fail("invalid storage kind", 0) end
        local limits = limitsFor(kind)
        local dataLimits, envelopeLimits = limits.data, limits.envelope
        if not publicKinds[kind] and store.privatePurgeOwner then JobBoundary.fail("private deletion is in progress", 0) end
        if store.active[kind] then JobBoundary.fail("another save owns this storage partition", 0) end
        store.active[kind] = owner
        local function yield(p) progress = p or progress; coroutine.yield(); return workBudget end
        if publicKinds[kind] then
            while store.publicOwner and store.publicOwner ~= owner do yield() end
            store.publicOwner = owner
        end
        local future = stagedValidation(value, dataLimits, yield, kind)
        if future or store.readOnly[kind] then JobBoundary.fail("future schema is read-only; export before changing it", 0) end
        local nativeRoads=kind=="public_graph" and NativeRoadCodec.isPayload(value)
        local encoder = nativeRoads and NativeRoadCodec.encodeJob(value,limits.maxBytes) or Json.encodeJob(value, dataLimits)
        local text,chunks
        while true do
            local status = encoder.step(1, workBudget)
            if status.error then JobBoundary.fail(status.error, 0) end
            if status.done then if nativeRoads then chunks=status.result else text=status.result end; break end
            yield(0.1)
        end
        local best, scan = store:_scan(kind, yield)
        if scan.future then store.readOnly[kind] = true; JobBoundary.fail("future storage generation is read-only", 0) end
        if not best and (not scan.a.missing or not scan.b.missing) then JobBoundary.fail("corrupt generations require recovery before overwrite", 0) end
        if scan.a.error and not scan.a.missing and not best then JobBoundary.fail(scan.a.error, 0) end
        if scan.b.error and not scan.b.missing and not best then JobBoundary.fail(scan.b.error, 0) end
        local generation = (best and best.generation or 0) + 1
        local slot = best and (best.slot == "a" and "b" or "a") or "a"
        if generation > 9007199254740000 then JobBoundary.fail("storage generation limit exceeded", 0) end
        local bytes=0
        if nativeRoads then for _,chunk in ipairs(chunks) do bytes=bytes+#chunk end else bytes=#text end
        local envelope = {format = "knoxatlas-store", formatVersion = FORMAT_VERSION, kind = kind,
            scope = store.scopeText, generation = generation, bytes = bytes,
            checksum = nativeRoads and NativeRoadCodec.checksum(chunks,yield) or Json.checksum(text, yield), segments = Json.array(),
            encoding=nativeRoads and NativeRoadCodec.encoding or nil}
        local segmentCount = nativeRoads and #chunks or math.ceil(#text / SEGMENT_BYTES)
        local inventory, cleanupLimit
        if publicKinds[kind] then
            inventory = store:_publicInventory(yield)
            envelope.cacheOrder = math.min(9007199254740000, inventory.maximumOrder + 1)
        else
            local marks = store.privateWatermarks[kind] or {}
            store.privateWatermarks[kind] = marks
            cleanupLimit = marks[slot] or privateLimits.maxSegments
            marks[slot] = math.max(cleanupLimit, segmentCount)
        end
        for index = 1, segmentCount do
            local chunk = nativeRoads and chunks[index] or text:sub((index - 1) * SEGMENT_BYTES + 1, index * SEGMENT_BYTES)
            envelope.segments[index] = {path=store:_path(kind, slot, index), bytes=#chunk, checksum=nativeRoads and NativeRoadCodec.blockChecksum(chunk,yield) or Json.checksum(chunk, yield)}
            yield(0.15 + 0.15 * index / segmentCount)
        end
        local encoded, encodeError = Json.encode(envelope, envelopeLimits)
        if not encoded then JobBoundary.fail(encodeError, 0) end
        if inventory then
            local enforced, budgetError = store:_enforcePublic(inventory, yield, {kind=kind, slot=slot, bytes=bytes + #encoded, generation=generation - 1})
            if not enforced then JobBoundary.fail(budgetError, 0) end
            local target = inventory.kinds[kind].slots[slot]
            for _, path in ipairs(target.paths) do
                local ok, err = store:_removeOwned(path)
                if not ok then JobBoundary.fail(err, 0) end
                yield()
            end
            inventory.bytes = inventory.bytes - target.bytes + bytes + #encoded
            inventory.kinds[kind].bytes = inventory.kinds[kind].bytes - target.bytes + bytes + #encoded
            local paths = {store:_path(kind, slot)}
            for index = 1, segmentCount do paths[#paths + 1] = store:_path(kind, slot, index) end
            inventory.kinds[kind].slots[slot] = {bytes=bytes + #encoded, paths=paths}
            inventory.kinds[kind].order = envelope.cacheOrder
            inventory.measured, inventory.state = false, "writing"
        end
        for index = 1, segmentCount do
            local chunk = nativeRoads and chunks[index] or text:sub((index - 1) * SEGMENT_BYTES + 1, index * SEGMENT_BYTES)
            local path = store:_path(kind, slot, index)
            local ok, writeError = callWrite(store.io, path, chunk)
            if not ok then JobBoundary.fail(writeError, 0) end
            local verified, readError = callRead(store.io, path, SEGMENT_BYTES)
            if verified ~= chunk then JobBoundary.fail(readError or "storage write verification failed", 0) end
            yield(0.3 + 0.5 * index / segmentCount)
        end
        local path = store:_path(kind, slot)
        local ok, writeError = callWrite(store.io, path, encoded)
        if not ok then JobBoundary.fail(writeError, 0) end
        local verified, readError = callRead(store.io, path, envelopeLimits.maxBytes)
        if verified ~= encoded then JobBoundary.fail(readError or "storage envelope verification failed", 0) end
        store.loaded[kind] = generation
        local state = "saved"
        local cleanup
        if not inventory then
            cleanup = {state="complete", reclaimedSegments=0, errors={}, failedPaths=0,
                physicalRemoval=type(store.io.remove) == "function" and "removed" or "truncated"}
            for index = segmentCount + 1, cleanupLimit do
                local surplus = store:_path(kind, slot, index)
                local old, _, missing = callRead(store.io, surplus, SEGMENT_BYTES)
                local cleaned, cleanupError = true, nil
                if (old and #old > 0) or (not old and not missing) then
                    cleaned, cleanupError = store:_removeOwned(surplus)
                    if cleaned then
                        local remainder, verifyError, removed = callRead(store.io, surplus, SEGMENT_BYTES)
                        if remainder ~= "" and not removed then
                            cleaned, cleanupError = nil, verifyError or "private segment cleanup verification failed"
                        end
                    end
                    if cleaned then cleanup.reclaimedSegments = cleanup.reclaimedSegments + 1 end
                end
                if not cleaned then
                    cleanup.state, cleanup.failedPaths = "partial", cleanup.failedPaths + 1
                    if #cleanup.errors < 8 then cleanup.errors[#cleanup.errors + 1] = tostring(cleanupError) end
                end
                yield()
            end
            if cleanup.state == "complete" then store.privateWatermarks[kind][slot] = segmentCount end
        end
        if inventory then
            if inventory.bytes > store.publicBudgetBytes then
                local enforced, budgetError = store:_enforcePublic(inventory, yield)
                if not enforced then JobBoundary.fail(budgetError, 0) end
                if inventory.kinds[kind].order ~= envelope.cacheOrder then state = "evicted" end
            end
            inventory.measured, inventory.withinBudget, inventory.state = true, inventory.bytes <= store.publicBudgetBytes, "within_budget"
        end
        return {kind = kind, state = state, generation = generation, slot = slot,
            bytes = bytes, segments = segmentCount, checksum = envelope.checksum, cleanup=cleanup}
    end)
    local function release()
        if store.active[kind] == owner then store.active[kind] = nil end
        if store.publicOwner == owner then store.publicOwner = nil end
        if store.publicResources.state == "writing" or store.publicResources.state == "evicting" then store.publicResources.state, store.publicResources.measured = "unmeasured", false end
    end
    return {key = "save:" .. tostring(kind), priority = 2, signature = store.scopeKey .. ":" .. tostring(kind) .. ":" .. serial,
        cancel = function() cancelled = true; release() end,
        step = function(maxOps, budget)
            if cancelled then return {done = true, progress = progress, error = "cancelled"} end
            workBudget = budget
            if not done then
                local ops = math.max(1, math.min(100000, math.floor(tonumber(maxOps) or 16)))
                for op = 1, ops do
                    if op > 1 and budget and budget.clock() >= budget.deadline then break end
                    local ok, returned = JobBoundary.resume(thread)
                    if not ok then done, failure = true, tostring(returned); release(); break end
                    if coroutine.status(thread) == "dead" then done, result, progress = true, returned, 1; release(); break end
                end
            end
            return {done = done, progress = progress, result = result, error = failure}
        end}
end

function Store:import(text, kind)
    if not kindValid(kind) then return nil, "invalid storage kind" end
    local dataLimits = limitsFor(kind).data
    local value, err = Json.decode(text, dataLimits)
    if value == nil then return nil, err end
    local ok, future = pcall(stagedValidation, value, dataLimits, nil, kind)
    if not ok then return nil, tostring(future) end
    return value, nil, {readOnly = future, state = future and "future" or "staged", kind = kind}
end

function Store:importJob(text, kind)
    local cancelled,done,result,failure=false,false,nil,nil
    local workBudget
    local thread=JobBoundary.create(function()
        if not kindValid(kind) then JobBoundary.fail("invalid storage kind") end
        local dataLimits=limitsFor(kind).data
        local function yield() coroutine.yield(); return workBudget end
        local value,err=decode(text,dataLimits,yield)
        if value==nil then JobBoundary.fail(err) end
        local future=stagedValidation(value,dataLimits,yield,kind)
        return {value=value,status={readOnly=future,state=future and "future" or "staged",kind=kind}}
    end)
    return {key="import-data",priority=2,signature=tostring(kind),
        cancel=function() cancelled=true end,
        step=function(maxOps,budget)
            if cancelled then return {done=true,error="cancelled"} end
            workBudget=budget
            for op=1,math.max(1,math.min(100000,math.floor(tonumber(maxOps) or 16))) do
                if done or op>1 and budget and budget.clock()>=budget.deadline then break end
                local ok,value=JobBoundary.resume(thread)
                if not ok then done,failure=true,tostring(value)
                elseif coroutine.status(thread)=="dead" then done,result=true,value end
            end
            return {done=done,progress=done and 1 or 0,result=result,error=failure}
        end}
end

local function redact(value, policy, key, seen)
    if value == Json.null or type(value) ~= "table" then return value end
    if not Json.isDataTable(value) then JobBoundary.fail("export data must contain data only", 0) end
    if seen[value] then JobBoundary.fail("cyclic export data", 0) end
    seen[value] = true
    local out = Json.isArray(value) and Json.array() or {}
    for field, item in pairs(value) do
        local remove = type(field) == "string" and policy.fields and policy.fields[field]
        if policy.profile and (field == "scope" or field == "scopeId" or field == "profile" or field == "privacy.profile"
            or field == "world" or field == "character" or field == "serverAddress"
            or field == "lineageId" and value.sourceId == "knoxatlas:private") then remove = true end
        if policy.names and (field == "name" or field == "label" or field == "notes" or field == "note") then remove = true end
        if policy.coordinates and (field == "point" or field == "target" or field == "approach" or field == "geometry" or field == "entry" or field == "exit"
            or field == "x" or field == "y" or field == "z" or field == "mapId") then remove = true end
        if not remove then out[field] = redact(item, policy, field, seen) end
    end
    seen[value] = nil
    return out
end

function Store:export(value, redaction)
    if redaction ~= nil and type(redaction) ~= "table" then return nil, "export redaction must be a policy table" end
    local ok, copy = pcall(redact, value, redaction or {}, nil, {})
    if not ok then return nil, tostring(copy) end
    return Json.encode(copy, privateLimits.data)
end

local function purge(store,kinds,yield,owner)
    local self=store
    local errors, purged = {}, {}
    for kind in pairs(kinds) do
        local limits = limitsFor(kind)
        local envelopeLimits = limits.envelope
        if self.active[kind] or not publicKinds[kind] and self.privatePurgeOwner and self.privatePurgeOwner ~= owner then
            errors[#errors + 1] = {kind = kind, error = "save or deletion is in progress"}
        else
            local envelopes, generation, kindError = {}, 0, nil
            for _, slot in ipairs({"a", "b"}) do
                local envelopeText, readError, missing = callRead(self.io, self:_path(kind, slot), envelopeLimits.maxBytes)
                local envelope = envelopeText and Json.decode(envelopeText, envelopeLimits)
                envelopes[slot] = envelope
                if envelope and integer(envelope.generation) then generation = math.max(generation, envelope.generation) end
                if (envelopeText and #envelopeText > 0 and not envelope) or (not envelopeText and not missing) then
                    kindError = readError or "corrupt storage manifest"
                end
                if yield then yield() end
            end
            generation = math.min(9007199254740000, generation + 1)
            for _, slot in ipairs({"a", "b"}) do
                local envelope = envelopes[slot]
                local count = not publicKinds[kind] and limits.maxSegments
                    or type(envelope) == "table" and type(envelope.segments) == "table" and math.min(limits.maxSegments, #envelope.segments)
                if count then
                    for i = 1, count do
                        local path = self:_path(kind, slot, i)
                        local missing = false
                        if not publicKinds[kind] then
                            local _, _, absent = callRead(self.io, path, SEGMENT_BYTES)
                            missing = absent
                        end
                        if not missing then
                            local ok, err
                            if type(self.io.remove) == "function" then
                                local called, removed, removeError = pcall(self.io.remove, path)
                                ok, err = called and removed, called and removeError or removed
                            else ok, err = callWrite(self.io, path, "") end
                            if not ok then kindError = tostring(err or "cache removal failed") end
                        end
                        if yield then yield() end
                    end
                end
            end
            if not kindError then
                local tombstone = Json.encode({format = "knoxatlas-store", formatVersion = FORMAT_VERSION,
                    kind = kind, scope = self.scopeText, generation = generation, deleted = true}, envelopeLimits)
                for _, slot in ipairs({"a", "b"}) do
                    local ok, err = callWrite(self.io, self:_path(kind, slot), tombstone)
                    if not ok then kindError = err; break end
                    if yield then yield() end
                end
            end
            if kindError then errors[#errors + 1] = {kind = kind, error = kindError}
            else purged[#purged + 1] = kind; self.readOnly[kind] = nil end
        end
    end
    return {state = #errors > 0 and "partial" or "purged", kinds = purged, errors = errors,
        physicalRemoval = type(self.io.remove) == "function" and "deleted" or "truncated"}
end

function Store:purgePublic()
    local result = purge(self,publicKinds)
    self.publicResources.state, self.publicResources.measured = "unmeasured", false
    return result
end

function Store:purgePrivate()
    return purge(self,privateKinds)
end

function Store:purgePrivateJob()
    self.serial = self.serial + 1
    local store, owner, serial = self, {}, self.serial
    local cancelled, done, result, failure, progress = false, false, nil, nil, 0
    local checkpoints = #privateOrder * 2 * (privateLimits.maxSegments + 2)
    local thread = JobBoundary.create(function()
        if store.privatePurgeOwner then JobBoundary.fail("private deletion is in progress", 0) end
        store.privatePurgeOwner = owner
        return purge(store,privateKinds,function()
            progress = math.min(0.99, progress + 1 / checkpoints)
            coroutine.yield()
        end,owner)
    end)
    local function release()
        if store.privatePurgeOwner == owner then store.privatePurgeOwner = nil end
    end
    return {key="private-purge", priority=1, signature=store.scopeKey .. ":private-purge:" .. serial,
        cancel=function() cancelled=true; release() end,
        step=function(maxOps,budget)
            if cancelled then return {done=true,progress=progress,error="cancelled"} end
            for op = 1, math.max(1,math.min(100000,math.floor(tonumber(maxOps) or 16))) do
                if done then break end
                if op > 1 and budget and budget.clock() >= budget.deadline then break end
                local ok, value = JobBoundary.resume(thread)
                if not ok then done,failure=true,tostring(value); release()
                elseif coroutine.status(thread) == "dead" then done,result,progress=true,value,1; release() end
            end
            return {done=done,progress=progress,result=result,error=failure}
        end}
end

local function limitSummary(limits)
    return {maxBytes = limits.maxBytes, maxSegments = limits.maxSegments, segmentBytes = SEGMENT_BYTES,
        maxNodes = limits.data.maxNodes, maxContainer = limits.data.maxContainer,
        maxString = limits.data.maxString, manifestMaxBytes = limits.envelope.maxBytes,
        manifestMaxNodes = limits.envelope.maxNodes}
end

Storage.limits = {maxBytes = publicLimits.maxBytes, segmentBytes = SEGMENT_BYTES,
    maxSegments = publicLimits.maxSegments, public = limitSummary(publicLimits), private = limitSummary(privateLimits)}
return Storage
