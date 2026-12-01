-- Draws the route, pins, saved places and searched buildings on the full map and
-- the minimap, and answers "what is under the cursor". All of this happens every frame
-- the map is open, so lines are simplified to what the zoom can show and everything
-- off screen is left out early.
local Theme = require "KnoxAtlas/ui/Theme"
local Targets = require "KnoxAtlas/ui/Targets"
local Select = require "KnoxAtlas/ui/Select"
local Route = require "KnoxAtlas/Route"
local Roads = require "KnoxAtlas/Roads"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Options = require "KnoxAtlas/Options"
local Sightings = require "KnoxAtlas/Sightings"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"
local MapLayer = { hits = {} }

local SIZE = 22
local OWN_VEHICLE = { 0.6, 0.85, 1 }

-- World to screen for this frame. The map's own projection is a straight scaling and
-- turning, so three points give all of it; asking the engine for each point costs far
-- more. A fourth point checks that it still holds, and the engine is asked if not.
local function projector(map)
    local api = map.mapAPI
    local cx, cy = api:uiToWorldX(map.width / 2, map.height / 2), api:uiToWorldY(map.width / 2, map.height / 2)
    local STEP = 500
    local x0, y0 = api:worldToUIX(cx, cy), api:worldToUIY(cx, cy)
    local ax, ay = (api:worldToUIX(cx + STEP, cy) - x0) / STEP, (api:worldToUIY(cx + STEP, cy) - y0) / STEP
    local bx, by = (api:worldToUIX(cx, cy + STEP) - x0) / STEP, (api:worldToUIY(cx, cy + STEP) - y0) / STEP
    local px, py = cx - 400, cy + 300
    local ex, ey = x0 - 400 * ax + 300 * bx, y0 - 400 * ay + 300 * by
    if math.abs(ex - api:worldToUIX(px, py)) + math.abs(ey - api:worldToUIY(px, py)) > 1.5 then
        return function(x, y) return api:worldToUIX(x, y), api:worldToUIY(x, y) end, nil
    end
    -- Also a key for the view: the same key, the same place on screen for every point.
    local key = string.format("%.3f,%.3f,%.3f,%.3f,%.6f,%.6f,%.6f,%.6f", cx, cy, x0, y0, ax, ay, bx, by)
    return function(x, y)
        local dx, dy = x - cx, y - cy
        return x0 + dx * ax + dy * bx, y0 + dx * ay + dy * by
    end, key
end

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
MapLayer.simplify = simplify

-- The stretches of a leg the player may see and those through country they have not
-- discovered, of which only the two ends are shown.
local PIECE = 40
local rebuilt = false
MapLayer.runsRev = 0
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
    if not same then MapLayer.runsRev = MapLayer.runsRev + 1 end
    leg.runs, leg.runsAll, leg.runsAt, leg.runsDone, leg.runsPts = runs, all, now, not hiddenAny, leg.pts
    return runs
end

-- What is known of the world was let go (the map's Forget, which empties WorldMapVisited): every leg's stretches are
-- worked out again, those found wholly discovered too (they are otherwise never asked about again), and what was drawn
-- from them is not replayed. Only the map's own button is seen (ISWorldMap:onConfirmForget, Install); a reset of the
-- record made any other way is not.
function MapLayer.forgetKnown()
    for _, leg in ipairs(Route.legs) do leg.runs, leg.runsAll, leg.runsAt, leg.runsDone = nil, nil, nil, nil end
    MapLayer.runsRev = MapLayer.runsRev + 1
    Log.info("map", { what = "discovery forgotten: the route's stretches worked out again", legs = #Route.legs })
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
        MapLayer.runsRev, all and 1 or 0 }, "|")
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
MapLayer.drawRoute = drawRoute

-- A square pin with a symbol. Returns its rectangle when it is on screen. Drawn on the panel's Java object straight away,
-- making the calls ISUIElement's drawRect, drawRectBorder, drawTextureScaledAspect and drawTextCentre make (vanilla
-- ISUIElement.lua: the same calls in the same order, the rectangle and the text left out of a collapsed panel) without going
-- through those three or four Lua calls (six Java draws for a pin with a symbol); in the game a drawRect through its
-- wrapper took 1.5 us against 0.45 us for the Java call alone (lab batch 11). As for the route's lines (drawLineKept), a
-- mod that replaces the map panel's Lua drawing methods is not called for these.
local function pin(map, x, y, icon, c, size, label)
    if x < -size or y < -size or x > map.width + size or y > map.height + size then return nil end
    local half = size / 2
    local jo = map.javaObject
    if jo then
        local left, top, r, g, b = x - half, y - half, c[1], c[2], c[3]
        local shown = not map.isCollapsed
        if shown then jo:DrawTextureScaledColor(nil, left, top, size, size, 0.06, 0.06, 0.07, 0.9) end
        jo:DrawTextureScaledColor(nil, left, top, 1, size, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + 1, top, size - 2, 1, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + size - 1, top, 1, size, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + 1, top + size - 1, size - 2, 1, r, g, b, 1)
        if icon then jo:DrawTextureScaledAspect(Theme.icon(icon), left + 3, top + 3, size - 6, size - 6, r, g, b, 1)
        elseif label and shown then jo:DrawTextCentre(Theme.small, label, x, y - Theme.smallH / 2, 1, 1, 1, 1) end
    end
    return { x1 = x - half, y1 = y - half, x2 = x + half, y2 = y + half }
end

local function inside(map, x, y, pad) return x > -pad and y > -pad and x < map.width + pad and y < map.height + pad end

-- The part of the world on show: the box, in world terms, of the panel's four corners (the map may be turned), the panel
-- widened by `pad` pixels on every side.
local function viewBox(map, pad)
    pad = pad or 0
    local api, w, h = map.mapAPI, map.width, map.height
    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
    for corner = 0, 3 do
        local ux, uy = (corner == 1 or corner == 2) and w + pad or -pad, corner >= 2 and h + pad or -pad
        local x, y = api:uiToWorldX(ux, uy), api:uiToWorldY(ux, uy)
        if x < x1 then x1 = x end
        if x > x2 then x2 = x end
        if y < y1 then y1 = y end
        if y > y2 then y2 = y end
    end
    return x1, y1, x2, y2
end

-- Buildings the player has been in, by map square, so only those on screen are visited.
local SQUARE = 128
local Grid = { list = nil, at = 0, cells = {} }
local function index()
    if Grid.list ~= Memory.buildingList then Grid.list, Grid.at, Grid.cells = Memory.buildingList, 0, {} end
    if not World.ready then return end
    for _ = 1, 100 do
        local id = Grid.list[Grid.at + 1]
        if not id then return end
        Grid.at = Grid.at + 1
        local b = World.byId[id]
        if b then
            -- The middle of the box worked out here, not asked of the building (a metatable read, 13 instructions, twice a building).
            local k = math.floor((b.x + b.x2) / 2 / SQUARE) * 1000 + math.floor((b.y + b.y2) / 2 / SQUARE)
            Grid.cells[k] = Grid.cells[k] or {}
            table.insert(Grid.cells[k], b)
        end
    end
end

local LOOKS = {
    done = { "map_checkmark", { 0.1, 0.45, 0.12 } }, marked = { "map_checkmark", { 0.1, 0.45, 0.12 } },
    partial = { "map_exclamation", { 0.75, 0.42, 0 } }, entered = { "map_eye", { 0.25, 0.25, 0.3 } },
}
local MOST = 250

local function drawBuildings(map, to, x1, y1, x2, y2)
    local w, h = map.width, map.height
    local taken, drawn = {}, 0
    for cx = math.floor(x1 / SQUARE), math.floor(x2 / SQUARE) do
        for cy = math.floor(y1 / SQUARE), math.floor(y2 / SQUARE) do
            local list = Grid.cells[cx * 1000 + cy]
            for i = 1, list and #list or 0 do
                local b = list[i]
                local x, y = to((b.x + b.x2) / 2, (b.y + b.y2) / 2)
                if x > -10 and y > -10 and x < w + 10 and y < h + 10 then
                    -- One mark to a spot: more would only cover each other.
                    local k = math.floor(x / 14) * 1000 + math.floor(y / 14)
                    local look = not taken[k] and LOOKS[Memory.progress(b)]
                    if look then
                        taken[k] = true
                        local c = look[2]
                        map:drawTextureScaledAspect(Theme.icon(look[1]), x - 8, y - 8, 16, 16, 0.95, c[1], c[2], c[3])
                        drawn = drawn + 1
                        if drawn >= MOST then return end
                    end
                end
            end
        end
    end
end

-- Where zombies were seen, one mark to an area, fainter as the evidence ages. The list is
-- made again only when the evidence or the hour changes; a frame goes through it, drawing
-- what is on screen.
local seenList = { version = nil, hour = nil, life = nil, list = {} }
local function drawSightings(map, to, x1, y1, x2, y2)
    local now, life = getGameTime():getWorldAgeHours(), Options.get("sightingLife")
    local hour = math.floor(now)
    if seenList.version ~= Sightings.version or seenList.hour ~= hour or seenList.life ~= life then
        local list = {}
        Sightings.each(now, life, function(cx, cy, n, w)
            list[#list + 1] = { (cx + 0.5) * Sightings.CELL, (cy + 0.5) * Sightings.CELL, w }
        end)
        seenList.version, seenList.hour, seenList.life, seenList.list = Sightings.version, hour, life, list
    end
    -- Only what lies in the part of the world on show (viewBox) is projected and drawn, with a cell's width to spare.
    local pad = Sightings.CELL
    for _, c in ipairs(seenList.list) do
        if c[1] >= x1 - pad and c[1] <= x2 + pad and c[2] >= y1 - pad and c[2] <= y2 + pad then
            local x, y = to(c[1], c[2])
            if inside(map, x, y, 10) then map:drawTextureScaledAspect(Theme.icon("map_skull"), x - 8, y - 8, 16, 16, 0.25 + 0.7 * c[3], 0.9, 0.2, 0.2) end
        end
    end
end

-- Saved places by square of the world, so a frame visits only the squares near the part on show, not every place: with 500
-- places, 46 of them on show, the map took 2.7 ms a frame for them (lab batch 11), visiting all 500 each frame. Made again when the list is another one, has another length or last place, or a place was moved (Places.moved):
-- Places changes its list only by adding, removing, importing and loading. Each square holds indices into the list in
-- its order, and the squares on show are merged in that order, so the places are drawn, and found under the cursor, as
-- before. (Merged, not sorted: the game's table.sort is a quicksort on the first element, which takes n squared steps on
-- a list already in order, as one square's is.)
local PLACE_CELL = 300
local placeGrid = { list = nil, n = -1, last = nil, moved = nil, cells = {}, keys = {} }
local function placeCells()
    local list = Places.list
    local n = #list
    if placeGrid.list == list and placeGrid.n == n and placeGrid.last == list[n] and placeGrid.moved == Places.moved then return placeGrid end
    local cells, keys = {}, {}
    for i = 1, n do
        local p = list[i]
        local cx, cy = math.floor(p.x / PLACE_CELL), math.floor(p.y / PLACE_CELL)
        local k = cx * 100000 + cy
        local c = cells[k]
        if not c then
            c = { cx = cx, cy = cy }
            cells[k] = c
            keys[#keys + 1] = k
        end
        c[#c + 1] = i
    end
    placeGrid.list, placeGrid.n, placeGrid.last, placeGrid.moved, placeGrid.cells, placeGrid.keys = list, n, list[n], Places.moved, cells, keys
    return placeGrid
end

-- Two lists of indices, each in order, as one in order.
local function merged(a, b)
    local out, i, j, na, nb = {}, 1, 1, #a, #b
    while i <= na and j <= nb do
        if a[i] < b[j] then out[#out + 1] = a[i] i = i + 1 else out[#out + 1] = b[j] j = j + 1 end
    end
    for k = i, na do out[#out + 1] = a[k] end
    for k = j, nb do out[#out + 1] = b[k] end
    return out
end

-- The indices of the saved places that may be in a box of the world, in the list's order (each square's list is in
-- order; pairs of them are merged until one is left). A square's own list is handed back as it is: it is not changed.
local function placesIn(x1, y1, x2, y2)
    local grid = placeCells()
    local runs = {}
    local cx1, cx2, cy1, cy2 = math.floor(x1 / PLACE_CELL), math.floor(x2 / PLACE_CELL), math.floor(y1 / PLACE_CELL), math.floor(y2 / PLACE_CELL)
    if (cx2 - cx1 + 1) * (cy2 - cy1 + 1) > #grid.keys then
        -- Zoomed far out: fewer squares hold places than are on show.
        for _, k in ipairs(grid.keys) do
            local c = grid.cells[k]
            if c.cx >= cx1 and c.cx <= cx2 and c.cy >= cy1 and c.cy <= cy2 then runs[#runs + 1] = c end
        end
    else
        for cx = cx1, cx2 do
            for cy = cy1, cy2 do
                local c = grid.cells[cx * 100000 + cy]
                if c then runs[#runs + 1] = c end
            end
        end
    end
    if #runs == 0 then return runs end
    while #runs > 1 do
        local next = {}
        for k = 1, #runs, 2 do next[#next + 1] = runs[k + 1] and merged(runs[k], runs[k + 1]) or runs[k] end
        runs = next
    end
    return runs[1]
end

-- Full map: called after the map is drawn and before its panels.
function MapLayer.draw(map)
    local hits = {}
    MapLayer.hits = hits
    local scale = map.mapAPI:getWorldScale()
    local to, view = projector(map)
    local function hit(rect, target) if rect then rect.target = target hits[#hits + 1] = rect end end
    local labels = Options.get("labels")
    -- The part of the world on show, asked of the engine only for a layer that needs it.
    local x1, y1, x2, y2
    local function box() if not x1 then x1, y1, x2, y2 = viewBox(map) end return x1, y1, x2, y2 end

    if Options.get("layerBuildings") then
        index()
        if scale > 0.6 then drawBuildings(map, to, box()) end
    end

    if Options.get("layerSightings") then drawSightings(map, to, box()) end

    if #Route.legs > 0 then drawRoute(map, to, scale, false, view) end

    -- Pins that would overlap are merged into one with a count.
    local groups, order = {}, {}
    -- Never more than the player's setting, whatever was pinned before it changed.
    for i = 1, math.min(#Select.pins, Options.get("pins")) do
        local p = Select.pins[i]
        local x, y = to(p.target.x, p.target.y)
        if inside(map, x, y, SIZE) then
            local k = math.floor(x / (SIZE + 4)) * 1000 + math.floor(y / (SIZE + 4))
            local g = groups[k]
            if not g then
                g = { x = x, y = y, pin = p, n = 0 }
                groups[k] = g
                order[#order + 1] = g
            end
            g.n = g.n + 1
        end
    end
    for _, g in ipairs(order) do
        local rect = pin(map, g.x, g.y, g.pin.target.icon, g.pin.color, SIZE)
        if g.n > 1 and rect then Theme.chip(map, tostring(g.n), rect.x2 - 4, rect.y1 - 6, Theme.text) end
        hit(rect, g.pin.target)
    end

    if Options.get("layerSaved") then
        -- Where a pin is drawn: its centre within a pin's size of the panel (pin). The box of the world that the panel so
        -- widened covers, from its corners (the map's projection is a straight scaling and turning, so every point inside
        -- falls in the box of the corners), with a tile to spare.
        local px1, py1, px2, py2 = viewBox(map, SIZE)
        local list = Places.list
        for _, i in ipairs(placesIn(px1 - 1, py1 - 1, px2 + 1, py2 + 1)) do
            local place = list[i]
            if Places.shown(place) then
                local x, y = to(place.x, place.y)
                local rect = pin(map, x, y, place.icon, Places.color(place), SIZE)
                if rect then
                    -- The map is flat: a place on another floor says which.
                    local floor = Theme.floor(place.z)
                    local label = floor and (place.name .. "  (" .. floor .. ")") or place.name
                    if scale > 0.5 and labels then Theme.chip(map, label, x, rect.y2 + 2, Theme.text, true) end
                    hit(rect, Targets.saved(place))
                end
            end
        end
        for _, v in pairs(Memory.vehicles) do
            if v.own then
                local x, y = to(v.x, v.y)
                local rect = pin(map, x, y, "map_steeringwheel", OWN_VEHICLE, 18)
                if rect then hit(rect, Targets.vehicle(v)) end
            end
        end
    end

    if Route.plan then
        local number = 0
        for _, stop in ipairs(Route.plan.stops) do
            if not stop.done then number = number + 1 end
            local x, y = to(stop.x, stop.y)
            local rect = pin(map, x, y, stop.done and (stop.skipped and "map_x" or "map_checkmark") or nil, stop.done and Theme.dim or { 0.55, 0.75, 1 }, SIZE, not stop.done and tostring(number) or nil)
            if rect then
                if not stop.done and scale > 0.3 and labels then Theme.chip(map, stop.name, x, rect.y2 + 2, Theme.text, true) end
                hit(rect, Targets.stop(stop))
            end
        end
        for _, v in ipairs(Route.plan.vias) do
            -- A part of a stretch is marked in the middle of the part, not of the stretch.
            local x, y = to(v.key.x, v.key.y)
            if v.part then x, y = to((v.part.x1 + v.part.x2) / 2, (v.part.y1 + v.part.y2) / 2) end
            if inside(map, x, y, 20) then map:drawTextureScaledAspect(Theme.icon(v.lost and "map_exclamation" or "map_checkmark"), x - 8, y - 8, 16, 16, 1, v.lost and 0.8 or 0.1, v.lost and 0.1 or 0.4, v.lost and 0.1 or 0.9) end
        end
        for _, k in ipairs(Route.plan.avoid) do
            local x, y = to(k.x, k.y)
            if inside(map, x, y, 20) then map:drawTextureScaledAspect(Theme.icon(k.lost and "map_exclamation" or "map_x"), x - 8, y - 8, 16, 16, 1, 0.8, 0.1, 0.1) end
        end
    end

    -- Name whatever is under the cursor, unless a panel or menu is.
    if not map:isMouseOverChild() and not (getPlayerContextMenu(0) and getPlayerContextMenu(0):isAnyVisible()) then
        local target = MapLayer.hitTest(map:getMouseX(), map:getMouseY())
        if target then Theme.chip(map, target.name, map:getMouseX() + 16, map:getMouseY() + 10, Theme.accent) end
    end
end

-- Minimap: only what helps while moving.
function MapLayer.drawMini(map)
    if not Options.get("minimap") then return end
    if #Route.legs == 0 and #Select.pins == 0 then return end
    local to, view = projector(map)
    if #Route.legs > 0 then drawRoute(map, to, map.mapAPI:getWorldScale(), true, view) end
    local function dot(x, y, icon, c)
        local ux, uy = to(x, y)
        if ux > 8 and uy > 8 and ux < map.width - 8 and uy < map.height - 8 then pin(map, ux, uy, icon, c, 14) end
    end
    for i = 1, math.min(#Select.pins, Options.get("pins"), 30) do dot(Select.pins[i].target.x, Select.pins[i].target.y, Select.pins[i].target.icon, Select.pins[i].color) end
    local stop = Route.nextStop()
    if stop then dot(stop.x, stop.y, "map_target", { 0.55, 0.75, 1 }) end
end

-- The topmost thing drawn at a point of the map panel.
function MapLayer.hitTest(x, y)
    for i = #MapLayer.hits, 1, -1 do
        local r = MapLayer.hits[i]
        if x >= r.x1 and x <= r.x2 and y >= r.y1 and y <= r.y2 then return r.target end
    end
    return nil
end

-- Everything the menu needs to know about a point on the map.
function MapLayer.context(map, x, y)
    local wx, wy = map.mapAPI:uiToWorldX(x, y), map.mapAPI:uiToWorldY(x, y)
    local ctx = { surface = "map", x = wx, y = wy, focus = map }
    ctx.target = MapLayer.hitTest(x, y)
    ctx.known = Game.known(wx, wy)
    if not ctx.target and World.ready and ctx.known then
        local b = World.at(wx, wy)
        if b then ctx.target = Targets.building(b) end
    end
    if not ctx.target then
        if Roads.ready and ctx.known then
            -- Easier to hit when zoomed out, never wider than the road looks.
            local edge, hit = Roads.at(wx, wy, math.max(4, 10 / map.mapAPI:getWorldScale()))
            ctx.road = edge and Game.known(hit.x, hit.y) and edge or nil
        end
        ctx.target = ctx.known and Targets.point(wx, wy) or { kind = "point", name = Theme.t("unexplored"), x = wx, y = wy, z = 0, icon = "map_target" }
    end
    return ctx
end

return MapLayer
