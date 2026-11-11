local Json = require "KnoxAtlas/Json"
local Catalog = require "KnoxAtlas/Catalog"
local Storage = require "KnoxAtlas/Storage"

local function finish(job)
    for _ = 1, 5000 do
        local status = job.step(128)
        if status.done then return status.result, status.error end
    end
    error("JSON marker check exceeded its operation bound")
end

local function releaseOrdinaryTables()
    for i = 1, 512 do probeWatch({value = i}) end
end
releaseOrdinaryTables()
local ordinaryLive = probeLive()
assert(ordinaryLive <= 1, "the native GC control must release ordinary unreachable tables")

local heldArray, heldObject = Json.array(), Json.object()
local heldRecord = assert(Json.decode('{"emptyArray":[],"emptyObject":{},"nothing":null}'))
probeWatch(heldArray)
probeWatch(heldObject)
probeWatch(heldRecord)
local function releaseDecodedRecords()
    for i = 1, 512 do
        local record = assert(Json.decode('{"id":1,"rows":[],"options":{}}'))
        probeWatch(record)
        probeWatch(record.rows)
        probeWatch(record.options)
    end
end
releaseDecodedRecords()
local live = probeLive()
assert(live >= 3, "the native GC check must preserve the three still-held records")
-- Kahlua can leave the last returned record and its two children in a VM stack register.
assert(live <= ordinaryLive + 6, "released JSON records must not remain in a module-owned registry")
assert(Json.encode(heldArray) == "[]" and Json.isArray(heldArray), "held empty arrays must keep their type after later decodes and GC")
assert(Json.encode(heldObject) == "{}" and not Json.isArray(heldObject), "held empty objects must keep their type after later decodes and GC")
assert(Json.encode(heldRecord) == '{"emptyArray":[],"emptyObject":{},"nothing":null}', "held nested JSON types must survive later decodes and GC")
assert(Json.array(heldObject) == heldObject and Json.encode(heldObject) == "[]", "an owned object can be retagged as an array")
assert(Json.object(heldObject) == heldObject and Json.encode(heldObject) == "{}", "an owned array can be retagged as an object")
assert(Json.isDataTable({}) and Json.isDataTable(heldArray) and Json.isDataTable(heldObject), "plain and owned inert tables must be recognized")
assert(not Json.isDataTable(Json.null) and not Json.isDataTable("table"), "null and scalar values must not be treated as data tables")
print("PASS native JSON retention ordinary=" .. ordinaryLive .. " releasedWatched=1536 held=3 live=" .. live)

local partition = assert(Json.decode('[{"sourceId":"probe","signature":"markers-v1","manifest":{"evidence":"definition","applicability":"matched"},"records":[{"id":"probe:marker","kind":"item","name":"Marker","properties":{"emptyArray":[],"emptyObject":{}}}]}]'))
local catalog, catalogFailure = finish(Catalog.buildJob(partition))
assert(catalog and not catalogFailure and Catalog.count(catalog) == 1, "catalog must accept decoded source arrays and records")
local properties = Catalog.resolve(catalog,"probe:marker").properties
assert(Json.isArray(properties.emptyArray) and Json.encode(properties.emptyObject) == "{}", "catalog copies must preserve empty JSON containers")

local files = {}
local store = assert(Storage.new({
    read = function(path) return files[path], files[path] == nil and "missing" or nil end,
    write = function(path, text) files[path] = text; return true end,
}, {id = "native-json-markers"}))
for generation = 1, 3 do
    local saved, failure = finish(store:saveJob("preferences", heldRecord))
    assert(saved and not failure and saved.generation == generation, "decoded records must survive repeated save scans")
    local loaded, state = store:load("preferences")
    assert(state.state == "loaded" and state.generation == generation, "native storage must load each published generation")
    assert(Json.encode(loaded) == '{"emptyArray":[],"emptyObject":{},"nothing":null}', "storage reload must preserve empty containers and null")
end
assert(store:export(heldRecord) == '{"emptyArray":[],"emptyObject":{},"nothing":null}', "native export must preserve inert marker values")

local calls = 0
local function forbidden() calls = calls + 1; error("a data marker callback must not execute") end
local marker = getmetatable(heldArray)
local foreign = setmetatable({}, {__index = forbidden, __pairs = forbidden})
local spoofed = setmetatable({}, {__metatable = marker, __index = forbidden, __pairs = forbidden})
for _, value in ipairs({setmetatable({}, {}), foreign, spoofed}) do
    assert(not Json.isDataTable(value), "foreign and protected spoofed metatables must be rejected")
    local encoded, failure = Json.encode(value)
    assert(not encoded and failure, "JSON encoding must reject foreign metatables")
    local saved, saveFailure = finish(store:saveJob("preferences", value))
    assert(not saved and saveFailure, "storage validation must reject foreign metatables")
    local exported, exportFailure = store:export(value)
    assert(not exported and exportFailure, "export must reject foreign metatables")
    local badCatalog, badCatalogFailure = finish(Catalog.buildJob({{
        sourceId = "rejected", signature = "rejected", records = {{id = "probe:rejected", kind = "item", properties = value}},
    }}))
    assert(not badCatalog and badCatalogFailure, "catalog data copying must reject foreign metatables")
end
local retagged = pcall(Json.array, foreign)
assert(not retagged, "array tagging must not erase a foreign metatable")
assert(getmetatable(foreign).__index == forbidden, "rejected tagging must preserve its input")

marker.__index, marker.__pairs = forbidden, forbidden
assert(not Json.isDataTable(heldArray) and not Json.isArray(heldArray), "modified owned markers must be rejected")
assert(not Json.encode(heldArray), "encoding must reject modified owned markers")
assert(not pcall(Json.array, {}), "constructors must not attach modified markers to fresh data")
local rejected, rejection = finish(store:saveJob("preferences", {rows = heldArray}))
assert(not rejected and rejection, "storage must reject modified owned markers")
marker.__index, marker.__pairs = nil, nil
setmetatable(marker, {__pairs = forbidden, __index = forbidden})
assert(not Json.isDataTable(heldArray), "an owned marker with its own metatable must be rejected")
setmetatable(marker, nil)
assert(calls == 0, "validation must not invoke foreign or modified marker callbacks")
assert(Json.encode(heldArray) == "[]", "restored inert markers must remain usable")
local healthy, healthyFailure = finish(store:saveJob("preferences", heldRecord))
assert(healthy and not healthyFailure and healthy.generation == 4, "rejected data must leave later native saves usable")
return "PASS native JSON retention and inert marker contract"
