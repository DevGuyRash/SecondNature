-- NAV-01/QRY-02: independent small geometry and facet answers. No game is started.
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq
local Roads = require "KnoxAtlas/Roads"
local World = require "KnoxAtlas/World"
local Search = require "KnoxAtlas/Search"
local Query = require "KnoxAtlas/Query"
local Why = require "KnoxAtlas/Why"
local Places = require "KnoxAtlas/Places"
T.quietLog()

local function street(name, map, pts, width) return { name = name, map = map, pts = pts, width = width or 6 } end
local function build()
    -- A horizontal line on each map, overlapping from x=40 to 100; a perpendicular
    -- street on B crosses A at (20,0). Remote C at y=80 has no overlapping coverage.
    Roads.build({ maps = { "Map A", "Map B" },
        street("Shared", 1, { 0, 0, 100, 0 }), street("Shared", 2, { 40, 0, 140, 0 }),
        street("Cross", 2, { 20, -30, 20, 30 }), street("Remote", 1, { 0, 80, 100, 80 }),
        street("Unknown", nil, { 0, 160, 100, 160 }) })
end
local function job(text)
    local j = Search.job(text, 0, 0, 100, { collect = true })
    local steps = 0
    repeat steps = steps + 1 assert(steps < 100000) until j.step()
    assert(not j.problem, j.problem)
    return j
end
local function reason(row, expected)
    for _, why in ipairs(type(row.why) == "table" and row.why or { row.why }) do if why == expected then return true end end
    return false
end

test("overlapping candidates keep both sources, and graph joins carry cross-map provenance", function()
    build()
    eq(#Roads.streets, 5) eq(#Roads.maps, 2)
    eq(Roads.streets[1].map, 1) eq(Roads.streets[2].map, 2)
    eq(Roads.streets[1].overlap, true) eq(Roads.streets[2].overlap, true)
    eq(Roads.streets[3].overlap, true) eq(Roads.streets[4].overlap, nil)
    eq(Roads.mapOf(Roads.streets[5]), nil)
    local found = false
    for _, n in ipairs(Roads.nodes) do
        if n.x == 20 and n.y == 0 then eq(n.crossMap, true) eq(#n.edges, 4) found = true end
    end
    eq(found, true)
    for _, edge in ipairs(Roads.edges) do eq(edge.map, nil) eq(edge.street, Roads.streets[edge.street.id]) end
end)

test("width coverage may overlap without creating a new join or a level", function()
    -- Ends are a hundred tiles apart. Parallel 10-wide roads are 8 apart: their
    -- coverage overlaps by 2, but the existing end threshold is 5+2.5, less than 8.
    Roads.build({ maps = { "Map A", "Map B" },
        street("A", 1, { 0, 0, 300, 0 }, 10), street("B", 2, { 100, 8, 200, 8 }, 10) })
    eq(#Roads.edges, 2) eq(#Roads.nodes, 4) eq(#Roads.parts, 2)
    eq(Roads.streets[1].overlap, true) eq(Roads.streets[2].overlap, true)
    for _, n in ipairs(Roads.nodes) do eq(n.crossMap, nil) eq(n.z, nil) end
end)

test("same-map crossings and unknown sources do not claim cross-map overlap", function()
    Roads.build({ maps = { "Map A" }, street("A", 1, { 0, 0, 100, 0 }),
        street("B", 1, { 50, -30, 50, 30 }), street("C", nil, { 0, 0, 100, 0 }) })
    for _, n in ipairs(Roads.nodes) do eq(n.crossMap, nil) end
    for _, s in ipairs(Roads.streets) do eq(s.overlap, nil) end
end)

test("dense overlap comparisons yield between bounded batches", function()
    local raw = { maps = { "Map A", "Map B" } }
    for i = 1, 80 do raw[i] = street("Road " .. i, i % 2 + 1, { 0, i % 2, 100, i % 2 }) end
    local step = Roads.builder(raw)
    -- Four existing phases visit each of the 80 streets/segments once, then
    -- advance. After those 324 calls the added overlap scan starts.
    for _ = 1, 324 do eq(step(), false) end
    local Util = require "KnoxAtlas/Util"
    local project, calls, most, steps = Util.project, 0, 0, 0
    Util.project = function(...) calls = calls + 1 return project(...) end
    local ok, why = pcall(function()
        local done
        repeat
            calls = 0
            done = step()
            most, steps = math.max(most, calls), steps + 1
        until done
    end)
    Util.project = project
    assert(ok, why)
    -- Four endpoint projections per non-crossing candidate, at most 64 candidates.
    eq(most <= 256, true) eq(most > 0, true) eq(steps > 25, true)
    eq(#Roads.streets, 80)
    for _, s in ipairs(Roads.streets) do eq(s.overlap, true) end
end)

test("wide street coverage is checked without broadening the existing join grid", function()
    Roads.build({ maps = { "Map A", "Map B" },
        street("A", 1, { 0, 0, 300, 0 }, 80), street("B", 2, { 100, 70, 200, 70 }, 80),
        street("Far", 2, { 100, 151, 200, 151 }, 80) })
    -- Width radii total 80: the first two overlap by 10; neither covers Far.
    eq(Roads.streets[1].overlap, true) eq(Roads.streets[2].overlap, true)
    eq(Roads.streets[3].overlap, nil) eq(#Roads.edges, 3) eq(#Roads.parts, 3)
end)

test("map facets count each map's same-named street, and unknown separately", function()
    T.index() build()
    local j = job("kind:street")
    eq(j.total, 5) eq(j.facets.map["map a"], 2) eq(j.facets.map["map b"], 2) eq(j.none.map, 1)
    j = job('kind:street map:"Map A"')
    eq(j.total, 2) eq(j.unknown, 1) eq(j.facets.map["map a"], 2)
    eq(reason(j.results[1], "map=map a"), true)
    j = job("kind:street map:?") eq(j.total, 1) eq(j.none.map, 1)
    eq(reason(j.results[1], "unknown=map"), true)
    eq(job("kind:street has:map").total, 4)
    eq(job('kind:street map:"Map A","Map B"').total, 4)
    eq(job('kind:street NOT map:"Map A"').total, 2)
    local lines = Why.reasons({ "map=map a" }, function(key, field, value) return key .. ":" .. field .. ":" .. value end)
    eq(lines[1], "why_field:map:map a")
    local tree = assert(Query.parse('map:"Map A","Map B"'))
    eq(Query.print(assert(Query.parse(Query.print(tree)))), Query.print(tree))
end)

test("building kinds and saved points do not infer a map from streets or region", function()
    T.index() build()
    World.mapSource = nil
    local j = job("kind:place")
    -- Eight distinct room kinds in the four-building fixture (toolstore occurs twice).
    eq(j.total, 8) eq(j.none.map, 8)
    eq(job('kind:place map:"Map A"').total, 0)
    j = job("kind:place map:?") eq(j.total, 8)
    local b = World.buildings[1]
    eq(World.mapOf(b), nil)
    Places.list = { { name = "Saved", x = 20, y = 0, z = 0 } }
    j = job("kind:saved map:?") eq(j.total, 1) eq(j.none.map, 1)
end)

test("an explicit map source filters buildings individually and counts their kind", function()
    T.index()
    local b = World.buildings[1]
    -- This is a pure adapter contract fixture, not evidence of an engine getter.
    World.mapSource = function(x, y) if x == b.cx and y == b.cy then return "Map A" end end
    local j = job('kind:place map:"Map A"')
    -- The first building has exactly bedroom and kitchen, one of each.
    eq(j.total, 2)
    for _, r in ipairs(j.results) do
        eq(r.count, 1) eq(r.keep(b), true) eq(reason(r, "map=map a"), true)
        for _, other in ipairs(World.buildings) do if other ~= b then eq(r.keep(other), false) end end
    end
    local all = job("kind:place") eq(all.facets.map["map a"], 2) eq(all.none.map, 6)
    Places.list = { { name = "Saved", x = b.cx, y = b.cy, z = 0 } }
    j = job('kind:saved map:"Map A"') eq(j.total, 1) eq(j.facets.map["map a"], 1)
    World.mapSource = nil
end)

test("a room kind shared across maps counts only the buildings selected", function()
    T.index()
    -- Toolstore occurs at (1005,5) and (55,5), once at each point.
    World.mapSource = function(x, y)
        if x == 1005 and y == 5 then return "Map A" end
        if x == 55 and y == 5 then return "Map B" end
    end
    local j = job('kind:place id:toolstore map:"Map A","Map B"')
    eq(j.total, 1) eq(j.results[1].count, 2)
    eq(j.facets.map["map a"], 1) eq(j.facets.map["map b"], 1) eq(j.none.map, nil)
    j = job('kind:place id:toolstore map:"Map B"')
    eq(j.total, 1) eq(j.results[1].count, 1)
    eq(reason(j.results[1], "map=map b"), true)
    j = job('kind:place id:toolstore map:"Map A" map:"Map B"')
    eq(j.total, 0) eq(j.unknown, 0)
    j = job('kind:place id:toolstore map:?') eq(j.total, 0)
    World.mapSource = nil
end)

T.finish()
