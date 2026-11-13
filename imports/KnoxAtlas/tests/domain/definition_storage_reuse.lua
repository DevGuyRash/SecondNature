local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Catalog = require "KnoxAtlas/Catalog"
local Json = require "KnoxAtlas/Json"
local Tables = require "KnoxAtlas/Tables"

local function record()
    return {
        id = "item:fixture",
        kind = "item",
        name = "Fixture axe",
        aliases = {"chopper"},
        properties = {
            weight = 2,
            enabled = false,
            zero = 0,
            labels = {[1] = "numeric", ["1"] = "text"},
            values = Json.array({false, "", Json.null}),
            empty = Json.array(),
            nested = {label = "Original"}
        },
        claims = {{id = "fixture-definition", evidence = "definition", applicability = "matched"}}
    }
end

local function build(raw, prior, sourceId, lineage, signature)
    local builder = Catalog.recordBuilder(sourceId or "local_game", lineage or "fixture-lineage")
    assert(builder.add(raw) == 1 and builder.count() == 1)
    local source = builder.finish(signature or "fixture-signature", prior)
    assert(builder.count() == 1 and source.count == 1)
    assert(source.idAt(1) == "item:fixture" and source.indexOf("item:fixture") == 1)
    assert(source.has("item:fixture") and not source.has("missing"))
    assert(source.resolve("missing") == nil and source.resolveAt(2) == nil)
    return source
end

local function original(value)
    assert(value.name == "Fixture axe" and value.aliases[1] == "chopper")
    assert(value.properties.weight == 2 and value.properties.enabled == false)
    assert(value.properties.labels[1] == "numeric" and value.properties.labels["1"] == "text")
    assert(value.properties.nested.label == "Original")
    assert(Json.isArray(value.properties.values) and value.properties.values[1] == false)
    assert(value.properties.values[2] == "" and value.properties.values[3] == Json.null)
    assert(Json.isArray(value.properties.empty) and not Tables.any(value.properties.empty))
    assert(1 / value.properties.zero == math.huge)
    assert(value.claims[1].id == "fixture-definition" and value.claims[1].evidence == "definition")
end

local input = record()
local prior = build(input)
local held = prior.resolve("item:fixture")
original(held)
held.name = "Held old name"
held.properties.nested.label = "Held old label"
input.properties.weight = 999

local replacement = build(record(), prior)
assert(replacement ~= prior, "reuse must return a fresh source wrapper")
assert(replacement.storage == prior.storage, "identical complete definitions must share storage")
local fresh = replacement.resolve("item:fixture")
original(fresh)
assert(fresh ~= held and fresh.properties ~= held.properties, "reuse must start with a fresh reader cache")
assert(replacement.resolveAt(1) == fresh, "the new source must retain its own reader cache")
fresh.properties.nested.label = "New reader label"
assert(held.name == "Held old name" and held.properties.nested.label == "Held old label")
assert(prior.resolveAt(1) == held, "replacement must preserve the held old reader cache")
local third = build(record(), replacement)
assert(third.storage == prior.storage and third ~= replacement)
original(third.resolveAt(1))
print("PASS identical payload shares storage through fresh wrappers and isolated reader caches")

local changes = {
    {apply = function(raw) raw.properties.weight = 3 end,
        check = function(value) assert(value.properties.weight == 3) end},
    {apply = function(raw) raw.properties.labels[1] = nil end,
        check = function(value) assert(value.properties.labels[1] == nil and value.properties.labels["1"] == "text") end},
    {apply = function(raw) raw.properties.empty = Json.object() end,
        check = function(value) assert(not Json.isArray(value.properties.empty) and not Tables.any(value.properties.empty)) end},
    {apply = function(raw) raw.properties.zero = -0.0 end,
        check = function(value) assert(1 / value.properties.zero == -math.huge) end}
}
for _, change in ipairs(changes) do
    local raw = record()
    change.apply(raw)
    local changed = build(raw, prior)
    assert(changed.storage ~= prior.storage, "a matching signature must not hide a changed payload")
    change.check(changed.resolveAt(1))
    assert(held.properties.weight == 2 and held.properties.nested.label == "Held old label")
    original(third.resolveAt(1))
end
print("PASS same-signature value, typed-key, JSON marker, and signed-zero changes retain exact values")

for _, boundary in ipairs({
    {sourceId = "another-source"},
    {lineage = "another-lineage"},
    {signature = "another-signature"}
}) do
    local separate = build(record(), prior, boundary.sourceId, boundary.lineage, boundary.signature)
    assert(separate.storage ~= prior.storage, "storage reuse must respect ownership and signature")
    original(separate.resolveAt(1))
end
print("PASS storage reuse respects source, lineage, and signature boundaries")
return "PASS definition storage reuse contract"
