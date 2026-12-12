-- NAV-01/QRY-02: independent small geometry and facet answers. No game is started.
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local Roads = require "SecondNature/Map/Roads"
local World = require "SecondNature/Core/World/Buildings"
local Search = require "SecondNature/Map/Search"
local Query = require "SecondNature/Map/Query"
local Why = require "SecondNature/Map/Why"
local Places = require "SecondNature/Map/Places"
T.quietLog()

local function street(name, map, pts, width) return { name = name, map = map, pts = pts, width = width or 6 } end
local function build()
    -- A horizontal line on each map, running along each other from x=40 to 100; a
    -- perpendicular street on B crosses A at (20,0). Remote C at y=80 is 80 away.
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
    -- The two Shared lines coincide over x=40..100: 60 tiles, at least half of the shorter
    -- (100 long) and more than the join reach 3+2.5+3+2.5 = 11.
    eq(Roads.streets[1].overlap, true) eq(Roads.streets[2].overlap, true)
    -- Cross meets A at 90 degrees: a crossing, not a street running along A.
    eq(Roads.streets[3].overlap, nil) eq(Roads.streets[4].overlap, nil)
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

test("the length two streets run along each other, measured by hand", function()
    -- Coincident: (40,0)-(140,0) along (0,0)-(100,0) shares x=40..100.
    eq(Roads.alongside(0, 0, 100, 0, 40, 0, 140, 0, 6), 60)
    -- Reversed direction is the same road.
    eq(Roads.alongside(0, 0, 100, 0, 140, 0, 40, 0, 6), 60)
    -- 8 to the side: within a reach of 10, not of 6.
    eq(Roads.alongside(0, 0, 300, 0, 100, 8, 200, 8, 10), 100)
    eq(Roads.alongside(0, 0, 300, 0, 100, 8, 200, 8, 6), 0)
    -- A ramp (-100,20)-(100,0) has y = 10 - x/10 over A, within 6 for x in 40..160,
    -- of which A (0..100) and the ramp (to x=100) both cover 40..100.
    T.near(Roads.alongside(0, 0, 300, 0, -100, 20, 100, 0, 6), 60, 1e-9)
    -- A perpendicular crossing and a line 20 degrees off (tan 20 = 0.364) share nothing.
    eq(Roads.alongside(0, 0, 300, 0, 100, -50, 100, 50, 6), 0)
    eq(Roads.alongside(0, 0, 300, 0, 130, -7.28, 170, 7.28, 6), 0)
    -- 10 degrees off (tan 10 = 0.1763) is close enough to run along: y = 0.1763 (x - 100)
    -- is within 6 for x in 100 - 34.03 .. 100 + 34.03.
    T.near(Roads.alongside(0, 0, 300, 0, 0, -17.63, 200, 17.63, 6), 2 * 6 / 0.1763, 1e-9)
    eq(Roads.alongside(0, 0, 0, 0, 1, 0, 2, 0, 6), 0)
end)

test("crossings, end joins and short merges of another map's street are not overlap", function()
    -- All 6 wide: two lines within 6 of each other meet; the join reach is 3+2.5 per end.
    Roads.build({ maps = { "Map A", "Map B" },
        street("Main", 1, { 0, 0, 300, 0 }),
        -- At 90 degrees through Main.
        street("Cross", 2, { 250, -50, 250, 50 }),
        -- A T: its end is 3 from Main's line, within 3+2.5, so it joins.
        street("Tee", 2, { 200, 3, 200, 60 }),
        -- Carries on from Main's end, the lines running on into each other for x=297..300:
        -- 3, not more than the join reach 11.
        street("Next", 2, { 297, 0, 400, 0 }),
        -- A ramp 5.7 degrees off that ends on Main: within 6 of it for x=40..100, 60 tiles,
        -- less than half of the ramp (sqrt(200^2 + 20^2) = 201.0, half 100.5).
        street("Ramp", 2, { -100, 20, 100, 0 }),
        -- 20 degrees off through Main: within 6 for x=133.5..166.5 (33.0 tiles, more than half
        -- its 42.6 and more than 11), but more than 15 degrees apart, so a crossing.
        street("Kink", 2, { 130, -7.28, 170, 7.28 }),
        -- A control that does overlap: Twin lies 2 from Dup over all its 80 tiles.
        street("Dup", 1, { 0, 100, 100, 100 }), street("Twin", 2, { 10, 102, 90, 102 }) })
    for i = 1, 6 do eq(Roads.streets[i].overlap, nil) end
    eq(Roads.streets[7].overlap, true) eq(Roads.streets[8].overlap, true)
    -- The joins are still made and marked as shared across the maps: on Main at x=100 (Ramp's end),
    -- 150 (Kink), 200 (Tee), 250 (Cross) and 300 (Next's start at 297 and Main's end are within the
    -- 3-tile merge, one junction), and Twin's two ends, 2 from Dup, join it at x=10 and 90.
    local joined = {}
    for _, n in ipairs(Roads.nodes) do if n.crossMap then joined[#joined + 1] = n.x .. "," .. n.y end end
    table.sort(joined)
    eq(table.concat(joined, " "), "10,100 100,0 150,0 200,0 250,0 300,0 90,100")
end)

test("a street that doubles back beside another counts the stretch it covers once", function()
    -- B runs (20,2) to (50,2), back to (20,2), then away to (20,40): 30 + 30 + 38 = 98 long, half 49. Both passes lie beside
    -- A's x = 20..50: 30 tiles of A covered, counted once; 30 < 49, so not overlap (counted twice it would be 60).
    Roads.build({ maps = { "Map A", "Map B" },
        street("A", 1, { 0, 0, 300, 0 }), street("B", 2, { 20, 2, 50, 2, 20, 2, 20, 40 }) })
    eq(Roads.streets[1].overlap, nil) eq(Roads.streets[2].overlap, nil)
    -- Where along the first segment the second runs beside it: x = 20..50 for either direction.
    local along, lo, hi = Roads.alongside(0, 0, 300, 0, 50, 2, 20, 2, 6)
    eq(along, 30) eq(lo, 20) eq(hi, 50)
    -- The same street drawn once over x = 20..50 and then on to 120 covers 100 of its 100: overlap.
    Roads.build({ maps = { "Map A", "Map B" },
        street("A", 1, { 0, 0, 300, 0 }), street("B", 2, { 20, 2, 50, 2, 120, 2 }) })
    eq(Roads.streets[1].overlap, true) eq(Roads.streets[2].overlap, true)
end)

-- The instructions of the busiest step of the build, and the steps, for A (0,0)-(n,0) and B a line of n one-tile
-- segments 1 tile beside it: n stretches for the one pair, each a tile, as one set the whole n (so they overlap).
local function busiest(n)
    if not T.isPlain then T.skip("counts instructions with the debugger: plain Lua only") end
    local pts = {}
    for i = 0, n do pts[#pts + 1] = i pts[#pts + 1] = 1 end
    local raw = { maps = { "Map A", "Map B" }, street("A", 1, { 0, 0, n, 0 }), street("B", 2, pts) }
    local step = Roads.builder(raw)
    -- Measure the entire build. For the one-unit bound, identify the overlap
    -- scan by its first comparison, independent of the earlier phases' lengths.
    local alongside, started = Roads.alongside, false
    Roads.alongside = function(...)
        started, Roads.alongside = true, alongside
        return alongside(...)
    end
    local most, steps, count, done, scan = 0, 0, 0, false, 0
    debug.sethook(function() count = count + 1 end, "", 1)
    repeat
        count = 0
        done = step()
        local cost = count -- exclude this test's own accounting from both measurements
        most = math.max(most, cost)
        if started then steps = steps + 1 end
        if started and not done then scan = math.max(scan, cost) end
    until done
    debug.sethook()
    Roads.alongside = alongside
    eq(started, true, "the overlap scan ran")
    return most, steps, scan
end
local note = ""

test("the whole road build including the overlap scan is bounded for thousands of stretches", function()
    local small = busiest(100)
    local large, steps = busiest(4000)
    -- One straight edge per street, every one-tile interior point of B retained.
    eq(#Roads.edges, 2)
    local edge = Roads.edges[2]
    eq(edge.street.name, "B") eq(#edge.pts, 8002)
    eq(edge.pts[4001], 2000) eq(edge.pts[4002], 1)
    eq(Roads.streets[2].length, 4000)
    eq(Roads.streets[1].overlap, true) eq(Roads.streets[2].overlap, true)
    -- 4,000 stretches sorted and merged take thousands of units, so many steps, and no step costs more than the 8,000
    -- instructions a step may (one call costing in proportion to n was 2.39 million).
    eq(steps > 4000 / Roads.OVERLAP_UNITS, true)
    eq(small <= 8000, true, "busiest step at 100: " .. small)
    eq(large <= 8000, true, "busiest step at 4,000: " .. large)
    -- Each unit is a fixed amount of work: a step of one unit, its own cost included, under 200 (so 40 stay under 8,000).
    local units = Roads.OVERLAP_UNITS
    Roads.OVERLAP_UNITS = 1
    local _, _, one = busiest(100)
    Roads.OVERLAP_UNITS = units
    eq(one < 200, true, "a step of one unit: " .. one)
    note = string.format("busiest road build step %d at 100 stretches and %d at 4,000 (%d units); a step of one unit %d", small, large, units, one)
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
    local alongside, calls, most, steps = Roads.alongside, 0, 0, 0
    Roads.alongside = function(...) calls = calls + 1 return alongside(...) end
    local ok, why = pcall(function()
        local done
        repeat
            calls = 0
            done = step()
            most = math.max(most, calls)
            if calls > 0 then steps = steps + 1 end
        until done
    end)
    Roads.alongside = alongside
    assert(ok, why)
    -- One measure per candidate of another map, at most Roads.OVERLAP_UNITS candidates a step.
    eq(most <= Roads.OVERLAP_UNITS, true) eq(most > 0, true) eq(steps > 25, true)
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

if note ~= "" then io.write("map_provenance: " .. note .. "\n") end
T.finish()
