if package and debug then
    local source = debug.getinfo(1, "S").source:sub(2)
    local root = source:match("^(.*)/tests/domain/query_prefilter_pruning%.lua$") or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end
local Catalog = require "KnoxAtlas/Catalog"
local Composition = require "KnoxAtlas/CatalogComposition"
local Query = require "KnoxAtlas/Query"
local Ids = require "KnoxAtlas/RecordIds"

local function finish(job)
    for _ = 1, 100000 do
        local state = job.step(97)
        assert(not state.error, state.error)
        if state.done then return assert(state.result) end
    end
    error("job exceeded test bound")
end
local function build(id, records, options)
    return finish(Catalog.buildJob({{sourceId=id, signature=id, manifest={sourceClass=id=="private" and "private" or "local", lineageId=id,
        fieldPrecedence={labels=4000,definition=4000,placement=4000}}, records=records, relations={}}}, nil, options))
end
local function search(catalog, text, options)
    options = options or {}
    options.deferDetails, options.basicRows = true, true
    return finish(Query.searchJob(catalog, assert(Query.parse(text)), {}, options))
end
local function check(result, expected, unknown, partial)
    local ids = Query.ids(result)
    assert(ids.count == #expected, "selection length")
    for i, id in ipairs(expected) do assert(Ids.at(ids, i) == id, "selection order at " .. i) end
    assert(result.total == #expected and result.unknown == (unknown or 0), "count and unknown")
    assert(result.countExact and result.selectionComplete, "complete count and selection")
    assert(result.partial == (partial or false), "partial state")
end
local records = {
    {id="item:01",kind="item",name="rare common common",aliases={"alias common"}},
    {id="item:02",kind="item",name="rare common common"},
    {id="item:03",kind="item",name="common common"},
    {id="item:04",kind="item",name="caf\195\169 common"},
    {id="item:05",kind="item",name="X\0Y common"}
}
local catalog = build("public", records)
local later = search(catalog, "alias absent")
check(later, {})
assert(later.prefilter.term == "absent", "later empty term must win")
check(search(catalog, "rare"), {"item:01", "item:02"})
check(search(catalog, "rar"), {"item:01", "item:02"})
local tie = search(catalog, "rare rar")
check(tie, {"item:01", "item:02"})
assert(tie.prefilter.term == "rare", "first term wins a tie")
check(search(catalog, "alias common"), {"item:01"})
check(search(catalog, "raae common", {fuzzy=true}), {"item:01", "item:02"})
check(search(catalog, "caf\195\169 common"), {"item:04"})
local nul = assert(Query.format({type="predicate",field="name",op="=",value={type="string",value="X\0Y common"}}))
check(search(catalog, nul .. " AND common"), {"item:05"})
local unknown = search(catalog, 'rare AND common AND missing = "x"')
check(unknown, {}, 2)
check(search(catalog, 'rare OR name = "caf\195\169 common"'), {"item:01", "item:02", "item:04"})
check(search(catalog, 'common AND NOT rare'), {"item:03", "item:04", "item:05"})
local selected = search(catalog, "rare common", {maxMatches=1})
assert(selected.total==2 and selected.countExact and selected.partial and selected.selectionTruncated and not selected.selectionComplete)
assert(Query.ids(selected).count==1 and Ids.at(Query.ids(selected),1)=="item:01")
local grouped = build("grouped", {
    {id="container:one",kind="container",name="box"},
    {id="item:one",kind="item",name="rare common",properties={containerId="container:one"}},
    {id="item:two",kind="item",name="rare",properties={containerId="container:one"}}
})
check(search(grouped, 'ALL(rare, common) WITHIN container'), {"container:one"})
local textIndex = catalog.postings.text
textIndex.fallbackLayers = {{"item:03", "item:03"}, {"item:03", "item:04"}, {"item:04"}}
check(search(catalog, "rare common"), {"item:01", "item:02"})
local gathered, start = {}, 1
for _ = 1, 10 do
    local page = search(catalog, "rare common", {maxCandidates=1,startIndex=start})
    local ids = Query.ids(page)
    for i = 1, ids.count do gathered[#gathered+1] = Ids.at(ids, i) end
    if not page.resume then assert(page.countExact and page.selectionComplete); break end
    assert(page.partial and not page.countExact and not page.selectionComplete and page.resume.startIndex > start)
    start = page.resume.startIndex
end
assert(table.concat(gathered, ",") == "item:01,item:02", "continuation preserves order and selection")
local duplicateValues = {
    {id="item:dup",kind="item",name="rare common common"},
    {id="item:other",kind="item",name="rare common"},
    {id="item:dup",kind="item",name="rare common common"}
}
local duplicateSource = assert(Catalog.recordSource({kind="duplicate-fixture",signature="duplicate-fixture",count=3,
    storage={records=duplicateValues}, idAt=function(i) return duplicateValues[i] and duplicateValues[i].id end,
    indexOf=function(id) if id=="item:dup" then return 1 elseif id=="item:other" then return 2 end end,
    resolve=function(id) if id=="item:dup" then return duplicateValues[1] elseif id=="item:other" then return duplicateValues[2] end end}))
local duplicates = finish(Catalog.buildJob({{sourceId="duplicates",signature="duplicates",recordSource=duplicateSource,records={},relations={}}}))
check(search(duplicates, "rare common"), {"item:dup", "item:other"})
local overlay = build("private", {{id="item:01",kind="item",name="private common"},{id="item:06",kind="item",name="rare common"}})
local composed = assert(finish(Composition.job(overlay, catalog, {metadataMiB=96})).catalog)
check(search(composed, "rare common"), {"item:02", "item:06"})
local cancel = Query.searchJob(catalog, assert(Query.parse("rare common")), {}, {deferDetails=true})
assert(not cancel.step(1).done)
cancel.cancel()
local canceled = finish(cancel)
assert(canceled.canceled and canceled.partial and not canceled.countExact and not canceled.selectionComplete)
local many = {}
for i=1,100 do many[i]={id=string.format("item:%03d",i),kind="item",name=string.rep("common ", 30)} end
local large = build("large", many)
local bounded = search(large, "absent common", {maxOps=1000})
check(bounded, {})
assert(not bounded.resume, "empty result completes within the operation limit")
print("PASS query prefilter pruning regressions")
return "PASS query prefilter pruning regressions"
