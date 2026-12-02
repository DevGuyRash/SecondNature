-- SYS-03, UX-04: the route's line is prepared in steps. What a leg is drawn from (the box around it, its stretches through
-- discovered and undiscovered country, each simplified for a zoom) is worked out by jobs whose busiest step does not grow
-- with the length of the leg, and once ready the map draws exactly what it drew when all of it was worked out in one go.
-- The oracle is the map layer as it was before (6bc83b6), copied below whole for the route: its one-shot functions and its
-- drawing. Step costs are Lua VM instructions (debug.sethook with a count of 1), so they do not depend on the machine; the
-- clock a frame is bounded by is made of the same count where a test needs frames (`RATE` instructions a millisecond).
--   lua5.1 tests/run.lua "" route_display_steps
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq
local Log = T.quietLog()
T.installGame()
T.installFonts()
getTimestampMs = function() return 5000 end

local Util = require "KnoxAtlas/Util"
local Options = require "KnoxAtlas/Options"
local Game = require "KnoxAtlas/Game"
local Route = require "KnoxAtlas/Route"
local Theme = require "KnoxAtlas/ui/Theme"
local Work = require "KnoxAtlas/Work"
local MapLayer = require "KnoxAtlas/ui/MapLayer"

-- The oracle: ui/MapLayer.lua at 6bc83b6, from "The route's drawing calls" to drawRoute, as it was (its Forget left out).
local Old = {}
do
    -- The route's drawing calls, kept while they are drawn so a frame with the same view and
    -- route can draw them again without working them out (a flat list, ten values a call).
    -- They go to the panel's Java object straight away, as ISUIElement:drawLine and drawRect
    -- do after their checks (vanilla ISUIElement.lua): with hundreds of dashes a frame, the
    -- two Lua calls before each one cost more than drawing it.
    local REC, RECN = nil, 0
    local function drawLineKept(map, x1, y1, x2, y2, width, a, r, g, b)
        local jo = map.javaObject
        if jo then jo:DrawLine(nil, x1, y1, x2, y2, width, r, g, b, a) end
        if REC then
            REC[RECN + 1], REC[RECN + 2], REC[RECN + 3], REC[RECN + 4], REC[RECN + 5] = 1, x1, y1, x2, y2
            REC[RECN + 6], REC[RECN + 7], REC[RECN + 8], REC[RECN + 9], REC[RECN + 10] = width, a, r, g, b
            RECN = RECN + 10
        end
    end
    local function drawRectKept(map, x, y, w, h, a, r, g, b)
        local jo = map.javaObject
        if jo and not map.isCollapsed then jo:DrawTextureScaledColor(nil, x, y, w, h, r, g, b, a) end
        if REC then
            REC[RECN + 1], REC[RECN + 2], REC[RECN + 3], REC[RECN + 4], REC[RECN + 5] = 2, x, y, w, h
            REC[RECN + 6], REC[RECN + 7], REC[RECN + 8], REC[RECN + 9], REC[RECN + 10] = a, r, g, b, 0
            RECN = RECN + 10
        end
    end
    local function replay(map, list, n)
        local jo = map.javaObject
        if not jo or map.isCollapsed then return end
        for i = 1, n, 10 do
            if list[i] == 1 then
                jo:DrawLine(nil, list[i + 1], list[i + 2], list[i + 3], list[i + 4], list[i + 5], list[i + 7], list[i + 8], list[i + 9], list[i + 6])
            else
                jo:DrawTextureScaledColor(nil, list[i + 1], list[i + 2], list[i + 3], list[i + 4], list[i + 6], list[i + 7], list[i + 8], list[i + 5])
            end
        end
    end

    -- One straight piece, cut to the panel so nothing is drawn outside the minimap.
    local function line(map, x1, y1, x2, y2, width, c, a)
        local w, h = map.width, map.height
        if (x1 < 0 and x2 < 0) or (y1 < 0 and y2 < 0) or (x1 > w and x2 > w) or (y1 > h and y2 > h) then return end
        if x1 < 0 or x1 > w or y1 < 0 or y1 > h or x2 < 0 or x2 > w or y2 < 0 or y2 > h then
            local dx, dy, t0, t1 = x2 - x1, y2 - y1, 0, 1
            for side = 1, 4 do
                local p = side == 1 and -dx or side == 2 and dx or side == 3 and -dy or dy
                local q = side == 1 and x1 or side == 2 and w - x1 or side == 3 and y1 or h - y1
                if p == 0 then
                    if q < 0 then return end
                else
                    local r = q / p
                    if p < 0 then
                        if r > t1 then return end
                        if r > t0 then t0 = r end
                    else
                        if r < t0 then return end
                        if r < t1 then t1 = r end
                    end
                end
            end
            x1, y1, x2, y2 = x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
        end
        drawLineKept(map, x1, y1, x2, y2, width, a, c[1], c[2], c[3])
    end

    -- Points that stray less than `tolerance` from the line are left out. Works along the
    -- line once; every dropped point is checked against the piece that replaces it.
    local function simplify(pts, tolerance)
        local n = #pts / 2
        if n <= 2 or tolerance < 0.5 then return pts end
        local out, from = { pts[1], pts[2] }, 1
        for i = 2, n - 1 do
            local far = false
            for k = from + 1, i do
                if Util.project(pts[k * 2 - 1], pts[k * 2], pts[from * 2 - 1], pts[from * 2], pts[i * 2 + 1], pts[i * 2 + 2]) > tolerance then far = true break end
            end
            -- A long gentle run is cut now and then so the check above stays short.
            if far or i - from >= 24 then
                out[#out + 1], out[#out + 2] = pts[i * 2 - 1], pts[i * 2]
                from = i
            end
        end
        out[#out + 1], out[#out + 2] = pts[n * 2 - 1], pts[n * 2]
        return out
    end
    Old.simplify = simplify

    -- The stretches of a leg the player may see and those through country they have not
    -- discovered, of which only the two ends are shown.
    local PIECE = 40
    local rebuilt = false
    Old.runsRev = 0
    local function runsOf(leg, order)
        local all = Options.get("unexplored") == true
        local now = getTimestampMs()
        -- Worked out from these points: a leg whose points were replaced (made again from part of an old one) is worked out again.
        if leg.runsPts ~= leg.pts then leg.runs, leg.runsDone = nil, nil end
        if leg.runs and leg.runsAll == all and (leg.runsDone or now - leg.runsAt < 4000 + order * 350) then return leg.runs end
        local pts, n = leg.pts, #leg.pts / 2
        -- One leg a frame; the others wait their turn.
        if rebuilt and not all then
            if leg.runs and leg.runsAll == all then return leg.runs end
            return { { known = false, pts = { pts[1], pts[2], pts[n * 2 - 1], pts[n * 2] } } }
        end
        rebuilt = true
        local runs, run, hiddenAny = {}, nil, false
        local function add(x, y, known)
            if not run or run.known ~= known then
                local last = run
                run = { known = known, pts = {}, lod = {} }
                runs[#runs + 1] = run
                -- Neighbours share the point where one ends and the next begins.
                if last then
                    run.pts[1], run.pts[2] = last.pts[#last.pts - 1], last.pts[#last.pts]
                end
            end
            run.pts[#run.pts + 1], run.pts[#run.pts + 2] = x, y
            if not known then hiddenAny = true end
        end
        if all then
            runs[1] = { known = true, pts = pts, lod = {} }
        else
            add(pts[1], pts[2], Game.known(pts[1], pts[2]))
            for i = 2, n do
                local ax, ay, bx, by = pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2]
                local pieces = math.max(1, math.ceil(Util.dist(ax, ay, bx, by) / PIECE))
                for p = 1, pieces do
                    local f = p / pieces
                    local x, y = ax + (bx - ax) * f, ay + (by - ay) * f
                    add(x, y, Game.known(x, y))
                end
            end
        end
        -- What is known of a leg changed (or it was never worked out): drawings kept of it,
        -- on either map, are stale.
        local old, same = leg.runs, leg.runs ~= nil and #leg.runs == #runs
        if same then
            for k, r in ipairs(runs) do
                if r.known ~= old[k].known or #r.pts ~= #old[k].pts then same = false break end
            end
        end
        if not same then Old.runsRev = Old.runsRev + 1 end
        leg.runs, leg.runsAll, leg.runsAt, leg.runsDone, leg.runsPts = runs, all, now, not hiddenAny, leg.pts
        return runs
    end

    -- A run for a zoom, worked out once per doubling of it: simplified, and cut into
    -- stretches with the box around each, so those off screen are left out at once.
    local STRETCH = 24
    local function stretchesFor(run, scale)
        local level, tolerance = 0, (scale < 0.5 and 1.5 or 0.8) / scale
        while tolerance > 1 and level < 8 do level, tolerance = level + 1, tolerance / 2 end
        local list = run.lod[level]
        if list then return list end
        local pts = simplify(run.pts, level == 0 and 0 or 2 ^ (level - 1))
        local n, i = #pts / 2, 1
        list = {}
        while i < n do
            local last = math.min(i + STRETCH, n)
            local s = { joined = i > 1, pts = {}, x1 = pts[i * 2 - 1], y1 = pts[i * 2], x2 = pts[i * 2 - 1], y2 = pts[i * 2] }
            for k = i, last do
                local x, y = pts[k * 2 - 1], pts[k * 2]
                s.pts[#s.pts + 1], s.pts[#s.pts + 2] = x, y
                s.x1, s.x2, s.y1, s.y2 = math.min(s.x1, x), math.max(s.x2, x), math.min(s.y1, y), math.max(s.y2, y)
            end
            list[#list + 1] = s
            i = last
        end
        run.lod[level] = list
        return list
    end

    -- Whether any of a stretch can be on the panel (the box around it, as projected).
    local function stretchOnPanel(to, stretch, w, h)
        local ax, ay = to(stretch.x1, stretch.y1)
        local bx, by = to(stretch.x2, stretch.y1)
        local cx, cy = to(stretch.x1, stretch.y2)
        local dx, dy = to(stretch.x2, stretch.y2)
        return not (math.max(ax, bx, cx, dx) < -10 or math.min(ax, bx, cx, dx) > w + 10 or math.max(ay, by, cy, dy) < -10 or math.min(ay, by, cy, dy) > h + 10)
    end

    local SX, SY = {}, {}
    local function polyline(map, to, stretch, scale, wide, narrow, dark, c)
        local w, h = map.width, map.height
        if not stretchOnPanel(to, stretch, w, h) then return end
        local pts = stretch.pts
        local n = #pts / 2
        for i = 1, n do SX[i], SY[i] = to(pts[i * 2 - 1], pts[i * 2]) end
        for pass = 1, 2 do
            local width, colour = pass == 1 and wide or narrow, pass == 1 and dark or c
            for i = stretch.joined and 1 or 2, n do
                local x, y = SX[i], SY[i]
                if i > 1 then line(map, SX[i - 1], SY[i - 1], x, y, width, colour, 1) end
                -- Fills the notch thick lines leave at a bend, where it can be seen.
                if scale > 1 and i < n and x > 4 and y > 4 and x < w - 4 and y < h - 4 then
                    drawRectKept(map, x - width / 2 + 0.5, y - width / 2 + 0.5, width - 1, width - 1, 1, colour[1], colour[2], colour[3])
                end
            end
        end
    end

    -- Dashes are drawn 14 pixels apart while few are on screen. Each is a call to the game,
    -- so with many dashed lines in view (a route of 100 stops through undiscovered country)
    -- they get longer, keeping a frame near DASHES of them.
    local DASHES = 600

    -- The part of a line from (ax, ay) to (bx, by) inside the panel, as the fractions where it
    -- enters and leaves (cut at the edges as line() does); nil when it only passes by.
    local function onScreenPart(w, h, ax, ay, bx, by)
        if (ax < 0 and bx < 0) or (ay < 0 and by < 0) or (ax > w and bx > w) or (ay > h and by > h) then return nil end
        local t0, t1, dx, dy = 0, 1, bx - ax, by - ay
        for side = 1, 4 do
            local p = side == 1 and -dx or side == 2 and dx or side == 3 and -dy or dy
            local q = side == 1 and ax or side == 2 and w - ax or side == 3 and ay or h - ay
            if p == 0 then
                if q < 0 then return nil end
            else
                local r = q / p
                if p < 0 then if r > t0 then t0 = r end else if r < t1 then t1 = r end end
            end
        end
        if t1 <= t0 then return nil end
        return t0, t1
    end

    -- One dashed line, in screen coordinates, `period` pixels from one dash to the next.
    local function dashed(map, ax, ay, bx, by, c, period)
        local w, h = map.width, map.height
        local d = Util.dist(ax, ay, bx, by)
        local n = math.floor(d / period) + 1
        local first, last = 0, n - 1
        if n > 60 then
            -- The middle of the panel is nearest to this far along.
            local _, _, _, t = Util.project(w / 2, h / 2, ax, ay, bx, by)
            local reach = (w + h) / d / 2
            first, last = math.max(0, math.floor((t - reach) * n)), math.min(n - 1, math.ceil((t + reach) * n))
            local skip = math.ceil((last - first + 1) / 90)
            if skip > 1 then n, first, last = math.ceil(n / skip), math.floor(first / skip), math.ceil(last / skip) end
        end
        -- One step along the line per dash, and a dash 0.55 of a step long, never past the
        -- end; a dash wholly on screen goes straight to the game, only those across an edge
        -- are cut first.
        local sx, sy = (bx - ax) / n, (by - ay) / n
        local ex, ey = sx * 0.55, sy * 0.55
        local r, g, b = c[1], c[2], c[3]
        local x1, y1 = ax + sx * first, ay + sy * first
        for i = first, math.min(last, n - 1) do
            local x2, y2 = x1 + ex, y1 + ey
            if i + 0.55 > n then x2, y2 = bx, by end
            if x1 >= 0 and x1 <= w and y1 >= 0 and y1 <= h and x2 >= 0 and x2 <= w and y2 >= 0 and y2 <= h then
                drawLineKept(map, x1, y1, x2, y2, 3, 0.9, r, g, b)
            else
                line(map, x1, y1, x2, y2, 3, c, 0.9)
            end
            x1, y1 = x1 + sx, y1 + sy
        end
    end

    local DARK = { 0.03, 0.05, 0.1 }

    local LATER = { 0.35, 0.5, 0.75 }

    local function drawRoute(map, to, scale, mini, view)
        local x, y = Game.position()
        local all, now = Options.get("unexplored") == true, getTimestampMs()
        -- One leg a frame gets its undiscovered stretches worked out (one never worked out
        -- first, else one due a refresh), whether or not the route is drawn afresh; between
        -- refreshes the list is not even looked at.
        -- A leg wholly off the panel (the box around its points, as projected) is left out
        -- before anything is worked out for it, its stretches included; its gaps are dashed
        -- lines, cut on their own.
        local w, h = map.width, map.height
        local function offPanel(leg)
            local b = leg.kaBoxPts == leg.pts and leg.kaBox or nil
            if not b then
                local p = leg.pts
                b = { p[1], p[2], p[1], p[2] }
                for k = 3, #p - 1, 2 do
                    local px, py = p[k], p[k + 1]
                    if px < b[1] then b[1] = px elseif px > b[3] then b[3] = px end
                    if py < b[2] then b[2] = py elseif py > b[4] then b[4] = py end
                end
                leg.kaBox, leg.kaBoxPts = b, leg.pts
            end
            local ax, ay = to(b[1], b[2])
            local bx, by = to(b[3], b[2])
            local cx, cy = to(b[1], b[4])
            local dx, dy = to(b[3], b[4])
            return math.max(ax, bx, cx, dx) < -10 or math.min(ax, bx, cx, dx) > w + 10 or math.max(ay, by, cy, dy) < -10 or math.min(ay, by, cy, dy) > h + 10
        end
        rebuilt = false
        -- The time the next leg is due holds while the legs, the setting and the view (which
        -- legs are on the panel) stay the same.
        local still = view and table.concat({ view, math.floor(x), math.floor(y), map.width, map.height, scale }, "|")
        local dueFor = tostring(still) .. ":" .. tostring(Route.version) .. ":" .. tostring(Route.legSerial) .. ":" .. tostring(all)
        if map.kaDueFor ~= dueFor then map.kaNextDue, map.kaDueFor = nil, dueFor end
        if not (map.kaNextDue and now < map.kaNextDue) then
            local fresh, due, nextDue = nil, nil, math.huge
            for i, leg in ipairs(Route.legs) do
                if not leg.direct and not offPanel(leg) then
                    if not (leg.runs and leg.runsAll == all) then
                        fresh, nextDue = fresh or i, 0
                    elseif not leg.runsDone then
                        local at = leg.runsAt + 4000 + i * 350
                        if at <= now then due = due or i end
                        if at < nextDue then nextDue = at end
                    end
                end
            end
            local pick = fresh or due
            if pick then runsOf(Route.legs[pick], pick) map.kaNextDue = nil
            else map.kaNextDue = nextDue end
        end
        -- The same view, route, position, setting, knowledge of the stretches and second as a
        -- frame before: its calls again. Once a second they are worked out afresh anyway.
        local key = still and table.concat({ still, Route.version, Route.legSerial or 0, #Route.legs, math.floor(now / 1000),
            Old.runsRev, all and 1 or 0 }, "|")
        if key and map.kaRouteKey == key then
            replay(map, map.kaRouteCalls, map.kaRouteN)
            return
        end
        -- Kept only once the view (not the route) has stayed the same for a frame: while it
        -- moves (following the player) every frame is new, and keeping its calls would be wasted.
        if still and map.kaLastView == still then REC, RECN = {}, 0 else REC, RECN = nil, 0 end
        map.kaLastView = still
        -- First what to draw, in order (later legs under the next one); then how far apart the
        -- dashes go for how much dashed line is on screen in this view; then the drawing.
        local ops, total = {}, 0
        local function dash(x1, y1, x2, y2, c)
            local ax, ay = to(x1, y1)
            local bx, by = to(x2, y2)
            local d = Util.dist(ax, ay, bx, by)
            if d < 2 then return end
            local t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
            if not t0 then return end
            total = total + d * (t1 - t0)
            ops[#ops + 1] = { ax, ay, bx, by, c }
        end
        for i = #Route.legs, 1, -1 do
            local leg = Route.legs[i]
            local c = i == 1 and Theme.route or LATER
            local n = #leg.pts
            if leg.direct then
                dash(leg.pts[1], leg.pts[2], leg.pts[3], leg.pts[4], c)
            elseif offPanel(leg) then
                if i == 1 and leg.startGap > 3 then dash(Route.originX or x, Route.originY or y, leg.pts[1], leg.pts[2], c) end
                if leg.endGap > 3 then dash(leg.pts[n - 1], leg.pts[n], leg.stop.x, leg.stop.y, c) end
            else
                for _, run in ipairs(runsOf(leg, i)) do
                    local p = run.pts
                    if run.known then
                        for _, stretch in ipairs(stretchesFor(run, scale)) do
                            if stretchOnPanel(to, stretch, w, h) then ops[#ops + 1] = { stretch = stretch, c = c } end
                        end
                    else dash(p[1], p[2], p[#p - 1], p[#p], c) end
                end
                if i == 1 and leg.startGap > 3 then dash(Route.originX or x, Route.originY or y, leg.pts[1], leg.pts[2], c) end
                if leg.endGap > 3 then dash(leg.pts[n - 1], leg.pts[n], leg.stop.x, leg.stop.y, c) end
            end
        end
        local period = math.max(14, total / DASHES)
        for _, op in ipairs(ops) do
            if op.stretch then polyline(map, to, op.stretch, scale, mini and 5 or 7, mini and 3 or 4, DARK, op.c)
            else dashed(map, op[1], op[2], op[3], op[4], op[5], period) end
        end
        if REC then map.kaRouteKey, map.kaRouteCalls, map.kaRouteN = key, REC, RECN
        else map.kaRouteKey = nil end
        REC, RECN = nil, 0
    end
    Old.drawRoute = drawRoute
    Old.runsOf, Old.stretchesFor = runsOf, stretchesFor
    -- A frame's start, which lets runsOf work a leg out when called on its own.
    Old.newFrame = function() rebuilt = false end
end
-- The old box of a leg, as drawRoute's offPanel made it in one go.
local function oldBox(p)
    local b = { p[1], p[2], p[1], p[2] }
    for k = 3, #p - 1, 2 do
        local px, py = p[k], p[k + 1]
        if px < b[1] then b[1] = px elseif px > b[3] then b[3] = px end
        if py < b[2] then b[2] = py elseif py > b[4] then b[4] = py end
    end
    return b
end

-- Stand-ins -----------------------------------------------------------------------------------------------------------------
local seed = 20261201
local function rand() seed = (seed * 1103515245 + 12345) % 2147483648 return seed / 2147483648 end

-- A road of n points: mostly short pieces with gentle bends, now and then a long straight (several of PIECE) or a sharp
-- turn, and a point given twice.
local function road(n, x, y)
    local pts, heading = { x, y }, rand() * 2 * math.pi
    for _ = 2, n do
        heading = heading + (rand() - 0.5) * (rand() < 0.1 and 3 or 0.4)
        local r = rand()
        local len = r < 0.03 and 0 or r < 0.15 and 40 + rand() * 150 or 0.5 + rand() * 12
        x, y = x + math.cos(heading) * len, y + math.sin(heading) * len
        pts[#pts + 1], pts[#pts + 2] = x, y
    end
    return pts
end

-- What is discovered: squares of `cell` tiles, seven in ten of them.
local function knownIn(cell)
    return function(x, y)
        local cx, cy = math.floor(x / cell), math.floor(y / cell)
        return (cx * 7919 + cy * 104729) % 10 < 7
    end
end

local realGet = Options.get
local function setAll(all) Options.get = function(id) if id == "unexplored" then return all end return realGet(id) end end

-- A panel whose Java object writes down every call, in a list the test can swap.
local function panel(w, h)
    local map = { width = w, height = h, calls = {} }
    map.javaObject = {
        DrawLine = function(_, _, x1, y1, x2, y2, width, r, g, b, a) local c = map.calls c[#c + 1] = { 1, x1, y1, x2, y2, width, r, g, b, a } end,
        DrawTextureScaledColor = function(_, _, x, y, ww, hh, r, g, b, a) local c = map.calls c[#c + 1] = { 2, x, y, ww, hh, r, g, b, a, 0 } end,
    }
    return map
end

local function sameCalls(a, b, what)
    eq(#a, #b, what .. ": calls")
    for i = 1, #a do
        for k = 1, 10 do
            if a[i][k] ~= b[i][k] then error(string.format("%s: call %d value %d: got %s, want %s", what, i, k, tostring(a[i][k]), tostring(b[i][k])), 2) end
        end
    end
end

local function samePts(a, b, what)
    eq(#a, #b, what .. ": values")
    for i = 1, #a do if a[i] ~= b[i] then error(string.format("%s: value %d: got %s, want %s", what, i, tostring(a[i]), tostring(b[i])), 2) end end
end

local function sameRuns(got, want, what)
    eq(#got, #want, what .. ": stretches")
    for k = 1, #want do
        eq(got[k].known, want[k].known, what .. ": stretch " .. k .. " discovered")
        samePts(got[k].pts, want[k].pts, what .. ": stretch " .. k)
    end
end

local function sameList(got, want, what)
    eq(#got, #want, what .. ": pieces")
    for k = 1, #want do
        local g, w = got[k], want[k]
        eq(g.joined, w.joined, what .. ": piece " .. k .. " joined")
        eq(g.x1, w.x1) eq(g.y1, w.y1) eq(g.x2, w.x2) eq(g.y2, w.y2)
        samePts(g.pts, w.pts, what .. ": piece " .. k)
    end
end

-- A step function run to its end; the number of steps.
local function finish(step)
    local steps = 0
    repeat steps = steps + 1 until step()
    return steps
end

-- Lua VM instructions, counted one by one, and a clock made of them while `counting` is on.
local count = 0
local RATE = 4000
local function counting(on, every)
    every = every or 1
    if on then debug.sethook(function() count = count + every end, "", every) else debug.sethook() end
end
local function instructionClock() return math.floor(count / RATE) end
local function instructions(fn, every)
    local before = count
    counting(true, every)
    local ok, a = pcall(fn)
    counting(false)
    if not ok then error(a, 0) end
    return count - before, a
end

-- The map's projection at a scale, turned, centred on a point.
local function view(s, x0, y0, turn)
    local c, si = math.cos(turn), math.sin(turn)
    return function(x, y)
        local dx, dy = x - x0, y - y0
        return 400 + s * (c * dx - si * dy), 300 + s * 0.5 * (si * dx + c * dy)
    end
end

-- Legs as Route makes them, and a copy that shares the points but none of what is worked out for them.
local function leg(pts, gaps)
    local n = #pts
    return { pts = pts, stop = { x = pts[n - 1] + (gaps and 7 or 0), y = pts[n] }, startGap = gaps and 9 or 0, endGap = gaps and 7 or 0 }
end
local function copyLegs(legs)
    local out = {}
    for i, l in ipairs(legs) do out[i] = { pts = l.pts, stop = l.stop, startGap = l.startGap, endGap = l.endGap, direct = l.direct } end
    return out
end

-- What the old layer draws for these legs once it has worked out every one (a leg a frame): the calls of the last frame.
local function oldDrawing(legs, to, scale, mini)
    local saved = getTimestampMs
    getTimestampMs = function() return 5000 end
    Route.legs = copyLegs(legs)
    local map = panel(800, 600)
    for _ = 1, #legs + 2 do
        map.calls = {}
        Old.drawRoute(map, to, scale, mini, nil)
    end
    getTimestampMs = saved
    return map.calls
end

-- The new layer drawn frame by frame (Work.tick, the map, the end of the frame) on the instruction clock until nothing it
-- draws is still being worked out: the calls of that frame, how many frames it took, and each frame's instructions.
local function newDrawing(legs, to, scale, mini, between, every)
    local saved = getTimestampMs
    getTimestampMs = instructionClock
    Route.legs = legs
    local map = panel(800, 600)
    local frames, costs = 0, {}
    repeat
        frames = frames + 1
        map.calls = {}
        if between then between(frames) end
        costs[frames] = instructions(function()
            Work.tick(3, 3)
            MapLayer.drawRoute(map, to, scale, mini, nil)
            Work.endFrame()
        end, every or 100)
        if frames > 5000 then error("still being worked out after 5000 frames") end
    until not MapLayer.preparing and not Work.busy("mapprep")
    getTimestampMs = saved
    return map.calls, frames, costs, map
end

-- A random route: one to four legs, some straight (no road), some with gaps at their ends.
local function randomRoute(most)
    local legs, x, y = {}, rand() * 2000, rand() * 2000
    for i = 1, 1 + math.floor(rand() * 4) do
        if rand() < 0.15 then
            legs[i] = { direct = true, pts = { x, y, x + 300 * rand(), y + 300 * rand() }, stop = { x = x, y = y } }
        else
            legs[i] = leg(road(1 + math.floor(rand() * most), x, y), rand() < 0.5)
        end
        local p = legs[i].pts
        x, y = p[#p - 1], p[#p]
    end
    return legs
end
local SCALES = { 6, 2, 1, 0.6, 0.45, 0.2, 0.08, 0.03, 0.01, 0.004 }

-- Equivalence ---------------------------------------------------------------------------------------------------------------
test("each job's answer is the one-shot function's, on random legs, whether its steps end by count or by the clock", function()
    local savedKnown, savedClock = Game.known, getTimestampMs
    setAll(false)
    local legs = 0
    for case = 1, 160 do
        local n = case <= 6 and case or 1 + math.floor(rand() * (case % 7 == 0 and 3000 or 400))
        local pts = road(n, rand() * 5000, rand() * 5000)
        Game.known = knownIn(20 + math.floor(rand() * 300))
        -- Steps ended by their counts (a clock that stands still), or by the clock (a millisecond every second look at it).
        local ticks = 0
        getTimestampMs = case % 2 == 0 and function() return 5000 end or function() ticks = ticks + 0.5 return math.floor(ticks) end
        local step, out = MapLayer.boxJob(pts)
        finish(step)
        samePts(out.box, oldBox(pts), "box of " .. n .. " points")
        Old.newFrame()
        local want = Old.runsOf({ pts = pts }, 1)
        step, out = MapLayer.runsJob(pts)
        finish(step)
        sameRuns(out.runs, want, "stretches of " .. n .. " points")
        local hidden = false
        for _, r in ipairs(want) do if not r.known then hidden = true end end
        eq(out.hidden, hidden, "whether any is undiscovered")
        for k, run in ipairs(want) do
            for _, scale in ipairs(SCALES) do
                local copy = { pts = run.pts, lod = {} }
                local list = Old.stretchesFor(copy, scale)
                local level
                for l = 0, 8 do if copy.lod[l] then level = l end end
                step, out = MapLayer.lodJob(run.pts, level)
                finish(step)
                sameList(out.list, list, n .. " points, stretch " .. k .. ", level " .. level)
            end
        end
        legs = legs + 1
    end
    eq(legs, 160)
    Game.known, getTimestampMs = savedKnown, savedClock
    setAll(false)
end)

test("once ready the map draws exactly what the old layer drew, on random routes, views and settings, prepared over frames", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 100, 100, 0 end
    local spread = 0
    for case = 1, 36 do
        local legs = randomRoute(case % 6 == 0 and 4000 or 600)
        Route.originX, Route.originY = legs[1].pts[1] - 20, legs[1].pts[2]
        local all = case % 5 == 0
        setAll(all)
        Game.known = knownIn(30 + math.floor(rand() * 200))
        local scale = SCALES[1 + math.floor(rand() * #SCALES)]
        local p = legs[1 + math.floor(rand() * #legs)].pts
        local at = 1 + math.floor(rand() * (#p / 2))
        local to = view(scale, p[at * 2 - 1], p[at * 2], case % 3 == 0 and 0 or rand() * 6.28)
        local mini = case % 4 == 0
        local want = oldDrawing(legs, to, scale, mini)
        local got, frames = newDrawing(copyLegs(legs), to, scale, mini)
        sameCalls(got, want, "route " .. case .. " at scale " .. scale)
        if frames > 2 then spread = spread + 1 end
    end
    eq(spread > 3, true, "several routes took frames to be ready: " .. spread)
    Game.known, Game.position = savedKnown, savedPos
    setAll(false)
end)

-- What is drawn meanwhile, and answers to older questions ------------------------------------------------------------------
test("while a long leg is worked out a frame draws it as a straight dotted line end to end, unlike undiscovered country, keeps nothing, and is not the whole leg walked", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(150)
    setAll(false)
    local pts = road(10000, 0, 0)
    local legs = { leg(pts) }
    local to = view(1, pts[1], pts[2], 0)
    local saved = getTimestampMs
    getTimestampMs = instructionClock
    Route.legs = legs
    local map = panel(800, 600)
    Work.tick(3, 3)
    counting(true, 100)
    MapLayer.drawRoute(map, to, 1, false, "still")
    counting(false)
    Work.endFrame()
    eq(MapLayer.preparing, true, "not ready after a frame")
    eq(map.kaRouteKey, nil, "a frame not ready is not kept")
    -- What was drawn: dots (width 2, fainter than the dashes of country not discovered: 0.6 against 0.9) along the straight
    -- line from the first point to the last.
    local ax, ay = to(pts[1], pts[2])
    local bx, by = to(pts[#pts - 1], pts[#pts])
    eq(#map.calls > 0, true, "something drawn")
    for _, c in ipairs(map.calls) do
        eq(c[1], 1) eq(c[6], 2, "a dot") eq(c[10], 0.6, "faint")
        local d = Util.project(c[2], c[3], ax, ay, bx, by)
        eq(d < 1e-6, true, "on the line from end to end: " .. d)
    end
    getTimestampMs = saved
    Game.known, Game.position = savedKnown, savedPos
end)

test("a result worked out for a leg the route no longer has, or for points it no longer has, is never applied", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(150)
    setAll(false)
    local lines = {}
    Log.detailed, Log.sink = true, function(text) lines[#lines + 1] = text end
    local first = leg(road(8000, 0, 0))
    local second = leg(road(3000, 50, 50))
    local to = view(1, 0, 0, 0)
    -- A frame for the first route, then the route changes to the second (a new leg, other points).
    local got, frames = newDrawing({ first, second }, to, 1, false, function(frame)
        if frame == 2 then Route.legs = { second } end
    end)
    eq(frames > 2, true)
    eq(first.runs, nil, "the leg that left the route was given nothing")
    sameCalls(got, oldDrawing({ second }, to, 1, false), "drawn as the route it has")
    local gaveUp = false
    for _, l in ipairs(lines) do if l:find("no longer on the route", 1, true) then gaveUp = true end end
    eq(gaveUp, true, "the work for it was given up, and said so")
    -- The same leg given other points while its stretches are worked out (a road shut, the way in made again).
    local same = leg(road(6000, 0, 0))
    local other = road(2500, 10, 10)
    got = newDrawing({ same }, to, 1, false, function(frame) if frame == 2 then same.pts = other end end)
    eq(same.runsPts, other, "its stretches are of its points now")
    sameCalls(got, oldDrawing({ leg(other) }, to, 1, false), "and drawn along them")
    Log.detailed, Log.sink = false, function() end
    Game.known, Game.position = savedKnown, savedPos
end)

-- A frame: the jobs' tick, the map, the end of the frame.
local function frame(map, to, scale)
    map.calls = {}
    Work.tick(3, 3) MapLayer.drawRoute(map, to, scale, false, nil) Work.endFrame()
end

test("a zoom left before its pieces are made is not drawn at another zoom, and its work is given up", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local lines = {}
    Log.detailed, Log.sink = true, function(text) lines[#lines + 1] = text end
    local pts = road(9000, 0, 0)
    local l = leg(pts)
    local near, far = view(1, pts[1], pts[2], 0), view(0.1, pts[1], pts[2], 0)
    getTimestampMs = instructionClock
    counting(true, 100)
    Route.legs = { l }
    local map = panel(800, 600)
    local frames = 0
    repeat
        frame(map, near, 1)
        frames = frames + 1
        local t = l.runs and l.runs[1].lodWant and l.runs[1].lodWant[0]
    until (t and t.live and t.steps > 0) or frames > 2000
    eq(l.runs[1].lod[0], nil, "level 0 begun, not done")
    eq(Work.busy("mapprep"), false, "the map's job does not outlive the drawing that started it")
    -- Zoomed out: drawn at level 4 for a while (no tick: only the map's own slices, inside each drawing), then to the end.
    for _ = 1, 13 do map.calls = {} MapLayer.drawRoute(map, far, 0.1, false, nil) end
    repeat frame(map, far, 0.1) frames = frames + 1 until (not MapLayer.preparing and not Work.busy("mapprep")) or frames > 6000
    counting(false)
    getTimestampMs = saved
    eq(MapLayer.preparing, false)
    -- Level 0 is scale 1 (worked out by hand: 0.8 / 1 is not over 1); scale 0.1 is level 4 (1.5 / 0.1 = 15, then 7.5, 3.75, 1.875, 0.94).
    eq(l.runs[1].lod[0], nil, "the zoom left was not finished")
    eq(l.runs[1].lod[4] ~= nil, true, "the one shown was")
    local gaveUp = false
    for _, line in ipairs(lines) do if line:find("not drawn any more", 1, true) and line:find('"level":0', 1, true) then gaveUp = true end end
    eq(gaveUp, true, "given up, and said so")
    sameCalls(map.calls, oldDrawing({ leg(pts) }, far, 0.1, false), "drawn as at its own zoom")
    Log.detailed, Log.sink = false, function() end
    Game.known, Game.position = savedKnown, savedPos
end)

-- Begun: the leg's stretches through undiscovered country are being worked out and a step of it has been taken.
local function runsBegun(l) local t = l.kaRunsTask return t and t.live and t.steps > 0 end

test("stretches worked out before the map's Forget, or before every stretch was shown and hidden again, are not applied after", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    local pts = road(8000, 0, 0)
    local to = view(1, pts[1], pts[2], 0)
    local before, after = knownIn(100), knownIn(37)
    Game.known = before
    local l = leg(pts)
    local forgot = false
    local got = newDrawing({ l }, to, 1, false, function()
        if not forgot and runsBegun(l) then forgot = true MapLayer.forgetKnown() Game.known = after end
    end)
    eq(forgot, true, "forgotten while its stretches were worked out")
    Old.newFrame()
    sameRuns(l.runs, Old.runsOf({ pts = pts }, 1), "worked out from what is discovered now")
    sameCalls(got, oldDrawing({ leg(pts) }, to, 1, false), "and drawn so")
    -- Every stretch shown for a frame, and hidden again.
    Game.known = before
    local m = leg(pts)
    local phase = 0
    got = newDrawing({ m }, to, 1, false, function()
        if phase == 0 and runsBegun(m) then phase = 1 setAll(true)
        elseif phase == 1 then phase = 2 setAll(false) end
    end)
    eq(phase, 2) eq(m.runsAll, false)
    Old.newFrame()
    sameRuns(m.runs, Old.runsOf({ pts = pts }, 1), "hidden as before")
    sameCalls(got, oldDrawing({ leg(pts) }, to, 1, false), "and drawn so")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a refresh that finds the same stretches keeps them and their zoom levels; one that finds more keeps the levels of those that did not change", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    local clock = 5000
    getTimestampMs = function() return clock end
    -- A road going east, every place along it further east than the one before.
    local pts = {}
    for i = 1, 2000 do pts[i * 2 - 1], pts[i * 2] = i * 7.3, math.sin(i) * 3 end
    local l = leg(pts)
    Route.legs = { l }
    local gaps = function(x) return math.floor(x / 100) % 3 ~= 2 end
    Game.known = gaps
    local map = panel(800, 600)
    local to = view(0.05, pts[1], pts[2], 0)
    MapLayer.drawRoute(map, to, 0.05, false, nil)
    local runs = l.runs
    eq(l.runsDone, false, "some of it undiscovered")
    local filled = 0
    for _, r in ipairs(runs) do if r.known and next(r.lod) then filled = filled + 1 end end
    eq(filled > 3, true, "levels made for its stretches")
    local rev = MapLayer.runsRev
    clock = clock + 10000
    MapLayer.drawRoute(map, to, 0.05, false, nil)
    eq(l.runsAt, clock, "worked out again") eq(l.runs, runs, "the same: kept") eq(MapLayer.runsRev, rev, "nothing to draw afresh")
    -- East of 7,000 all of it discovered now.
    Game.known = function(x) return x > 7000 or gaps(x) end
    clock = clock + 10000
    MapLayer.drawRoute(map, to, 0.05, false, nil)
    eq(l.runs ~= runs, true, "worked out anew") eq(MapLayer.runsRev > rev, true)
    Old.newFrame()
    sameRuns(l.runs, Old.runsOf({ pts = pts }, 1), "as the one-shot function finds them")
    -- Each new stretch with the very points of an old one has that one's levels; the others have levels of their own.
    local kept, fresh = 0, 0
    for _, r in ipairs(l.runs) do
        local twin = nil
        for _, o in ipairs(runs) do
            if o.known == r.known and #o.pts == #r.pts then
                local same = true
                for i = 1, #o.pts do if o.pts[i] ~= r.pts[i] then same = false break end end
                if same then twin = o break end
            end
        end
        if twin then eq(r.lod, twin.lod, "an unchanged stretch keeps its levels") kept = kept + 1
        else
            for _, o in ipairs(runs) do eq(r.lod ~= o.lod, true, "a changed one has its own") end
            fresh = fresh + 1
        end
    end
    eq(kept > 3, true, "kept: " .. kept) eq(fresh >= 1, true)
    Game.known, Game.position, getTimestampMs = savedKnown, savedPos, saved
end)

test("a task that fails leaves its leg dotted and the others drawn, says so, and is asked again after 30 s, not every frame", function()
    local savedKnown, savedPos, saved, savedPaused = Game.known, Game.position, getTimestampMs, isGamePaused
    Game.position = function() return 0, 0, 0 end
    -- The log's report of a failure says whether the game is paused.
    isGamePaused = function() return false end
    setAll(false)
    local clock = 5000
    getTimestampMs = function() return clock end
    local lines = {}
    Log.detailed, Log.sink = true, function(text) lines[#lines + 1] = text end
    -- The first question to the game fails (the first leg's stretches are the first to ask), every later one is answered.
    local known, calls = knownIn(120), 0
    Game.known = function(x, y)
        calls = calls + 1
        if calls == 1 then error("planted") end
        return known(x, y)
    end
    local a, b = leg(road(1500, 0, 0)), leg(road(1200, 30, 30))
    local legs = { a, b }
    Route.legs = legs
    local to = view(1, 0, 0, 0)
    local map = panel(800, 600)
    for _ = 1, 20 do map.calls = {} MapLayer.drawRoute(map, to, 1, false, nil) Work.endFrame() end
    eq(a.runs, nil, "the leg whose work failed has no stretches") eq(b.runs ~= nil, true, "the other has")
    eq(MapLayer.preparing, true, "and is still drawn as not ready")
    local warned = 0
    for _, l in ipairs(lines) do if l:find("route drawing: work failed", 1, true) and l:find('"kind":"runs"', 1, true) then warned = warned + 1 end end
    eq(warned, 1, "said once, not retried every frame")
    -- Its line meanwhile: dashes on the straight line from its first point to its last, among the other leg's drawing.
    local ax, ay = to(a.pts[1], a.pts[2])
    local bx, by = to(a.pts[#a.pts - 1], a.pts[#a.pts])
    local onLine = 0
    for _, c in ipairs(map.calls) do if c[1] == 1 and c[6] == 2 and Util.project(c[2], c[3], ax, ay, bx, by) < 1e-6 then onLine = onLine + 1 end end
    eq(onLine > 0, true, "dotted end to end")
    clock = clock + 30001
    local frames = 0
    repeat frames = frames + 1 map.calls = {} MapLayer.drawRoute(map, to, 1, false, nil) Work.endFrame() until not MapLayer.preparing or frames > 50
    eq(MapLayer.preparing, false, "asked again and ready")
    Game.known = known
    -- The old layer at the same clock (its leg refresh times are the clock's).
    local want
    do
        local s = getTimestampMs
        Route.legs = copyLegs(legs)
        local m = panel(800, 600)
        for _ = 1, #legs + 2 do m.calls = {} Old.drawRoute(m, to, 1, false, nil) end
        want = m.calls
        getTimestampMs = s
    end
    sameCalls(map.calls, want, "drawn as the old layer draws it")
    Log.detailed, Log.sink = false, function() end
    Game.known, Game.position, getTimestampMs, isGamePaused = savedKnown, savedPos, saved, savedPaused
end)

-- Step costs ----------------------------------------------------------------------------------------------------------------
local report = {}
local function note(line) report[#report + 1] = line end

-- The most instructions a step of a job takes, and its steps.
local function busiest(step)
    local most, steps = 0, 0
    while true do
        steps = steps + 1
        local cost, done = instructions(step)
        if cost > most then most = cost end
        if done then return most, steps end
    end
end

-- A step stays under 2 ms on a slow machine (AGENTS.md), the instruction clock's RATE a millisecond.
local LIMIT = 2 * RATE
test("each job's busiest step is bounded whatever the length of the leg: 1,000 against 10,000 points", function()
    local savedKnown, saved = Game.known, getTimestampMs
    getTimestampMs = function() return 5000 end
    Game.known = knownIn(90)
    setAll(false)
    local most, steps = {}, {}
    for _, n in ipairs({ 1000, 10000 }) do
        seed = 99
        local pts = road(n, 0, 0)
        local m, s = {}, {}
        m.box, s.box = busiest((MapLayer.boxJob(pts)))
        local step, out = MapLayer.runsJob(pts)
        m.runs, s.runs = busiest(step)
        -- The whole leg as one discovered stretch (all of it discovered, or the setting that shows every stretch), at the
        -- finest level and at coarser ones.
        for _, level in ipairs({ 0, 1, 3, 6 }) do m["lod" .. level], s["lod" .. level] = busiest((MapLayer.lodJob(pts, level))) end
        most[n], steps[n] = m, s
    end
    for _, kind in ipairs({ "box", "runs", "lod0", "lod1", "lod3", "lod6" }) do
        local a, b = most[1000][kind], most[10000][kind]
        note(string.format("%s: busiest step %d instructions at 1,000 points (%d steps), %d at 10,000 (%d steps)", kind, a, steps[1000][kind], b, steps[10000][kind]))
        eq(b <= a * 1.35, true, kind .. ": the busiest step grew " .. b .. " / " .. a)
        eq(b <= LIMIT, true, kind .. ": " .. b .. " instructions")
        eq(steps[10000][kind] >= steps[1000][kind] * 5, true, kind .. ": more steps for a longer leg, not longer ones")
    end
    Game.known, getTimestampMs = savedKnown, saved
end)

test("through the map: the queue's busiest step and a frame's work are bounded whatever the length of the leg, and a long leg takes frames", function()
    local savedKnown, savedPos, savedNow = Game.known, Game.position, Work.now
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(90)
    setAll(false)
    -- Every step of the map's job counted on its own (the instructions inside it are part of the frame's too).
    local stepMost, inSteps = 0, 0
    Work.now = function(key, step, done, failed)
        return savedNow(key, function()
            local before = count
            local r = step()
            local cost = count - before
            inSteps = inSteps + cost
            if cost > stepMost then stepMost = cost end
            return r
        end, done, failed)
    end
    local res = {}
    for _, n in ipairs({ 1000, 10000 }) do
        seed = 99
        local pts = road(n, 0, 0)
        stepMost, inSteps = 0, 0
        local perFrame = {}
        local last = 0
        local got, frames, costs = newDrawing({ leg(pts) }, view(1, pts[1], pts[2], 0), 1, false, function()
            perFrame[#perFrame + 1] = inSteps - last
            last = inSteps
        end, 1)
        perFrame[#perFrame + 1] = inSteps - last
        local frameMost = 0
        for i, c in ipairs(perFrame) do if c > frameMost then frameMost = c end end
        res[n] = { step = stepMost, frames = frames, frame = frameMost, total = inSteps, ready = costs[frames] }
        note(string.format("map at %d points: %d frames; busiest step %d instructions; the most a frame spent in steps %d (of %d in all); the frame drawn ready %d",
            n, frames, stepMost, frameMost, inSteps, costs[frames]))
    end
    Work.now = savedNow
    eq(res[10000].step <= res[1000].step * 1.35, true, "the busiest step: " .. res[10000].step .. " / " .. res[1000].step)
    eq(res[10000].step <= LIMIT, true)
    -- A frame gives its jobs 3 ms of the instruction clock in the tick and what is left of 3 ms to the map's first slices
    -- (at most three, one for each kind of work), each of the four over by at most a step and by the clock's whole
    -- millisecond (a slice under one counts as none): 10 ms and four steps at the most (worked out from Work.lua).
    local bound = 10 * RATE + 4 * res[10000].step
    eq(res[10000].frame <= bound, true, "a frame's work: " .. res[10000].frame .. " of at most " .. bound)
    eq(res[10000].frames > res[1000].frames * 3, true, "frames: " .. res[10000].frames .. " against " .. res[1000].frames)
    eq(res[10000].frame * 4 < res[10000].total, true, "no frame does much of the leg")
    Game.known, Game.position = savedKnown, savedPos
end)

-- A road going east, a point every 7.3 tiles, through land discovered and not by turns of 20 tiles: its stretches are the
-- 20-tile squares it crosses, 366 for 1,000 points (the last at 7,300: squares 0 to 365) and 3,651 for 10,000 (worked out
-- by hand).
local function eastward(n)
    local pts = {}
    for i = 1, n do pts[i * 2 - 1], pts[i * 2] = i * 7.3, math.sin(i) * 3 end
    return pts
end
local function byTurns(x) return math.floor(x / 20) % 2 == 0 end

-- Every step of the map's job counted on its own while `fn` runs (the instructions inside it are part of the frame's too).
local function countingSteps(fn)
    local savedNow = Work.now
    local box = { total = 0, most = 0 }
    Work.now = function(key, step, done, failed)
        return savedNow(key, function()
            local before = count
            local r = step()
            local cost = count - before
            box.total = box.total + cost
            if cost > box.most then box.most = cost end
            return r
        end, done, failed)
    end
    local ok, err = pcall(fn, box)
    Work.now = savedNow
    if not ok then error(err, 0) end
end

test("a long leg through land discovered and undiscovered by turns: a whole frame does not grow with it, nor the work waiting", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    Game.known = byTurns
    setAll(false)
    local near, waiting = {}, {}
    countingSteps(function(box)
        for _, n in ipairs({ 1000, 10000 }) do
            -- Zoomed in on its start: the same on the panel whatever its length. Each frame whole (the jobs' tick, the map
            -- finding its stretches on the panel, making and taking tasks, drawing, the end of the frame), and what of it
            -- was not the job's steps.
            local pts = eastward(n)
            local l = leg(pts)
            box.total, box.most = 0, 0
            local inFrame, last = {}, 0
            local _, frames, costs = newDrawing({ l }, view(1, pts[1], pts[2], 0), 1, false, function()
                inFrame[#inFrame + 1] = box.total - last
                last = box.total
            end, 1)
            inFrame[#inFrame + 1] = box.total - last
            local r = { whole = 0, outside = 0, step = box.most, frames = frames, runs = #l.runs }
            for f = 1, frames do
                if costs[f] > r.whole then r.whole = costs[f] end
                local outside = costs[f] - inFrame[f + 1]
                if outside > r.outside then r.outside = outside end
            end
            near[n] = r
            note(string.format("by turns, zoomed in, %d points (%d stretches): %d frames; a whole frame at most %d instructions, %d of it outside the job's steps; busiest step %d",
                n, r.runs, frames, r.whole, r.outside, r.step))
            -- Zoomed out, the whole leg on the panel, its stretches known (from the frames above): the most tasks waiting at the
            -- end of a frame, over the first 60 frames.
            Route.legs = { l }
            local scale = 700 / (n * 7.3)
            local function far(x, y) return 50 + (x - pts[1]) * scale, 300 + y * scale end
            local map = panel(800, 600)
            local saved = getTimestampMs
            getTimestampMs = instructionClock
            counting(true, 100)
            local most = 0
            for _ = 1, 60 do
                map.calls = {}
                Work.tick(3, 3) MapLayer.drawRoute(map, far, scale, false, nil) Work.endFrame()
                if MapLayer.queued() > most then most = MapLayer.queued() end
            end
            counting(false)
            getTimestampMs = saved
            waiting[n] = most
            note(string.format("by turns, zoomed out, %d points: at most %d tasks waiting at the end of a frame", n, most))
        end
    end)
    eq(near[1000].runs, 366) eq(near[10000].runs, 3651)
    eq(near[10000].outside <= near[1000].outside * 1.35, true, "outside the steps: " .. near[10000].outside .. " / " .. near[1000].outside)
    eq(near[10000].step <= LIMIT, true, "busiest step: " .. near[10000].step)
    -- The steps a frame bounded as Work bounds them (the test of the map's job above: 10 ms and four steps at the most), and
    -- the rest no more than at a tenth of the length.
    local bound = 10 * RATE + 4 * LIMIT + near[1000].outside * 1.35
    eq(near[10000].whole <= bound, true, "a whole frame: " .. near[10000].whole .. " of at most " .. bound)
    eq(waiting[10000] <= waiting[1000] * 1.35, true, "tasks waiting: " .. waiting[10000] .. " / " .. waiting[1000])
    Game.known, Game.position = savedKnown, savedPos
end)

test("several legs partly undiscovered on the panel: each has its stretches worked out again in turn, and none is given up half done", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(60)
    setAll(false)
    MapLayer.dropWork("a new test")
    local lines = {}
    Log.detailed, Log.sink = true, function(text) lines[#lines + 1] = text end
    seed = 4242
    local legs, x, y = {}, 0, 0
    for i = 1, 6 do
        legs[i] = leg(road(1200, x, y))
        local p = legs[i].pts
        x, y = p[#p - 1], p[#p]
    end
    Route.legs = legs
    -- The whole route on the panel; a frame is 50 ms of the game's clock besides the instructions it takes.
    local b = { math.huge, math.huge, -math.huge, -math.huge }
    for _, l in ipairs(legs) do
        local o = oldBox(l.pts)
        b = { math.min(b[1], o[1]), math.min(b[2], o[2]), math.max(b[3], o[3]), math.max(b[4], o[4]) }
    end
    local scale = 500 / math.max(b[3] - b[1], b[4] - b[2])
    local function to(px, py) return 150 + (px - b[1]) * scale, 50 + (py - b[2]) * scale end
    local map = panel(800, 600)
    local frames = 0
    getTimestampMs = function() return 5000 + frames * 50 + instructionClock() end
    counting(true, 100)
    local refreshed, at = {}, {}
    for i = 1, #legs do refreshed[i] = 0 end
    while frames < 1200 do
        frames = frames + 1
        map.calls = {}
        Work.tick(3, 3) MapLayer.drawRoute(map, to, scale, false, nil) Work.endFrame()
        for i, l in ipairs(legs) do
            if l.runsAt and l.runsAt ~= at[i] then
                if at[i] then refreshed[i] = refreshed[i] + 1 end
                at[i] = l.runsAt
            end
        end
    end
    counting(false)
    getTimestampMs = saved
    local given = 0
    for _, l in ipairs(lines) do if l:find("work given up", 1, true) and l:find('"kind":"runs"', 1, true) then given = given + 1 end end
    note("six legs partly undiscovered, 1,200 frames: worked out again " .. table.concat(refreshed, ", ") .. " times; given up " .. given)
    eq(given, 0, "no leg's stretches given up half done")
    -- Each leg is due every 4.35 to 6.1 s (4,000 ms and 350 for each leg before it): at least twice in the 60 s the frames
    -- alone take.
    for i = 1, #legs do eq(refreshed[i] >= 2, true, "leg " .. i .. " worked out again " .. refreshed[i] .. " times") end
    Log.detailed, Log.sink = false, function() end
    Game.known, Game.position = savedKnown, savedPos
end)

test("while the map prepares a long leg every frame, a job the player waits for and a background job still run", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(90)
    setAll(false)
    seed = 99
    local pts = road(10000, 0, 0)
    Route.legs = { leg(pts) }
    local to = view(1, pts[1], pts[2], 0)
    local map = panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    -- Two jobs of 50 steps of about 4,000 instructions each (a millisecond of the instruction clock: more than a frame's
    -- 3 ms can hold): Work runs the front lane (Work.now) a step at least each tick while it has a job, and the background
    -- (Work.add) once it is empty, so the first is done within 50 frames and the second within 50 more.
    local function heavy() local k = 0 for i = 1, 2000 do k = k + i end return k end
    local searched, saved2, searchAt, saveAt = 0, 0, nil, nil
    local frames = 0
    MapLayer.dropWork("a new test")
    Work.add("test save", function() heavy() saved2 = saved2 + 1 return saved2 >= 50 end)
    repeat
        frames = frames + 1
        map.calls = {}
        if frames == 1 then Work.now("test search", function() heavy() searched = searched + 1 return searched >= 50 end) end
        Work.tick(3, 3) MapLayer.drawRoute(map, to, 1, false, nil) Work.endFrame()
        if not searchAt and searched >= 50 then searchAt = frames end
        if not saveAt and saved2 >= 50 then saveAt = frames end
    until (searchAt and saveAt) or frames > 400
    local preparing = MapLayer.preparing
    counting(false)
    getTimestampMs = saved
    note(string.format("other jobs beside the map: a 50-step job the player waits for done at frame %s, a 50-step background job at %s", tostring(searchAt), tostring(saveAt)))
    eq(searchAt ~= nil and searchAt <= 50, true, "the job the player waits for: frame " .. tostring(searchAt))
    eq(saveAt ~= nil and saveAt <= 100, true, "the background job: frame " .. tostring(saveAt))
    eq(searchAt > 1 and saveAt > searchAt, true, "each took frames")
    eq(preparing, true, "the map was still preparing all along")
    Work.cancel("test search") Work.cancel("test save")
    Game.known, Game.position = savedKnown, savedPos
end)

test("two maps drawing the route at once at different zooms each come to draw exactly what the old layer draws", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(120)
    setAll(false)
    seed = 7
    local legs = { leg(road(5000, 0, 0), true), leg(road(2000, 300, 200)) }
    Route.originX, Route.originY = legs[1].pts[1] - 20, legs[1].pts[2]
    local p = legs[1].pts
    local nearTo, farTo = view(1, p[1], p[2], 0.3), view(0.08, p[1], p[2], 0)
    local big, mini = panel(800, 600), panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    Route.legs = legs
    local frames, ready = 0, false
    repeat
        frames = frames + 1
        big.calls, mini.calls = {}, {}
        Work.tick(3, 3)
        MapLayer.drawRoute(big, nearTo, 1, false, nil)
        local bigReady = not MapLayer.preparing
        MapLayer.drawRoute(mini, farTo, 0.08, true, nil)
        ready = bigReady and not MapLayer.preparing
        Work.endFrame()
    until ready or frames > 5000
    counting(false)
    getTimestampMs = saved
    eq(ready, true, "both ready")
    note("two maps at once: both ready after " .. frames .. " frames")
    sameCalls(big.calls, oldDrawing(legs, nearTo, 1, false), "the big map")
    sameCalls(mini.calls, oldDrawing(legs, farTo, 0.08, true), "the minimap")
    Game.known, Game.position = savedKnown, savedPos
end)

test("zoomed far out while a far zoom is made, a frame draws no more lines than when it is ready and the finer zoom's 1,000 points", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    seed = 99
    local pts = road(9000, 0, 0)
    local l = leg(pts)
    Route.legs = { l }
    local near, far = view(1, pts[1], pts[2], 0), view(0.01, pts[1], pts[2], 0)
    local map = panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    -- The finest zoom made first (scale 1 is level 0); then at scale 0.01, level 8 (1.5 / 0.01 = 150, halved 8 times to
    -- 0.59), frame by frame until it is ready, counting each frame's lines.
    repeat frame(map, near, 1) until (l.runs and l.runs[1].lod[0] and not MapLayer.preparing)
    local most, frames = 0, 0
    local blank = 0
    repeat
        frame(map, far, 0.01)
        frames = frames + 1
        local lines = 0
        for _, c in ipairs(map.calls) do if c[1] == 1 then lines = lines + 1 end end
        if MapLayer.preparing and lines > most then most = lines end
        if MapLayer.preparing and lines == 0 then blank = blank + 1 end
    until not MapLayer.preparing or frames > 5000
    counting(false)
    getTimestampMs = saved
    local ready = 0
    for _, c in ipairs(map.calls) do if c[1] == 1 then ready = ready + 1 end end
    note(string.format("far zoom made after the finest: at most %d lines a frame while waiting (%d frames), %d once ready", most, frames, ready))
    eq(frames > 1, true, "it took frames")
    -- At most the frame drawn ready (dots in its place included) and the 1,000 points of the finest zoom standing in, two
    -- lines each.
    eq(most <= ready + 2000, true, "lines while waiting: " .. most .. " against " .. ready)
    eq(blank, 0, "the route on the panel every frame meanwhile")
    sameCalls(map.calls, oldDrawing({ leg(pts) }, far, 0.01, false), "and drawn ready as the old layer draws it")
    Game.known, Game.position = savedKnown, savedPos
end)

-- The lines of a frame whose first end is on the panel, and of those how many are of each width.
local function onPanel(map)
    local n, widths = 0, {}
    for _, c in ipairs(map.calls) do
        if c[1] == 1 and c[2] >= 0 and c[2] <= map.width and c[3] >= 0 and c[3] <= map.height then
            n = n + 1
            widths[c[6]] = (widths[c[6]] or 0) + 1
        end
    end
    return n, widths
end

test("zoomed in across several levels at once, the route stays on the panel every frame, drawn as roughly placed until its zoom is made", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts = road(9000, 0, 0)
    local l = leg(pts)
    Route.legs = { l }
    -- Centred on its middle: the line from its first point to its last is far off the panel at scale 1.
    local cx, cy = pts[9000 - 1], pts[9000]
    local far, near = view(0.1, cx, cy, 0), view(1, cx, cy, 0)
    local map = panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(map, far, 0.1) until (l.runs and l.runs[1].lod[4] and not MapLayer.preparing)
    -- Scale 0.1 is level 4, scale 1 level 0 (worked out by hand in the test of a zoom left).
    local frames, blank, road, broken, longest = 0, 0, 0, 0, 0
    repeat
        frame(map, near, 1)
        frames = frames + 1
        if MapLayer.preparing then
            local n, widths = onPanel(map)
            if n == 0 then blank = blank + 1 end
            road = road + (widths[7] or 0) + (widths[4] or 0)
            for _, c in ipairs(map.calls) do
                if c[1] == 1 and c[6] == 2 then
                    broken = broken + 1
                    local len = Util.dist(c[2], c[3], c[4], c[5])
                    if len > longest then longest = len end
                end
            end
        end
    until not MapLayer.preparing or frames > 5000
    counting(false)
    getTimestampMs = saved
    note("zoomed in from level 4 to 0: " .. frames .. " frames until ready, " .. blank .. " with nothing on the panel")
    eq(frames > 1, true, "it took frames")
    eq(blank, 0, "something of the route on the panel every frame")
    eq(road, 0, "a zoom four levels coarser is not drawn as the road (widths 7 and 4)")
    -- Drawn as a broken line along the road: many thin lines, none longer than a short dash (0.6 of 6 pixels), not one
    -- solid stroke for each piece of road.
    eq(broken > 20, true, "thin lines along the road: " .. broken)
    eq(longest <= 3.6 + 1e-6, true, "the longest " .. longest .. " pixels")
    sameCalls(map.calls, oldDrawing({ leg(pts) }, near, 1, false), "drawn ready as the old layer draws it")
    Game.known, Game.position = savedKnown, savedPos
end)

test("four and five maps drawing the route each frame (minimaps of a split screen) all come to be ready", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    seed = 99
    local pts = road(9000, 0, 0)
    local scales = { 1, 0.45, 0.2, 0.08, 0.03 }
    for _, k in ipairs({ 4, 5 }) do
        MapLayer.dropWork("a new test")
        Route.legs = { leg(pts) }
        local maps, views = {}, {}
        for i = 1, k do maps[i], views[i] = panel(400, 300), view(scales[i], pts[4001], pts[4002], 0) end
        getTimestampMs = instructionClock
        counting(true, 100)
        local frames, all = 0, false
        repeat
            frames = frames + 1
            Work.tick(3, 3)
            all = true
            for i = 1, k do
                maps[i].calls = {}
                MapLayer.drawRoute(maps[i], views[i], scales[i], i > 1, nil)
                if MapLayer.preparing then all = false end
            end
            Work.endFrame()
        until all or frames > 4000
        counting(false)
        getTimestampMs = saved
        note(k .. " maps at once: all ready after " .. frames .. " frames")
        eq(all, true, k .. " maps all ready")
    end
    Game.known, Game.position = savedKnown, savedPos
end)

test("an error in the drawing after the map's job has begun still ends the job, so the jobs behind it run", function()
    local savedKnown, savedPos, saved, savedNow = Game.known, Game.position, getTimestampMs, Work.now
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(90)
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts = road(10000, 0, 0)
    Route.legs = { leg(pts) }
    local map = panel(800, 600)
    -- A scale that is not a number fails where the zoom level is worked out, after the job's first slice and before
    -- anything is drawn. The log's guard rests a job that failed lately (the test of a failed task): not this one.
    Log.faults["work:mapprep"] = nil
    local unfinished = false
    Work.now = function(...)
        savedNow(...)
        if Work.busy("mapprep") then unfinished = true end
    end
    getTimestampMs = instructionClock
    counting(true, 100)
    Work.tick(3, 3)
    local ok = pcall(MapLayer.drawRoute, map, view(1, pts[1], pts[2], 0), {}, false, nil)
    Work.now = savedNow
    Work.endFrame()
    eq(ok, false, "the error goes on to the caller")
    eq(unfinished, true, "the map's job was running, its first slice over and the leg not done")
    eq(Work.busy("mapprep"), false, "the map's job ended")
    eq(MapLayer.queued() > 0, true, "its work still waits")
    local steps = 0
    Work.add("test save", function() steps = steps + 1 return true end)
    Work.tick(3, 3) Work.endFrame()
    counting(false)
    getTimestampMs = saved
    eq(steps, 1, "a background job ran at the next tick")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a route cleared while no map draws lets the map's work go at once", function()
    local savedKnown, savedPos, saved, savedPlan = Game.known, Game.position, getTimestampMs, Route.plan
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(90)
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts = road(10000, 0, 0)
    Route.legs = { leg(pts) }
    local map = panel(800, 600)
    getTimestampMs = function() return 5000 end
    -- One frame with a clock that stands still: the job's first slice runs until the frame's budget, which it never
    -- reaches, so cut short: the work for a leg of 10,000 points is still waiting after a single step of each kind.
    local savedNow = Work.now
    Work.now = function(key, step, done, failed) return savedNow(key, function() step() return true end, done, failed) end
    MapLayer.drawRoute(map, view(1, pts[1], pts[2], 0), 1, false, nil)
    Work.now = savedNow
    eq(MapLayer.queued() > 0, true, "work waits")
    Route.plan = nil
    Route.calculate("test")
    eq(MapLayer.queued(), 0, "let go when the route was cleared")
    Route.plan = savedPlan
    getTimestampMs = saved
    Game.known, Game.position = savedKnown, savedPos
end)

test("a route ended with every stop reached while no map draws lets the map's work go too (Opus review)", function()
    local savedKnown, savedPos, saved, savedPlan = Game.known, Game.position, getTimestampMs, Route.plan
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(90)
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts = road(10000, 0, 0)
    Route.legs = { leg(pts) }
    local map = panel(800, 600)
    getTimestampMs = function() return 5000 end
    local savedNow = Work.now
    Work.now = function(key, step, done, failed) return savedNow(key, function() step() return true end, done, failed) end
    MapLayer.drawRoute(map, view(1, pts[1], pts[2], 0), 1, false, nil)
    Work.now = savedNow
    eq(MapLayer.queued() > 0, true, "work waits")
    -- A plan whose one stop is reached: nothing left to go, so the calculation ends with no legs.
    local savedEnv, savedLegs = Route.env, Route.legs
    Route.env = { position = function() return 0, 0, 0 end, driving = function() return false end, later = function(step, done) while not step() do end if done then done() end end }
    Route.legs = {}
    Route.goTo({ name = "Done", x = 5, y = 5 })
    -- The work waiting is for the leg drawn above: it stands for the plan's leg, as a real leg it has a signature and a stop.
    savedLegs[1].sig, savedLegs[1].stop = "test-leg", Route.plan.stops[1]
    Route.legs = savedLegs
    Route.plan.stops[1].done = true
    Route.calculate("arrived")
    Route.env = savedEnv
    eq(#Route.legs, 0, "no leg left")
    eq(MapLayer.queued(), 0, "let go when the last stop was reached")
    Route.plan = savedPlan
    getTimestampMs = saved
    Game.known, Game.position = savedKnown, savedPos
end)

test("deep in on a long straight road between points far apart, the rough stand-in keeps its short dashes, cut to the panel", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    -- A road east with a point every 600 tiles: at scale 4 one segment is 2,400 pixels, far wider than the panel.
    local pts = {}
    for i = 0, 40 do pts[#pts + 1] = i * 600 pts[#pts + 1] = 0 end
    local l = leg(pts)
    Route.legs = { l }
    local cx = pts[#pts - 1] / 2
    local far, near = view(0.1, cx, 0, 0), view(4, cx, 0, 0)
    local map = panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(map, far, 0.1) until (l.runs and l.runs[1].lod[4] and not MapLayer.preparing)
    local frames, longest, most = 0, 0, 0
    repeat
        frame(map, near, 4)
        frames = frames + 1
        if MapLayer.preparing then
            local thin = 0
            for _, c in ipairs(map.calls) do
                if c[1] == 1 and c[6] == 2 then
                    thin = thin + 1
                    local len = Util.dist(c[2], c[3], c[4], c[5])
                    if len > longest then longest = len end
                end
            end
            if thin > most then most = thin end
        end
    until not MapLayer.preparing or frames > 5000
    counting(false)
    getTimestampMs = saved
    note("deep zoom on a sparse straight road: " .. frames .. " frames until ready, at most " .. most .. " thin dashes a frame, the longest " .. longest .. " px")
    -- By hand: dashes 0.6 of 6 pixels; the panel's diagonal is 1,000 pixels, so at most about 1,000 / 6 + 2 dashes for the
    -- one or two segments across it.
    eq(longest <= 3.6 + 1e-6, true, "the longest dash " .. longest .. " pixels")
    eq(most <= 2 * (1000 / 6 + 2), true, "dashes a frame " .. most)
    Game.known, Game.position = savedKnown, savedPos
end)

test("work for what is on the screen goes before a refresh of stretches already worked out, though asked for after it", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(60)
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 31
    local pts = road(3000, 0, 0)
    local l = leg(pts)
    Route.legs = { l }
    local near, far = view(1, pts[1], pts[2], 0), view(0.2, pts[1], pts[2], 0)
    local map = panel(800, 600)
    local extra = 0
    getTimestampMs = function() return extra + instructionClock() end
    counting(true, 100)
    repeat frame(map, near, 1) until l.runs and not MapLayer.preparing
    eq(l.runsDone, false, "partly undiscovered")
    -- Its refresh due (20 s on), and in the same frame zoomed out to scale 0.2, level 3 (1.5 / 0.2 = 7.5, halved 3 times
    -- to 0.94): the refresh is asked for first (the leg's turn), the zoom's pieces after.
    extra = extra + 20000
    local lines = {}
    Log.detailed, Log.sink = true, function(text) lines[#lines + 1] = text end
    local was, frames = l.runsAt, 0
    repeat frame(map, far, 0.2) frames = frames + 1 until (l.runsAt ~= was and not MapLayer.preparing) or frames > 5000
    Log.detailed, Log.sink = false, function() end
    counting(false)
    getTimestampMs = saved
    local runsAt, lastLod, lods = nil, 0, 0
    for i, t in ipairs(lines) do
        if t:find("route drawing: ready", 1, true) then
            if t:find('"kind":"runs"', 1, true) and not runsAt then runsAt = i end
            if t:find('"kind":"lod"', 1, true) and t:find('"level":3', 1, true) then lastLod, lods = i, lods + 1 end
        end
    end
    note("a refresh and a zoom asked for at once: " .. lods .. " pieces ready at line " .. lastLod .. " at the latest, the refresh at line " .. tostring(runsAt))
    eq(runsAt ~= nil, true, "the refresh was done")
    eq(lods > 0, true, "pieces were made for the zoom")
    eq(lastLod < runsAt, true, "every one before the refresh")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a finer zoom stands in for one being made only within 1,000 points a round of every map, the rest dotted piece by piece", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    -- A dense road: all its 9,000 points within a few hundred tiles, so a finer zoom has many on the panel.
    local pts, x, y, heading = {}, 0, 0, 0
    for i = 1, 9000 do
        heading = heading + (rand() - 0.5) * 0.8
        x, y = x + math.cos(heading) * 1.5, y + math.sin(heading) * 1.5
        if x * x + y * y > 300 * 300 then heading = heading + math.pi end
        pts[i * 2 - 1], pts[i * 2] = x, y
    end
    local l = leg(pts)
    Route.legs = { l }
    local a, b = panel(800, 600), panel(800, 600)
    local nearA, nearB = view(1, 0, 0, 0), view(1, 40, 40, 0.5)
    local farA, farB = view(0.6, 0, 0, 0), view(0.6, 40, 40, 0.5)
    getTimestampMs = instructionClock
    counting(true, 100)
    -- A round: each map drawn once; whether each was still preparing as it drew.
    local waits = {}
    local function round(ta, tb, scale)
        a.calls, b.calls = {}, {}
        Work.tick(3, 3)
        MapLayer.drawRoute(a, ta, scale, false, nil)
        waits[a] = MapLayer.preparing
        MapLayer.drawRoute(b, tb, scale, false, nil)
        waits[b] = MapLayer.preparing
        Work.endFrame()
        return not waits[a] and not waits[b]
    end
    repeat until round(nearA, nearB, 1)
    -- Scale 1 is level 0, scale 0.6 level 1 (0.8 / 0.6 = 1.33, halved once): level 0 stands in for it. Each point of a
    -- piece drawn as the road is two lines at most (edge and colour), so a round draws at most 2,000 of the road's widths
    -- (7 and 4) on both maps together.
    local frames, most, blank, used, done = 0, 0, 0, 0, false
    repeat
        done = round(farA, farB, 0.6)
        frames = frames + 1
        if not done then
            local roadLines = 0
            -- A map that drew after the zoom was made in the round draws it (not standing in): not counted.
            for _, m in ipairs({ a, b }) do
                if waits[m] then
                    for _, c in ipairs(m.calls) do if c[1] == 1 and (c[6] == 7 or c[6] == 4) then roadLines = roadLines + 1 end end
                end
                if onPanel(m) == 0 then blank = blank + 1 end
            end
            if roadLines > most then most = roadLines end
            if roadLines > 0 then used = used + 1 end
        end
    until done or frames > 5000
    counting(false)
    getTimestampMs = saved
    note(string.format("a finer zoom standing in on two maps: %d rounds; at most %d lines of the road a round; %d rounds used it", frames, most, used))
    eq(frames > 1, true, "it took rounds")
    eq(most <= 2000, true, "lines of the road a round: " .. most)
    eq(used > 0, true, "the finer zoom stood in")
    eq(blank, 0, "both maps show the route every round")
    Game.known, Game.position = savedKnown, savedPos
end)

test("holding zoom work back is said when it begins and when it ends, not every frame", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = byTurns
    setAll(false)
    MapLayer.dropWork("a new test")
    -- 1,000 points by turns: 183 discovered stretches, all on the panel zoomed out, more than wait at once.
    local pts = eastward(1000)
    local l = leg(pts)
    Route.legs = { l }
    local scale = 700 / 7300
    local function far(px, py) return 50 + (px - pts[1]) * scale, 300 + py * scale end
    local map = panel(800, 600)
    local lines = {}
    Log.detailed, Log.sink = true, function(text) lines[#lines + 1] = text end
    getTimestampMs = instructionClock
    counting(true, 100)
    local frames = 0
    repeat frame(map, far, scale) frames = frames + 1 until (not MapLayer.preparing) or frames > 5000
    counting(false)
    getTimestampMs = saved
    Log.detailed, Log.sink = false, function() end
    local began, ended = {}, {}
    for i, t in ipairs(lines) do
        if t:find("zoom work left for later frames", 1, true) then began[#began + 1] = i end
        if t:find("no zoom work held back", 1, true) then ended[#ended + 1] = i end
    end
    note("zoom work held back over " .. frames .. " frames: said " .. #began .. " time(s) as it began, " .. #ended .. " as it ended")
    eq(frames > 10, true)
    eq(#began, 1, "said once as it began")
    eq(#ended, 1, "and once as it ended")
    eq(began[1] < ended[1], true)
    Game.known, Game.position = savedKnown, savedPos
end)

for _, line in ipairs(report) do io.write(line, "\n") end
T.finish()
