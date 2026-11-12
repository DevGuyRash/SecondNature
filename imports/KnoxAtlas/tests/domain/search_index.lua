if package and debug then
    local source = debug.getinfo(1, "S").source:sub(2)
    local root = source:match("^(.*)/tests/domain/search_index%.lua$") or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Catalog = require "KnoxAtlas/Catalog"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Query = require "KnoxAtlas/Query"
local Text = require "KnoxAtlas/Text"
local passed = 0

local function equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. " expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function ids(actual, expected, label)
    local a, b = {}, {}
    for i = 1, #actual do a[i] = actual[i] end
    for i = 1, #expected do b[i] = expected[i] end
    table.sort(a); table.sort(b)
    equal(table.concat(a, "|"), table.concat(b, "|"), label or "IDs")
end

local function finish(job, budget)
    for _ = 1, 100000 do
        local update = job.step(budget or 997)
        assert(not update.error, update.error)
        if update.done then return assert(update.result) end
    end
    error("search index check exceeded its work bound")
end

local function record(id, name, properties, aliases, kind)
    return {id = "item:" .. id, kind = kind or "item", name = name,
        properties = properties or {}, aliases = aliases or {}}
end

local function catalog(records, relations, options)
    return finish(Catalog.buildJob({{sourceId = "search-fixture", signature = "search-fixture",
        manifest = {lineageId = "search-fixture", sourceClass = "local", evidence = "definition", applicability = "matched"},
        records = records, relations = relations or {}}}, nil, options))
end

local function search(snapshot, text, options, scope, scan)
    local input = snapshot
    if scan then
        input = {}
        for key, value in pairs(snapshot) do input[key] = value end
        input.postings = nil
    end
    return finish(Query.searchJob(input, assert(Query.parse(text)), scope, options))
end

local function equivalent(snapshot, text, options, scope)
    local indexed = search(snapshot, text, options, scope)
    local scanned = search(snapshot, text, options, scope, true)
    ids(indexed.entityIds, scanned.entityIds, "indexed and scanned IDs for " .. text)
    for _, key in ipairs({"total", "unknown", "partial", "countExact", "selectionComplete", "selectionTruncated", "unknownMembership"}) do
        equal(indexed[key], scanned[key], key .. " for " .. text)
    end
    equal(#indexed.rows, #scanned.rows, "display row count")
    for i = 1, #indexed.rows do equal(indexed.rows[i].id, scanned.rows[i].id, "row order") end
    return indexed
end

local function check(name, fn)
    fn()
    passed = passed + 1
    print("PASS " .. name)
end

check("every public text source and fuzzy edit retains hand-calculated matches", function()
    local snapshot = catalog({
        record("a", "Hammer"), record("b", "Hamme"), record("c", "Hamner"),
        record("d", "Hammers"), record("e", "Hammmmer"), record("f", "Other", {}, {"Hammer"}),
        record("g", "Other", {canonicalId = "Module.Hammer"}),
        record("h", "Other", {displayNames = {fr = "Hammer"}}),
        record("i", "Other", {contents = {["Base.Hammer"] = 1}}),
        record("j", "Other", {itemId = "Base.Hammer"}),
        record("k", "Other", {counts = {slot = {name = "Hammer"}}}),
        record("l", "Other", {rememberedContents = {slot = {id = "Base.Hammer"}}}),
        record("m", "Other"), record("n", "Other", {rememberedContents = {slot = "Hammer"}})
    })
    local result = equivalent(snapshot, "hammer", {fuzzy = true})
    ids(result.entityIds, {"item:a", "item:b", "item:c", "item:d", "item:f", "item:g", "item:h", "item:i", "item:j", "item:k", "item:l", "item:n"})
    ids(equivalent(snapshot, "hamme", {fuzzy = true}).entityIds,
        {"item:a", "item:b", "item:d", "item:f", "item:g", "item:h", "item:i", "item:j", "item:k", "item:l", "item:n"})
    ids(equivalent(snapshot, 'PHRASE("ammer")', {fuzzy = true}).entityIds,
        {"item:a", "item:d", "item:f", "item:g", "item:h", "item:i", "item:j", "item:k", "item:l", "item:n"})
    assert(result.prefilter and result.prefilter.candidates < Catalog.count(snapshot))
end)

check("short terms preserve edits with no shared character", function()
    local snapshot = catalog({record("one", "b"), record("two", "cd"), record("three", "a"), record("four", "ab")})
    ids(equivalent(snapshot, "a", {fuzzy = true}).entityIds, {"item:one", "item:three", "item:four"})
    ids(equivalent(snapshot, "ab", {fuzzy = true, fuzzyDistance = 2}).entityIds,
        {"item:one", "item:two", "item:three", "item:four"})
    equivalent(snapshot, "abc", {fuzzy = true, fuzzyDistance = 2})
    equivalent(snapshot, "ab", {fuzzy = true})
end)

check("common fuzzy partitions do not force unrelated names into the candidate set", function()
    local records = {record("target", "Hammer")}
    for i = 1, 120 do records[#records + 1] = record(tostring(i), "Hardware supply " .. i) end
    local snapshot = catalog(records)
    local result = equivalent(snapshot, "hamme", {fuzzy = true})
    ids(result.entityIds, {"item:target"})
    assert(result.prefilter and result.prefilter.candidates < 10, "rare intact query grams must exclude unrelated Hardware names")
end)

check("punctuation, phrases and native Unicode remain exact outside ASCII folding", function()
    local acute = assert(Text.fromCodepoint(233))
    local capital = assert(Text.fromCodepoint(201))
    local smile = assert(Text.fromCodepoint(128578))
    local snapshot = catalog({record("one", "Caf" .. acute .. "! " .. smile),
        record("two", "A.B-C/D"), record("three", "Two words", {}, {"separate", "terms"})})
    ids(equivalent(snapshot, "CAF" .. acute, {fuzzy = true}).entityIds, {"item:one"})
    ids(equivalent(snapshot, "caf" .. capital, {fuzzy = false}).entityIds, {})
    ids(equivalent(snapshot, smile, {fuzzy = false}).entityIds, {"item:one"})
    ids(equivalent(snapshot, 'PHRASE("B-C/")', {fuzzy = true}).entityIds, {"item:two"})
    ids(equivalent(snapshot, "separate terms", {fuzzy = true}).entityIds, {"item:three"})
end)

check("overlength and incomplete records preserve unknown counts", function()
    local many = {}
    for i = 1, 300 do many[i] = "unrelated" end
    local snapshot = catalog({record("one", "Other", {canonicalId = string.rep("x", 16385)}),
        record("two", "Other", {displayNames = many}), record("three", "Hammer")})
    local result = equivalent(snapshot, "hammer", {fuzzy = true})
    ids(result.entityIds, {"item:three"})
    equal(result.unknown, 2)
    equal(result.partial, true)
    equal(snapshot.coverage.textFallbackCount, 2)
    equivalent(snapshot, "hammer", {fuzzy = true, maxTextValues = 3})
    equivalent(snapshot, "hammer", {fuzzy = true, maxFieldBytes = 5})
    equivalent(snapshot, "hammer", {fuzzy = true, maxFieldBytes = 20000})
end)

check("field limits count UTF-8 bytes in both runtimes", function()
    local acute = assert(Text.fromCodepoint(233))
    local snapshot = catalog({record("one", "Other", {canonicalId = string.rep(acute, 8193)})})
    local result = equivalent(snapshot, "needle", {fuzzy = true})
    equal(result.unknown, 1)
    equal(result.partial, true)
    equal(snapshot.coverage.textFallbackCount, 1)
    local limit = equivalent(snapshot, acute, {maxFieldBytes = 16386})
    ids(limit.entityIds, {"item:one"})
end)

check("the configured field budget indexes short values and scans oversized unknowns", function()
    local records = {record("target", "Hammer"),
        record("long", "Other", {canonicalId = string.rep("x", 2049)}),
        record("unicode", "Other", {canonicalId = string.rep(assert(Text.fromCodepoint(233)), 1025)}),
        record("fallback-match", "Hammer", {canonicalId = string.rep("x", 2049)})}
    for i = 1, 120 do records[#records + 1] = record(tostring(i), "Unrelated supply " .. i) end
    local sources = {{sourceId = "configured-field-budget", signature = "configured-field-budget-v1", records = records}}
    local options = {metadataMiB = 96, textBytes = 2048}
    local job = Catalog.buildJob(sources, nil, options)
    options.textBytes = 16384
    local snapshot = finish(job)
    local result = equivalent(snapshot, "hammer", {fuzzy = true, maxFieldBytes = 2048})
    ids(result.entityIds, {"item:fallback-match", "item:target"})
    equal(result.unknown, 2); equal(result.partial, true)
    equal(snapshot.coverage.textFallbackCount, 3)
    equal(snapshot.coverage.limits.textBytes, 2048)
    assert(result.prefilter and result.prefilter.candidates < 10, "the configured field budget must retain the text index")
    local wide = finish(Catalog.buildJob(sources, snapshot))
    equal(wide.coverage.limits.textBytes, 16384)
    equal(wide.coverage.textFallbackCount, 0)
    assert(wide.signature ~= snapshot.signature, "field budget changes must invalidate the catalog")
    for _, value in ipairs({false, 127, 16385, 128.5, 0 / 0}) do
        local invalid = Catalog.buildJob(sources, nil, {textBytes = value})
        local update
        repeat update = invalid.step(997) until update.done
        assert(update.error and not update.result, "invalid text byte limits must fail the job boundary")
    end
end)

check("disabling aliases preserves names, strong IDs, canonical IDs and non-alias uncertainty", function()
    local snapshot = catalog({record("alias", "Other", {}, {"Hammer"}),
        record("canonical", "Other", {canonicalId = "Base.Hammer"}),
        record("Hammer-id", "Other"), record("name", "Hammer"),
        record("long-alias", "Other", {}, {string.rep("x", 2049)}),
        record("long-canonical", "Other", {canonicalId = string.rep("x", 2049)})}, nil, {textBytes = 2048})
    local enabled = equivalent(snapshot, "hammer", {aliases = true, maxFieldBytes = 2048})
    ids(enabled.entityIds, {"item:Hammer-id", "item:alias", "item:canonical", "item:name"})
    equal(enabled.unknown, 2)
    local disabled = equivalent(snapshot, "hammer", {aliases = false, maxFieldBytes = 2048})
    ids(disabled.entityIds, {"item:Hammer-id", "item:canonical", "item:name"})
    equal(disabled.unknown, 1)
end)

check("compact postings preserve ordered results across chunk and ordinal byte boundaries", function()
    local records, expected = {}, {}
    for i = 1, 700 do
        local id = string.format("chunk-%04d", i)
        records[i] = record(id, i % 2 == 0 and "Hammer" or "Unrelated supply")
        if i % 2 == 0 then expected[#expected + 1] = "item:" .. id end
    end
    local result = equivalent(catalog(records), "hammer", {fuzzy = false})
    equal(table.concat(result.entityIds, "|"), table.concat(expected, "|"))
    equal(result.total, 350)
end)

check("text block and global index caps retain the full matcher fallback", function()
    local before = Catalog.limits.textGrams
    Catalog.limits.textGrams = 4
    local snapshot = catalog({record("one", "Hammer"), record("two", "Other", {}, {"Hammer"})})
    Catalog.limits.textGrams = before
    ids(equivalent(snapshot, "hammer", {fuzzy = true}).entityIds, {"item:one", "item:two"})
    assert(snapshot.coverage.textFallbackBlocks>0,"Capped block postings retain literal-block fallback")
    before = Catalog.limits.textPostings
    Catalog.limits.textPostings = 4
    snapshot = catalog({record("one", "Other"), record("two", "Hammer")})
    Catalog.limits.textPostings = before
    ids(equivalent(snapshot, "hammer", {fuzzy = true}).entityIds, {"item:two"})
    assert(snapshot.coverage.textFallbackBlocks>0,"Capped block postings retain literal-block fallback")
end)

check("boolean scope, display and selection limits retain full public behavior", function()
    local snapshot = catalog({record("one", "Hammer"), record("two", "Hamner"), record("three", "Hammer", {}, {}, "container")})
    equivalent(snapshot, 'TEXT("hammer") AND kind = item', {fuzzy = true})
    equivalent(snapshot, 'TEXT("hammer") OR kind = container', {fuzzy = true})
    equivalent(snapshot, 'NOT TEXT("hammer")', {fuzzy = true})
    ids(equivalent(snapshot, "hammer", {fuzzy = true}, {kind = "container"}).entityIds, {"item:three"})
    local result = equivalent(snapshot, "hammer", {fuzzy = true, maxResults = 1, maxMatches = 2})
    equal(result.total, 3); equal(#result.entityIds, 2); equal(result.selectionComplete, false)
    equal(result.selectionTruncated, true)
end)

local function folded(value)
    return (value:gsub("[A-Z]", function(char) return string.char(char:byte() + 32) end))
end

local function distance(a, b)
    local matrix = {}
    for i = 0, #a do
        matrix[i] = {[0] = i}
        for j = 1, #b do
            if i == 0 then matrix[i][j] = j
            else matrix[i][j] = math.min(matrix[i - 1][j] + 1, matrix[i][j - 1] + 1,
                matrix[i - 1][j - 1] + (a:sub(i, i) == b:sub(j, j) and 0 or 1)) end
        end
    end
    return matrix[#a][#b]
end

local function oracle(records, term, edits, maxLength)
    local wanted = {}
    term = folded(term)
    for _, entry in ipairs(records) do
        local values = {entry.id, entry.name}
        for _, value in ipairs(entry.aliases) do values[#values + 1] = value end
        local found = false
        for _, value in ipairs(values) do
            value = folded(value)
            if value:find(term, 1, true) then found = true end
            for token in value:gmatch("[^%s%p]+") do
                if #term <= maxLength and #token <= maxLength and distance(term, token) <= edits then found = true end
            end
        end
        if found then wanted[#wanted + 1] = entry.id end
    end
    return wanted
end

check("seeded edit-neighbor corpus agrees with an independent full-matrix oracle", function()
    local seed, records, terms = 1907, {}, {"a", "ab", "abc", "aa", "aaaa", "hammer"}
    local function random(n)
        seed = (seed * 48271) % 2147483647
        return seed % n + 1
    end
    local alphabet = "abcdefghijklmno"
    for i = 1, 48 do
        local chars = {}
        for j = 1, random(10) do local at = random(#alphabet); chars[j] = alphabet:sub(at, at) end
        local word = table.concat(chars)
        records[#records + 1] = record(tostring(i), word, {}, {"prefix." .. word .. ".suffix"})
        if i <= 12 then
            terms[#terms + 1] = word
            terms[#terms + 1] = word:sub(1, 1) .. "z" .. word:sub(2)
            terms[#terms + 1] = "z" .. word:sub(2)
            terms[#terms + 1] = word:sub(2)
        end
    end
    records[#records + 1] = record("long", string.rep("a", 129))
    records[#records + 1] = record("edge", string.rep("a", 128))
    local acute = assert(Text.fromCodepoint(233))
    local capital = assert(Text.fromCodepoint(201))
    records[#records + 1] = record("unicode", "caf" .. acute)
    terms[#terms + 1] = "caf" .. acute
    terms[#terms + 1] = "caf" .. capital
    terms[#terms + 1] = string.rep("a", 127) .. "b"
    terms[#terms + 1] = string.rep("a", 128) .. "b"
    local snapshot = catalog(records)
    for _, term in ipairs(terms) do
        if term ~= "" then
            for edits = 1, 2 do
                local result = equivalent(snapshot, term, {fuzzy = true, fuzzyDistance = edits})
                ids(result.entityIds, oracle(records, term, edits, 128), "independent fuzzy oracle for " .. term)
                equal(result.unknown, 0); equal(result.partial, snapshot.coverage.partial)
            end
        end
    end
end)

check("indexed jobs stay sliced and cancellable before evaluation", function()
    local snapshot = catalog({record("one", "Hammer"), record("two", "Other")})
    local job = Query.searchJob(snapshot, assert(Query.parse("hammer")), nil, {fuzzy = true})
    local update = job.step(1)
    equal(update.done, false)
    job.cancel()
    update = job.step(1)
    equal(update.done, true); equal(update.result.canceled, true); equal(update.result.countExact, false)
    equal(update.result.selectionComplete, false)
    local records = {}
    for i = 1, 100 do records[i] = record(tostring(i), "Hammer") end
    local build = Catalog.buildJob({{sourceId = "canceled", records = records}})
    equal(build.step(1).done, false)
    build.cancel(); equal(build.step(1).error, "cancelled")
end)

check("catalog and query jobs resume within an expired shared frame budget", function()
    local records = {}
    for i = 1, 100 do records[i] = record(tostring(i), "Hammer") end
    local expired = {deadline = 0, clock = function() return 1 end}
    local build = Catalog.buildJob({{sourceId = "deadline", records = records}})
    equal(build.step(65536, expired).done, false)
    local snapshot = finish(build)
    equal(Catalog.count(snapshot), 100)
    local job = Query.searchJob(snapshot, assert(Query.parse("hammer")))
    local update = job.step(65536, expired)
    equal(update.done, false); equal(update.result.operations, 1)
    update = job.step(65536, expired)
    equal(update.done, false); equal(update.result.operations, 2)
    equal(job.step(0, expired).result.operations, 2)
    equal(finish(job).total, 100)
end)

check("fuzzy candidate filtering retains lazy location provenance", function()
    local records={record("target","Hammer"),record("distribution","Tool shelf",{},nil,"distribution"),
        record("class","Storage room",{},nil,"location_class"),
        record("room","Mapped room",{point={x=12,y=34,z=0,mapId="fixture-map"}},nil,"room")}
    for i=1,120 do records[#records+1]=record(tostring(i),"Hardware supply "..i) end
    local relations={}
    for i,ends in ipairs({{"target","distribution"},{"distribution","class"},{"class","room"}}) do
        relations[i]={id="candidate:"..i,from="item:"..ends[1],to="item:"..ends[2],kind="possible_source",
            claim={id="candidate:"..i..":claim",evidence="possible_source",applicability="unknown",
                conditions={containerPresence="unverified"}}}
    end
    local snapshot=catalog(records,relations)
    local result=equivalent(snapshot,"hamme",{fuzzy=true})
    ids(result.entityIds,{"item:target"})
    equal(result.rows[1].locationCount,1)
    equal(result.rows[1].point.x,12); equal(result.rows[1].point.y,34)
    equal(Candidates.at(result.rows[1].locationCandidates,1).locationId,"item:room")
    equal(Candidates.at(result.rows[1].locationCandidates,1).point.x,12);equal(Candidates.at(result.rows[1].locationCandidates,1).point.y,34)
    equal(Candidates.at(result.rows[1].locationCandidates,1).possible,true)
    equal(#Candidates.at(result.rows[1].locationCandidates,1).relationIds,3)
    equal(result.rows[1].requiresLocationChoice,true)
    assert(result.prefilter and result.prefilter.candidates<10)
end)

check("ID candidate filters preserve case folding, collisions and remembered identities", function()
    local snapshot=catalog({record("Base.Hammer","Hammer"),record("base.hammer","Other hammer"),
        record("remembered","Observed hammer",{itemId="Base.Hammer",containerId="item:box"},{},"remembered_item"),
        record("box","Observed box",{}, {},"container")})
    ids(equivalent(snapshot,'id = "ITEM:BASE.HAMMER"').entityIds,{"item:Base.Hammer","item:base.hammer","item:remembered"})
    ids(equivalent(snapshot,'kind = item AND id IN ("ITEM:BASE.HAMMER")').entityIds,{"item:Base.Hammer","item:base.hammer"})
    ids(equivalent(snapshot,'ALL(id = "ITEM:BASE.HAMMER") WITHIN container').entityIds,{"item:box"})
    local limited=equivalent(snapshot,'id = "ITEM:BASE.HAMMER"',{maxFieldBytes=5})
    equal(limited.total,0);equal(limited.unknown,4)
end)

check("literal block boundaries do not replace embedded NUL text semantics", function()
    local value="A"..string.char(0).."B"
    local snapshot=catalog({record("nul",value),record("other","A B")})
    local expression='PHRASE("'..value..'")'
    ids(equivalent(snapshot,expression).entityIds,{"item:nul"})
end)

print("Search index checks " .. passed .. " passed")
return "PASS indexed search behavior"
