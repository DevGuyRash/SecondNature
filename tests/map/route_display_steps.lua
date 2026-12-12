-- SYS-03, UX-04: the route's line is prepared in steps. What a leg is drawn from (the box around it, its stretches through
-- discovered and undiscovered country, each simplified for a zoom) is worked out by jobs whose busiest step does not grow
-- with the length of the leg, and once ready the map draws exactly what it drew when all of it was worked out in one go.
-- The oracle is the map layer as it was before (6bc83b6), copied below whole for the route: its one-shot functions and its
-- drawing, with one rule changed since with the layer (a piece is discovered only if both its ends are: runsOf's add). Step costs are Lua VM instructions (debug.sethook with a count of 1), so they do not depend on the machine; the
-- clock a frame is bounded by is made of the same count where a test needs frames (`RATE` instructions a millisecond).
--   lua5.1 tests/map/route_display_steps.lua
-- A step's cost is counted with the debugger's instruction hook, which the game's Kahlua has none of: the tests that count (the
-- step costs, and the frames made of them, `counting` below) are skipped there, every other one runs in both lanes.
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local eq = T.eq
local say = print -- (the game stand-in puts its own console in place of print)
local log = T.quietLog()
T.installGame()
T.S.load("core/ui/doubles.lua")
getTimestampMs = function() return 5000 end

-- The map's log, written down: capture() returns the list of what the module's logger is told (each the event's name, then its
-- fields as key="value") until release().
local restoreLog
local function capture()
    local lines
    lines, restoreLog = T.captureLog(log)
    return lines
end
local function release() if restoreLog then restoreLog() restoreLog = nil end end

local Geom = require "SecondNature/Core/Lang/Geom"
local Tables = require "SecondNature/Core/Lang/Tables"
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local Route = require "SecondNature/Map/Route"
local Theme = require "SecondNature/Core/UI/Theme"
local Work = require "SecondNature/Core/Runtime/Work"
local MapLayer = require "SecondNature/Map/UI/MapLayer"
-- What Install does when the module installs: the route's clearing is told to the layer (nothing is set at load).
MapLayer.install()

-- Every test begins from what the one before left: a test that is skipped part way (it counts instructions, and Kahlua cannot)
-- puts back what it had replaced, and the map's work is let go. With SN_MAP_TIMES set, the seconds each test took are written to
-- stderr (this spec is the slowest: where its time goes).
local timed = T.isPlain and os.getenv("SN_MAP_TIMES") ~= nil
local function test(name, fn)
    local began = timed and os.clock() or 0
    local known, position, clock, get, now, paused = Game.known, Game.position, getTimestampMs, Options.get, Work.now, isGamePaused
    local legs, plan = Route.legs, Route.plan
    T.test(name, fn)
    Game.known, Game.position, getTimestampMs, Options.get, Work.now, isGamePaused = known, position, clock, get, now, paused
    Route.legs, Route.plan = legs, plan
    release()
    MapLayer.dropWork("a test ended")
    if timed then io.stderr:write(string.format("%7.1f s  %s\n", os.clock() - began, name)) end
end

-- The oracle: ui/MapLayer.lua at 6bc83b6, from "The route's drawing calls" to drawRoute, as it was (its Forget left out),
-- but for the rule in runsOf's add (an undiscovered stretch ends at the first discovered place: a review).
local Old = {}
-- The route's colour as the map draws it: {r, g, b} of the core Theme's `route` accent.
local function routeShade() local c = Theme.accent("route") return { c.r, c.g, c.b } end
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
                if Geom.project(pts[k * 2 - 1], pts[k * 2], pts[from * 2 - 1], pts[from * 2], pts[i * 2 + 1], pts[i * 2 + 2]) > tolerance then far = true break end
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
                -- Neighbours share the point where one ends and the next begins. (Changed from 6bc83b6 with the layer, GPT
                -- a review: an undiscovered stretch ends at the first discovered place, not the last undiscovered,
                -- so the piece where discovery begins is not drawn as the road.)
                if last then
                    if known then last.pts[#last.pts + 1], last.pts[#last.pts + 2] = x, y end
                    run.pts[1], run.pts[2] = last.pts[#last.pts - 1], last.pts[#last.pts]
                    if known then return end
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
                local pieces = math.max(1, math.ceil(Geom.dist(ax, ay, bx, by) / PIECE))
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
        local d = Geom.dist(ax, ay, bx, by)
        local n = math.floor(d / period) + 1
        local first, last = 0, n - 1
        if n > 60 then
            -- The middle of the panel is nearest to this far along.
            local _, _, _, t = Geom.project(w / 2, h / 2, ax, ay, bx, by)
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
            local b = leg.mapBoxPts == leg.pts and leg.mapBox or nil
            if not b then
                local p = leg.pts
                b = { p[1], p[2], p[1], p[2] }
                for k = 3, #p - 1, 2 do
                    local px, py = p[k], p[k + 1]
                    if px < b[1] then b[1] = px elseif px > b[3] then b[3] = px end
                    if py < b[2] then b[2] = py elseif py > b[4] then b[4] = py end
                end
                leg.mapBox, leg.mapBoxPts = b, leg.pts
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
        if map.mapDueFor ~= dueFor then map.mapNextDue, map.mapDueFor = nil, dueFor end
        if not (map.mapNextDue and now < map.mapNextDue) then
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
            if pick then runsOf(Route.legs[pick], pick) map.mapNextDue = nil
            else map.mapNextDue = nextDue end
        end
        -- The same view, route, position, setting, knowledge of the stretches and second as a
        -- frame before: its calls again. Once a second they are worked out afresh anyway.
        local key = still and table.concat({ still, Route.version, Route.legSerial or 0, #Route.legs, math.floor(now / 1000),
            Old.runsRev, all and 1 or 0 }, "|")
        if key and map.mapRouteKey == key then
            replay(map, map.mapRouteCalls, map.mapRouteN)
            return
        end
        -- Kept only once the view (not the route) has stayed the same for a frame: while it
        -- moves (following the player) every frame is new, and keeping its calls would be wasted.
        if still and map.mapLastView == still then REC, RECN = {}, 0 else REC, RECN = nil, 0 end
        map.mapLastView = still
        -- First what to draw, in order (later legs under the next one); then how far apart the
        -- dashes go for how much dashed line is on screen in this view; then the drawing.
        local ops, total = {}, 0
        local function dash(x1, y1, x2, y2, c)
            local ax, ay = to(x1, y1)
            local bx, by = to(x2, y2)
            local d = Geom.dist(ax, ay, bx, by)
            if d < 2 then return end
            local t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
            if not t0 then return end
            total = total + d * (t1 - t0)
            ops[#ops + 1] = { ax, ay, bx, by, c }
        end
        for i = #Route.legs, 1, -1 do
            local leg = Route.legs[i]
            local c = i == 1 and routeShade() or LATER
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
        if REC then map.mapRouteKey, map.mapRouteCalls, map.mapRouteN = key, REC, RECN
        else map.mapRouteKey = nil end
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
    if not T.isPlain then if on then T.skip("instructions are counted with debug.sethook: plain Lua only") end return end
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
    eq(map.mapRouteKey, nil, "a frame not ready is not kept")
    -- What was drawn: dots (width 2, fainter than the dashes of country not discovered: 0.6 against 0.9) along the straight
    -- line from the first point to the last, and at most one square of 2 pixels, as faint, on the leg itself (one of up to
    -- 64 of its points looked at, the first on the panel).
    local ax, ay = to(pts[1], pts[2])
    local bx, by = to(pts[#pts - 1], pts[#pts])
    eq(#map.calls > 0, true, "something drawn")
    local squares = 0
    for _, c in ipairs(map.calls) do
        if c[1] == 2 then
            squares = squares + 1
            eq(c[4], 2, "a square of 2") eq(c[9], 0.6, "faint")
            local near = math.huge
            for k = 1, #pts - 1, 2 do
                local px, py = to(pts[k], pts[k + 1])
                near = math.min(near, Geom.dist(px, py, c[2] + 1, c[3] + 1))
            end
            eq(near < 1.5, true, "the square on a point of the leg: " .. near)
        else
            eq(c[1], 1) eq(c[6], 2, "a dot") eq(c[10], 0.6, "faint")
            local d = Geom.project(c[2], c[3], ax, ay, bx, by)
            eq(d < 1e-6, true, "on the line from end to end: " .. d)
        end
    end
    eq(squares <= 1, true, "at most one square")
    getTimestampMs = saved
    Game.known, Game.position = savedKnown, savedPos
end)

test("a result worked out for a leg the route no longer has, or for points it no longer has, is never applied", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(150)
    setAll(false)
    local lines = capture()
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
    release()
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
    local lines = capture()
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
    for _, line in ipairs(lines) do if line:find("not drawn any more", 1, true) and line:find('level="0"', 1, true) then gaveUp = true end end
    eq(gaveUp, true, "given up, and said so")
    sameCalls(map.calls, oldDrawing({ leg(pts) }, far, 0.1, false), "drawn as at its own zoom")
    release()
    Game.known, Game.position = savedKnown, savedPos
end)

-- Begun: the leg's stretches through undiscovered country are being worked out and a step of it has been taken.
local function runsBegun(l) local t = l.mapRunsTask return t and t.live and t.steps > 0 end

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
    for _, r in ipairs(runs) do if r.known and not Tables.isEmpty(r.lod) then filled = filled + 1 end end
    eq(filled > 3, true, "levels made for its stretches")
    local rev = MapLayer.runsRev
    -- A refresh is asked for by a drawing and worked on in the next frame's tick (MapLayer's LATER_JOB), then drawn.
    local function again() MapLayer.drawRoute(map, to, 0.05, false, nil) Work.tick(3, 3) MapLayer.drawRoute(map, to, 0.05, false, nil) end
    clock = clock + 10000
    again()
    eq(l.runsAt, clock, "worked out again") eq(l.runs, runs, "the same: kept") eq(MapLayer.runsRev, rev, "nothing to draw afresh")
    -- East of 7,000 all of it discovered now.
    Game.known = function(x) return x > 7000 or gaps(x) end
    clock = clock + 10000
    again()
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
    local lines = capture()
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
    for _, l in ipairs(lines) do if l:find("route drawing: work failed", 1, true) and l:find('kind="runs"', 1, true) then warned = warned + 1 end end
    eq(warned, 1, "said once, not retried every frame")
    -- Its line meanwhile: dashes on the straight line from its first point to its last, among the other leg's drawing.
    local ax, ay = to(a.pts[1], a.pts[2])
    local bx, by = to(a.pts[#a.pts - 1], a.pts[#a.pts])
    local onLine = 0
    for _, c in ipairs(map.calls) do if c[1] == 1 and c[6] == 2 and Geom.project(c[2], c[3], ax, ay, bx, by) < 1e-6 then onLine = onLine + 1 end end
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
    release()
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
-- 10,000 against 20,000 points: at 1,000 a job's later phase (cutting a level into pieces) may not fill a step, so its
-- busiest step there is an earlier phase's and a longer leg's can be larger without growing with the length.
test("each job's busiest step is bounded whatever the length of the leg: 10,000 against 20,000 points", function()
    local savedKnown, saved = Game.known, getTimestampMs
    getTimestampMs = function() return 5000 end
    Game.known = knownIn(90)
    setAll(false)
    local most, steps = {}, {}
    for _, n in ipairs({ 1000, 10000, 20000 }) do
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
        eq(most[1000][kind] <= LIMIT, true, kind .. " at 1,000 points: " .. most[1000][kind] .. " instructions")
        local a, b = most[10000][kind], most[20000][kind]
        note(string.format("%s: busiest step %d instructions at 10,000 points (%d steps), %d at 20,000 (%d steps)", kind, a, steps[10000][kind], b, steps[20000][kind]))
        eq(b <= a * 1.35, true, kind .. ": the busiest step grew " .. b .. " / " .. a)
        eq(b <= LIMIT, true, kind .. ": " .. b .. " instructions")
        eq(steps[20000][kind] >= steps[10000][kind] * 1.5, true, kind .. ": more steps for a longer leg, not longer ones")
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
    -- millisecond (a slice under one counts as none): 10 ms and four steps at the most (worked out from the core's Work).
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
-- (The map's refreshes are a background job, Work.add: counted as steps too.)
local function countingSteps(fn)
    local savedNow, savedAdd = Work.now, Work.add
    local box = { total = 0, most = 0 }
    local function counted(step)
        return function()
            local before = count
            local r = step()
            local cost = count - before
            box.total = box.total + cost
            if cost > box.most then box.most = cost end
            return r
        end
    end
    Work.now = function(key, step, done, failed) return savedNow(key, counted(step), done, failed) end
    Work.add = function(key, step, done, failed, onCancel) return savedAdd(key, counted(step), done, failed, onCancel) end
    local ok, err = pcall(fn, box)
    Work.now, Work.add = savedNow, savedAdd
    if not ok then error(err, 0) end
end

test("a long leg through land discovered and undiscovered by turns: a whole frame does not grow with it, nor the work waiting, zoomed in or out", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    Game.known = byTurns
    setAll(false)
    local near, waiting, overview = {}, {}, {}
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
            -- Zoomed out, the whole leg on the panel across 700, 1,100 and 2,000 pixels of one 100 wider, its stretches known
            -- (from the frames above): the most tasks waiting at the end of a frame, over the first 60 frames, and each whole
            -- frame while the zoom's levels are made, less the job's steps.
            Route.legs = { l }
            for _, span in ipairs({ 700, 1100, 2000 }) do
                MapLayer.dropWork("another width")
                -- The levels made for the width before let go (700 to 2,000 pixels are levels 4 and 3: some the same).
                for _, r in ipairs(l.runs) do r.lod, r.lodWant = {}, nil end
                l.runs.ready = nil
                local scale = span / (n * 7.3)
                local function far(x, y) return 50 + (x - pts[1]) * scale, 300 + y * scale end
                local map = panel(span + 100, 600)
                local saved = getTimestampMs
                getTimestampMs = instructionClock
                counting(true, 100)
                local most, worst, frames = 0, 0, 0
                for _ = 1, 60 do
                    map.calls = {}
                    local before, inSteps = count, box.total
                    Work.tick(3, 3) MapLayer.drawRoute(map, far, scale, false, nil) Work.endFrame()
                    if MapLayer.queued() > most then most = MapLayer.queued() end
                    if MapLayer.preparing then
                        frames = frames + 1
                        local outside = (count - before) - (box.total - inSteps)
                        if outside > worst then worst = outside end
                    end
                end
                counting(false)
                getTimestampMs = saved
                if span == 700 then waiting[n] = most end
                overview[span .. ":" .. n] = { worst = worst, frames = frames }
                note(string.format("by turns, zoomed out across %d px, %d points: at most %d tasks waiting at the end of a frame; %d frames waiting, each at most %d instructions outside the job's steps",
                    span, n, most, frames, worst))
            end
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
    -- Zoomed out, the whole leg on the panel at any width, its levels waited for. What such a frame may cost is the test
    -- of waiting frames against the same view ready, below (groups found ready are drawn as when ready).
    for _, span in ipairs({ 700, 1100, 2000 }) do
        local a, b = overview[span .. ":1000"], overview[span .. ":10000"]
        eq(a.frames > 0 and b.frames > 0, true, span .. " px: frames waiting zoomed out")
    end
    Game.known, Game.position = savedKnown, savedPos
end)

-- The lines of a frame of the road's widths (edge 7, colour 4: not a minimap) with both ends between two places on the
-- panel, across.
local function roadLinesIn(calls, left, right)
    local out = {}
    for _, c in ipairs(calls) do
        if c[1] == 1 and (c[6] == 7 or c[6] == 4) and c[2] >= left and c[2] <= right and c[4] >= left and c[4] <= right then out[#out + 1] = c end
    end
    return out
end

-- The road east of the refresh test above, undiscovered every third 100 tiles (200 to 300, 500 to 600, ...), drawn at
-- scale 0.5 centred on x 7,150 (level 1: 0.8 / 0.5 = 1.6, halved once; the panel from x 6,350 to 7,950) until ready, one
-- step of the map's job each time a drawing serves it so the frames between a refresh and what follows it can be seen;
-- then 6,000 to 8,400 discovered too and the refresh due: the 17 stretches from the first point after 6,000 to the last
-- before 8,600 (9 discovered, 8 not) become one, wider than the panel. `each(map, l, merged, to)` after every frame from
-- then on, while it returns nil.
local function gapsOf(x) return math.floor(x / 100) % 3 ~= 2 end
local function mergedByRefresh(each)
    local savedNow = Work.now
    Work.now = function(key, step, done, failed) return savedNow(key, function() step() return true end, done, failed) end
    local clock = 5000
    local saved = getTimestampMs
    getTimestampMs = function() return clock end
    local pts = eastward(2000)
    local l = leg(pts)
    Route.legs = { l }
    Game.known = gapsOf
    local to = view(0.5, 7150, 0, 0)
    local map = panel(800, 600)
    local frames = 0
    repeat frame(map, to, 0.5) frames = frames + 1 until (l.runs and not MapLayer.preparing) or frames > 5000
    local runs = l.runs
    Game.known = function(x) return (x >= 6000 and x < 8400) or gapsOf(x) end
    clock = clock + 10000
    local merged, result
    repeat
        frame(map, to, 0.5)
        frames = frames + 1
        if l.runs ~= runs and not merged then
            for _, r in ipairs(l.runs) do
                if r.known and r.pts[1] >= 6000 and r.pts[1] < 6010 and r.pts[#r.pts - 1] > 8500 then merged = r end
            end
        end
        if merged then result = each(map, l, merged, to) end
    until result ~= nil or frames > 20000
    Work.now, getTimestampMs = savedNow, saved
    return result, pts, to
end

test("a refresh that replaces stretches draws the old ones' zoom levels inside each new one until it has its own, not a straight line, then as the old layer", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    -- On the panel x is 400 + 0.5 (x - 7,150), and back.
    local function wx(px) return 7150 + (px - 400) / 0.5 end
    -- An old stretch not discovered runs from the last point before an undiscovered 100 tiles (7.3 apart) to the first
    -- after them.
    local function inOldGap(x) return not gapsOf(x) or not gapsOf(x + 7.3) or not gapsOf(x - 7.3) end
    -- What the old layer drew of the old discovery as the road (the oracle): every line of the road's widths on the panel.
    Game.known = gapsOf
    local want = roadLinesIn(oldDrawing({ leg(eastward(2000)) }, view(0.5, 7150, 0, 0), 0.5, false), -1, 801)
    local frames, standing, astray, entries = 0, 0, 0, nil
    local result, pts, to = mergedByRefresh(function(map, l, merged)
        local own = false
        for lv = 0, 8 do if merged.lod[lv] then own = true end end
        if not own then
            frames = frames + 1
            entries = entries or (merged.was and merged.was.n)
            -- The road where the old stretches discovered were, line for line as the old layer drew them; over those not
            -- discovered dotted (width 2, faint), not dashed as undiscovered (width 3), and dotted nowhere else.
            local got = roadLinesIn(map.calls, -1, 801)
            local ok = #got == #want and #got > 0
            if ok then
                for i = 1, #got do for k = 1, 10 do if got[i][k] ~= want[i][k] then ok = false end end end
            end
            local dots = 0
            for _, c in ipairs(map.calls) do
                if c[1] == 1 and c[6] == 3 then ok = false end
                if c[1] == 1 and c[6] == 2 and c[10] == 0.6 then
                    dots = dots + 1
                    if not (inOldGap(wx(c[2])) and inOldGap(wx(c[4]))) then astray = astray + 1 end
                end
            end
            if ok and dots > 0 then standing = standing + 1 end
            return nil
        end
        if MapLayer.preparing then return nil end
        return { calls = map.calls, was = merged.was }
    end)
    note(string.format("a refresh joining 17 stretches into one: %d frames before it had a level of its own, %d of them drawn from the old ones' levels as the old layer drew them, %d dots outside the old undiscovered stretches",
        frames, standing, astray))
    eq(result ~= nil, true, "it came to be ready")
    eq(entries, 17, "the old stretches wholly inside the new one")
    eq(frames > 1, true, "frames drawn before the new stretch had a level of its own: " .. frames)
    eq(standing, frames, "each drawn from the old stretches' levels where they were discovered, dotted where not")
    eq(astray, 0, "no dotted line over what was discovered before")
    eq(result.was, nil, "what stood in let go once it had a level of its own")
    sameCalls(result.calls, oldDrawing({ leg(pts) }, to, 0.5, false), "drawn ready as the old layer draws it")
    Game.known, Game.position = savedKnown, savedPos
end)

test("what stands in for a stretch worked out again is never drawn once the leg has other points", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    local drawn, road = nil, nil
    mergedByRefresh(function(map, l, merged, to)
        if not merged.was then return nil end
        -- Standing in this frame: the leg given other points (the same road 40 tiles south: 10 pixels lower on the panel).
        local other = {}
        for i = 1, #l.pts, 2 do other[i], other[i + 1] = l.pts[i], l.pts[i + 1] + 40 end
        l.pts = other
        frame(map, to, 0.5)
        drawn, road = MapLayer.preparing, #roadLinesIn(map.calls, -1e9, 1e9)
        return true
    end)
    eq(drawn, true, "worked out again from its new points")
    eq(road, 0, "nothing drawn as the road from the old points or what stood in for them")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a whole long leg discovered at once: what stands in for its one stretch costs a frame no more with ten times the length", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    local res = {}
    countingSteps(function(box)
        for _, n in ipairs({ 1000, 10000 }) do
            MapLayer.dropWork("a new test")
            Game.known = byTurns
            local pts = eastward(n)
            local l = leg(pts)
            Route.legs = { l }
            local to = view(1, pts[1], pts[2], 0)
            local map = panel(800, 600)
            local extra = 0
            getTimestampMs = function() return extra + instructionClock() end
            counting(true, 1)
            repeat frame(map, to, 1) until l.runs and not MapLayer.preparing
            local old = #l.runs
            -- All of it discovered, its refresh due: one stretch the whole leg, every old one inside it.
            Game.known = function() return true end
            extra = extra + 20000
            local r = { frames = 0, outside = 0, entries = 0, old = old }
            local frames = 0
            box.most = 0
            repeat
                local before, inSteps = count, box.total
                frame(map, to, 1)
                frames = frames + 1
                local run = l.runs and l.runs[1]
                if #l.runs == 1 and run.was and MapLayer.preparing then
                    local own = false
                    for lv = 0, 8 do if run.lod[lv] then own = true end end
                    if not own then
                        r.frames, r.entries = r.frames + 1, run.was.n
                        local outside = (count - before) - (box.total - inSteps)
                        if outside > r.outside then r.outside = outside end
                    end
                end
            until (#l.runs == 1 and not MapLayer.preparing) or frames > 20000
            counting(false)
            r.step = box.most
            res[n] = r
            note(string.format("a whole leg of %d points discovered at once (%d old stretches inside its one): %d frames drawn from them, a frame at most %d instructions outside the job's steps; busiest step %d",
                n, r.entries, r.frames, r.outside, r.step))
        end
    end)
    getTimestampMs = saved
    -- The old stretches: the 20-tile squares the road crosses (worked out by hand above).
    eq(res[1000].old, 366) eq(res[10000].old, 3651)
    -- Of them, those with a piece: all 366 at 1,000 points; at 10,000 the last (x 73,000, square 3,650, discovered, the first
    -- place after the undiscovered square 3,649) is a discovered place alone, no piece: 3,650.
    eq(res[1000].entries, 366) eq(res[10000].entries, 3650)
    eq(res[1000].frames > 0 and res[10000].frames > 0, true, "frames drawn from them")
    eq(res[10000].outside <= res[1000].outside * 1.35, true, "a frame outside the steps: " .. res[10000].outside .. " / " .. res[1000].outside)
    -- Its stretches worked out again and compared with the old, each old one inside it taken in a step's count of them.
    eq(res[10000].step <= LIMIT, true, "busiest step: " .. res[10000].step)
    Game.known, Game.position = savedKnown, savedPos
end)

test("several legs partly undiscovered on the panel: each has its stretches worked out again in turn, and none is given up half done", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(60)
    setAll(false)
    MapLayer.dropWork("a new test")
    local lines = capture()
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
    for _, l in ipairs(lines) do if l:find("work given up", 1, true) and l:find('kind="runs"', 1, true) then given = given + 1 end end
    note("six legs partly undiscovered, 1,200 frames: worked out again " .. table.concat(refreshed, ", ") .. " times; given up " .. given)
    eq(given, 0, "no leg's stretches given up half done")
    -- Each leg is due every 4.35 to 6.1 s (4,000 ms and 350 for each leg before it): at least twice in the 60 s the frames
    -- alone take.
    for i = 1, #legs do eq(refreshed[i] >= 2, true, "leg " .. i .. " worked out again " .. refreshed[i] .. " times") end
    release()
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
                    local len = Geom.dist(c[2], c[3], c[4], c[5])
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
                    local len = Geom.dist(c[2], c[3], c[4], c[5])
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
    local lines = capture()
    local was, frames = l.runsAt, 0
    repeat frame(map, far, 0.2) frames = frames + 1 until (l.runsAt ~= was and not MapLayer.preparing) or frames > 5000
    release()
    counting(false)
    getTimestampMs = saved
    local runsAt, lastLod, lods = nil, 0, 0
    for i, t in ipairs(lines) do
        if t:find("route drawing: ready", 1, true) then
            if t:find('kind="runs"', 1, true) and not runsAt then runsAt = i end
            if t:find('kind="lod"', 1, true) and t:find('level="3"', 1, true) then lastLod, lods = i, lods + 1 end
        end
    end
    note("a refresh and a zoom asked for at once: " .. lods .. " pieces ready at line " .. lastLod .. " at the latest, the refresh at line " .. tostring(runsAt))
    eq(runsAt ~= nil, true, "the refresh was done")
    eq(lods > 0, true, "pieces were made for the zoom")
    eq(lastLod < runsAt, true, "every one before the refresh")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a finer zoom stands in for one being made only within 1,000 points a round of every map, shared so each map has some, the rest dotted piece by piece", function()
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
    -- Scale 1 is level 0, scale 0.6 level 1 (0.8 / 0.6 = 1.33, halved once): level 0 stands in for it.
    -- Each map on its own: the rounds it drew while waiting, and of those how many with the finer zoom standing in (lines of
    -- the road's widths). A piece is at most 25 points (STRETCH + 1), far less than half the round's 1,000, so a map that
    -- has a fair share of them, with pieces of the finer zoom on its panel, draws some every round it waits.
    local frames, most, blank, used, done = 0, 0, 0, 0, false
    local waited, stood = { [a] = 0, [b] = 0 }, { [a] = 0, [b] = 0 }
    repeat
        done = round(farA, farB, 0.6)
        frames = frames + 1
        if not done then
            local roadLines = 0
            -- A map that drew after the zoom was made in the round draws it (not standing in): not counted.
            for _, m in ipairs({ a, b }) do
                if waits[m] then
                    local own = 0
                    for _, c in ipairs(m.calls) do if c[1] == 1 and (c[6] == 7 or c[6] == 4) then own = own + 1 end end
                    waited[m] = waited[m] + 1
                    if own > 0 then stood[m] = stood[m] + 1 end
                    roadLines = roadLines + own
                end
                if onPanel(m) == 0 then blank = blank + 1 end
            end
            if roadLines > most then most = roadLines end
            if roadLines > 0 then used = used + 1 end
        end
    until done or frames > 5000
    counting(false)
    getTimestampMs = saved
    note(string.format("a finer zoom standing in on two maps: %d rounds; at most %d lines of the road a round; %d rounds used it; map A waited %d rounds and used it in %d, map B %d and %d",
        frames, most, used, waited[a], stood[a], waited[b], stood[b]))
    eq(frames > 1, true, "it took rounds")
    -- A piece of p points is 2 (p - 1) lines; at most 1,000 points a round in pieces of at most 25 (STRETCH + 1): 40 pieces
    -- of 25, 1,920 lines (worked out by hand).
    eq(most <= 1920, true, "lines of the road a round: " .. most)
    eq(used > 0, true, "the finer zoom stood in")
    eq(blank, 0, "both maps show the route every round")
    -- The first round drawn at the new zoom has no count of the maps from the round before at it, but the round before is
    -- the near zoom's, two maps too: both shares from the first round.
    eq(waited[a] > 1 and waited[b] > 1, true, "both maps waited")
    eq(stood[a], waited[a], "map A had the finer zoom standing in every round it waited")
    eq(stood[b], waited[b], "map B too, though it draws second")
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
    local lines = capture()
    getTimestampMs = instructionClock
    counting(true, 100)
    local frames = 0
    repeat frame(map, far, scale) frames = frames + 1 until (not MapLayer.preparing) or frames > 5000
    counting(false)
    getTimestampMs = saved
    release()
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

-- a review, and of what stands in for a stretch worked out again ------------------------------------------------
local function roadCount(calls)
    local n = 0
    for _, c in ipairs(calls) do if c[1] == 1 and (c[6] == 7 or c[6] == 4) then n = n + 1 end end
    return n
end
local function lineCount(calls)
    local n = 0
    for _, c in ipairs(calls) do if c[1] == 1 then n = n + 1 end end
    return n
end
local function onePerServe(fn)
    local savedNow = Work.now
    Work.now = function(key, step, done, failed) return savedNow(key, function() step() return true end, done, failed) end
    local ok, err = pcall(fn, savedNow)
    Work.now = savedNow
    if not ok then error(err, 0) end
end

test("rough stand-ins are drawn within 600 dashes a round, the rest dotted: 100 legs across the panel drawn waiting little more than ready", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    -- 100 straight legs east, 2,000 tiles long, 5 tiles apart: each one discovered stretch of 51 places 40 tiles apart.
    local legs = {}
    for k = 1, 100 do legs[k] = leg({ -1000, -250 + k * 5, 1000, -250 + k * 5 }) end
    Route.legs = legs
    local far, near = view(0.1, 0, 0, 0), view(1, 0, 0, 0)
    local map = panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(map, far, 0.1) until not MapLayer.preparing
    -- Scale 0.1 is level 4 (tolerance 8 tiles), scale 1 level 0: 8 tiles are 8 pixels, more than half the road's 7, so
    -- level 4 stands in rough. Its pieces (51 places in a line: every 24th kept, so places 1, 25, 49 and 51) are one piece a
    -- leg, about 135 dashes across the panel's 800 pixels: 13,500 for the 100 legs if nothing held them back.
    frame(map, near, 1)
    local waiting = MapLayer.preparing
    local rough, lines = 0, lineCount(map.calls)
    for _, c in ipairs(map.calls) do
        if c[1] == 1 and c[6] == 2 and Geom.dist(c[2], c[3], c[4], c[5]) <= 3.6 + 1e-6 then rough = rough + 1 end
    end
    repeat frame(map, near, 1) until not MapLayer.preparing
    local ready = lineCount(map.calls)
    counting(false)
    getTimestampMs = saved
    note(string.format("100 legs across the panel, a zoom four levels finer: %d lines waiting (%d short rough dashes), %d ready", lines, rough, ready))
    eq(waiting, true, "the first frame waited for the zoom")
    eq(rough <= 600, true, "rough dashes: " .. rough)
    -- The rest dotted, a piece each: the dots of a frame about DASHES (600) and one more for each of at most 100 pieces.
    eq(lines <= ready + 600 + 600 + 100, true, "lines waiting: " .. lines .. " against " .. ready .. " ready")
    Game.known, Game.position = savedKnown, savedPos
end)

test("the finer stand-in's 1,000 points are a frame's whatever maps come and go, and a map that comes in drawn first has a share", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts, x, y, heading = {}, 0, 0, 0
    for i = 1, 9000 do
        heading = heading + (rand() - 0.5) * 0.8
        x, y = x + math.cos(heading) * 1.5, y + math.sin(heading) * 1.5
        if x * x + y * y > 300 * 300 then heading = heading + math.pi end
        pts[i * 2 - 1], pts[i * 2] = x, y
    end
    Route.legs = { leg(pts) }
    local a, b, c3 = panel(800, 600), panel(800, 600), panel(800, 600)
    local farA, farB, farC = view(0.6, 0, 0, 0), view(0.6, 40, 40, 0.5), view(0.6, -40, 20, 1)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(a, view(1, 0, 0, 0), 1) until not MapLayer.preparing
    local function draw(m, to) m.calls = {} MapLayer.drawRoute(m, to, 0.6, false, nil) return MapLayer.preparing, roadCount(m.calls) end
    -- Scale 0.6 is level 1; level 0 stands in while it is made (the test above). Map A alone for three frames.
    for _ = 1, 3 do Work.tick(3, 3) draw(a, farA) Work.endFrame() end
    -- Map B comes in, drawn before A in the frame.
    Work.tick(3, 3)
    local wb, lb = draw(b, farB)
    local wa, la = draw(a, farA)
    Work.endFrame()
    -- Then both, A first, and in the last of them map C comes in, drawn last.
    local most, starved = la + lb, 0
    for f = 1, 6 do
        Work.tick(3, 3)
        local w1, l1 = draw(a, farA)
        local w2, l2 = draw(b, farB)
        local l3 = 0
        if f == 6 then _, l3 = draw(c3, farC) end
        Work.endFrame()
        if l1 + l2 + l3 > most then most = l1 + l2 + l3 end
        if (w1 and l1 == 0) or (w2 and l2 == 0) then starved = starved + 1 end
    end
    counting(false)
    getTimestampMs = saved
    note(string.format("maps coming in: the frame B came in drawn first, %d lines of the road on B and %d on A; at most %d lines a frame", lb, la, most))
    eq(wa and wb, true, "both waiting as B came in")
    -- B had not drawn the frame before: half of the frame's points (it and A, which had), A what B left.
    eq(lb > 0, true, "B had a share the frame it came in")
    eq(la > 0, true, "and A what B left")
    eq(starved, 0, "each map waiting had some every frame after")
    -- 1,000 points a frame across the maps: at most 1,920 lines (a piece of p points is 2 (p - 1) lines, p at most 25).
    eq(most <= 1920, true, "lines of the road a frame: " .. most)
    Game.known, Game.position = savedKnown, savedPos
end)

test("after the map's Forget, a route in a still view has its stretches worked out again as they are discovered, on time", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 5
    local pts = road(1500, 0, 0)
    local l = leg(pts)
    Route.legs = { l }
    local to = view(0.2, pts[1], pts[2], 0)
    local map = panel(800, 600)
    local clock = 5000
    getTimestampMs = function() return clock end
    local function still() map.calls = {} Work.tick(3, 3) MapLayer.drawRoute(map, to, 0.2, false, "still") Work.endFrame() clock = clock + 50 end
    repeat still() until l.runsDone and not MapLayer.preparing
    -- A second more of frames: all of it discovered, nothing is due again.
    for _ = 1, 20 do still() end
    -- Forgotten, then only some of it known again; worked out again.
    MapLayer.forgetKnown()
    Game.known = knownIn(100)
    repeat still() until l.runs and l.runsDone == false
    local at = l.runsAt
    -- All of it discovered since: due again 4,000 ms and 350 for the first leg after it was worked out (by hand), a frame
    -- every 50 ms.
    Game.known = function() return true end
    repeat still() until l.runsDone or clock > at + 20000
    getTimestampMs = saved
    note(string.format("after Forget, discovered again: worked out again %d ms after", l.runsAt - at))
    eq(l.runsDone, true, "worked out again with all of it discovered")
    eq(l.runsAt - at <= 4350 + 50, true, "on time: " .. (l.runsAt - at) .. " ms")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a coarser zoom standing in is drawn as the road only while it strays from it by no more than half the road's width", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    getTimestampMs = function() return 5000 end
    -- A road east a tile a step, every 10th point 0.9 tiles north: level 1 (tolerance 1 tile) leaves the bends out.
    local pts = {}
    for i = 1, 3000 do pts[i * 2 - 1], pts[i * 2] = i, (i % 10 == 0) and 0.9 or 0 end
    local cases = {}
    onePerServe(function()
        for _, case in ipairs({
            -- Level 1 made at scale 0.6 (0.8 / 0.6 = 1.33, halved once), drawn at scale 7 (level 0): 1 tile is 7 pixels,
            -- more than 3.5: rough.
            { made = 0.6, drawn = 7, want = "rough" },
            -- Level 6 made at scale 0.03 (1.5 / 0.03 = 50, halved six times to 0.78), drawn at scale 0.1 (level 4): 32
            -- tiles are 3.2 pixels, within 3.5: the road, though two levels coarser.
            { made = 0.03, drawn = 0.1, want = "road" },
        }) do
            MapLayer.dropWork("a new test")
            local l = leg(pts)
            Route.legs = { l }
            local map = panel(800, 600)
            local frames = 0
            repeat frame(map, view(case.made, 1500, 0, 0), case.made) frames = frames + 1 until not MapLayer.preparing or frames > 5000
            frame(map, view(case.drawn, 1500, 0, 0), case.drawn)
            local road, thin = roadCount(map.calls), 0
            for _, c in ipairs(map.calls) do if c[1] == 1 and c[6] == 2 then thin = thin + 1 end end
            cases[#cases + 1] = { want = case.want, waiting = MapLayer.preparing, road = road, thin = thin }
        end
    end)
    getTimestampMs = saved
    note(string.format("a coarser zoom standing in: 7 px a tile, level 1: %d road lines, %d thin; 0.1 px a tile, level 6: %d road lines, %d thin",
        cases[1].road, cases[1].thin, cases[2].road, cases[2].thin))
    eq(cases[1].waiting and cases[2].waiting, true, "both drawn while their own level was made")
    eq(cases[1].road, 0, "not drawn as the road 7 pixels off it") eq(cases[1].thin > 0, true, "drawn rough")
    eq(cases[2].road > 0, true, "drawn as the road within 3.2 pixels of it")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a leg bending away and back across the panel, its line end to end off it, shows it is being worked out where it crosses the panel", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = knownIn(100)
    setAll(false)
    MapLayer.dropWork("a new test")
    getTimestampMs = function() return 5000 end
    -- From (-2,000, -2,000) down to (0, 0) and back up to (2,000, -2,000), 5 tiles a step each way: the line from its first
    -- point to its last is 700 pixels above the panel (300 + 0.5 x -2,000), its box's lower side (y 0) across the middle.
    local pts = {}
    for i = 0, 400 do pts[#pts + 1], pts[#pts + 2] = -2000 + i * 5, -2000 + i * 5 end
    for i = 1, 400 do pts[#pts + 1], pts[#pts + 2] = i * 5, -i * 5 end
    local l = leg(pts)
    Route.legs = { l }
    local to = view(1, 0, 0, 0)
    local map = panel(800, 600)
    local shown, frames = nil, 0
    onePerServe(function()
        repeat
            local boxed = l.mapBoxPts == l.pts
            frame(map, to, 1)
            frames = frames + 1
            if boxed and not l.runs then
                -- A dot or square (faint) on the panel, within 2 pixels of the leg (it crosses the panel's middle).
                shown = 0
                for _, c in ipairs(map.calls) do
                    local mx, my
                    if c[1] == 2 and c[9] == 0.6 then mx, my = c[2] + 1, c[3] + 1
                    elseif c[1] == 1 and c[6] == 2 and c[10] == 0.6 then mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                    if mx and mx >= 0 and mx <= 800 and my >= 0 and my <= 600 then
                        local near = math.huge
                        for k = 1, #pts - 3, 2 do
                            local px, py = to(pts[k], pts[k + 1])
                            local qx, qy = to(pts[k + 2], pts[k + 3])
                            near = math.min(near, Geom.project(mx, my, px, py, qx, qy))
                        end
                        if near <= 2 then shown = shown + 1 end
                    end
                end
            end
        until shown or frames > 1000
    end)
    getTimestampMs = saved
    note("a leg bending away and back, its box known and its stretches not: " .. tostring(shown) .. " marks on the panel on it")
    eq(shown ~= nil and shown > 0, true, "marked on the panel where it is")
    Game.known, Game.position = savedKnown, savedPos
end)

test("zoomed out in the frame a refresh is due, the new zoom's levels are worked on before the refresh is begun", function()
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
    -- Its refresh due and, in the same frame, zoomed out to scale 0.2 (level 3).
    extra = extra + 20000
    frame(map, far, 0.2)
    counting(false)
    getTimestampMs = saved
    local t = l.mapRunsTask
    local begun, waiting = 0, 0
    for _, r in ipairs(l.runs) do
        local z = r.lodWant and r.lodWant[3]
        if r.lod[3] or (z and z.steps and z.steps > 0) then begun = begun + 1 end
        if z and z.live then waiting = waiting + 1 end
    end
    note(string.format("a refresh due as the zoom changed: the refresh %d steps in that frame, %d of the zoom's levels begun or made, %d waiting",
        t and t.steps or -1, begun, waiting))
    eq(t ~= nil and t.live, true, "the refresh asked for")
    eq(waiting > 0, true, "zoom levels still waiting at the end of the frame")
    eq(begun > 0, true, "the zoom's levels worked on")
    eq(t.steps, 0, "the refresh not begun while they wait")
    Game.known, Game.position = savedKnown, savedPos
end)

test("what stood in for a stretch worked out again is let go when its own level is made, though it is off the panel then", function()
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    local realNow = Work.now
    local made, kept = nil, nil
    mergedByRefresh(function(map, l, merged)
        local t = merged.lodWant and merged.lodWant[1]
        if not (t and t.live and t.steps > 0 and merged.was) then return nil end
        -- Its level begun: the view moved east to x 12,000, where the stretch (to x 8,600: 400 + 0.5 (8,600 - 12,000) =
        -- -1,300 on the panel) is off it, and the job given its whole slice.
        local oneStep = Work.now
        Work.now = realNow
        frame(map, view(0.5, 12000, 0, 0), 0.5)
        Work.now = oneStep
        made, kept = merged.lod[1] ~= nil, merged.was ~= nil
        return true
    end)
    eq(made, true, "its level made while it was off the panel")
    eq(kept, false, "what stood in for it let go")
    Game.known, Game.position = savedKnown, savedPos
end)

-- The old undiscovered stretches of `eastward(n)` with discovery `byTurns`, worked out from the fixture by the rule
-- (runsJob): a run of undiscovered points, from the last discovered point before it to the first after it (or the leg's
-- end). Each as the middle of the line between those two points, as `far` puts it on the panel.
local function gapsByHand(n, far)
    local gaps, from = {}, nil
    local function at(i) return i * 7.3, math.sin(i) * 3 end
    for i = 1, n do
        local x = at(i)
        local known = byTurns(x)
        if not known and not from then from = i - 1 end
        if known and from then
            local ax, ay = far(at(from))
            local bx, by = far(at(i))
            gaps[#gaps + 1] = { (ax + bx) / 2, (ay + by) / 2 }
            from = nil
        end
    end
    if from then
        local ax, ay = far(at(from))
        local bx, by = far(at(n))
        gaps[#gaps + 1] = { (ax + bx) / 2, (ay + by) / 2 }
    end
    return gaps
end

test("a whole long leg discovered at once seen whole: what stands in draws at most 1,000 points as the road, shows every old undiscovered stretch as waiting, and costs no more at ten times the length, at any width", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    local res = {}
    countingSteps(function(box)
        for _, span in ipairs({ 700, 1100, 2000 }) do
            for _, n in ipairs({ 1000, 10000 }) do
                MapLayer.dropWork("a new test")
                Game.known = byTurns
                local pts = eastward(n)
                local l = leg(pts)
                Route.legs = { l }
                -- The leg across `span` pixels of a panel 100 wider.
                local scale = span / (n * 7.3)
                local function far(px, py) return 50 + (px - pts[1]) * scale, 300 + py * scale end
                local map = panel(span + 100, 600)
                local extra = 0
                getTimestampMs = function() return extra + instructionClock() end
                counting(true, 10)
                local frames = 0
                -- Ready, and no refresh half done (it would be of the old discovery).
                repeat frame(map, far, scale) frames = frames + 1
                until (l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)) or frames > 5000
                local gaps = gapsByHand(n, far)
                Game.known = function() return true end
                extra = extra + 20000
                local r = nil
                repeat
                    local before, inSteps = count, box.total
                    frame(map, far, scale)
                    frames = frames + 1
                    local run = l.runs[1]
                    if #l.runs == 1 and run.was and MapLayer.preparing then
                        local own = false
                        for lv = 0, 8 do if run.lod[lv] then own = true end end
                        if not own then
                            r = { outside = (count - before) - (box.total - inSteps), road = roadCount(map.calls), gaps = #gaps, dotted = 0, covered = 0, n = run.was.n }
                            -- A dot of its own (within 2 pixels of its middle), or a dotted mark over it: the nearest dot within
                            -- the 14 pixels dots are apart while under 600 x 14 pixels of dotted line are on the panel (dashed).
                            for _, g in ipairs(gaps) do
                                local nearest = math.huge
                                for _, c in ipairs(map.calls) do
                                    local d = math.huge
                                    if c[1] == 1 and c[6] == 2 and c[10] == 0.6 then d = Geom.project(g[1], g[2], c[2], c[3], c[4], c[5])
                                    elseif c[1] == 2 and c[4] == 2 and c[5] == 2 and c[9] == 0.6 then d = Geom.dist(g[1], g[2], c[2] + 1, c[3] + 1) end
                                    if d < nearest then nearest = d end
                                end
                                if nearest <= 2 then r.dotted = r.dotted + 1 end
                                if nearest <= 16 then r.covered = r.covered + 1 end
                            end
                        end
                    end
                until r or frames > 20000
                counting(false)
                res[span .. ":" .. n] = r
                note(string.format("a whole leg of %d points discovered at once, %d px wide: the first frame drawn from %d old stretches: %d instructions outside the job's steps, %d lines of the road; of %d old undiscovered stretches %d with a dot of their own, %d shown as waiting",
                    n, span, r.n, r.outside, r.road, r.gaps, r.dotted, r.covered))
            end
        end
    end)
    getTimestampMs = saved
    -- By turns, the first discovered: 366 stretches at 1,000 points, 3,651 at 10,000 (worked out above), the last of those
    -- a discovered place alone with no piece (the test before): 366 and 3,650 standing in.
    eq(res["700:1000"].n, 366) eq(res["700:10000"].n, 3650)
    for _, span in ipairs({ 700, 1100, 2000 }) do
        for _, n in ipairs({ 1000, 10000 }) do
            local r = res[span .. ":" .. n]
            eq(r.road <= 1920, true, span .. " px, " .. n .. " points: lines of the road " .. r.road)
            eq(r.covered, r.gaps, span .. " px, " .. n .. " points: old undiscovered stretches shown as waiting")
        end
        eq(res[span .. ":10000"].outside <= res[span .. ":1000"].outside * 1.35, true,
            span .. " px: a frame outside the steps: " .. res[span .. ":10000"].outside .. " / " .. res[span .. ":1000"].outside)
    end
    Game.known, Game.position = savedKnown, savedPos
end)


test("a map drawn ready takes no share of the finer stand-in's points: the map waiting has all 1,000", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts, x, y, heading = {}, 0, 0, 0
    for i = 1, 9000 do
        heading = heading + (rand() - 0.5) * 0.8
        x, y = x + math.cos(heading) * 1.5, y + math.sin(heading) * 1.5
        if x * x + y * y > 300 * 300 then heading = heading + math.pi end
        pts[i * 2 - 1], pts[i * 2] = x, y
    end
    Route.legs = { leg(pts) }
    local a, b = panel(800, 600), panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(a, view(1, 0, 0, 0), 1) until not MapLayer.preparing
    -- A at scale 0.6 (level 1 made, level 0 standing in); B at scale 1 (level 0, ready).
    local fewest, frames, readyB = math.huge, 0, true
    for f = 1, 8 do
        a.calls, b.calls = {}, {}
        Work.tick(3, 3)
        MapLayer.drawRoute(a, view(0.6, 0, 0, 0), 0.6, false, nil)
        local waiting = MapLayer.preparing
        MapLayer.drawRoute(b, view(1, 40, 40, 0.5), 1, false, nil)
        if MapLayer.preparing then readyB = false end
        Work.endFrame()
        if f > 1 and waiting then
            frames = frames + 1
            local n = roadCount(a.calls)
            if n < fewest then fewest = n end
        end
    end
    counting(false)
    getTimestampMs = saved
    note(string.format("a map waiting beside one drawn ready: at least %d lines of the road a frame from the finer stand-in", fewest))
    eq(readyB, true, "B drawn ready")
    eq(frames > 0, true, "A waited")
    -- Half the points (500, in pieces of up to 25: 20 of them) would be at most 2 x 480 = 960 lines; all of them more.
    eq(fewest > 960, true, "A had all the points: " .. fewest .. " lines")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a stretch still standing in that is joined again before it was drawn passes on what stood in for it", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    local clock = 5000
    getTimestampMs = function() return clock end
    Game.known = gapsOf
    local mid, east = view(0.5, 7150, 0, 0), view(0.5, 12000, 0, 0)
    local function sx(px) return 400 + 0.5 * (px - 7150) end
    -- What the old layer drew with the first discovery (it puts its own legs on the route: first).
    local want = roadLinesIn(oldDrawing({ leg(eastward(2000)) }, mid, 0.5, false), sx(6898) - 1, sx(7700) + 1)
    local pts = eastward(2000)
    local l = leg(pts)
    Route.legs = { l }
    local map = panel(800, 600)
    local function joined(last)
        for _, r in ipairs(l.runs) do
            if r.known and r.pts[1] >= 6900 and r.pts[1] < 6910 and r.pts[#r.pts - 1] > last then return r end
        end
    end
    local r1, r2, got, waiting
    local frames = 0
    local function step(to)
        frame(map, to, 0.5)
        frames = frames + 1
        if frames > 5000 then
            local t = l.mapRunsTask
            error(string.format("not done in 5,000 frames (queued %d, refresh %s live %s steps %s, runsAt %s, clock %d, preparing %s)", MapLayer.queued(), tostring(t ~= nil),
                tostring(t and t.live), tostring(t and t.steps), tostring(l.runsAt), clock, tostring(MapLayer.preparing)), 0)
        end
    end
    onePerServe(function()
        repeat step(mid) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
        -- Looking east (x 7,400 is 400 + 0.5 (7,400 - 12,000) = -1,900 on the panel): 7,100 to 7,200 discovered, then
        -- 7,400 to 7,500, each refresh done before the next.
        local runs = l.runs
        Game.known = function(px) return (px >= 7100 and px < 7200) or gapsOf(px) end
        clock = clock + 10000
        repeat step(east) until l.runs ~= runs
        r1 = joined(7300)
        runs = l.runs
        Game.known = function(px) return (px >= 7100 and px < 7200) or (px >= 7400 and px < 7500) or gapsOf(px) end
        clock = clock + 10000
        repeat step(east) until l.runs ~= runs
        r2 = joined(7600)
        frame(map, mid, 0.5)
        waiting, got = MapLayer.preparing, roadLinesIn(map.calls, sx(6898) - 1, sx(7700) + 1)
    end)
    getTimestampMs = saved
    eq(r1 ~= nil and r1.was ~= nil, true, "the first join stood in by its three old stretches")
    eq(r1.was.n, 3)
    local own = false
    for lv = 0, 8 do if r1.lod[lv] then own = true end end
    eq(own, false, "and had no level of its own (off the panel)")
    -- By hand: its three (6,900 to 7,100 discovered, to 7,200 not, to 7,400 discovered), then 7,400 to 7,500 not and 7,500
    -- to 7,700 discovered.
    eq(r2 ~= nil and r2.was ~= nil and r2.was.n, 5, "the second join's stand-in")
    eq(waiting, true, "drawn while its own level is made")
    eq(#got, #want, "lines of the road where the old discovered stretches were")
    for i = 1, #want do for k = 1, 10 do eq(got[i][k], want[i][k], "line " .. i) end end
    Game.known, Game.position = savedKnown, savedPos
end)

-- GPT review of f6742b0 -------------------------------------------------------------------------------------------------
test("a piece where discovery begins part way along is drawn as undiscovered, not as the road", function()
    local savedKnown = Game.known
    -- From x 0 to 5 to 15 to 30; discovered from x 10: the piece from 5 to 15 is not wholly discovered.
    Game.known = function(x) return x >= 10 end
    local step, out = MapLayer.runsJob({ 0, 0, 5, 0, 15, 0, 30, 0 })
    finish(step)
    Game.known = savedKnown
    -- By hand: the places looked at are the points (each piece under 40 tiles); undiscovered 0 and 5, discovered 15 and 30.
    eq(#out.runs, 2)
    eq(out.runs[1].known, false) samePts(out.runs[1].pts, { 0, 0, 5, 0, 15, 0 }, "undiscovered to the first discovered place")
    eq(out.runs[2].known, true) samePts(out.runs[2].pts, { 15, 0, 30, 0 }, "discovered from it")
end)

test("a narrow discovery gap hides just the crossing piece, including a diagonal corner", function()
    local saved = WorldMapVisited
    setAll(false)
    Game.position = function() return 12, 48, 0 end
    -- Only the unit [32,64) x [32,64) is unknown. WorldMapVisited.isKnown tests
    -- [x-1,x+1) by [y-1,y+1), so 32 and 64 see a neighbour, 33 through 63 do not.
    local calls = 0
    local visited = { isKnown = function(_, x, y)
        calls = calls + 1
        return x <= 32 or x >= 64 or y <= 32 or y >= 64
    end }
    WorldMapVisited = { getInstance = function() return visited end }
    local l = leg({ 12, 48, 28, 48, 68, 48, 85, 48 })
    Route.legs = { l }
    local map, to = panel(800, 600), view(2, 48, 48, 0)
    for frame = 1, 3 do
        Work.tick(10, 4)
        map.calls = {}
        MapLayer.drawRoute(map, to, 2, false, nil)
        Work.endFrame()
    end
    -- x=28..68 projects to 360..440. Solid road on each side, only dashes inside.
    local left, right, dashes = false, false, 0
    for _, line in ipairs(map.calls) do
        if line[1] == 1 then
            if line[6] == 3 then
                if line[2] >= 360 and line[4] <= 440 then dashes = dashes + 1 end
            else
                eq(line[4] <= 360 or line[2] >= 440, true, "road across fog")
                if line[2] == 328 and line[4] == 360 then left = true end
                if line[2] == 440 and line[4] == 474 then right = true end
            end
        end
    end
    eq(left and right, true, "both discovered sides stay visible")
    eq(dashes > 1, true, "dashes through the gap")
    eq(calls <= 8, true, "four endpoints and at most four extra probes")
    eq(l.runsDone, false, "discovery must be refreshed")
    eq(l.runs[2].first, 2) eq(l.runs[3].first, 3)
    -- x+y=67 crosses for just over one tile, 66 touches (33,33) exactly, and 65 stays clear.
    for _, pts in ipairs({
        { 30, 37, 37, 30 }, { 37, 30, 30, 37 }, { 48, 64, 48, 32 },
        { 30, 36, 36, 30 }, { 36, 30, 30, 36 },
    }) do
        local step, out = MapLayer.runsJob(pts)
        finish(step)
        eq(out.hidden, true)
        samePts(out.runs[2].pts, pts, "the whole crossing, no extra vertex")
    end
    local step, out = MapLayer.runsJob({ 30, 35, 35, 30 })
    finish(step)
    eq(out.hidden, false, "a close pass stays visible")
    WorldMapVisited = saved
end)

test("a step is bounded when every place begins a stretch, and when an unchanged refresh compares thousands of them", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    getTimestampMs = function() return 5000 end
    -- 1,000 points 7.3 tiles apart, discovery changing at every one: a stretch begun at every place.
    local pts = eastward(1000)
    Game.known = function(x) return math.floor(x / 7.3 + 0.5) % 2 == 0 end
    local step, out = MapLayer.runsJob(pts)
    local most = busiest(step)
    eq(#out.runs, 1000, "a stretch at every place")
    -- 10,000 points by turns (3,651 stretches), worked out again with nothing changed, through the map.
    Game.position = function() return 0, 0, 0 end
    Game.known = byTurns
    setAll(false)
    MapLayer.dropWork("a new test")
    local l = leg(eastward(10000))
    Route.legs = { l }
    local p = l.pts
    local map = panel(800, 600)
    local refresh = 0
    countingSteps(function(box)
        local extra = 0
        getTimestampMs = function() return extra + instructionClock() end
        counting(true, 1)
        repeat frame(map, view(1, p[1], p[2], 0), 1) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
        local runs = l.runs
        box.most = 0
        extra = extra + 20000
        local frames = 0
        repeat frame(map, view(1, p[1], p[2], 0), 1) frames = frames + 1 until (l.runsAt and l.runsAt >= 20000 and not (l.mapRunsTask and l.mapRunsTask.live)) or frames > 5000
        counting(false)
        refresh = box.most
        eq(l.runs, runs, "the same stretches, kept")
    end)
    getTimestampMs = saved
    -- A sharp zigzag, 1,000 points at (10 i, 10 (i mod 2)), simplified for level 1 (tolerance 1): every point is kept at
    -- its first check (the GPT review: 9,261 instructions in a step, the points not counted).
    -- Discovery as the game asks it: the setting looked up (Options.get, the real one) and then the map's record, here
    -- nothing discovered (the GPT review: 8,848 instructions in a step of 40 such places).
    -- (The settings are declared once, when the module installs: asked once here first, as they are by then.)
    realGet("unexplored")
    Game.known = function(x, y) if realGet("unexplored") then return true end return false end
    local diag = {}
    for i = 1, 1000 do diag[i * 2 - 1], diag[i * 2] = 8000 + i, 8000 + i end
    local realMost = busiest((MapLayer.runsJob(diag)))
    local zig = {}
    for i = 1, 1000 do zig[i * 2 - 1], zig[i * 2] = 10 * i, 10 * (i % 2) end
    local zigMost = busiest((MapLayer.lodJob(zig, 1)))
    note(string.format("the busiest step: %d instructions working out 1,000 stretches of 1,000 points; %d in an unchanged refresh of 3,651; %d simplifying a sharp zigzag; %d asking discovery with the setting's lookup", most, refresh, zigMost, realMost))
    eq(realMost <= LIMIT, true, "discovery asked with the setting's lookup: " .. realMost)
    eq(most <= LIMIT, true, "a stretch at every place: " .. most)
    eq(refresh <= LIMIT, true, "an unchanged refresh: " .. refresh)
    eq(zigMost <= LIMIT, true, "a sharp zigzag: " .. zigMost)
    Game.known, Game.position = savedKnown, savedPos
end)

test("panning at the same zoom keeps drawing as the road what was ready and is still on the panel, while what came into view waits", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    -- 2,000 points 7.3 tiles apart, two discovered and two not by turns: two stretches every 29.2 tiles (a discovered
    -- piece, an undiscovered stretch of three), a group of 32 is 467 tiles, 7 pixels at scale 0.015, and the leg 219
    -- pixels, wider than a panel of 160.
    Game.known = function(x) return math.floor(x / 14.6 + 0.25) % 2 == 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    local l = leg(eastward(2000))
    Route.legs = { l }
    local map = panel(160, 600)
    -- Centred on x 3,000, the panel shows x -2,333 to 8,333 (80 pixels each way at 0.015); centred on 6,000, x 667 to
    -- 11,333.
    local function at(cx) return function(px, py) return 80 + (px - cx) * 0.015, 300 + py * 0.015 end end
    local function wx(cx, sx) return cx + (sx - 80) / 0.015 end
    -- Lines of the road's widths between two places, both on the panel before and after: x 1,000 to 1,500 (34 stretches,
    -- near the left edge after) and 6,000 to 6,500 (in the middle after, past where 256 stretches from the left edge reach).
    local function section(cx, x1, x2)
        local n = 0
        for _, c in ipairs(map.calls) do
            if c[1] == 1 and (c[6] == 7 or c[6] == 4) then
                local a, b = wx(cx, c[2]), wx(cx, c[4])
                if a >= x1 and a <= x2 and b >= x1 and b <= x2 then n = n + 1 end
            end
        end
        return n
    end
    getTimestampMs = function() return 5000 end
    local before, after, waiting, prepared, edges = {}, {}, nil, nil, nil
    -- Every 40 tiles on the panel both times (x 680 to 8,320), so a group whose stretches are ready and not ready alike
    -- (the GPT review: x 7,940 to 8,060 lost its road for a frame) is looked at as well as the two parts above.
    local windows = {}
    for x1 = 680, 8280, 40 do windows[#windows + 1] = x1 end
    onePerServe(function()
        local frames = 0
        repeat frame(map, at(3000), 0.015) frames = frames + 1 until (not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)) or frames > 5000
        prepared = not MapLayer.preparing
        before[1], before[2] = section(3000, 1000, 1500), section(3000, 6000, 6500)
        for k, x1 in ipairs(windows) do before[k + 2] = section(3000, x1, x1 + 40) end
        frame(map, at(6000), 0.015)
        waiting, after[1], after[2] = MapLayer.preparing, section(6000, 1000, 1500), section(6000, 6000, 6500)
        -- The leg lies along y 300 (within a pixel): nothing of it is near the panel's top or bottom edge, so no mark is
        -- (the GPT review: stretches off the panel fell back to dotting its edges).
        edges = 0
        for _, c in ipairs(map.calls) do if c[1] == 1 and (c[3] < 10 and c[5] < 10 or c[3] > 590 and c[5] > 590) then edges = edges + 1 end end
        for k, x1 in ipairs(windows) do after[k + 2] = section(6000, x1, x1 + 40) end
    end)
    getTimestampMs = saved
    note(string.format("panned on a 160 px panel: lines of the road in two parts on it before and after, x 1,000-1,500 %d then %d, x 6,000-6,500 %d then %d",
        before[1], after[1], before[2], after[2]))
    eq(prepared, true, "the first view was ready before the pan")
    eq(waiting, true, "what came into view waits")
    eq(edges, 0, "lines along the panel's top or bottom edge")
    for k = 1, 2 do
        eq(before[k] > 0, true, "part " .. k .. " drawn as the road before")
        eq(after[k], before[k], "part " .. k .. " drawn as before")
    end
    local roads, lost = 0, {}
    for k, x1 in ipairs(windows) do
        if before[k + 2] > 0 then roads = roads + 1 end
        if after[k + 2] ~= before[k + 2] then lost[#lost + 1] = string.format("x %d: %d then %d", x1, before[k + 2], after[k + 2]) end
    end
    eq(roads > 50, true, "windows with road before: " .. roads)
    eq(#lost, 0, "40-tile windows drawn otherwise after the pan: " .. table.concat(lost, ", "))
    Game.known, Game.position = savedKnown, savedPos
end)

test("whatever of a leg may be on the panel while worked out leaves a mark there: past the rough budget, and a box around the whole panel", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local function routeColour(map)
        local n, c = 0, routeShade()
        for _, k in ipairs(map.calls) do
            -- A line (colour at 7 to 9) or a square (colour at 6 to 8) in the route's colour on the panel.
            local r, g, b = k[7], k[8], k[9]
            if k[1] == 2 then r, g, b = k[6], k[7], k[8] end
            if (k[1] == 1 or k[1] == 2) and r == c[1] and g == c[2] and b == c[3] and k[2] >= 0 and k[2] <= map.width and k[3] >= 0 and k[3] <= map.height then n = n + 1 end
        end
        return n
    end
    -- (a) Eight straight legs across the panel drawn before the first (later legs first), each about 135 rough dashes (the
    -- test of 100 legs): past the 600 by the fifth. The first bends down from 1,000 tiles above the panel to y 100 and back
    -- (200 pixels above it at scale 1: 300 + 0.5 x -1,000), its level 4 pieces' ends above the panel.
    MapLayer.dropWork("a new test")
    local bend = {}
    for i = 0, 120 do bend[#bend + 1], bend[#bend + 2] = -600 + i * 5, -1000 + i * 9.17 end
    for i = 1, 120 do bend[#bend + 1], bend[#bend + 2] = i * 5, 100 - i * 9.17 end
    local legs = { leg(bend) }
    for k = 1, 8 do legs[#legs + 1] = leg({ -1000, -100 + k * 20, 1000, -100 + k * 20 }) end
    Route.legs = legs
    local map = panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(map, view(0.1, 0, 0, 0), 0.1) until not MapLayer.preparing
    frame(map, view(1, 0, 0, 0), 1)
    local waitingA, marksA = MapLayer.preparing, routeColour(map)
    counting(false)
    -- (b) A leg from (-3,000, -3,000) through the middle of the panel to (3,000, 3,000) and up to (3,000, -3,000): its line
    -- end to end and its box's sides all off the panel (1,500 pixels above, below and beside it), the box around it.
    MapLayer.dropWork("a new test")
    local around = {}
    for i = 0, 600 do around[#around + 1], around[#around + 2] = -3000 + i * 10, -3000 + i * 10 end
    for i = 1, 600 do around[#around + 1], around[#around + 2] = 3000, 3000 - i * 10 end
    local l = leg(around)
    Route.legs = { l }
    getTimestampMs = function() return 5000 end
    local marksB = nil
    onePerServe(function()
        local frames = 0
        repeat
            local boxed = l.mapBoxPts == l.pts
            frame(map, view(1, 0, 0, 0), 1)
            frames = frames + 1
            if boxed and not l.runs then marksB = routeColour(map) end
        until marksB or frames > 1000
    end)
    getTimestampMs = saved
    note(string.format("a leg worked out, its line and box off the panel: %d marks past the rough budget, %d with its box around the panel", marksA, marksB or -1))
    eq(waitingA, true, "the bend waited for its zoom")
    eq(marksA > 0, true, "the bend past the rough budget marked")
    eq(marksB ~= nil and marksB > 0, true, "the leg around the panel marked")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a refresh is not begun by a map drawn ready before another map in the frame asks for its new zoom", function()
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
    local a, b = panel(800, 600), panel(800, 600)
    local extra = 0
    getTimestampMs = function() return extra + instructionClock() end
    counting(true, 100)
    local function both(tb, sb)
        a.calls, b.calls = {}, {}
        Work.tick(3, 3)
        MapLayer.drawRoute(a, near, 1, false, nil)
        MapLayer.drawRoute(b, tb, sb, false, nil)
        Work.endFrame()
    end
    repeat both(near, 1) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
    -- The refresh due; A drawn ready first, B zoomed out to scale 0.2 (level 3) after it, in the same frame.
    extra = extra + 20000
    both(far, 0.2)
    counting(false)
    getTimestampMs = saved
    local t = l.mapRunsTask
    local waiting = 0
    for _, r in ipairs(l.runs) do
        local z = r.lodWant and r.lodWant[3]
        if z and z.live then waiting = waiting + 1 end
    end
    note(string.format("a refresh due as the second map zoomed out: the refresh %d steps in that frame, %d of the zoom's levels waiting", t and t.steps or -1, waiting))
    eq(t ~= nil and t.live, true, "the refresh asked for")
    eq(waiting > 0, true, "zoom levels still waiting at the end of the frame")
    eq(t.steps, 0, "the refresh not begun while they wait")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a map that comes in drawn after one already waiting shows its stand-ins dotted that frame and has its share from the next", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    seed = 99
    local pts, x, y, heading = {}, 0, 0, 0
    for i = 1, 9000 do
        heading = heading + (rand() - 0.5) * 0.8
        x, y = x + math.cos(heading) * 1.5, y + math.sin(heading) * 1.5
        if x * x + y * y > 300 * 300 then heading = heading + math.pi end
        pts[i * 2 - 1], pts[i * 2] = x, y
    end
    Route.legs = { leg(pts) }
    local a, b = panel(800, 600), panel(800, 600)
    getTimestampMs = instructionClock
    counting(true, 100)
    repeat frame(a, view(1, 0, 0, 0), 1) until not MapLayer.preparing
    local alone = 0
    for _ = 1, 3 do
        Work.tick(3, 3) a.calls = {} MapLayer.drawRoute(a, view(0.6, 0, 0, 0), 0.6, false, nil) Work.endFrame()
        alone = math.max(alone, roadCount(a.calls))
    end
    local function both()
        Work.tick(3, 3)
        a.calls, b.calls = {}, {}
        MapLayer.drawRoute(a, view(0.6, 0, 0, 0), 0.6, false, nil)
        local wa, la = MapLayer.preparing, roadCount(a.calls)
        MapLayer.drawRoute(b, view(0.6, 40, 40, 0.5), 0.6, false, nil)
        local wb, lb = MapLayer.preparing, roadCount(b.calls)
        Work.endFrame()
        return wa, la, wb, lb, #b.calls
    end
    local wa, la, wb, lb, marks = both()
    local wa2, la2, wb2, lb2 = both()
    counting(false)
    getTimestampMs = saved
    note(string.format("a map coming in drawn last: alone, A %d lines of the road; the frame B came in, A %d and B %d (%d calls on B); the next, A %d and B %d",
        alone, la, lb, marks, la2, lb2))
    eq(wa and wb and wa2 and wb2, true, "both waiting")
    -- Alone, all 1,000 points: more than half of them could draw (500 in pieces of up to 25: at most 960 lines).
    eq(alone > 960, true, "A alone has all the points: " .. alone)
    eq(marks > 0, true, "B shows something the frame it came in")
    eq(lb2 > 0 and la2 > 0, true, "and both have a share the frame after")
    eq(la + lb <= 1920 and la2 + lb2 <= 1920, true, "within the frame's points")
    Game.known, Game.position = savedKnown, savedPos
end)


test("a mark for something worked out that is under 2 pixels on the panel is a square of 2 pixels", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    -- A leg one tile long, drawn before anything is worked out for it (the map's job given no step): its line end to end
    -- is 1 pixel at scale 1, from (400, 300) to (401, 300); its middle (400.5, 300).
    Route.legs = { leg({ 0, 0, 1, 0 }) }
    local map = panel(800, 600)
    getTimestampMs = function() return 5000 end
    local savedNow = Work.now
    Work.now = function() end
    map.calls = {}
    MapLayer.drawRoute(map, view(1, 0, 0, 0), 1, false, nil)
    Work.now = savedNow
    getTimestampMs = saved
    local square = nil
    for _, c in ipairs(map.calls) do if c[1] == 2 then square = c end end
    eq(MapLayer.preparing, true, "worked out")
    eq(square ~= nil, true, "a square drawn")
    eq(square[2], 399.5) eq(square[3], 299) eq(square[4], 2) eq(square[5], 2) eq(square[9], 0.6, "faint as the dots")
    Game.known, Game.position = savedKnown, savedPos
end)

test("on large panels every piece of a coarser zoom standing in that can be on the panel leaves a mark in its box, every frame it waits", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local report2 = {}
    for _, size in ipairs({ { 1920, 1080 }, { 3840, 2160 } }) do
        MapLayer.dropWork("a new test")
        seed = 7
        local pts = road(9000, 0, 0)
        local l = leg(pts)
        Route.legs = { l }
        local w, h = size[1], size[2]
        local cx, cy = pts[1], pts[2]
        local function at(s) return function(px, py) return w / 2 + (px - cx) * s, h / 2 + (py - cy) * s * 0.5 end end
        local map = panel(w, h)
        getTimestampMs = function() return 5000 end
        local unmarked, pieces, frames, near, far = 0, 0, 0, 0, 0
        onePerServe(function()
            repeat frame(map, at(0.1), 0.1) frames = frames + 1 until (not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)) or frames > 5000
            -- Scale 0.1 is level 4, scale 1 level 0 (worked out above): level 4 stands in, rough (8 tiles are 8 pixels),
            -- each frame until level 0 is made.
            local to, waited = at(1), 0
            repeat
                frame(map, to, 1)
                waited = waited + 1
                if MapLayer.preparing then
                    -- The panel's edges dotted (a box around the whole panel) mark every piece.
                    local edge = false
                    for _, c in ipairs(map.calls) do if c[1] == 1 and c[3] == 2 and c[5] == 2 then edge = true break end end
                    if waited == 1 then
                        -- From the fixture alone, in the first frame: every 10th point of the road on the panel has a mark
                        -- no further than the box around the road within 600 points of it (a piece of level 4 is at most
                        -- 25 of its points, each at most 24 places after the one before, a place each point and every 40
                        -- tiles between: within 600 points of the road but on a straight of more than 40 tiles, and the
                        -- mark of a piece is in its box), or the panel's edges.
                        for i = 1, #pts / 2, 10 do
                            local px, py = to(pts[i * 2 - 1], pts[i * 2])
                            if px >= 0 and px <= w and py >= 0 and py <= h then
                                near = near + 1
                                local x1, y1, x2, y2 = px, py, px, py
                                for j = math.max(1, i - 600), math.min(#pts / 2, i + 600) do
                                    local qx, qy = to(pts[j * 2 - 1], pts[j * 2])
                                    if qx < x1 then x1 = qx elseif qx > x2 then x2 = qx end
                                    if qy < y1 then y1 = qy elseif qy > y2 then y2 = qy end
                                end
                                local reach = Geom.dist(x1, y1, x2, y2)
                                local ok = edge
                                for _, c in ipairs(map.calls) do
                                    if ok then break end
                                    local d
                                    if c[1] == 2 then d = Geom.dist(px, py, c[2] + 1, c[3] + 1) else d = Geom.project(px, py, c[2], c[3], c[4], c[5]) end
                                    if d <= reach then ok = true end
                                end
                                if not ok then far = far + 1 end
                            end
                        end
                    end
                    for _, r in ipairs(l.runs) do
                        if r.known and not r.lod[0] then
                            for _, pc in ipairs(r.lod[4] or {}) do
                                local ax, ay = to(pc.x1, pc.y1)
                                local bx, by = to(pc.x2, pc.y2)
                                local x1, x2, y1, y2 = math.min(ax, bx) - 2, math.max(ax, bx) + 2, math.min(ay, by) - 2, math.max(ay, by) + 2
                                if x2 >= 0 and x1 <= w and y2 >= 0 and y1 <= h then
                                    pieces = pieces + 1
                                    local marked = edge
                                    for _, c in ipairs(map.calls) do
                                        if marked then break end
                                        local mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2
                                        if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 end
                                        if mx >= x1 and mx <= x2 and my >= y1 and my <= y2 then marked = true end
                                    end
                                    if not marked then unmarked = unmarked + 1 end
                                end
                            end
                        end
                    end
                end
            until not MapLayer.preparing or waited > 3000
        end)
        report2[#report2 + 1] = string.format("%dx%d: %d pieces on the panel over the frames it waited, %d without a mark; %d of the road's points on the panel in the first, %d with no mark within reach",
            w, h, pieces, unmarked, near, far)
        eq(pieces > 0, true, w .. "x" .. h .. ": pieces on the panel")
        eq(unmarked, 0, w .. "x" .. h .. ": pieces without a mark")
        eq(near > 0, true, w .. "x" .. h .. ": points of the road on the panel")
        eq(far, 0, w .. "x" .. h .. ": points of the road with no mark within reach")
    end
    getTimestampMs = saved
    note("a coarser zoom standing in on large panels: " .. table.concat(report2, "; "))
    Game.known, Game.position = savedKnown, savedPos
end)

test("a zigzag across the panel whose ends are off it is marked every frame while a coarse zoom stands in for it", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    -- Seven points between x 0 and 1,000, y -300 to 300: six pieces across the panel, which shows x 100 to 900 at scale 1
    -- (400 + x - 500), its ends at x 0, 100 pixels left of it.
    local pts = { 0, -300, 1000, -200, 0, -100, 1000, 0, 0, 100, 1000, 200, 0, 300 }
    local l = leg(pts)
    Route.legs = { l }
    local map = panel(800, 600)
    local function at(s) return function(px, py) return 400 + (px - 500) * s, 300 + py * s * 0.5 end end
    getTimestampMs = function() return 5000 end
    local frames, blank, waited = 0, 0, 0
    onePerServe(function()
        -- Scale 0.06 is level 5 (1.5 / 0.06 = 25, halved five times to 0.78); scale 1 level 0: level 5 stands in, rough
        -- (16 tiles are 16 pixels), every 1,000-tile piece about 135 dashes across the panel.
        repeat frame(map, at(0.06), 0.06) frames = frames + 1 until (not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)) or frames > 5000
        repeat
            frame(map, at(1), 1)
            if MapLayer.preparing then
                waited = waited + 1
                local n = 0
                for _, c in ipairs(map.calls) do
                    if (c[1] == 1 or c[1] == 2) and c[2] >= 0 and c[2] <= 800 and c[3] >= 0 and c[3] <= 600 then n = n + 1 end
                end
                if n == 0 then blank = blank + 1 end
            end
        until not MapLayer.preparing or waited > 1000
    end)
    getTimestampMs = saved
    note(string.format("a zigzag with its ends off the panel: %d frames waiting, %d with nothing on the panel", waited, blank))
    eq(waited > 0, true, "frames waiting for level 0")
    eq(blank, 0, "something of it on the panel every one")
    Game.known, Game.position = savedKnown, savedPos
end)


test("a route along the panel's edge, its groups partly on it: a waiting frame costs what the view costs ready, and no more than the cap's stretches and a mark a group besides", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    local res = {}
    countingSteps(function(box)
        for _, n in ipairs({ 1000, 10000 }) do
            MapLayer.dropWork("a new test")
            Game.known = byTurns
            -- East 7.3 tiles a point across 1,100 pixels, up and down 24 pixels each point (y ±24 / scale tiles, halved on
            -- the panel): along its top edge, 12 pixels above and below it, so every group is partly on the panel.
            local scale = 1100 / (n * 7.3)
            local pts = {}
            for i = 1, n do pts[i * 2 - 1], pts[i * 2] = i * 7.3, (i % 2 == 0 and 24 or -24) / scale end
            local l = leg(pts)
            Route.legs = { l }
            local function to(px, py) return 50 + (px - pts[1]) * scale, py * scale / 2 end
            local map = panel(1200, 600)
            getTimestampMs = instructionClock
            counting(true, 10)
            -- Its stretches first (zoomed in on its start), then this view, each whole frame while its levels are made, and
            -- then one ready.
            repeat frame(map, view(1, pts[1], pts[2], 0), 1) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
            local worst, frames, calls = 0, 0, 0
            repeat
                local before, inSteps = count, box.total
                frame(map, to, scale)
                frames = frames + 1
                if MapLayer.preparing then
                    local outside = (count - before) - (box.total - inSteps)
                    if outside > worst then worst, calls = outside, #map.calls end
                end
            until not MapLayer.preparing or frames > 5000
            -- Not ready by then (each waiting frame here takes much of the clock's slice): the rest of the work on a clock
            -- that stands still, so the frame measured as ready is ready (the GPT review: one after 5,001 frames was not).
            if MapLayer.preparing then
                local clock = getTimestampMs
                local stillAt = clock()
                getTimestampMs = function() return stillAt end
                local more = 0
                repeat frame(map, to, scale) more = more + 1 until not MapLayer.preparing or more > 2000
                getTimestampMs = clock
            end
            local before, inSteps = count, box.total
            frame(map, to, scale)
            local ready = (count - before) - (box.total - inSteps)
            local finished = not MapLayer.preparing
            counting(false)
            res[n] = { worst = worst, ready = ready, frames = frames, runs = #l.runs, calls = calls, finished = finished }
        end
    end)
    getTimestampMs = saved
    for _, n in ipairs({ 1000, 10000 }) do
        local r = res[n]
        -- What a stretch costs drawn ready (the ready frame over its stretches, every one on the panel or partly); a waiting
        -- frame may draw EXPAND (32) more and a mark for each group (a dotted line, no dearer than a stretch: counted twice),
        -- and the frame's own work, which is a measured figure (under 40,000 in every frame measured here zoomed in), not
        -- one worked out by hand.
        local each = r.ready / r.runs
        local bound = r.ready + 2 * each * (32 + math.ceil(r.runs / 32)) + 40000
        note(string.format("a route along the panel's edge, %d points (%d stretches): %d frames waiting, at most %d instructions outside the job's steps (%d calls); %d drawn ready; bound %d",
            n, r.runs, r.frames, r.worst, r.calls, r.ready, bound))
        eq(r.frames > 1, true, n .. " points: frames waiting")
        eq(r.finished, true, n .. " points: the frame measured as ready is ready")
        eq(r.worst <= bound, true, n .. " points: a waiting frame " .. r.worst .. " of at most " .. bound)
    end
    Game.known, Game.position = savedKnown, savedPos
end)


test("a discovered place alone between undiscovered ones is no road, and a leg ending where discovery begins ends undiscovered", function()
    local savedKnown = Game.known
    -- Points every 10 tiles from x 0 to 40, only x 20 discovered: undiscovered to 20 and on from it, nothing discovered
    -- between two places (by hand: a discovered stretch of the one place 20, no piece).
    Game.known = function(x) return x == 20 end
    local step, out = MapLayer.runsJob({ 0, 0, 10, 0, 20, 0, 30, 0, 40, 0 })
    finish(step)
    eq(#out.runs, 3)
    eq(out.runs[1].known, false) samePts(out.runs[1].pts, { 0, 0, 10, 0, 20, 0 }, "undiscovered to the discovered place")
    eq(out.runs[2].known, true) samePts(out.runs[2].pts, { 20, 0 }, "the place alone")
    eq(out.runs[3].known, false) samePts(out.runs[3].pts, { 20, 0, 30, 0, 40, 0 }, "undiscovered from it")
    -- From x 0 to 10 to 20, discovered from x 20: the leg's last place is the first discovered one, so all of it is
    -- undiscovered, and a discovered stretch of its last place alone.
    Game.known = function(x) return x >= 20 end
    step, out = MapLayer.runsJob({ 0, 0, 10, 0, 20, 0 })
    finish(step)
    Game.known = savedKnown
    eq(#out.runs, 2)
    eq(out.runs[1].known, false) samePts(out.runs[1].pts, { 0, 0, 10, 0, 20, 0 }, "undiscovered to its end")
    eq(out.runs[2].known, true) samePts(out.runs[2].pts, { 20, 0 }, "its last place alone")
end)

-- What this bounds, in these views: a waiting frame draws what the view draws ready of what is ready and marks the rest,
-- within 10,000 instructions more. A measured allowance, not a general bound: the marks are one dotted line for each run
-- of stretches not ready, and by turns at 2,000 pixels those alternate with undiscovered ones, 7,400 to 8,600 more than
-- ready (about 2.6% of a frame of 334,000) by what ran before in the same process; a view of many legs pays for each
-- one's marks (8,355 more in the GPT review's 59 legs at 0.25, against 10,834 before this branch). Where a finer zoom stands in (zoomed out after zooming in),
-- its pieces are drawn within FINER besides (up to 1,000 points, two lines each): the test "zoomed far out while a far zoom is
-- made" bounds that by lines, and such a frame is dearer than ready by about what those pieces cost (the GPT review: 347,500
-- against 113,700 drawn ready, at 0.01 on 800 x 600; 327,400 against 113,300 before this branch).
test("a waiting frame costs no more than the same view drawn ready and 10,000 instructions, in views zoomed out, after a refresh joins every stretch, and along the panel's edge", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    local rows, over = {}, {}
    countingSteps(function(box)
        local extra = 0
        getTimestampMs = function() return extra + instructionClock() end
        counting(true, 10)
        local function measure(map, to, scale)
            local before, inSteps = count, box.total
            frame(map, to, scale)
            return (count - before) - (box.total - inSteps)
        end
        -- Each waiting frame of a view, up to 600, then the work finished on a clock that stands still (a slice then runs
        -- to the end), and the ready frame after: the most a waiting frame took and the ready one, less the job's steps.
        local function waitThenReady(map, to, scale, until_)
            local worst, frames = 0, 0
            local function done() return not MapLayer.preparing and (not until_ or until_()) end
            repeat
                local cost = measure(map, to, scale)
                frames = frames + 1
                if MapLayer.preparing then if cost > worst then worst = cost end end
            until done() or frames >= 600
            if not done() then
                local clock = getTimestampMs
                local still = clock()
                getTimestampMs = function() return still end
                local more = 0
                repeat frame(map, to, scale) more = more + 1 until done() or more > 2000
                getTimestampMs = clock
            end
            local ready = measure(map, to, scale)
            return worst, ready, frames, done()
        end
        local function row(name, worst, ready, frames, finished)
            rows[#rows + 1] = string.format("%s: %d frames, a waiting frame at most %d, ready %d", name, frames, worst, ready)
            if not finished then over[#over + 1] = name .. " never ready" end
            if worst > ready + 10000 then over[#over + 1] = name .. " " .. worst .. " / " .. ready end
        end
        for _, n in ipairs({ 1000, 10000 }) do
            for _, span in ipairs({ 700, 1100, 2000 }) do
                -- Zoomed in on its start, then out across `span` pixels (by turns): the zoom's levels waited for.
                MapLayer.dropWork("a new test")
                Game.known = byTurns
                local pts = eastward(n)
                local l = leg(pts)
                Route.legs = { l }
                local near = panel(800, 600)
                repeat frame(near, view(1, pts[1], pts[2], 0), 1) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
                local scale = span / (n * 7.3)
                local function far(px, py) return 50 + (px - pts[1]) * scale, 300 + py * scale end
                local map = panel(span + 100, 600)
                local worst, ready, frames, finished = waitThenReady(map, far, scale)
                row(string.format("by turns, %d points, zoomed out across %d px", n, span), worst, ready, frames, finished)
                -- Then all of it discovered: a refresh joins every stretch into one, its old ones standing in.
                Game.known = function() return true end
                extra = extra + 20000
                worst, ready, frames, finished = waitThenReady(map, far, scale, function() return #l.runs == 1 end)
                row(string.format("all discovered at once, %d points, %d px", n, span), worst, ready, frames, finished)
            end
            -- Along the panel's top edge (the GPT review): every group partly on the panel.
            MapLayer.dropWork("a new test")
            Game.known = byTurns
            local scale = 1100 / (n * 7.3)
            local pts = {}
            for i = 1, n do pts[i * 2 - 1], pts[i * 2] = i * 7.3, (i % 2 == 0 and 24 or -24) / scale end
            local l = leg(pts)
            Route.legs = { l }
            repeat frame(panel(800, 600), view(1, pts[1], pts[2], 0), 1) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
            local function edge(px, py) return 50 + (px - pts[1]) * scale, py * scale / 2 end
            local worst, ready, frames, finished = waitThenReady(panel(1200, 600), edge, scale)
            row(string.format("along the panel's edge, %d points", n), worst, ready, frames, finished)
        end
        counting(false)
    end)
    getTimestampMs = saved
    note("waiting frames against the same view ready (instructions outside the job's steps): " .. table.concat(rows, "; "))
    eq(#over, 0, "waiting frames over the bound: " .. table.concat(over, ", "))
    Game.known, Game.position = savedKnown, savedPos
end)

test("the old stretches standing in after a refresh spend no more than STANDIN and one old stretch's drawing a frame", function()
    -- The GPT review: 1,000 points across 2,000 pixels, then all discovered at once: 609 units spent of 400 (the budget was
    -- looked at before a group, not within it). By turns (byTurns) an old discovered stretch is a piece of at most 3 points,
    -- so one costs STANDIN_EACH (8), its box (1), its points (3) and its lines (at most 2 a point after the first, 4): 16.
    -- Once spent, a look at each block left: here at most 2 (a block is 1,024 stretches). So 400 + 16 + 2.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    Game.known = byTurns
    local pts = eastward(1000)
    local l = leg(pts)
    Route.legs = { l }
    local most, frames, joined = 0, 0, false
    local extra = 0
    getTimestampMs = function() return extra + instructionClock() end
    counting(true, 10)
    repeat frame(panel(800, 600), view(1, pts[1], pts[2], 0), 1) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
    local scale = 2000 / (1000 * 7.3)
    local function far(px, py) return 50 + (px - pts[1]) * scale, 300 + py * scale end
    local map = panel(2100, 600)
    repeat frame(map, far, scale) frames = frames + 1 until not MapLayer.preparing or frames > 3000
    -- All of it discovered, and the refresh due (as the test of waiting frames after a refresh does).
    Game.known = function() return true end
    extra = extra + 20000
    frames = 0
    repeat
        frame(map, far, scale)
        frames = frames + 1
        if #l.runs == 1 then joined = true end
        if (MapLayer.standInSpent or 0) > most then most = MapLayer.standInSpent end
    until (joined and not MapLayer.preparing) or frames > 3000
    -- And along the top edge of a panel 4,100 pixels wide, 2,000 points (the GPT review of 62909e2: 427, the box looks after
    -- the budget was spent charged to it).
    local edgeMost, edgeJoined = 0, false
    MapLayer.dropWork("a new test")
    Game.known = byTurns
    local en = 2000
    local escale = 4000 / (en * 7.3)
    local epts = {}
    for i = 1, en do epts[i * 2 - 1], epts[i * 2] = i * 7.3, (i % 2 == 0 and 24 or -24) / escale end
    local el = leg(epts)
    Route.legs = { el }
    repeat frame(panel(800, 600), view(1, epts[1], epts[2], 0), 1) until el.runs and not MapLayer.preparing and not (el.mapRunsTask and el.mapRunsTask.live)
    local function edge(px, py) return 50 + (px - epts[1]) * escale, py * escale / 2 end
    local emap = panel(4100, 600)
    local ef = 0
    repeat frame(emap, edge, escale) ef = ef + 1 until not MapLayer.preparing or ef > 3000
    Game.known = function() return true end
    extra = extra + 20000
    ef = 0
    repeat
        frame(emap, edge, escale)
        ef = ef + 1
        if #el.runs == 1 then edgeJoined = true end
        if (MapLayer.standInSpent or 0) > edgeMost then edgeMost = MapLayer.standInSpent end
    until (edgeJoined and not MapLayer.preparing) or ef > 3000
    counting(false)
    getTimestampMs = saved
    note(string.format("old stretches standing in after a refresh: at most %d units a frame of 400 (%d frames); along a 4,100-pixel panel's edge %d", most, frames, edgeMost))
    eq(joined, true, "the refresh joined the stretches")
    eq(most > 0, true, "old stretches stood in")
    eq(most <= 400 + 16 + 2, true, "units a frame: " .. most)
    eq(edgeJoined, true, "along the edge: the refresh joined the stretches")
    eq(edgeMost <= 400 + 16 + 2, true, "along the edge: units a frame " .. edgeMost)
    Game.known, Game.position = savedKnown, savedPos
end)

test("a long leg's tiny finer pieces past the budget are one mark, so a waiting frame's calls do not grow with the leg", function()
    -- The Sonnet review: past FINER each piece of the finer zoom was a mark of its own. A piece DENSE (4) pixels across or
    -- more keeps its mark (each that shows is marked, so with a leg whole on the panel a frame grows with what is on it);
    -- smaller ones that follow on are one mark for each 16 pixels of route on the panel. Here the leg is about 70 pixels
    -- across, so its pieces of level 0 are under 4: the first waiting frame draws at most FINER's 1,000 points (two lines a
    -- point after a piece's first: 2,000), ROUGH_DASHES' 600 (the panel is 800 x 600: `wide` 1), and a mark for each 16
    -- pixels of what is left (a few dozen here): 2,700 calls, the leg's length growing only those marks.
    local savedKnown, savedPos = Game.known, Game.position
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local calls = {}
    for _, n in ipairs({ 4500, 9000, 18000 }) do
        MapLayer.dropWork("a new test")
        seed = 99
        local pts = road(n, 0, 0)
        local l = leg(pts)
        Route.legs = { l }
        local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
        for i = 1, #pts, 2 do
            x1, x2 = math.min(x1, pts[i]), math.max(x2, pts[i])
            y1, y2 = math.min(y1, pts[i + 1]), math.max(y2, pts[i + 1])
        end
        local scale = math.min(70 / (x2 - x1), 100 / (y2 - y1))
        local map = panel(800, 600)
        repeat frame(map, view(1, pts[1], pts[2], 0), 1) until l.runs and l.runs[1].lod[0] and not MapLayer.preparing
        -- One step of the job in that frame, so the level it wants is not made in it and the finer one stands in.
        onePerServe(function() frame(map, view(scale, (x1 + x2) / 2, (y1 + y2) / 2, 0), scale) end)
        eq(MapLayer.preparing, true, n .. " points: the first frame zoomed out waits")
        calls[n] = #map.calls
    end
    note(string.format("a leg whole on the panel, first waiting frame: %d, %d and %d calls for 4,500, 9,000 and 18,000 points", calls[4500], calls[9000], calls[18000]))
    for _, n in ipairs({ 4500, 9000, 18000 }) do eq(calls[n] <= 2700, true, n .. " points: calls " .. calls[n]) end
    Game.known, Game.position = savedKnown, savedPos
end)

test("past the budget, a U-shaped leg's tiny pieces are marked along both arms and never across the country between them", function()
    -- The Sonnet re-review of 62909e2: past FINER, every tiny piece left was one mark, a straight line from where the first
    -- began to where the last ended, across the empty middle of a U. A U of 3,000 by 2,000 tiles (11,667 points 0.6 tiles
    -- apart), drawn at 0.2 pixels a tile (its pieces of level 0 under 4 pixels) while level 3 is made: marks lie along the
    -- arms, none in the middle (x 500 to 2,500, y 400 to 1,600, 160 tiles and more from the route).
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    local pts = {}
    local function add(x, y) pts[#pts + 1], pts[#pts + 2] = x, y end
    for i = 0, 4999 do add(i * 0.6, 0) end
    for i = 0, 3332 do add(3000, i * 0.6) end
    for i = 0, 3332 do add(3000 - i * 0.6, 2000) end
    local l = leg(pts)
    Route.legs = { l }
    local map = panel(800, 600)
    getTimestampMs = function() return 5000 end
    repeat frame(map, view(1, pts[1], pts[2], 0), 1) until l.runs and l.runs[1].lod[0] and not MapLayer.preparing
    onePerServe(function() frame(map, view(0.2, 1500, 1000, 0), 0.2) end)
    getTimestampMs = saved
    local waiting = MapLayer.preparing
    -- A mark (dotted: width 2, alpha 0.6; or a square), at its middle, in tiles.
    local middle, bottom = 0, 0
    for _, c in ipairs(map.calls) do
        local mx, my
        if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1
        elseif c[6] == 2 and c[10] == 0.6 then mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
        if mx then
            local wx, wy = 1500 + (mx - 400) / 0.2, 1000 + (my - 300) / 0.1
            if wx > 500 and wx < 2500 and wy > 400 and wy < 1600 then middle = middle + 1 end
            if wy > 1900 then bottom = bottom + 1 end
        end
    end
    note(string.format("a U past the budget: %d marks along its far arm, %d in the country between its arms", bottom, middle))
    eq(waiting, true, "it waits")
    eq(bottom > 0, true, "marks along the far arm")
    eq(middle, 0, "marks between the arms")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a leg whose ends meet (a loop) is marked by more than a square while it is worked out", function()
    -- The Sonnet review: a closed loop of 90 tiles' radius (90 by 45 pixels at scale 1), its first and last points the same,
    -- was one 2-pixel square for eight frames. Its box is 180 pixels across, so its sides are dotted too.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    local pts = {}
    for i = 0, 64 do
        local a = i / 64 * 2 * math.pi
        pts[#pts + 1], pts[#pts + 2] = 90 * math.cos(a), 90 * math.sin(a)
    end
    local l = leg(pts)
    Route.legs = { l }
    getTimestampMs = function() return 5000 end
    local waited, lone = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, view(1, 0, 0, 0), 1)
            frames = frames + 1
            if MapLayer.preparing then
                waited = waited + 1
                if #map.calls <= 1 then lone = lone + 1 end
            end
        until not MapLayer.preparing or frames > 200
    end)
    getTimestampMs = saved
    -- Not quite closed (62 of 64 segments: its ends about 17 tiles, 8 pixels, apart; the Sonnet re-review: one line of 8
    -- pixels): the line and its box's four sides, every waiting frame.
    MapLayer.dropWork("a new test")
    local open = {}
    for i = 0, 62 do
        local a = i / 64 * 2 * math.pi
        open[#open + 1], open[#open + 2] = 90 * math.cos(a), 90 * math.sin(a)
    end
    local ol = leg(open)
    Route.legs = { ol }
    getTimestampMs = function() return 5000 end
    local owaited, ofew = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, view(1, 0, 0, 0), 1)
            frames = frames + 1
            if MapLayer.preparing then
                owaited = owaited + 1
                if #map.calls < 5 then ofew = ofew + 1 end
            end
        until not MapLayer.preparing or frames > 200
    end)
    getTimestampMs = saved
    -- And a small closed loop, 8 pixels across (radius 4 tiles at scale 1; the GPT review: one square, where the line of 2
    -- pixels is a square and its box of 8 is larger than 4): the square and its box's sides.
    MapLayer.dropWork("a new test")
    local small = {}
    for i = 0, 16 do
        local a = i / 16 * 2 * math.pi
        small[#small + 1], small[#small + 2] = 4 * math.cos(a), 4 * math.sin(a)
    end
    local sl = leg(small)
    Route.legs = { sl }
    getTimestampMs = function() return 5000 end
    local swaited, slone = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, view(1, 0, 0, 0), 1)
            frames = frames + 1
            if MapLayer.preparing then
                swaited = swaited + 1
                if #map.calls <= 1 then slone = slone + 1 end
            end
        until not MapLayer.preparing or frames > 200
    end)
    getTimestampMs = saved
    eq(swaited > 0, true, "small loop: frames waiting")
    eq(slone, 0, "small loop: never a lone square")
    note(string.format("a loop worked out: %d frames waiting, %d of them a lone mark; not quite closed: %d waiting, %d with under 5 calls", waited, lone, owaited, ofew))
    eq(waited > 0, true, "frames waiting")
    eq(lone, 0, "no waiting frame is a single square")
    eq(owaited > 0, true, "not quite closed: frames waiting")
    eq(ofew, 0, "not quite closed: the line and its box's sides each frame")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a waiting leg with a pixel on the panel leaves a mark there every frame", function()
    -- The GPT review: a straight leg from x -1,000 to x 1 on the panel (y 300) drew nothing in its first six waiting frames
    -- (its one pixel on the panel fell between the dots). Something still worked out with less than a dash's period on the
    -- panel is a square there.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    local l = leg({ -1000, 0, -500, 0, 1, 0 })
    Route.legs = { l }
    local function to(px, py) return px, 300 + py * 0.5 end
    getTimestampMs = function() return 5000 end
    local waited, empty = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, to, 1)
            frames = frames + 1
            if MapLayer.preparing then
                waited = waited + 1
                -- A mark at the one pixel on the panel (x 0 to 1, y 300): a line or a square within 3 pixels of it.
                local on = 0
                for _, c in ipairs(map.calls) do
                    local mx, my
                    if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = math.max(0, math.min(c[2], c[4])), (c[3] + c[5]) / 2 end
                    if mx >= 0 and mx <= 3 and math.abs(my - 300) <= 3 then on = on + 1 end
                end
                if on == 0 then empty = empty + 1 end
            end
        until not MapLayer.preparing or frames > 200
    end)
    getTimestampMs = saved
    note(string.format("a leg a pixel onto the panel: %d frames waiting, %d with nothing on the panel", waited, empty))
    eq(waited > 0, true, "frames waiting")
    eq(empty, 0, "frames with nothing of it on the panel")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a waiting leg across the panel's corner, its dots far apart in a crowded view, leaves a mark in the corner", function()
    -- The GPT review: a leg from (-107, 120) to (93, -80) on the panel crosses its corner from (0, 13) to (13, 0), about 18
    -- pixels; with a view crowded with dotted lines the dots are more than 18 pixels apart, and none fell in the corner.
    -- Here 75 straight legs, each a dotted line 800 pixels across the panel, crowd it: 60,283 pixels of dotted line over
    -- DASHES (600) puts the dots about 100 pixels apart, so the corner leg (283 pixels, its part on the panel from 151 to 170
    -- along it) has three dots, at 0, 94 and 189 pixels, none on the panel, unless they are spaced to end where it ends. The
    -- first leg is the one across the corner, waiting: a mark within the corner's triangle (x, y under 16, x + y under 20).
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    local function to(px, py) return px, py end
    local legs = { leg({ -107, 120, 93, -80 }) }
    for k = 1, 75 do legs[#legs + 1] = { pts = { 0, 8 * k, 800, 8 * k }, stop = { x = 800, y = 8 * k }, startGap = 0, endGap = 0, direct = true } end
    Route.legs = legs
    getTimestampMs = function() return 5000 end
    local waited, missed = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, to, 1)
            frames = frames + 1
            if MapLayer.preparing and not (legs[1].lodWant and legs[1].runs and legs[1].runs[1] and legs[1].runs[1].lod[0]) then
                waited = waited + 1
                local corner = false
                for _, c in ipairs(map.calls) do
                    local mx, my
                    if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                    if mx >= 0 and my >= 0 and mx < 16 and my < 16 and mx + my < 20 then corner = true end
                end
                if not corner then missed = missed + 1 end
            end
        until not MapLayer.preparing or frames > 200
    end)
    getTimestampMs = saved
    note(string.format("a leg across the panel's corner in a crowded view: %d frames waiting, %d with no mark in the corner", waited, missed))
    eq(waited > 0, true, "frames waiting")
    eq(missed, 0, "frames with no mark in the corner")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a waiting leg's dotted line ends with a dot where the leg ends, alone and in a crowded view", function()
    -- The Sonnet re-review: nothing tested that a waiting line ends with a dot where what it stands for ends (its dots
    -- were spaced from its start, so the last could fall most of a step short). A leg from x 50 to x 150 at y 300 on the
    -- panel, waiting: a dot ending at x 150, alone, and with 75 dotted legs crowding the view (dots about 100 pixels apart,
    -- longer than the leg: one dot, the whole leg).
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local function to(px, py) return px, py end
    local results = {}
    for _, crowded in ipairs({ false, true }) do
        MapLayer.dropWork("a new test")
        local legs = { leg({ 50, 300, 100, 300, 150, 300 }) }
        if crowded then for k = 1, 75 do legs[#legs + 1] = { pts = { 0, 8 * k, 800, 8 * k }, stop = { x = 800, y = 8 * k }, startGap = 0, endGap = 0, direct = true } end end
        Route.legs = legs
        getTimestampMs = function() return 5000 end
        local waited, ended = 0, 0
        onePerServe(function()
            local frames = 0
            repeat
                local map = panel(800, 600)
                frame(map, to, 1)
                frames = frames + 1
                -- A frame drawing the leg dotted (one drawing it from a nearby zoom as the road has nothing waiting there).
                local dotted, atEnd = false, false
                for _, c in ipairs(map.calls) do
                    if c[1] == 1 and c[6] == 2 and c[10] == 0.6 and math.abs(c[3] - 300) < 1 then
                        dotted = true
                        if math.abs(math.max(c[2], c[4]) - 150) < 0.5 then atEnd = true end
                    end
                end
                if dotted then
                    waited = waited + 1
                    if atEnd then ended = ended + 1 end
                end
            until not MapLayer.preparing or frames > 200
        end)
        results[crowded and "crowded" or "alone"] = { waited = waited, ended = ended }
    end
    getTimestampMs = saved
    for name, r in pairs(results) do
        eq(r.waited > 0, true, name .. ": frames drawing the leg dotted")
        eq(r.ended, r.waited, name .. ": of those, frames with a dot ending where the leg ends")
    end
    Game.known, Game.position = savedKnown, savedPos
end)

test("in a crowded view, a bent leg off the panel leaves no mark where only its end-to-end line clips the panel, and a short U's marks stay by it", function()
    -- The GPT review of e36516d: (a) a leg (-120, 133), (-120, -67), (80, -67), wholly off the panel, its line from end to
    -- end clipping the corner, got a square at (6.5, 6.5), 73.5 pixels from it; (b) a U (100, 520), (100, 370), (180, 370),
    -- (180, 520) got one dash across its 80-pixel opening, 40 pixels from it. 75 straight legs crowd the view (dots about
    -- 100 pixels apart). Marks of (a) in the panel's corner (x, y under 40): none. Marks of (b) (alpha 0.6, around it):
    -- each within 16 pixels of the U, as before this branch (a dot at each end of a line too short for two).
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local function to(px, py) return px, py end
    local function crowd(legs) for k = 1, 75 do legs[#legs + 1] = { pts = { 0, 8 * k, 800, 8 * k }, stop = { x = 800, y = 8 * k }, startGap = 0, endGap = 0, direct = true } end return legs end
    local function distToU(x, y)
        local u = { 100, 520, 100, 370, 180, 370, 180, 520 }
        local best = math.huge
        for i = 1, 5, 2 do best = math.min(best, Geom.project(x, y, u[i], u[i + 1], u[i + 2], u[i + 3])) end
        return best
    end
    local cornerMarks, uFar, uMarks, waitedA, waitedB = 0, 0, 0, 0, 0
    for _, case in ipairs({ "a", "b" }) do
        MapLayer.dropWork("a new test")
        local first = case == "a" and leg({ -120, 133, -120, -67, 80, -67 }) or leg({ 100, 520, 100, 370, 180, 370, 180, 520 })
        Route.legs = crowd({ first })
        getTimestampMs = function() return 5000 end
        onePerServe(function()
            local frames = 0
            repeat
                local map = panel(800, 600)
                frame(map, to, 1)
                frames = frames + 1
                if MapLayer.preparing then
                    if case == "a" then waitedA = waitedA + 1 else waitedB = waitedB + 1 end
                    for _, c in ipairs(map.calls) do
                        local pend = c[1] == 2 or (c[6] == 2 and c[10] == 0.6)
                        if pend then
                            local mx, my
                            if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                            if case == "a" and mx < 40 and my < 40 then cornerMarks = cornerMarks + 1 end
                            if case == "b" and mx > 60 and mx < 220 and my > 330 and my < 560 then
                                uMarks = uMarks + 1
                                if distToU(mx, my) > 16 then uFar = uFar + 1 end
                            end
                        end
                    end
                end
            until not MapLayer.preparing or frames > 200
        end)
    end
    getTimestampMs = saved
    note(string.format("crowded view: a bent leg off the panel, %d marks in the corner (%d frames); a short U, %d marks, %d more than 16 pixels from it (%d frames)", cornerMarks, waitedA, uMarks, uFar, waitedB))
    eq(waitedA > 0, true, "(a) frames waiting") eq(waitedB > 0, true, "(b) frames waiting")
    eq(cornerMarks, 0, "(a) marks in the corner")
    eq(uMarks > 0, true, "(b) marks of the U")
    eq(uFar, 0, "(b) marks more than 16 pixels from the U")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a waiting bent leg whose end-to-end line only clips the panel's corner is marked on that line or on itself, nowhere else", function()
    -- The Sonnet review of e36516d: a leg (-500, 508), (400, 300), (508, -500), its line from end to end crossing the
    -- panel's corner for about 11 pixels of 1,430, while the leg itself passes (400, 300): one corner mark and nothing more.
    -- Its box's sides then put marks 234 pixels from it (the GPT review of d0c40ee). A leg of few points is dotted along
    -- itself once its stretches are known: more than 4 marks, each within 16 pixels of the leg. And GPT's straight leg with a point between, (-3, 11),
    -- (4, 4), (11, -3), across the corner for 11 pixels: a mark in the corner.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    MapLayer.dropWork("a new test")
    local function to(px, py) return px, py end
    Route.legs = { leg({ -500, 508, 400, 300, 508, -500 }) }
    getTimestampMs = function() return 5000 end
    local function distLeg(x, y) return math.min(Geom.project(x, y, -500, 508, 400, 300), Geom.project(x, y, 400, 300, 508, -500)) end
    local waited, few, far = 0, 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, to, 1)
            frames = frames + 1
            -- Before its stretches are known nothing of its shape is drawn (what is discovered along it is not known): the
            -- line between its ends, as before this branch; after, along itself. A mark on neither is far from it (its box's
            -- sides were dotted 234 pixels away).
            if MapLayer.preparing then
                local dotted = 0
                for _, c in ipairs(map.calls) do
                    if c[1] == 2 or (c[6] == 2 and c[10] == 0.6) then
                        dotted = dotted + 1
                        local mx, my
                        if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                        if distLeg(mx, my) > 16 and Geom.project(mx, my, -500, 508, 508, -500) > 2 then far = far + 1 end
                    end
                end
                if dotted > 0 then
                    waited = waited + 1
                    if dotted <= 4 then few = few + 1 end
                end
            end
        until not MapLayer.preparing or frames > 200
    end)
    -- The straight leg with a point between, alone.
    MapLayer.dropWork("a new test")
    Route.legs = { leg({ -3, 11, 4, 4, 11, -3 }) }
    local straightWaited, straightMissed = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, to, 1)
            frames = frames + 1
            if MapLayer.preparing then
                straightWaited = straightWaited + 1
                local corner = false
                for _, c in ipairs(map.calls) do
                    local mx, my
                    if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                    if mx >= 0 and my >= 0 and mx < 14 and my < 14 then corner = true end
                end
                if not corner then straightMissed = straightMissed + 1 end
            end
        until not MapLayer.preparing or frames > 200
    end)
    getTimestampMs = saved
    note(string.format("a bent leg clipping the corner: %d frames drawing it dotted, %d with 4 marks or fewer, %d marks more than 16 px from it; a straight leg of 3 points across the corner: %d frames waiting, %d with no mark there", waited, few, far, straightWaited, straightMissed))
    eq(waited > 0, true, "frames drawing it dotted")
    eq(far, 0, "marks on neither the line between its ends nor the leg")
    eq(straightWaited > 0, true, "the straight leg: frames waiting")
    eq(straightMissed, 0, "the straight leg: frames with no mark in the corner")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a waiting straight leg is marked along itself only: never its box's sides nor the panel's edges", function()
    -- The Sonnet review of d0c40ee: a two-point leg (the line is the leg) (a) from (400, 300) to (2000, 1900), 19% of it on
    -- the panel, had its box dotted, marks up to 278 pixels from it: every mark within 16 pixels of the leg; (b) one of
    -- 28 pixels across the panel's corner, (-5, 15) to (15, -5), in a view crowded so dots are about 100 pixels apart, had
    -- no mark (its two end dots off the panel): a mark in the corner; (c) one wholly off the panel, (-1000, 700) to (700,
    -- -1000), had the panel's edges dotted: no mark at all.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local function to(px, py) return px, py end
    local function crowd(legs) for k = 1, 75 do legs[#legs + 1] = { pts = { 0, 8 * k, 800, 8 * k }, stop = { x = 800, y = 8 * k }, startGap = 0, endGap = 0, direct = true } end return legs end
    local cases = {
        a = { pts = { 400, 300, 2000, 1900 }, crowded = false },
        b = { pts = { -5, 15, 15, -5 }, crowded = true },
        c = { pts = { -1000, 700, 700, -1000 }, crowded = false },
    }
    local r = {}
    for name, case in pairs(cases) do
        MapLayer.dropWork("a new test")
        local p = case.pts
        Route.legs = case.crowded and crowd({ leg(p) }) or { leg(p) }
        getTimestampMs = function() return 5000 end
        local res = { waited = 0, far = 0, marks = 0, corner = 0 }
        onePerServe(function()
            local frames = 0
            repeat
                local map = panel(800, 600)
                frame(map, to, 1)
                frames = frames + 1
                if MapLayer.preparing then
                    res.waited = res.waited + 1
                    for _, c in ipairs(map.calls) do
                        if c[1] == 2 or (c[6] == 2 and c[10] == 0.6) then
                            local mx, my
                            if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                            -- The crowd's own lines (y 8 to 600, the whole width) are not the leg's: (b) counts the corner only.
                            if name ~= "b" then
                                res.marks = res.marks + 1
                                if Geom.project(mx, my, p[1], p[2], p[3], p[4]) > 16 then res.far = res.far + 1 end
                            elseif mx < 20 and my < 20 and mx + my < 24 then res.corner = res.corner + 1 end
                        end
                    end
                end
            until not MapLayer.preparing or frames > 200
        end)
        r[name] = res
    end
    getTimestampMs = saved
    note(string.format("straight legs waiting: (a) %d marks, %d more than 16 px off; (b) %d marks in the corner; (c) %d marks", r.a.marks, r.a.far, r.b.corner, r.c.marks))
    eq(r.a.waited > 0, true, "(a) frames waiting") eq(r.a.marks > 0, true, "(a) marks") eq(r.a.far, 0, "(a) marks off the leg")
    eq(r.b.waited > 0, true, "(b) frames waiting") eq(r.b.corner > 0, true, "(b) a mark in the corner")
    eq(r.c.marks, 0, "(c) marks for a leg wholly off the panel")
    Game.known, Game.position = savedKnown, savedPos
end)

test("waiting legs: many short bent legs stay few calls, a leg bent by half a tile zoomed in is marked, a long straight leg off the panel is not", function()
    -- The GPT review of f8d2f52: (a) 20 legs of 64 points (i, 50 j + 4 (i mod 2)) at scale 0.125 made 1,260 squares in a
    -- waiting frame (a mark a segment): with ALONG_POINTS (512) the first 8 are dotted along themselves, each about 8
    -- pixels long (a dot or two), the rest the line between their ends with their box (at most 5 calls): under 300 calls.
    -- (b) (0, 0), (800, 0.5), (1,600, 0) at 6 pixels a tile, its line from end to end a pixel above the panel while it
    -- crosses near the top: half a tile is 3 pixels, so it is not straight; marks on the panel within 4 pixels of it.
    -- The Sonnet review: (c) a straight leg of 200 points from (-1,000, 700) to (700, -1,000), off the panel, its box around
    -- the panel, had the panel's edges dotted: no mark.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function() return true end
    setAll(false)
    local function firstWaiting(legs, to, scale)
        MapLayer.dropWork("a new test")
        Route.legs = legs
        getTimestampMs = function() return 5000 end
        local calls
        onePerServe(function()
            local frames = 0
            repeat
                local map = panel(800, 600)
                frame(map, to, scale)
                frames = frames + 1
                if MapLayer.preparing and not calls then calls = map.calls end
            until calls or frames > 200
        end)
        getTimestampMs = saved
        return calls or {}
    end
    local legsA = {}
    for j = 1, 20 do
        local p = {}
        for i = 1, 64 do p[#p + 1], p[#p + 2] = i, 50 * j + 4 * (i % 2) end
        legsA[j] = leg(p)
    end
    local callsA = firstWaiting(legsA, function(px, py) return 100 + px * 0.125, 100 + py * 0.125 end, 0.125)
    local callsB = firstWaiting({ leg({ 0, 0, 800, 0.5, 1600, 0 }) }, function(px, py) return 400 + 6 * (px - 800), 6 * py - 1 end, 6)
    local onB = 0
    for _, c in ipairs(callsB) do
        local mx, my
        if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
        if mx >= 0 and mx <= 800 and my >= 0 and my <= 4 then onB = onB + 1 end
    end
    local straight = {}
    for i = 0, 199 do straight[#straight + 1], straight[#straight + 2] = -1000 + i * 1700 / 199, 700 - i * 1700 / 199 end
    local callsC = firstWaiting({ leg(straight) }, function(px, py) return px, py end, 1)
    note(string.format("waiting legs: 20 short bent legs %d calls; a leg bent by half a tile zoomed in %d marks on the panel; a long straight leg off the panel %d calls", #callsA, onB, #callsC))
    eq(#callsA > 0 and #callsA < 300, true, "(a) calls " .. #callsA)
    eq(onB > 0, true, "(b) marks on the panel near the leg")
    eq(#callsC, 0, "(c) calls for a straight leg off the panel")
    Game.known, Game.position = savedKnown, savedPos
end)

test("a waiting leg shows nothing of its shape through country not known to be discovered, and a cached level stays the road on zooming out", function()
    -- The Sonnet review of be11db9: (a) with nothing discovered, a waiting U (100, 100), (100, 500), (700, 500), (700, 100)
    -- was dotted along its shape, 99 marks more than 40 pixels from the line between its ends, where a ready frame shows
    -- such a stretch as that line: every waiting mark within 2 pixels of it. The GPT review: (b) a straight leg of 400
    -- points 10 tiles apart, discovered and not by pairs, ready at 0.4 pixels a tile, then zoomed out to 0.08 with one step
    -- of work a slice: its first waiting frame drew 1 line of the road's colour and 99 squares (before this branch 100
    -- lines), the cached finer level not taken: 90 lines or more of the road's colour.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    setAll(false)
    -- (a)
    Game.known = function() return false end
    MapLayer.dropWork("a new test")
    local u = { 100, 100, 100, 300, 100, 500, 400, 500, 700, 500, 700, 300, 700, 100, 700, 99 }
    Route.legs = { leg(u) }
    getTimestampMs = function() return 5000 end
    local waited, off = 0, 0
    onePerServe(function()
        local frames = 0
        repeat
            local map = panel(800, 600)
            frame(map, function(px, py) return px, py end, 1)
            frames = frames + 1
            if MapLayer.preparing and not Route.legs[1].runs then
                waited = waited + 1
                for _, c in ipairs(map.calls) do
                    if c[1] == 2 or (c[6] == 2 and c[10] == 0.6) then
                        local mx, my
                        if c[1] == 2 then mx, my = c[2] + 1, c[3] + 1 else mx, my = (c[2] + c[4]) / 2, (c[3] + c[5]) / 2 end
                        if Geom.project(mx, my, u[1], u[2], u[#u - 1], u[#u]) > 2 then off = off + 1 end
                    end
                end
            end
        until not MapLayer.preparing or frames > 200
    end)
    -- (b)
    Game.known = function(x) return math.floor(x / 20) % 2 == 0 end
    MapLayer.dropWork("a new test")
    local line = {}
    for i = 0, 399 do line[#line + 1], line[#line + 2] = i * 10, 0 end
    local l = leg(line)
    Route.legs = { l }
    local function at(s) return function(px, py) return 20 + px * s, 300 + py * s end end
    -- Prepared whole: 3,990 tiles at 0.4 are 1,596 pixels, on a panel 1,700 wide.
    local map = panel(1700, 600)
    repeat frame(map, at(0.4), 0.4) until l.runs and not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)
    local roadLines = nil
    onePerServe(function()
        local m = panel(800, 600)
        frame(m, at(0.08), 0.08)
        if MapLayer.preparing then
            roadLines = 0
            local c0 = routeShade()
            for _, c in ipairs(m.calls) do if c[1] == 1 and c[7] == c0[1] and c[8] == c0[2] and c[9] == c0[3] and c[10] == 1 then roadLines = roadLines + 1 end end
        end
    end)
    getTimestampMs = saved
    note(string.format("a waiting U with nothing discovered: %d frames, %d marks off the line between its ends; zoomed out with a cached level: %s lines of the road", waited, off, tostring(roadLines)))
    eq(waited > 0, true, "(a) frames waiting")
    eq(off, 0, "(a) marks off the line between its ends")
    eq(roadLines ~= nil and roadLines >= 90, true, "(b) lines of the road's colour while waiting: " .. tostring(roadLines))
    Game.known, Game.position = savedKnown, savedPos
end)

test("panned to a view apart from the last, the zoom work for stretches no longer on the panel is let go", function()
    -- The GPT review: after a pan from x 3,000 to x 20,000 at scale 0.1 (the views 8,000 tiles wide do not meet), 19 of the
    -- old view's zoom tasks were still asked for four frames later, renewed by level alone while enough waited. A task not
    -- asked for in STALE_LOD (3) rounds is let go, so after 6 frames none for a stretch off the panel is left.
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = function(x) return math.floor(x / 14.6 + 0.25) % 2 == 0 end
    setAll(false)
    MapLayer.dropWork("a new test")
    local l = leg(eastward(3000))
    Route.legs = { l }
    local map = panel(800, 600)
    local function at(cx) return function(px, py) return 400 + (px - cx) * 0.1, 300 + py * 0.1 end end
    getTimestampMs = function() return 5000 end
    local left, oldCount = 0, 0
    onePerServe(function()
        -- Its stretches made (zoomed in on the start), then the first view a few frames, its zoom work still waiting.
        repeat frame(map, view(1, l.pts[1], l.pts[2], 0), 1) until l.runs and not (l.mapRunsTask and l.mapRunsTask.live)
        for _ = 1, 3 do frame(map, at(3000), 0.1) end
        -- The old view's tasks (stretches wholly west of x 15,000) and when each was last asked for, a frame after the pan;
        -- then five more frames: none is asked for again (a task waiting behind the queue's head stays live until it reaches
        -- the head and is let go there, which is not being asked for).
        frame(map, at(20000), 0.1)
        local level, old = 4, {}
        for _, r in ipairs(l.runs) do
            local t = r.lodWant and r.lodWant[level]
            if t and t.live and r.x2 < 15000 then old[#old + 1] = { t = t, wanted = t.wanted } end
        end
        for _ = 1, 5 do frame(map, at(20000), 0.1) end
        for _, o in ipairs(old) do if o.t.live and o.t.wanted > o.wanted then left = left + 1 end end
        oldCount = #old
    end)
    getTimestampMs = saved
    note(string.format("zoom tasks of the old view after the pan: %d, asked for again in the five frames after: %d", oldCount, left))
    eq(oldCount > 0, true, "tasks of the old view waiting at the pan")
    eq(left, 0, "tasks for stretches off the panel asked for again")
    Game.known, Game.position = savedKnown, savedPos
end)

test("panning a long leg zoomed out keeps drawing as the road what was ready and is still on the panel", function()
    local savedKnown, savedPos, saved = Game.known, Game.position, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    Game.known = byTurns
    setAll(false)
    MapLayer.dropWork("a new test")
    -- 10,000 points by turns (3,651 stretches), 73,000 tiles, 80% of it on a panel of 700 pixels: 875 pixels for the leg,
    -- 0.0119863 a tile, the panel from x 0 to 58,400; panned a quarter of the leg (18,250 tiles, 219 pixels) it shows x
    -- 18,250 to 76,650, the last 14,600 tiles of the leg not seen before.
    local pts = eastward(10000)
    local l = leg(pts)
    Route.legs = { l }
    local scale = 875 / (10000 * 7.3)
    local function at(x0) return function(px, py) return (px - x0) * scale, 300 + py * scale end end
    local function wx(x0, sx) return x0 + sx / scale end
    local map = panel(700, 600)
    -- Lines of the road's widths between x 30,000 and 50,000, on the panel before (360 to 599 px) and after (141 to 380 px).
    local function section(x0)
        local n = 0
        for _, c in ipairs(map.calls) do
            if c[1] == 1 and (c[6] == 7 or c[6] == 4) then
                local a, b = wx(x0, c[2]), wx(x0, c[4])
                if a >= 30000 and a <= 50000 and b >= 30000 and b <= 50000 then n = n + 1 end
            end
        end
        return n
    end
    getTimestampMs = function() return 5000 end
    local before, after, waiting
    onePerServe(function()
        local frames = 0
        repeat frame(map, at(0), scale) frames = frames + 1 until (not MapLayer.preparing and not (l.mapRunsTask and l.mapRunsTask.live)) or frames > 20000
        before = section(0)
        frame(map, at(18250), scale)
        waiting, after = MapLayer.preparing, section(18250)
    end)
    getTimestampMs = saved
    note(string.format("a long leg panned zoomed out: %d lines of the road in a part on the panel before, %d in the first frame after", before, after))
    eq(before > 0, true, "drawn as the road before")
    eq(waiting, true, "what came into view waits")
    eq(after, before, "the part still on the panel drawn as before")
    Game.known, Game.position = savedKnown, savedPos
end)

for _, line in ipairs(report) do say(line) end
T.finish()
