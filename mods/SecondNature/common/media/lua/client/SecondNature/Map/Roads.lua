-- The road network, built from the same street lines the game's map draws.
--
-- A street's line stops at the edge of the street it joins, so an end is a
-- junction when it lies within half the other street's width (plus a little).
-- Lines that cross are junctions too. Everything here is plain geometry and can
-- be run outside the game.
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Roads = { ready = false, nodes = {}, edges = {}, streets = {}, grid = {}, maps = {} }

local CELL = 64
local SLACK = 2.5
local MERGE = 3
-- The overlap scan's units a step (Roads.builder): a candidate compared, a grid cell entered, a stretch moved in the sort or
-- merged. Each is a fixed amount of work: in standard Lua 5.1 a step of one unit costs under 200 instructions, the step's own cost
-- included, so a step of 40 stays under 8,000 (tests/map/map_provenance.lua asserts both, for 100 and 4,000 stretches of one pair,
-- and prints what it measured). The step that ends the scan also starts the search for connected parts: its
-- cost is in the 8,000 asserted.
Roads.OVERLAP_UNITS = 40

local function key(cx, cy) return cx * 100000 + cy end

local function bounds(x1, y1, x2, y2, pad)
    if x1 > x2 then x1, x2 = x2, x1 end
    if y1 > y2 then y1, y2 = y2, y1 end
    return math.floor((x1 - pad) / CELL), math.floor((x2 + pad) / CELL),
        math.floor((y1 - pad) / CELL), math.floor((y2 + pad) / CELL)
end

-- Walk the cells of each segment in column-major order. A diagonal can span
-- many cells on its own, so keep the position within the segment as well.
local function indexLine(line, pad, begin, visit)
    local pts, cum, i, entry = line.pts, line.cum, 0, nil
    local x, lastX, firstY, lastY, y
    return function()
        local left = 96
        while left > 0 do
            if not x then
                i = i + 1
                local o = i * 2
                if o >= #pts then
                    line.length = cum[i]
                    return true
                end
                local ax, ay, bx, by = pts[o - 1], pts[o], pts[o + 1], pts[o + 2]
                cum[i + 1] = cum[i] + Geom.dist(ax, ay, bx, by)
                entry = begin(i, ax, ay, bx, by)
                x, lastX, firstY, lastY = bounds(ax, ay, bx, by, pad)
                y = firstY
                left = left - 4
            end
            for cy = y, lastY do
                visit(key(x, cy), entry)
                left = left - 1
                if left <= 0 then y = cy + 1 return false end
            end
            x, y = x + 1, firstY
            if x > lastX then x = nil end
        end
        return false
    end
end

-- The engine uses the same two names to leave railways out of its road zones.
local RAIL = { "railroad", "branch line" }
function Roads.isRail(name)
    local lower = string.lower(name)
    for i = 1, #RAIL do if string.find(lower, RAIL[i], 1, true) then return true end end
    return false
end

function Roads.isHighway(street)
    if street.width >= 13 then return true end
    local n = street.name
    return string.find(n, "Highway", 1, true) ~= nil or string.find(n, "Hwy", 1, true) ~= nil or string.find(n, "Interstate", 1, true) ~= nil
        or string.find(n, "^KY%-%d") ~= nil or string.find(n, "^US%-%d") ~= nil or string.find(n, "^I%-%d") ~= nil
end

local function cross(ax, ay, bx, by, cx, cy, dx, dy)
    local rx, ry, sx, sy = bx - ax, by - ay, dx - cx, dy - cy
    local den = rx * sy - ry * sx
    if math.abs(den) < 1e-9 then return nil end
    local t = ((cx - ax) * sy - (cy - ay) * sx) / den
    local u = ((cx - ax) * ry - (cy - ay) * rx) / den
    if t < 0 or t > 1 or u < 0 or u > 1 then return nil end
    return ax + t * rx, ay + t * ry, t, u
end

-- Two segments run along each other when their directions differ by at most 15 degrees: a road
-- drawn again by another map keeps its direction, while a crossing, a T and a corner do not.
local PARALLEL = math.sin(math.rad(15))

-- How far, measured along the segment (ax, ay)-(bx, by), the segment (cx, cy)-(dx, dy) runs
-- within `reach` of it to either side: 0 for segments more than 15 degrees apart or of no
-- length. The side offset of the second segment changes linearly along the first, so the
-- stretch within reach is one interval, clipped to the part of the first both cover; it is
-- returned too, as its start and end along the first segment.
function Roads.alongside(ax, ay, bx, by, cx, cy, dx, dy, reach)
    local ux, uy, vx, vy = bx - ax, by - ay, dx - cx, dy - cy
    local la, lb = Geom.hypot(ux, uy), Geom.hypot(vx, vy)
    if la == 0 or lb == 0 then return 0 end
    ux, uy = ux / la, uy / la
    if math.abs(ux * vy - uy * vx) / lb > PARALLEL then return 0 end
    local s1, n1 = (cx - ax) * ux + (cy - ay) * uy, ux * (cy - ay) - uy * (cx - ax)
    local s2, n2 = (dx - ax) * ux + (dy - ay) * uy, ux * (dy - ay) - uy * (dx - ax)
    if s2 < s1 then s1, s2, n1, n2 = s2, s1, n2, n1 end
    local lo, hi = math.max(0, s1), math.min(la, s2)
    if n1 == n2 then
        if math.abs(n1) > reach then return 0 end
    else
        local k = (n2 - n1) / (s2 - s1)
        local e1, e2 = s1 + (-reach - n1) / k, s1 + (reach - n1) / k
        lo, hi = math.max(lo, math.min(e1, e2)), math.min(hi, math.max(e1, e2))
    end
    if hi <= lo then return 0 end
    return hi - lo, lo, hi
end

-- raw.maps holds shared directory names; each street has a numeric map index (nil when unknown).
-- raw = { { name=, width=, pts = { x1, y1, x2, y2, ... } }, ... }
-- Returns a step function: call until it returns true.
function Roads.builder(raw)
    local streets, segs, segGrid = {}, {}, {}
    local maps = raw.maps or {}
    local usedMaps, mapCount, maxWidth = {}, 0, 0
    local nodes, nodeGrid = {}, {}
    local edges, edgeGrid = {}, {}
    -- The first and last column and row of cells that hold any stretch (Roads.gridBounds): what lies outside them is empty.
    local gx0, gy0, gx1, gy1 = nil, nil, nil, nil

    local function addStreet(r)
        if #r.pts < 4 or Roads.isRail(r.name) then return end
        local s = { id = #streets + 1, name = r.name, lower = string.lower(r.name), width = math.max(r.width or 6, 2), pts = r.pts, cum = { 0 }, cuts = {}, map = maps[r.map] and r.map or nil }
        s.highway = Roads.isHighway(s)
        streets[s.id] = s
        maxWidth = math.max(maxWidth, s.width)
        if s.map and not usedMaps[s.map] then usedMaps[s.map], mapCount = true, mapCount + 1 end
        return indexLine(s, 12, function(i, ax, ay, bx, by)
            local seg = { street = s, i = i, ax = ax, ay = ay, bx = bx, by = by }
            segs[#segs + 1] = seg
            return seg
        end, function(k, seg)
            local list = segGrid[k]
            if not list then list = {} segGrid[k] = list end
            list[#list + 1] = seg
        end)
    end

    local function node(x, y)
        local cx, cy = math.floor(x / 8), math.floor(y / 8)
        local best, bestD = nil, MERGE
        for i = cx - 1, cx + 1 do
            for j = cy - 1, cy + 1 do
                local list = nodeGrid[key(i, j)]
                if list then
                    for n = 1, #list do
                        local d = Geom.dist(x, y, list[n].x, list[n].y)
                        if d <= bestD then best, bestD = list[n], d end
                    end
                end
            end
        end
        if best then return best end
        local n = { id = #nodes + 1, x = x, y = y, edges = {} }
        nodes[n.id] = n
        local k = key(cx, cy)
        nodeGrid[k] = nodeGrid[k] or {}
        table.insert(nodeGrid[k], n)
        return n
    end

    local function provenance(s, n)
        if s.map then
            if n.map and n.map ~= s.map then n.crossMap = true end
            n.map = n.map or s.map
        end
    end
    local function cut(s, at, n)
        provenance(s, n)
        s.cuts[#s.cuts + 1] = { at = at, node = n }
    end

    -- Streets of two known maps that run along each other (street.overlap), not map precedence or a
    -- claim about levels. Both streets remain. For each pair, the length over which their lines lie
    -- within the two half-widths of each other (where the paved widths meet), at most 15 degrees
    -- apart, is taken over their segments (Roads.alongside, measured along the lower id's street), each stretch of the
    -- lower id's street once however many passes of the other lie beside it (a street that doubles back).
    -- The pair overlaps when that length is at least half the shorter street, and longer than the two
    -- ends' join reach together (half a width plus SLACK each, the rule `ends` joins by), so that an
    -- end that runs on a little into the other street is a join. A crossing (more than 15 degrees),
    -- a T or a corner never counts; a merge that shares less than half the shorter street does not.
    -- Each candidate costs one unit, including repeats in adjacent grid cells; dense cells resume
    -- next step instead of comparing every pair in one frame. A street's segments are consecutive
    -- in segs, so a pair's stretches are all there when the scan leaves the lower id's street; they
    -- are then made one set (sorted by start, overlapping ones merged) in steps from the same budget:
    -- a unit moves one stretch in the sort or merges one.
    local oi, ox, oy, ox0, ox1, oy1, ol, oj, seen = 1, nil, nil, nil, nil, nil, nil, 1, {}
    -- The pairs of the street being scanned, in the order first met, and the street being finished.
    local shared, others, settling = {}, {}, nil
    local function byStart(r, q) return r[1] < q[1] end
    -- Does up to `units` of the finish; returns how many it did (at least one).
    local function settleStep(units)
        local st, used = settling, 0
        while used < units do
            local o = st.others[st.i]
            if not o then settling = nil return math.max(used, 1) end
            local list = st.shared[o]
            if not st.sorted then
                st.sort = st.sort or Sort.job(list, byStart)
                local finished, n = st.sort(units - used, false)
                used = used + math.max(n, 1)
                if finished then st.sorted, st.sort, st.j, st.along, st.from, st.to = true, nil, 1, 0, nil, nil end
            else
                local r = list[st.j]
                if r then
                    if st.to and r[1] <= st.to then
                        if r[2] > st.to then st.to = r[2] end
                    else
                        if st.to then st.along = st.along + (st.to - st.from) end
                        st.from, st.to = r[1], r[2]
                    end
                    st.j = st.j + 1
                else
                    if st.to then st.along = st.along + (st.to - st.from) end
                    local s = st.s
                    local reach = (s.width + o.width) / 2 + 2 * SLACK
                    if st.along >= math.min(s.length, o.length) / 2 and st.along > reach then s.overlap, o.overlap = true, true end
                    st.i, st.sorted = st.i + 1, false
                end
                used = used + 1
            end
        end
        return used
    end
    local function overlaps()
        if mapCount < 2 then return true end
        local units = Roads.OVERLAP_UNITS
        while units > 0 do
            if settling then
                units = units - settleStep(units)
            else
                units = units - 1
                local a = segs[oi]
                if not a then return true end
                if not ox then
                    local pad = (a.street.width + maxWidth) / 2
                    ox0, ox1, oy, oy1 = bounds(a.ax, a.ay, a.bx, a.by, pad)
                    ox = ox0
                end
                if not ol then ol, oj = segGrid[key(ox, oy)] or {}, 1 end
                local b = ol[oj]
                if b then
                    oj = oj + 1
                    local o = b.street
                    if o.id > a.street.id and a.street.map and o.map and a.street.map ~= o.map and not seen[b] then
                        seen[b] = true
                        local along, lo, hi = Roads.alongside(a.ax, a.ay, a.bx, a.by, b.ax, b.ay, b.bx, b.by, (a.street.width + o.width) / 2)
                        if along > 0 then
                            -- Where along the lower id's street, from its start.
                            local at = a.street.cum[a.i]
                            local list = shared[o]
                            if not list then list = {} shared[o] = list others[#others + 1] = o end
                            list[#list + 1] = { at + lo, at + hi }
                        end
                    end
                else
                    ol, ox = nil, ox + 1
                    if ox > ox1 then ox, oy = ox0, oy + 1 end
                    if oy > oy1 then
                        oi, ox, seen = oi + 1, nil, {}
                        if (not segs[oi] or segs[oi].street ~= a.street) and #others > 0 then
                            settling = { s = a.street, shared = shared, others = others, i = 1, sorted = false }
                            shared, others = {}, {}
                        end
                    end
                end
            end
        end
        return false
    end

    -- Segments were inserted in street order. Only later streets can be
    -- new crossings, even in a cell holding thousands from the same street.
    local function crossings(sa)
        local x, lastX, firstY, lastY = bounds(sa.ax, sa.ay, sa.bx, sa.by, 0)
        local seen, y, j = {}, firstY, 1
        return function()
            local units = 48
            while x <= lastX do
                local list = segGrid[key(x, y)]
                if list and list[#list].street.id > sa.street.id then
                    for i = j, #list do
                        local sb = list[i]
                        if sb.street.id > sa.street.id and not seen[sb] then
                            seen[sb] = true
                            local px, py, t, u = cross(sa.ax, sa.ay, sa.bx, sa.by, sb.ax, sb.ay, sb.bx, sb.by)
                            if px then
                                local n = node(px, py)
                                cut(sa.street, sa.street.cum[sa.i] + t * (sa.street.cum[sa.i + 1] - sa.street.cum[sa.i]), n)
                                cut(sb.street, sb.street.cum[sb.i] + u * (sb.street.cum[sb.i + 1] - sb.street.cum[sb.i]), n)
                                units = units - 6
                            end
                        end
                        units = units - 1
                        if units <= 0 then j = i + 1 return false end
                    end
                end
                j, y = 1, y + 1
                if y > lastY then x, y = x + 1, firstY end
                units = units - 1
                if units <= 0 then return false end
            end
            return true
        end
    end

    local function ends(s)
        local e, j, x, y, list = 1, 1, nil, nil, nil
        local best, bx, by, bt, bseg
        return function()
            if not list then
                local i = e == 1 and 1 or #s.pts - 1
                x, y = s.pts[i], s.pts[i + 1]
                list = segGrid[key(math.floor(x / CELL), math.floor(y / CELL))] or {}
                j, best, bseg = 1, nil, nil
            end
            for _ = 1, 40 do
                local seg = list[j]
                if not seg then
                    local joined
                    if bseg then
                        joined = node(bx, by)
                        local o = bseg.street
                        cut(o, o.cum[bseg.i] + bt * (o.cum[bseg.i + 1] - o.cum[bseg.i]), joined)
                    else
                        joined = node(x, y)
                    end
                    cut(s, e == 1 and 0 or s.length, joined)
                    e, list = e + 1, nil
                    return e > 2
                end
                if seg.street ~= s then
                    local r = seg.street.width / 2 + SLACK
                    if (seg.ax <= x + r or seg.bx <= x + r) and (seg.ax >= x - r or seg.bx >= x - r)
                        and (seg.ay <= y + r or seg.by <= y + r) and (seg.ay >= y - r or seg.by >= y - r) then
                        local d, px, py, t = Geom.project(x, y, seg.ax, seg.ay, seg.bx, seg.by)
                        if d <= r and (not best or d < best) then best, bx, by, bt, bseg = d, px, py, t, seg end
                    end
                end
                j = j + 1
            end
            return false
        end
    end

    local function addEdge(s, a, b, pts)
        provenance(s, a)
        provenance(s, b)
        pts[#pts + 1], pts[#pts + 2] = b.x, b.y
        local edge = { id = #edges + 1, a = a, b = b, street = s, pts = pts, cum = { 0 } }
        edges[edge.id] = edge
        a.edges[#a.edges + 1] = edge
        if b ~= a then b.edges[#b.edges + 1] = edge end
        local long = #pts / 2 - 1 > Roads.UNDER_INDEX
        if long then edge.cellSegs = {} end
        local x0, y0, x1, y1 = a.x, a.y, a.x, a.y
        local function segment(i, ax, ay, x, y)
            if x < x0 then x0 = x elseif x > x1 then x1 = x end
            if y < y0 then y0 = y elseif y > y1 then y1 = y end
            return i
        end
        local index = indexLine(edge, 0, segment, function(k, i)
            local list = edgeGrid[k]
            if not list then list = {} edgeGrid[k] = list end
            if list[#list] ~= edge then list[#list + 1] = edge end
            if long then
                local ids = edge.cellSegs[k]
                if not ids then ids = {} edge.cellSegs[k] = ids end
                ids[#ids + 1] = i
            end
        end)
        return function()
            if not index() then return false end
            local ex0, ex1, ey0, ey1 = bounds(x0, y0, x1, y1, 0)
            if not gx0 then gx0, gy0, gx1, gy1 = ex0, ey0, ex1, ey1
            else gx0, gy0, gx1, gy1 = math.min(gx0, ex0), math.min(gy0, ey0), math.max(gx1, ex1), math.max(gy1, ey1) end
            if long then edge.cx0, edge.cy0, edge.cx1, edge.cy1 = ex0, ey0, ex1, ey1 end
            return true
        end
    end

    -- Cuts are in order, so each interior street point is visited just once,
    -- even on a street split at thousands of junctions.
    local function byStartCut(a, b) return a.at < b.at end
    local function split(s)
        -- With only the two ends, ends() already put them in order.
        local sort = #s.cuts > 2 and Sort.job(s.cuts, byStartCut)
        local i, point, last, target, pts, index = 2, 2, s.cuts[1], nil, nil, nil
        local function indexEdge()
            if not index() then return false end
            index = nil
            if not s.cuts[i] then s.cuts = nil return true end
            return false
        end
        return function()
            if sort then
                local done, moves = sort(64, false)
                if not done then return false end
                sort, last = nil, s.cuts[1]
                if moves > 8 then return false end
            end
            if index then return indexEdge() end
            for _ = 1, 40 do
                if target then
                    if point >= #s.cum or s.cum[point] >= target.at - 0.5 then
                        index = addEdge(s, last.node, target.node, pts)
                        last, target = target, nil
                        return indexEdge()
                    end
                    if s.cum[point] > last.at + 0.5 then
                        pts[#pts + 1], pts[#pts + 2] = s.pts[point * 2 - 1], s.pts[point * 2]
                    end
                    point = point + 1
                else
                    local c = s.cuts[i]
                    if not c then s.cuts = nil return true end
                    if c.node ~= last.node then
                        target = c
                    elseif c.at - last.at > 12 then
                        -- Split a loop at its midpoint, then revisit its end.
                        local mid = (last.at + c.at) / 2
                        local mx, my = Roads.pointAlong(s.pts, s.cum, mid)
                        local m = node(mx, my)
                        if m ~= last.node then
                            target = { at = mid, node = m }
                            i = i - 1
                        else
                            last = c
                            i = i + 1
                            return false
                        end
                    end
                    if target then pts = { last.node.x, last.node.y } end
                    i = i + 1
                end
            end
            return false
        end
    end

    -- Flood each connected part in order. Count inspected edges and already
    -- assigned nodes as well, including the scan after the largest component.
    local part, size, biggest, stack, nextNode = 0, {}, nil, {}, 1
    local at, edge
    local function finish()
        for _ = 1, 128 do
            if at then
                local e = at.edges[edge]
                if e then
                    local o = e.a == at and e.b or e.a
                    if not o.part then o.part = part stack[#stack + 1] = o end
                    edge = edge + 1
                else
                    at = nil
                end
            elseif stack[1] then
                at, edge = table.remove(stack), 1
                size[part] = size[part] + 1
            else
                local n = nodes[nextNode]
                if not n or not n.part then
                    if part > 0 and (not biggest or size[part] > size[biggest]) then biggest = part end
                    if not n then
                        Roads.nodes, Roads.edges, Roads.streets, Roads.grid, Roads.main, Roads.parts = nodes, edges, streets, edgeGrid, biggest, size
                        Roads.gridBounds = gx0 and { gx0, gy0, gx1, gy1 } or nil
                        Roads.maps = maps
                        Roads.ready = true
                        return true
                    end
                    part = part + 1
                    size[part] = 0
                    n.part = part
                    stack[1] = n
                end
                nextNode = nextNode + 1
            end
        end
        return false
    end

    local phases = { { raw, addStreet }, { segs, crossings }, { streets, ends }, { streets, split } }
    local phase, i, current = 1, 1, nil
    return function()
        local p = phases[phase]
        if not p then
            if not overlaps() then return false end
            return finish()
        end
        if i > #p[1] then
            phase, i = phase + 1, 1
            return false
        end
        current = current or p[2](p[1][i])
        if not current or current() then current, i = nil, i + 1 end
        return false
    end
end

function Roads.build(raw)
    local step = Roads.builder(raw)
    while not step() do end
    return Roads
end

function Roads.mapOf(street)
    local name = street.map and Roads.maps[street.map]
    return name and string.lower(name) or nil
end

function Roads.pointAlong(pts, cum, at)
    if #cum < 2 then return pts[1], pts[2] end
    -- The first point at least `at` along (the last if none), by halving: cum only grows.
    local lo, hi = 2, #cum
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if at <= cum[mid] then hi = mid else lo = mid + 1 end
    end
    local i = lo
    local span = cum[i] - cum[i - 1]
    local t = span > 0 and Num.clamp((at - cum[i - 1]) / span, 0, 1) or 0
    local o = i * 2
    return pts[o - 3] + t * (pts[o - 1] - pts[o - 3]), pts[o - 2] + t * (pts[o] - pts[o - 2])
end

-- The nearest point of a stretch to (x, y): its distance, the point, and how far along the stretch it is. A short stretch is
-- projected onto whole (at most Roads.UNDER_INDEX segments). A long one has, for each cell, the segments whose box touches it
-- (edge.cellSegs, made with the roads), so the cells are looked at in rings round the cell of the point, from the first ring
-- that holds any of the stretch's, nearer first: a segment in no cell of rings 0 to r lies wholly outside that square of cells,
-- which the point is inside, so it is at least r cells (r * CELL) away; the look ends when the best found is no farther than
-- that, and the answer is the same as projecting onto every segment (the first of equal ones, as that does), at the cost of the
-- segments in the cells looked at, not of the stretch's length. Only the ring's cells that the stretch's own box holds are asked.
--
-- It is made as a scanner that can be stopped: `run(budget)` projects onto at most `budget` segments (a cell looked at is an
-- eighth of one), and says how many it used and whether it is done; where a cell holds thousands of segments (a street sampled
-- every hundredth of a tile) it goes on in the next call, with the same answer. Roads.onEdge is a scanner run to its end.
local CELL_WORK = 0.125
local function scanner(edge, x, y)
    local pts, cum = edge.pts, edge.cum
    local s = { done = false }
    local best, bi, bx, by, bt = nil, nil, nil, nil, nil
    -- A segment whose box is farther from the point than the best so far cannot be nearer (by more than rounding): not projected onto, which
    -- is a fifth of the work where thousands of segments are in one cell. The cut is a hair past the best, so that an equal one is still looked at.
    local cut = nil
    local function look(i)
        local o = i * 2
        local ax, ay, qx, qy = pts[o - 1], pts[o], pts[o + 1], pts[o + 2]
        if cut then
            local dx = (ax < qx and ax or qx) - x
            if dx < 0 then dx = x - (ax > qx and ax or qx) if dx < 0 then dx = 0 end end
            local dy = (ay < qy and ay or qy) - y
            if dy < 0 then dy = y - (ay > qy and ay or qy) if dy < 0 then dy = 0 end end
            if dx * dx + dy * dy > cut then return end
        end
        local d, px, py, t = Geom.project(x, y, ax, ay, qx, qy)
        if not best or d < best or (d == best and i < bi) then
            best, bi, bx, by, bt = d, i, px, py, t
            cut = d * d * (1 + 1e-9) + 1e-12
        end
    end
    local function finish()
        s.done = true
        s.d, s.x, s.y = best, bx, by
        s.at = best and cum[bi] + bt * (cum[bi + 1] - cum[bi]) or nil
    end
    local cellSegs = edge.cellSegs
    if not cellSegs then
        local i, n = 1, #pts / 2 - 1
        function s.run(budget)
            local used = 0
            while i <= n and used < budget do look(i) i, used = i + 1, used + 1 end
            if i > n then finish() return used, true end
            return used, false
        end
        return s
    end
    local cx, cy = math.floor(x / CELL), math.floor(y / CELL)
    local x0, y0, x1, y1 = edge.cx0, edge.cy0, edge.cx1, edge.cy1
    local first = math.max(x0 - cx, cx - x1, y0 - cy, cy - y1, 0)
    local last = math.max(cx - x0, x1 - cx, cy - y0, y1 - cy, first)
    local did = {}
    local r, cells, ci, list, m = first, nil, 1, nil, 1
    -- The cells of ring r that the stretch's box holds.
    local function ring(r)
        local out = {}
        local xa, xb = math.max(cx - r, x0), math.min(cx + r, x1)
        if cy - r >= y0 and cy - r <= y1 then for i = xa, xb do out[#out + 1] = key(i, cy - r) end end
        if r > 0 then
            if cy + r >= y0 and cy + r <= y1 then for i = xa, xb do out[#out + 1] = key(i, cy + r) end end
            local ya, yb = math.max(cy - r + 1, y0), math.min(cy + r - 1, y1)
            if cx - r >= x0 and cx - r <= x1 then for j = ya, yb do out[#out + 1] = key(cx - r, j) end end
            if cx + r >= x0 and cx + r <= x1 then for j = ya, yb do out[#out + 1] = key(cx + r, j) end end
        end
        return out
    end
    function s.run(budget)
        local used = 0
        while true do
            if list then
                while m <= #list and used < budget do
                    local seg = list[m]
                    m = m + 1
                    -- Every entry of a list is charged, one already looked at too (a segment is in every cell its box touches): an eighth of a segment.
                    if did[seg] then used = used + CELL_WORK else did[seg] = true look(seg) used = used + 1 end
                end
                if m <= #list then return used, false end
                list = nil
            end
            if not cells then cells, ci = ring(r), 1 end
            if ci <= #cells then
                list, m = cellSegs[cells[ci]], 1
                ci = ci + 1
                used = used + CELL_WORK
            else
                -- The ring is done: what is left is at least r cells away.
                if (best and best <= r * CELL) or r >= last then
                    if not best then
                        -- Nothing in any cell (not expected): every segment, so that the answer is still the exact one.
                        local i, n = 1, #pts / 2 - 1
                        while i <= n do look(i) i = i + 1 end
                    end
                    finish()
                    return used, true
                end
                r, cells = r + 1, nil
            end
            if used >= budget and not list then return used, false end
        end
    end
    return s
end

function Roads.onEdge(edge, x, y)
    local s = scanner(edge, x, y)
    s.run(math.huge)
    return s.d, s.x, s.y, s.at
end

-- Nearest places on the network: the closest few edges, always including one on
-- the main network when it is within reach. `nearJob` is that as a job: `step()` does at most
-- Roads.NEAR_STEP segments' worth of looking (a stretch is scanned a cell at a time; one dense cell in several steps) and is true when
-- done, with `hits` then there; the answer is the same as one call's. Roads.near runs it to the end.
Roads.NEAR_STEP = 120
function Roads.nearJob(x, y, limit, reach)
    limit, reach = limit or 3, reach or 1500
    local cx, cy = math.floor(x / CELL), math.floor(y / CELL)
    -- Only what can be answered is kept while looking: the `limit` nearest (by insertion into a short list, so that the end is not a sort of every
    -- stretch found) and, apart, the nearest on the main network.
    local seen, kept, main = {}, {}, nil
    local rings = math.ceil(reach / CELL)
    local grid = Roads.grid
    local job = { hits = nil }
    -- No ring past the farthest column or row that holds any stretch has anything in it.
    if Roads.gridBounds then
        local b = Roads.gridBounds
        rings = math.min(rings, math.max(cx - b[1], b[3] - cx, cy - b[2], b[4] - cy, 0))
    else
        rings = 0
    end
    -- The cells of a ring one at a time, in the order the square of cells was walked in (a column at a time, a row up), and only those in the
    -- columns and rows that hold any stretch (Roads.gridBounds): where it is, so that a ring of a hundred cells is not a table of a hundred.
    local bounds = Roads.gridBounds
    local gx0, gy0, gx1, gy1 = 0, 0, -1, -1
    if bounds then gx0, gy0, gx1, gy1 = bounds[1], bounds[2], bounds[3], bounds[4] end
    local ri, rj, rje, rib, span, pair = 0, 0, 0, -1, false, 0
    local function setColumn(ring)
        if ring == 0 or ri == cx - ring or ri == cx + ring then
            span, rj, rje = true, math.max(cy - ring, gy0), math.min(cy + ring, gy1)
        else
            span, pair = false, 1
        end
    end
    local function startRing(ring)
        ri, rib = math.max(cx - ring, gx0), math.min(cx + ring, gx1)
        setColumn(ring)
    end
    local function nextCell(ring)
        while ri <= rib do
            if span then
                if rj <= rje then
                    local k = key(ri, rj)
                    rj = rj + 1
                    return k
                end
            else
                if pair == 1 then
                    pair = 2
                    if cy - ring >= gy0 and cy - ring <= gy1 then return key(ri, cy - ring) end
                end
                if pair == 2 then
                    pair = 3
                    if cy + ring >= gy0 and cy + ring <= gy1 then return key(ri, cy + ring) end
                end
            end
            ri = ri + 1
            setColumn(ring)
        end
        return nil
    end
    local ring, inRing, list, li, scan = 0, false, nil, 1, nil
    local function finish()
        -- The nearest, and those within 12 tiles of it among the `limit` nearest, and the nearest on the main network.
        local out = {}
        for i = 1, #kept do
            if i == 1 or kept[i].d <= kept[1].d + 12 then out[#out + 1] = kept[i] end
        end
        if main and not Tables.indexOf(out, main) then out[#out + 1] = main end
        job.hits = out
        return true
    end
    function job.step()
        if job.hits then return true end
        local used, budget = 0, Roads.NEAR_STEP
        while used < budget do
            if scan then
                local spent, done = scan.run(budget - used)
                used = used + spent
                if not done then return false end
                local edge = scan.edge
                if scan.d <= reach then
                    local hit = { edge = edge, d = scan.d, x = scan.x, y = scan.y, at = scan.at }
                    local n = #kept
                    if n < limit or hit.d < kept[n].d then
                        local lo, hi = 1, n + 1
                        while lo < hi do
                            local mid = math.floor((lo + hi) / 2)
                            if kept[mid].d <= hit.d then lo = mid + 1 else hi = mid end
                        end
                        table.insert(kept, lo, hit)
                        if n >= limit then table.remove(kept) end
                    end
                    if edge.a.part == Roads.main and (not main or scan.d < main.d) then main = hit end
                end
                scan = nil
            elseif list and li <= #list then
                local edge = list[li]
                li = li + 1
                -- Every entry is charged, one already seen too (a stretch is in every cell it crosses): an eighth of a segment.
                used = used + CELL_WORK
                if not seen[edge.id] then
                    seen[edge.id] = true
                    scan = scanner(edge, x, y)
                    scan.edge = edge
                end
            else
                local k = inRing and nextCell(ring)
                if k then
                    list, li = grid[k], 1
                    used = used + CELL_WORK
                else
                    if inRing then
                        -- Anything in a later ring is at least this far away, so it is out of the answer when that is more than 12 beyond the nearest, or
                        -- no nearer than the farthest of the `limit` kept; and it is not the nearest on the main network when that is found and nearer.
                        local reach_ = ring * CELL
                        local best = kept[1]
                        local settled = best and (reach_ > best.d + 12 or (#kept >= limit and reach_ >= kept[#kept].d))
                        if (settled and main and reach_ > main.d) or ring >= rings then return finish() end
                        ring = ring + 1
                    end
                    inRing, list = true, nil
                    startRing(ring)
                end
            end
        end
        return false
    end
    return job
end

function Roads.near(x, y, limit, reach)
    local job = Roads.nearJob(x, y, limit, reach)
    while not job.step() do end
    return job.hits
end

-- Tiles per second a car keeps on each width, used to prefer faster roads before
-- anything has been learned from real driving.
function Roads.speed(street)
    if street.width >= 13 then return 22 end
    if street.width >= 8 then return 16 end
    if street.width >= 5 then return 12 end
    return 8
end

-- The speed the learned driving pace stands for: the speed of the middle width class of Roads.speed
-- (width 5 to 7), a choice, not a measurement. The time of a road driven is its length as the time
-- takes it, REFERENCE_SPEED / Roads.speed tiles for a tile (the speeds the fast objective prices a
-- stretch with, edgeCost), at that pace; the pace is learned in the same units (Vehicles.tick). The
-- objective also adds 6 a stretch where the time adds Route.TURN_SECONDS a road, so the two agree on
-- speeds, not on that.
Roads.REFERENCE_SPEED = 12

-- A place whose danger cannot be read is not a safe place.
local UNKNOWN_RISK = 0.5
local samples = 0

-- How an edge stands with the player's no-go areas: "hard" when it passes through one
-- never to be entered, "soft" through one to avoid if possible, false otherwise.
-- Worked out once for each edge and each calculation (opts.areaMemo).
-- Whether any of segments `first` to `last` of an edge is within the circle of an area: the one test of whether an area
-- marks a stretch (Roads.inArea, which prices it whole). A caller that must bound its work takes the segments in parts.
function Roads.areaHit(edge, a, first, last)
    for i = first, last do
        local o = i * 2
        if Geom.project(a.x, a.y, edge.pts[o - 1], edge.pts[o], edge.pts[o + 1], edge.pts[o + 2]) <= a.r then return true end
    end
    return false
end

function Roads.inArea(edge, areas, memo)
    local known = memo and memo[edge.id]
    if known ~= nil then return known end
    local found = false
    for _, a in ipairs(areas) do
        if Roads.areaHit(edge, a, 1, #edge.pts / 2 - 1) then
            if a.hard then found = "hard" break end
            found = "soft"
        end
    end
    if memo then memo[edge.id] = found end
    return found
end

local function edgeCost(edge, opts)
    if opts.avoid and opts.avoid[edge.id] then return nil end
    local area = opts.areas and #opts.areas > 0 and Roads.inArea(edge, opts.areas, opts.areaMemo)
    if area == "hard" then return nil end
    local cost = edge.length
    if opts.objective == "fast" then cost = edge.length * 22 / Roads.speed(edge.street) + 6
    -- Half the time it takes and half the distance.
    elseif opts.objective == "balanced" then cost = (edge.length * 22 / Roads.speed(edge.street) + 6 + edge.length) / 2
    elseif opts.objective == "quiet" and (opts.risk or opts.sighted) then
        -- Two layers, kept apart: what the map was baked with (a place it cannot be read for
        -- is not a safe place), and the zombies the player has seen (opts.sighted, aged). They
        -- add as independent causes of danger: either one alone, or both.
        -- With the map's layer off, nothing says a place nobody saw is safe: sightings are
        -- only ever recorded where zombies were, never "seen and empty". So unseen ground keeps
        -- the unknown weight, and what was seen only adds to it.
        local risk = opts.risk and 0 or UNKNOWN_RISK
        if opts.risk then
            if edge.risk == nil then
                local steps, sum = math.max(1, math.floor(edge.length / 60)), 0
                for i = 0, steps do
                    local px, py = Roads.pointAlong(edge.pts, edge.cum, edge.length * i / steps)
                    samples = samples + 1
                    sum = sum + (opts.risk(px, py) or UNKNOWN_RISK)
                end
                edge.risk = sum / (steps + 1)
            end
            risk = edge.risk
        end
        if opts.sighted then
            local seen = opts.sightMemo and opts.sightMemo[edge.id]
            if not seen then
                -- The same points along the stretch; where nothing was seen counts nothing.
                local steps, sum = math.max(1, math.floor(edge.length / 60)), 0
                for i = 0, steps do
                    local px, py = Roads.pointAlong(edge.pts, edge.cum, edge.length * i / steps)
                    sum = sum + (opts.sighted(px, py) or 0)
                end
                seen = sum / (steps + 1)
                if opts.sightMemo then opts.sightMemo[edge.id] = seen end
            end
            risk = 1 - (1 - risk) * (1 - seen)
        end
        cost = edge.length * (1 + 6 * risk)
    end
    if opts.avoidHighways and edge.street.highway then cost = cost * 4 end
    -- The player's own word on a road: costs, never rules (those are opts.avoid).
    if opts.soft and opts.soft[edge.id] then cost = cost * 4 end
    if area == "soft" then cost = cost * 4 end
    if opts.prefer and opts.prefer[edge.id] then cost = cost * 0.5 end
    return cost
end

-- Whether a stretch may be driven at all under the player's rules (not a never road or area).
function Roads.allowed(edge, opts) return edgeCost(edge, opts) ~= nil end

local function heapPush(heap, cost, node)
    local i = #heap + 1
    heap[i] = { cost, node }
    while i > 1 do
        local p = math.floor(i / 2)
        if heap[p][1] <= heap[i][1] then break end
        heap[p], heap[i] = heap[i], heap[p]
        i = p
    end
end

local function heapPop(heap)
    local top, last = heap[1], #heap
    heap[1] = heap[last]
    heap[last] = nil
    last = last - 1
    local i = 1
    while true do
        local l, r, m = i * 2, i * 2 + 1, i
        if l <= last and heap[l][1] < heap[m][1] then m = l end
        if r <= last and heap[r][1] < heap[m][1] then m = r end
        if m == i then return top end
        heap[m], heap[i] = heap[i], heap[m]
        i = m
    end
end

-- A place on the network a search may start from or end at.
--   point: somewhere on an edge, plus the off-road distance to reach it
--   node:  exactly one junction (used when a road section must be driven)
-- A point with `dir` (1 from the edge's end a towards b, 2 the other way) is the end of a
-- chosen part of a stretch: a search that starts there goes on in that direction only, and
-- one that ends there arrives travelling that way, so the part is never driven back first.
local OFFROAD = 3
local function seedsFor(place, opts, role)
    if place.node then return { { node = place.node, cost = 0 } } end
    local seeds = {}
    for _, hit in ipairs(place.hits) do
        local base = edgeCost(hit.edge, opts)
        if base then
            local perTile = base / math.max(hit.edge.length, 0.01)
            local off = hit.d * OFFROAD
            local viaA, viaB = true, true
            if hit.dir then
                -- The end the road runs on to: b when going 1. A search arrives from the other.
                local onTo = hit.dir == 1
                if role == "end" then onTo = not onTo end
                viaA, viaB = not onTo, onTo
            end
            if viaA then seeds[#seeds + 1] = { node = hit.edge.a, cost = off + hit.at * perTile, hit = hit } end
            if viaB then seeds[#seeds + 1] = { node = hit.edge.b, cost = off + (hit.edge.length - hit.at) * perTile, hit = hit } end
        end
    end
    return seeds
end

-- Explicit policy, in the objective's cost units; these are not measured delays.
local turnNames = { "straight", "slight", "turn", "sharp", "uturn" }
-- The rules as given, read without throwing: the rules, whether any is in force and a key for
-- signatures; or nil and why they cannot be read (Route refuses such a plan before it lets go
-- of anything).
function Roads.checkTurns(value)
    local t, active, key = {}, false, {}
    if value == nil then value = {} end
    if type(value) ~= "table" then return nil, "invalid turn options" end
    for _, name in ipairs(turnNames) do
        local n = value[name]
        if n == nil then n = 0 end
        if not (type(n) == "number" and n >= 0 and n < math.huge) then return nil, "invalid turn cost: " .. name end
        t[name], key[#key + 1] = n, string.format("%.17g", n)
        active = active or n > 0
    end
    if not (value.noUturn == nil or type(value.noUturn) == "boolean") then return nil, "invalid noUturn" end
    t.noUturn = value.noUturn == true
    return t, active or t.noUturn, table.concat(key, ",") .. tostring(t.noUturn)
end
function Roads.turnOptions(value)
    local t, active, key = Roads.checkTurns(value)
    assert(t, active)
    return t, active, key
end

-- Endpoint tangents, not the chord of a curved stretch. Direction is 1 a->b, 2 b->a.
local function tangent(e, dir, arriving)
    local p, n = e.pts, #e.pts
    if (dir == 1) == arriving then
        local sign = dir == 1 and 1 or -1
        return (p[n - 1] - p[n - 3]) * sign, (p[n] - p[n - 2]) * sign
    end
    local sign = dir == 1 and 1 or -1
    return (p[3] - p[1]) * sign, (p[4] - p[2]) * sign
end

-- The direction along a stretch at the place `at` along it, going `dir`: a tile either side, so a
-- stop part-way along a bend is left in the direction of the road there, not of its ends.
local function tangentAt(e, at, dir)
    local ax, ay = Roads.pointAlong(e.pts, e.cum, math.max(at - 1, 0))
    local bx, by = Roads.pointAlong(e.pts, e.cum, math.min(at + 1, e.length))
    if ax == bx and ay == by then return tangent(e, dir, false) end
    local sign = dir == 1 and 1 or -1
    return (bx - ax) * sign, (by - ay) * sign
end

-- The class of the absolute change of heading from one direction to another.
local function classify(ax, ay, bx, by)
    local norm = math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by))
    local cosine = norm > 0 and (ax * bx + ay * by) / norm or 1
    local angle = math.acos(Num.clamp(cosine, -1, 1)) * 180 / math.pi
    return angle <= 15 and "straight" or angle <= 45 and "slight" or angle <= 120 and "turn" or angle <= 165 and "sharp" or "uturn"
end

-- What going on along `edge` in `dir` costs after `incoming`: a stretch and direction arriving at the
-- junction, or a heading { vx, vy } with no stretch (the vehicle's own, or the one a stop was reached
-- with). Turning back onto the stretch arrived by is a U-turn; under noUturn it is refused at a
-- junction, but not at a stop (`atStop`), where turning round is allowed and costs `uturn`.
local function turnCost(incoming, edge, dir, turns, atStop)
    if not incoming then return 0 end
    if incoming.edge == edge and incoming.dir ~= dir then
        if turns.noUturn and not atStop then return nil end
        return turns.uturn
    end
    local ax, ay
    if incoming.vx then ax, ay = incoming.vx, incoming.vy else ax, ay = tangent(incoming.edge, incoming.dir, true) end
    local bx, by = tangent(edge, dir, false)
    return turns[classify(ax, ay, bx, by)]
end

-- States identify the junction and arriving stretch/direction, a heading with no stretch, or an unknown
-- heading; a state at the start that is a stop is one of its own (turning round is allowed there).
-- Relaxation and traceback each consume one work unit, including at a junction with many incident stretches.
-- A place exactly on a road end or junction keeps every stretch near it (a start at the end of a road also
-- reaches a road beside it); a start is a stop unless it is a chosen part's end (`hit.dir`) or the end of a
-- road kept as it was (`from.boundary`, Route's approach-only), which goes on as a junction does.
-- `out.found.uturn` says whether the way found turns back along the stretch it came by where that is not a
-- stop (what noUturn refuses): Roads.routeJob blames the ban only for a way that does that.
local function turnSearcher(from, to, opts, turns)
    local inc = from.incoming
    -- The way the start is travelled, as a direction at the start point: a heading as it is; the stretch
    -- arrived by at the place on it nearest the start where the start lies on it, else at its arriving end.
    local heading = nil
    if inc and inc.vx then heading = inc
    elseif inc then
        local hx, hy
        for _, h in ipairs(from.hits or {}) do
            if h.edge == inc.edge and not hx then hx, hy = tangentAt(h.edge, h.at, inc.dir) end
        end
        if not hx then hx, hy = tangent(inc.edge, inc.dir, true) end
        heading = { vx = hx, vy = hy }
    end
    -- Leaving the start along a stretch it lies on, part-way along (not at a junction): back along the stretch
    -- arrived by is a U-turn, allowed at a stop; onto any other stretch near it, the change of heading is
    -- priced against the way the start was reached, so turning round cannot be had free through a road
    -- beside it. Going on the way it was going costs nothing (no junction is passed). A chosen part's
    -- end (`hit.dir`) goes on the way it was driven, and is not charged. At the end of a road kept as it was
    -- (`from.boundary`) turning back along it is what noUturn refuses (nil), and going straight on is charged
    -- as at a junction. The second value says whether it turned back where that is not a stop.
    local function departCost(hit, dir)
        if not inc or not hit or hit.dir then return 0, false end
        if inc.edge == hit.edge then
            if inc.dir == dir then return 0, false end
            if from.boundary then
                if turns.noUturn then return nil, false end
                return turns.uturn, true
            end
            return turns.uturn, false
        end
        local bx, by = tangentAt(hit.edge, hit.at, dir)
        local class = classify(heading.vx, heading.vy, bx, by)
        -- Straight on is free part-way along a road; from a start on a junction it passes the junction, and is charged there.
        local atJunction = hit.d <= 0.01 and (hit.at <= 0.01 or hit.at >= hit.edge.length - 0.01)
        if class == "straight" and not from.boundary and not atJunction then return 0, false end
        return turns[class], false
    end
    local starts, ends = seedsFor(from, opts, "start"), seedsFor(to, opts, "end")
    local out, heap, best, came, closed, states = {}, {}, {}, {}, {}, {}
    if #starts == 0 or #ends == 0 then return function() return true end, out end
    local gx, gy, slack = to.x or to.node.x, to.y or to.node.y, 0
    for _, seed in ipairs(ends) do
        slack = math.max(slack, Geom.dist(seed.node.x, seed.node.y, gx, gy) - seed.cost)
    end
    local floor = 1
    if opts.prefer then for _ in pairs(opts.prefer) do floor = 0.5 break end end
    local function bound(n) return math.max(0, Geom.dist(n.x, n.y, gx, gy) - slack) * floor end
    local function state(node, incoming, atStop)
        local key = (atStop and "s" or "n") .. node.id .. (incoming and (incoming.vx and "/v" or ("/" .. incoming.edge.id .. "/" .. incoming.dir)) or "")
        if not states[key] then states[key] = { id = key, node = node, incoming = incoming, atStop = atStop or nil } end
        return states[key]
    end
    -- How a start seed arrives at its junction: along its stretch when it drives some of it; else (the
    -- start is at that junction) by the stretch arrived on when that ends there, or with the heading the
    -- start was reached with (nil when that is not known).
    local function arrival(seed)
        if seed.hit then
            local h = seed.hit
            local distance = seed.node == h.edge.a and h.at or h.edge.length - h.at
            if distance > 0.01 then return { edge = h.edge, dir = seed.node == h.edge.b and 1 or 2 } end
        end
        if inc and not inc.vx and (inc.dir == 1 and inc.edge.b or inc.edge.a) == seed.node then return inc end
        return heading
    end
    -- How an end seed leaves its junction: along its stretch when it drives some of it; at the junction itself,
    -- in a chosen part's direction (a part that begins there), else as the target place says (a required road's
    -- entry), else not at all (a stop there).
    local function departure(seed)
        if seed.hit then
            local h = seed.hit
            local distance = seed.node == h.edge.a and h.at or h.edge.length - h.at
            if distance > 0.01 then return { edge = h.edge, dir = seed.node == h.edge.a and 1 or 2 } end
            if h.dir then return { edge = h.edge, dir = h.dir } end
        end
        return to.outgoing
    end
    for _, seed in ipairs(starts) do
        -- A seed that drives part of its stretch pays for the way it leaves the start; one at its junction
        -- already is a start that is a stop, unless it is a chosen part's end or a kept road's end.
        local h, atStop, extra, back = seed.hit, false, 0, nil
        if h then
            local distance = seed.node == h.edge.a and h.at or h.edge.length - h.at
            if distance > 0.01 then extra, back = departCost(h, seed.node == h.edge.b and 1 or 2)
            else atStop = not h.dir and not from.boundary end
        end
        if extra then
            seed.cost, seed.uturn = seed.cost + extra, back
            local n = state(seed.node, arrival(seed), atStop)
            if not best[n.id] or seed.cost < best[n.id] then
                best[n.id], came[n.id] = seed.cost, { seed = seed }
                heapPush(heap, seed.cost + bound(seed.node), n)
            end
        end
    end
    local finish, finishState, finishCost, direct
    if from.hits and to.hits then
        for _, a in ipairs(from.hits) do for _, b in ipairs(to.hits) do
            -- Along the stretch from one to the other; where both are at the same place (a chosen part that begins at the
            -- stop) it can be either way, so a part to be driven westward from a stop is not taken for an eastward one.
            local first, last = b.at >= a.at and 1 or 2, b.at >= a.at and 1 or 2
            if math.abs(b.at - a.at) <= 0.01 then first, last = 1, 2 end
            for dir = first, last do
                if a.edge == b.edge and (not a.dir or a.dir == dir) and (not b.dir or b.dir == dir) then
                    local c = edgeCost(a.edge, opts)
                    -- A zero-length connector at a via boundary must still price the join.
                    local extra, back = departCost(a, dir)
                    if c and extra then
                        local cost = (a.d + b.d) * OFFROAD + math.abs(a.at - b.at) * c / math.max(a.edge.length, 0.01) + extra
                        if not direct or cost < direct.cost then direct = { cost = cost, h1 = a, h2 = b, uturn = back } end
                    end
                end
            end
        end end
    end
    local current, index, goalIndex, tracing, back, chain, reverseIndex, finishBack, turnedBack
    -- Whether going on along `edge` in `dir` from a state turns back along the stretch it came by, not at a stop.
    local function turnsBack(st, edge, dir)
        local i = st.incoming
        return i ~= nil and not st.atStop and i.edge == edge and i.dir ~= dir
    end
    local function conclude()
        if direct and (not finishCost or direct.cost <= finishCost) then
            out.found = { cost = direct.cost, direct = direct, uturn = direct.uturn or nil }
            return true
        end
        if not finish then return true end
        tracing, back, chain, turnedBack = finishState, {}, {}, finishBack
        return false
    end
    return function()
        for _ = 1, 12 do
            if tracing then
                local c = came[tracing.id]
                if c.edge then
                    back[#back + 1], tracing = c, c.prev
                    turnedBack = turnedBack or c.uturn
                else
                    reverseIndex = reverseIndex or #back
                    if reverseIndex > 0 then
                        local b = back[reverseIndex]
                        chain[#chain + 1] = { edge = b.edge, from = b.from }
                        reverseIndex = reverseIndex - 1
                    else
                        out.found = { cost = finishCost, chain = chain, startSeed = c.seed, endSeed = finish, uturn = (turnedBack or c.seed.uturn) or nil }
                        return true
                    end
                end
            elseif current then
                local n = current.node
                if goalIndex <= #ends then
                    local g = ends[goalIndex]
                    goalIndex = goalIndex + 1
                    if g.node == n then
                        local dep = departure(g)
                        local extra = 0
                        if dep then extra = turnCost(current.incoming, dep.edge, dep.dir, turns, current.atStop) end
                        if extra and (not finishCost or best[current.id] + g.cost + extra < finishCost) then
                            finish, finishState, finishCost = g, current, best[current.id] + g.cost + extra
                            finishBack = dep and turnsBack(current, dep.edge, dep.dir) or nil
                        end
                    end
                elseif index <= #n.edges then
                    local e = n.edges[index]
                    index = index + 1
                    local dir = e.a == n and 1 or 2
                    local extra = turnCost(current.incoming, e, dir, turns, current.atStop)
                    if extra then
                        local c = edgeCost(e, opts)
                        if c then
                            local node = dir == 1 and e.b or e.a
                            local key = "n" .. node.id .. "/" .. e.id .. "/" .. dir
                            local o = states[key]
                            local cost = best[current.id] + c + extra
                            if not closed[key] and (not best[key] or cost < best[key]) then
                                o = o or state(node, { edge = e, dir = dir }, false)
                                best[o.id], came[o.id] = cost, { edge = e, from = n, prev = current, uturn = turnsBack(current, e, dir) or nil }
                                heapPush(heap, cost + bound(o.node), o)
                            end
                        end
                    end
                else current = nil end
            else
                if #heap == 0 then return conclude() end
                local top = heapPop(heap)
                if (finishCost and top[1] >= finishCost) or (direct and top[1] >= direct.cost) then return conclude() end
                if not closed[top[2].id] then
                    current, index, goalIndex = top[2], 1, 1
                    closed[current.id] = true
                end
            end
        end
        return false
    end, out
end

-- Dijkstra with a straight-line bound, a few junctions per step. The bound is scaled
-- by the cheapest possible cost per tile, so it never overestimates.
-- Returns step, which returns true when finished, and a table that then holds `found`.
local function searcher(from, to, opts)
    local turns, active = Roads.turnOptions(opts.turns)
    -- `opts.directed`: the directed search even with no rule in force (Roads.routeJob's question without the ban, which
    -- has to say whether its way turns back, and works in steps to the end).
    if active or opts.directed then return turnSearcher(from, to, opts, turns) end
    local out = {}
    local starts, ends = seedsFor(from, opts, "start"), seedsFor(to, opts, "end")
    if #starts == 0 or #ends == 0 then return function() return true end, out end
    local goal, gx, gy, slack = {}, to.x or to.node.x, to.y or to.node.y, 0
    for _, s in ipairs(ends) do
        if not goal[s.node.id] or s.cost < goal[s.node.id].cost then goal[s.node.id] = s end
        slack = math.max(slack, Geom.dist(s.node.x, s.node.y, gx, gy) - s.cost)
    end
    -- Every cost is at least a tile a tile, except on a road the player prefers, which
    -- costs half: the bound shrinks with it, or it would skip the preferred way.
    local floor = 1
    if opts.prefer then for _ in pairs(opts.prefer) do floor = 0.5 break end end
    local function bound(n) return math.max(0, Geom.dist(n.x, n.y, gx, gy) - slack) * floor end
    local best, came, heap, closed = {}, {}, {}, {}
    for _, s in ipairs(starts) do
        if not best[s.node.id] or s.cost < best[s.node.id] then
            best[s.node.id] = s.cost
            came[s.node.id] = { seed = s }
            heapPush(heap, s.cost + bound(s.node), s.node)
        end
    end
    local finish, finishCost = nil, nil
    -- Both ends on one stretch of road, with no junction in between.
    local direct = nil
    if from.hits and to.hits then
        for _, h1 in ipairs(from.hits) do
            for _, h2 in ipairs(to.hits) do
                -- Along the edge from one to the other, which way that is, and whether either
                -- end of a chosen part allows it.
                local way = h2.at >= h1.at and 1 or 2
                if h1.edge == h2.edge and (not h1.dir or h1.dir == way) and (not h2.dir or h2.dir == way) then
                    local c = edgeCost(h1.edge, opts)
                    if c then
                        local cost = (h1.d + h2.d) * OFFROAD + math.abs(h1.at - h2.at) * c / math.max(h1.edge.length, 0.01)
                        if not direct or cost < direct.cost then direct = { cost = cost, h1 = h1, h2 = h2 } end
                    end
                end
            end
        end
    end
    local function conclude()
        if direct and (not finishCost or direct.cost <= finishCost) then
            out.found = { cost = direct.cost, direct = direct }
        elseif finish then
            local back, n = {}, finish.node
            while came[n.id].edge do
                back[#back + 1] = came[n.id]
                n = came[n.id].from
            end
            local chain = {}
            for i = #back, 1, -1 do chain[#chain + 1] = { edge = back[i].edge, from = back[i].from } end
            out.found = { cost = finishCost, chain = chain, startSeed = came[n.id].seed, endSeed = finish }
        end
        return true
    end
    local function step()
        local before = samples
        for _ = 1, 12 do
            -- Reading how dangerous a road is costs more than the rest together.
            if samples - before > 8 then return false end
            if #heap == 0 then return conclude() end
            local top = heapPop(heap)
            local n = top[2]
            if finishCost and top[1] >= finishCost then return conclude() end
            if not closed[n.id] then
                closed[n.id] = true
                local g = goal[n.id]
                if g and (not finishCost or best[n.id] + g.cost < finishCost) then finish, finishCost = g, best[n.id] + g.cost end
                for _, e in ipairs(n.edges) do
                    local o = e.a == n and e.b or e.a
                    if not closed[o.id] then
                        local c = edgeCost(e, opts)
                        if c then
                            local cost = best[n.id] + c
                            if not best[o.id] or cost < best[o.id] then
                                best[o.id] = cost
                                came[o.id] = { edge = e, from = n }
                                heapPush(heap, cost + bound(o), o)
                            end
                        end
                    end
                end
            end
        end
        return false
    end
    return step, out
end

local function emit(out, x, y)
    local n = #out.pts
    if n >= 2 and Geom.dist(out.pts[n - 1], out.pts[n], x, y) < 0.01 then return end
    if n >= 2 then out.length = out.length + Geom.dist(out.pts[n - 1], out.pts[n], x, y) end
    out.pts[n + 1], out.pts[n + 2] = x, y
end

-- Appends part of an edge between two positions measured from its `a` end.
local function emitEdge(out, edge, from, to)
    local index = #out.pts / 2 + 1
    local x, y = Roads.pointAlong(edge.pts, edge.cum, from)
    emit(out, x, y)
    if from <= to then
        for i = 1, #edge.cum do
            if edge.cum[i] > from and edge.cum[i] < to then emit(out, edge.pts[i * 2 - 1], edge.pts[i * 2]) end
        end
    else
        for i = #edge.cum, 1, -1 do
            if edge.cum[i] < from and edge.cum[i] > to then emit(out, edge.pts[i * 2 - 1], edge.pts[i * 2]) end
        end
    end
    x, y = Roads.pointAlong(edge.pts, edge.cum, to)
    emit(out, x, y)
    local last = out.roads[#out.roads]
    if math.abs(from - to) > 0.01 then
        if last and last.street == edge.street then last.to = #out.pts / 2
        else out.roads[#out.roads + 1] = { street = edge.street, from = math.max(index - 1, 1), to = #out.pts / 2 } end
        out.edges[edge.id] = true
        if out.turnAware then out.arrival = { edge = edge, dir = to > from and 1 or 2 } end
        -- Where along the route each stretch was first driven, kept for a route with chosen
        -- roads so the part before one of them can be told from the rest (Route.recalculateApproach).
        if out.firstDriven and not out.firstDriven[edge.id] then out.firstDriven[edge.id] = out.length end
        -- Every stretch driven, in order, as a flat list of its id and the length at which it
        -- ends: what a part of the route kept as it was is checked against (Route.recalculateRoadApproach).
        if out.driven then out.driven[#out.driven + 1], out.driven[#out.driven + 2] = edge.id, out.length end
    end
end

local function trace(out, found, from, to)
    if found.direct then
        emitEdge(out, found.direct.h1.edge, found.direct.h1.at, found.direct.h2.at)
        return
    end
    local s, e = found.startSeed, found.endSeed
    if s.hit then emitEdge(out, s.hit.edge, s.hit.at, s.node == s.hit.edge.a and 0 or s.hit.edge.length) end
    for _, step in ipairs(found.chain) do
        if step.from == step.edge.a then emitEdge(out, step.edge, 0, step.edge.length)
        else emitEdge(out, step.edge, step.edge.length, 0) end
    end
    if e.hit then emitEdge(out, e.hit.edge, e.node == e.hit.edge.a and 0 or e.hit.edge.length, e.hit.at) end
end

-- The active-rule assembler emits at most twelve geometry samples per step. It
-- scans even a long curved stretch incrementally.
local function edgeEmitter(out, edge, from, to)
    local index, i = #out.pts / 2 + 1, from <= to and 1 or #edge.cum
    local x, y = Roads.pointAlong(edge.pts, edge.cum, from)
    emit(out, x, y)
    return function()
        for _ = 1, 12 do
            if i < 1 or i > #edge.cum then
                x, y = Roads.pointAlong(edge.pts, edge.cum, to)
                emit(out, x, y)
                if math.abs(from - to) > 0.01 then
                    local last = out.roads[#out.roads]
                    if last and last.street == edge.street then last.to = #out.pts / 2
                    else out.roads[#out.roads + 1] = { street = edge.street, from = math.max(index - 1, 1), to = #out.pts / 2 } end
                    out.edges[edge.id] = true
                    out.arrival = { edge = edge, dir = to > from and 1 or 2 }
                    if out.firstDriven and not out.firstDriven[edge.id] then out.firstDriven[edge.id] = out.length end
                    out.driven[#out.driven + 1], out.driven[#out.driven + 2] = edge.id, out.length
                end
                return true
            end
            local at = edge.cum[i]
            if at > math.min(from, to) and at < math.max(from, to) then emit(out, edge.pts[i * 2 - 1], edge.pts[i * 2]) end
            i = i + (from <= to and 1 or -1)
        end
        return false
    end
end

local function assemblyJob(route, last)
    local part, phase, chain, found, emitter, viaStart = 1, 1, 1, nil, nil, nil
    return function()
        if emitter then
            if emitter() then
                emitter = nil
                if viaStart then route.viaSpans[#route.viaSpans + 1] = { viaStart, route.length } viaStart = nil end
            end
            return false
        end
        local p = last.parts[part]
        if p and p.edge then
            viaStart = route.length
            route.viaArrivals[#route.viaArrivals + 1] = { edge = p.edge, dir = p.dir }
            emitter = edgeEmitter(route, p.edge, p.from or (p.dir == 1 and 0 or p.edge.length), p.to or (p.dir == 1 and p.edge.length or 0))
            part = part + 1
            return false
        end
        found = p and p.found or last.last
        if not found then return true end
        local edge, from, to
        if found.direct then
            edge, from, to = found.direct.h1.edge, found.direct.h1.at, found.direct.h2.at
            phase = 4
        elseif phase == 1 then
            local seed = found.startSeed
            if seed.hit then edge, from, to = seed.hit.edge, seed.hit.at, seed.node == seed.hit.edge.a and 0 or seed.hit.edge.length end
            phase = 2
        elseif phase == 2 then
            local c = found.chain[chain]
            if c then
                edge = c.edge
                from, to = c.from == edge.a and 0 or edge.length, c.from == edge.a and edge.length or 0
                chain = chain + 1
            else phase = 3 end
        elseif phase == 3 then
            local seed = found.endSeed
            if seed.hit then edge, from, to = seed.hit.edge, seed.node == seed.hit.edge.a and 0 or seed.hit.edge.length, seed.hit.at end
            phase = 4
        end
        if edge then emitter = edgeEmitter(route, edge, from, to) end
        if phase == 4 then
            if not p then last = { parts = {} } end
            part, phase, chain = part + 1, 1, 1
        end
        return false
    end
end

-- Drives from one point to another, through `vias` (edges, in order, either way).
-- opts = { objective = "short"|"fast"|"quiet", avoidHighways, avoid = {[edgeId]=true}, risk = fn(x,y) }
-- Returns step and a table; once step returns true it holds `route`, or `why` there is none.
-- dirs[i], when set, is the only way the i-th via may be driven: 1 from its end a to
-- b, 2 from b to a.
-- intervals[i], when set, is { from, to } as positions along the i-th via measured from
-- its end a: only that part has to be driven (in the way dirs[i] says, or either way), the
-- way in and out being found like any other part of the route. Without it the whole
-- stretch between junctions is driven.
-- `heading` (optional) is the way the start is being travelled, { dx, dy }: the start is then
-- the nearest stretch, left only in that direction (a way in worked out again from the middle
-- of a road never turns round there, as no route the planner makes does).
-- opts.incoming (turn rules in force) is how the start is travelled: { edge, dir } arriving at it, or
-- a heading { vx, vy } with no stretch; nil when not known.
local function plainRouteJob(x1, y1, x2, y2, opts, vias, dirs, intervals, heading)
    local out = {}
    opts, vias, dirs, intervals = opts or {}, vias or {}, dirs or {}, intervals or {}
    local _, turnsActive = Roads.turnOptions(opts.turns)
    turnsActive = turnsActive or opts.directed == true
    local from, to, states, stage, dir, s = nil, nil, nil, 1, 1, 0
    local nextStates, best, running, result, cost = nil, nil, nil, nil, 0
    local assembling, assembled

    local function build(last)
        -- viaSpans[i] is where along the result the i-th chosen road starts and ends.
        local route = { pts = {}, roads = {}, edges = {}, length = 0, cost = last.cost, turnAware = turnsActive or nil, uturn = last.uturn, viaArrivals = turnsActive and {} or nil, viaSpans = {}, firstDriven = #vias > 0 and {} or nil, driven = {} }
        if turnsActive then
            assembled, assembling = route, assemblyJob(route, last)
            return
        end
        for _, p in ipairs(last.parts) do
            if p.found then trace(route, p.found)
            else
                local start = route.length
                emitEdge(route, p.edge, p.from or (p.dir == 1 and 0 or p.edge.length), p.to or (p.dir == 1 and p.edge.length or 0))
                route.viaSpans[#route.viaSpans + 1] = { start, route.length }
            end
        end
        trace(route, last.last)
        if #route.pts < 4 then out.why = "no road to follow" return end
        local n = #route.pts
        route.startGap = Geom.dist(x1, y1, route.pts[1], route.pts[2])
        route.endGap = Geom.dist(x2, y2, route.pts[n - 1], route.pts[n])
        out.route = route
    end

    -- The two nearest-stretch looks are jobs of their own (Roads.nearJob: a step looks at Roads.NEAR_STEP segments at most), one step or more
    -- each, so that no step of the route search does the two of them whole.
    local nearFrom, nearTo
    local function begin()
        if not from then
            nearFrom = nearFrom or Roads.nearJob(x1, y1, nil, nil)
            if not nearFrom.step() then return false end
            -- The end of a road kept as it was (Route's approach only and way to a road, `opts.keptEnd`, or a start given the
            -- heading it is travelled with) goes on as a junction does, not as a stop, and from the road it is on only: as the
            -- whole leg would from there, never joined off the road to a stretch beside it (GPT's review found approach only
            -- joining one that way through a no-go area).
            local boundary = (opts.keptEnd or heading ~= nil) or nil
            local hits = nearFrom.hits
            if boundary then
                local on = {}
                for _, h in ipairs(hits) do if h.d <= 0.01 then on[#on + 1] = h end end
                if #on > 0 then hits = on elseif hits[1] then hits = { hits[1] } end
            end
            from = { x = x1, y = y1, hits = hits, incoming = turnsActive and opts.incoming or nil, boundary = boundary }
            -- Only inside a stretch: at a junction (a chosen road's end) the way on may take any
            -- stretch meeting there, as the planner does (Claude's review: forcing one made a detour).
            local inside = heading and from.hits[1] and from.hits[1].at > 1 and from.hits[1].at < from.hits[1].edge.length - 1
            if inside then
                -- The nearest stretch, in the direction travelled: 1 is from its first end to its last.
                local hit = from.hits[1]
                local e = hit.edge
                local along = (e.b.x - e.a.x) * heading[1] + (e.b.y - e.a.y) * heading[2]
                local dir = along >= 0 and 1 or 2
                -- A stretch that bends: the direction along it at the start point.
                local ax, ay = Roads.pointAlong(e.pts, e.cum, math.max(hit.at - 1, 0))
                local bx, by = Roads.pointAlong(e.pts, e.cum, math.min(hit.at + 1, e.length))
                local local_ = (bx - ax) * heading[1] + (by - ay) * heading[2]
                if local_ ~= 0 then dir = local_ > 0 and 1 or 2 end
                from.hits = { { edge = e, d = hit.d, x = hit.x, y = hit.y, at = hit.at, dir = dir } }
            end
            return false
        end
        nearTo = nearTo or Roads.nearJob(x2, y2, nil, nil)
        if not nearTo.step() then return false end
        to = { x = x2, y = y2, hits = nearTo.hits }
        if #from.hits == 0 or #to.hits == 0 then out.why = "no road nearby" return true end
        -- states[i] = best way to be at each end of the last via, having driven it.
        states = { { place = from, cost = 0, parts = {} } }
        nextStates, best = {}, nil
        return false
    end

    -- One more leg-search: from states[s] to whichever end of the current via comes
    -- next, or to the destination after the last one.
    local function advance()
        s = s + 1
        local via = vias[stage]
        local st = states[s]
        if not st then
            if via then
                if best then nextStates[#nextStates + 1] = best end
                best, s = nil, 0
                dir = dir + 1
                if dir > 2 then
                    states, nextStates, dir, stage = nextStates, {}, 1, stage + 1
                    if #states == 0 then out.why = "the chosen road cannot be reached" return true end
                end
                return false
            end
            if best then build(best) else out.why = "no connected road" end
            return not assembling
        end
        local target = to
        -- A via that has to be driven one way is not entered from its other end.
        if via and dirs[stage] and dirs[stage] ~= dir then return false end
        if via then
            -- Priced like any road, with the player's rules: a via that a hard rule shuts
            -- cannot be used, and the leg says the chosen road cannot be reached.
            cost = edgeCost(via, opts)
            if not cost then return false end
            local part = intervals[stage]
            if part then
                -- Only the part: reached at its first end for the way it is driven, its
                -- cost the share of the stretch's.
                local at = dir == 1 and part[1] or part[2]
                local ex, ey = Roads.pointAlong(via.pts, via.cum, at)
                target = { x = ex, y = ey, hits = { { edge = via, d = 0, at = at, x = ex, y = ey, dir = dir } } }
                cost = cost * (part[2] - part[1]) / math.max(via.length, 0.01)
            else
                local enter = dir == 1 and via.a or via.b
                target = { node = enter, x = enter.x, y = enter.y, outgoing = turnsActive and { edge = via, dir = dir } or nil }
            end
        end
        running, result = searcher(st.place, target, opts)
        return false
    end

    local function take()
        local via, st, found = vias[stage], states[s], result.found
        running = nil
        if not found then return end
        if via then
            local total = st.cost + found.cost + cost
            if not best or total < best.cost then
                local parts, leave = {}, dir == 1 and via.b or via.a
                for _, p in ipairs(st.parts) do parts[#parts + 1] = p end
                parts[#parts + 1] = { found = found }
                local place = { node = leave, x = leave.x, y = leave.y, incoming = turnsActive and { edge = via, dir = dir } or nil }
                local part = intervals[stage]
                if part then
                    -- The part ends on the stretch: the way on starts there, the same way.
                    local from, to = dir == 1 and part[1] or part[2], dir == 1 and part[2] or part[1]
                    local lx, ly = Roads.pointAlong(via.pts, via.cum, to)
                    parts[#parts + 1] = { edge = via, dir = dir, from = from, to = to }
                    place = { incoming = turnsActive and { edge = via, dir = dir } or nil, x = lx, y = ly, hits = { { edge = via, d = 0, at = to, x = lx, y = ly, dir = dir } } }
                else
                    parts[#parts + 1] = { edge = via, dir = dir }
                end
                best = { place = place, cost = total, parts = parts, uturn = st.uturn or found.uturn }
            end
        elseif not best or st.cost + found.cost < best.cost then
            best = { cost = st.cost + found.cost, parts = st.parts, last = found, uturn = st.uturn or found.uturn }
        end
    end

    return function()
        if assembling then
            if not assembling() then return false end
            if #assembled.pts < 4 then out.why = "no road to follow" return true end
            local n = #assembled.pts
            assembled.startGap = Geom.dist(x1, y1, assembled.pts[1], assembled.pts[2])
            assembled.endGap = Geom.dist(x2, y2, assembled.pts[n - 1], assembled.pts[n])
            out.route = assembled
            return true
        end
        if not states then return begin() end
        if not running then return advance() end
        if running() then take() end
        return false
    end, out
end

-- The job as the router runs it. Under noUturn a question with no way is asked again with turning round at
-- junctions allowed (the same costs, in steps): the ban is blamed ("no route under turn rules") only when that
-- finds a way; otherwise the reason is the one the question has without it (so "no connected road" is not
-- hidden behind the rules, and Route can still say it was the roads avoided).
function Roads.routeJob(x1, y1, x2, y2, opts, vias, dirs, intervals, heading)
    opts = opts or {}
    local step, out = plainRouteJob(x1, y1, x2, y2, opts, vias, dirs, intervals, heading)
    local turns = Roads.checkTurns(opts.turns)
    if not (turns and turns.noUturn) then return step, out end
    local result, again, againOut = {}, nil, nil
    return function()
        if again then
            if not again() then return false end
            -- The ban is blamed only for a way that turns back along a stretch at a junction (what it refuses); a way
            -- without that means the ban was not the cause, and the question's own reason stands.
            if againOut.route and againOut.route.uturn then result.why = "no route under turn rules"
            elseif againOut.route then result.why = out.why
            else result.why = againOut.why end
            return true
        end
        if not step() then return false end
        if out.route or (out.why ~= "no connected road" and out.why ~= "the chosen road cannot be reached") then
            result.route, result.why = out.route, out.why
            return true
        end
        local relaxed, allowed = {}, {}
        Tables.assign(relaxed, opts)
        Tables.assign(allowed, turns)
        allowed.noUturn = false
        relaxed.turns, relaxed.directed = allowed, true
        again, againOut = plainRouteJob(x1, y1, x2, y2, relaxed, vias, dirs, intervals, heading)
        return false
    end, result
end

function Roads.route(x1, y1, x2, y2, opts, vias)
    local step, out = Roads.routeJob(x1, y1, x2, y2, opts, vias, nil, nil, nil)
    while not step() do end
    return out.route, out.why
end

-- The road under a point, for menus. Edges carry a key that survives a restart.
-- The stretch under a vehicle, for something done a time a second outside the work queue, so it does a bounded
-- amount: at most UNDER_CAP segments are projected. First the few segments about where the vehicle was last found
-- (`hint` = { edge, seg, confirmed }, the segment it gave), which is what a car on a road gets when a full look confirmed it;
-- a hint that is only a candidate (the look that found it was cut short by the cap) is where to start looking, never an answer;
-- a confirmed hint wins where two roads' bands overlap (parallel roads 4 to 8 tiles apart, a junction): a few samples there can take
-- the hinted road's speed when the other is the nearer; then the cell the vehicle is in, then
-- the eight about it. In each cell a short stretch is looked at whole (one the cap would be passed by is skipped), and a
-- long one (edge.cellSegs, made with the roads) only at its segments in that cell. Returns the edge and the segment (nil if
-- none is within reach), and, third, whether the cap cut the look short: then what is returned is only the best found so
-- far, a candidate that may not be the nearest, or nothing where there may be a road, and the caller does not rely on it.
Roads.UNDER_CAP = 400
Roads.UNDER_NEAR = 4
-- The margin, in tiles, past a road's half-width within which a vehicle is taken to be on it: the width of the vehicle itself,
-- and the position being a point of the player, not of the car's middle.
Roads.UNDER_ON = 2
-- Stretches of more segments than this are indexed by cell when they are made (edge.cellSegs).
Roads.UNDER_INDEX = 64
function Roads.under(x, y, reach, hint)
    reach = reach or 12
    local used, best, bestEdge, bestSeg, capped = 0, nil, nil, nil, false
    local function scan(edge, first, last)
        local d, at = nil, nil
        for i = first, last do
            local o = i * 2
            local di = Geom.project(x, y, edge.pts[o - 1], edge.pts[o], edge.pts[o + 1], edge.pts[o + 2])
            if not d or di < d then d, at = di, i end
        end
        used = used + (last - first + 1)
        return d, at
    end
    local function consider(edge, d, at)
        if d and d <= reach and (not best or d < best) then best, bestEdge, bestSeg = d, edge, at end
    end
    if hint and hint.edge then
        local n = #hint.edge.pts / 2 - 1
        local d, at = scan(hint.edge, math.max(1, hint.seg - Roads.UNDER_NEAR), math.min(n, hint.seg + Roads.UNDER_NEAR))
        if d and d <= reach then
            -- Only a road the vehicle is on answers for the look: within the road's own half-width and a margin (UNDER_ON). A
            -- road merely within reach may be the wrong one (a narrow road beside a wide one), and is looked into.
            if hint.confirmed == true and d <= hint.edge.street.width / 2 + Roads.UNDER_ON then return hint.edge, at end
            consider(hint.edge, d, at)
        end
    end
    local cx, cy = math.floor(x / CELL), math.floor(y / CELL)
    local cells = { { cx, cy } }
    for i = cx - 1, cx + 1 do
        for j = cy - 1, cy + 1 do
            if i ~= cx or j ~= cy then cells[#cells + 1] = { i, j } end
        end
    end
    local seen, done = {}, {}
    for _, cell in ipairs(cells) do
        local k = key(cell[1], cell[2])
        for _, edge in ipairs(Roads.grid[k] or {}) do
            if edge.cellSegs then
                local segs = edge.cellSegs[k] or {}
                local did = done[edge.id]
                if not did then did = {} done[edge.id] = did end
                for m = 1, #segs do
                    local i = segs[m]
                    if not did[i] then
                        if used >= Roads.UNDER_CAP then capped = true break end
                        did[i] = true
                        local d = scan(edge, i, i)
                        consider(edge, d, i)
                    end
                end
            elseif not seen[edge.id] then
                seen[edge.id] = true
                local n = #edge.pts / 2 - 1
                if used + n > Roads.UNDER_CAP then capped = true
                else
                    local d, at = scan(edge, 1, n)
                    consider(edge, d, at)
                end
            end
        end
    end
    if bestEdge then return bestEdge, bestSeg, capped end
    return nil, nil, capped
end

function Roads.at(x, y, reach)
    local hit = Roads.near(x, y, 1, reach or 30)[1]
    if not hit or hit.d > (reach or 30) then return nil end
    return hit.edge, hit
end

function Roads.keyOf(edge)
    local x, y = Roads.pointAlong(edge.pts, edge.cum, edge.length / 2)
    return { street = edge.street.name, x = Num.round(x), y = Num.round(y) }
end

-- The stretch a saved road choice is. Worked out once for a key and kept until the roads are made again (or 300 keys): a plan's choices
-- are asked for again by every look at the route, each a look at the map (Roads.near).
local keyMemo, keyMemoFor, keyMemoCount = {}, nil, 0
function Roads.fromKey(k)
    if keyMemoFor ~= Roads.edges then keyMemo, keyMemoFor, keyMemoCount = {}, Roads.edges, 0 end
    local id = tostring(k.street) .. "|" .. tostring(k.x) .. "|" .. tostring(k.y)
    local known = keyMemo[id]
    if known ~= nil then return known or nil end
    local found = false
    for _, hit in ipairs(Roads.near(k.x, k.y, 6, 40)) do
        if hit.edge.street.name == k.street and hit.d < 12 then found = hit.edge break end
    end
    if keyMemoCount >= 300 then keyMemo, keyMemoCount = {}, 0 end
    keyMemo[id], keyMemoCount = found, keyMemoCount + 1
    return found or nil
end

return Roads
