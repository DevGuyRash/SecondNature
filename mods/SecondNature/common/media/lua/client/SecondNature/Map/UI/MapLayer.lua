-- Draws the route, pins, saved places and searched buildings on the full map and
-- the minimap, and answers "what is under the cursor". All of this happens every frame
-- the map is open, so lines are simplified to what the zoom can show and everything
-- off screen is left out early.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Words = require "SecondNature/Map/Words"
local Targets = require "SecondNature/Map/UI/Targets"
local Select = require "SecondNature/Map/UI/Select"
local Route = require "SecondNature/Map/Route"
local Roads = require "SecondNature/Map/Roads"
local Trip = require "SecondNature/Map/Trip"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Options = require "SecondNature/Map/Options"
local Sightings = require "SecondNature/Map/Sightings"
local Game = require "SecondNature/Map/Game"
local Geom = require "SecondNature/Core/Lang/Geom"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Guidance = require "SecondNature/Map/UI/Guidance"
local MapLayer = { hits = {} }

local SIZE = 22
local OWN_VEHICLE = { 0.6, 0.85, 1 }

-- The map symbols the game itself ships (media/ui/LootableMaps/map_*.png) are the module's icons: a row, a menu entry or a pin
-- asks for one by its name through Theme.icon, which finds it through the stock fallback set here (once, from `installIcons`,
-- which the dock, the trip strip and the wiring call; nothing at load).
local SYMBOLS = { "arrownorth", "arroweast", "arrowsoutheast", "apple", "book", "checkmark", "columns", "cross", "diamond", "door", "exclamation",
    "eye", "fuel", "gun", "hammer", "house", "knifefork", "leaf", "lightning", "lock", "medcross", "police", "question", "shirt", "skull",
    "skyscraper", "star", "steeringwheel", "target", "tent", "wrench", "x" }
local iconsInstalled = false
function MapLayer.installIcons()
    if iconsInstalled then return end
    iconsInstalled = true
    for _, name in ipairs(SYMBOLS) do Theme.setStock("map_" .. name, "media/ui/LootableMaps/map_" .. name .. ".png") end
end

-- The palette as the drawing wants it: {r, g, b} arrays (a frame draws hundreds of calls), read again when the look changes.
local palette = { version = -1 }
local function shades()
    if palette.version ~= Theme.version then
        local function array(c) return { c.r, c.g, c.b } end
        palette.version = Theme.version
        palette.text, palette.dim, palette.accent = array(Theme.colors.text), array(Theme.colors.dim), array(Theme.colors.accent)
    end
    return palette
end

-- A label readable on the light map paper, drawn on the panel's Java object as ISUIElement's drawRect and drawText do (nothing
-- on a collapsed panel), without their Lua calls: the map draws one for every saved place on show. Returns its width.
local function chip(ui, text, x, y, c, centred)
    local m = Theme.metrics()
    local w = Theme.width(text, m.small) + 8
    if centred then x = x - w / 2 end
    local jo = ui.javaObject
    if jo and not ui.isCollapsed then
        jo:DrawTextureScaledColor(nil, x, y, w, m.smallH + 2, 0.05, 0.05, 0.06, 0.78)
        jo:DrawText(m.small, text, x + 4, y + 1, c[1], c[2], c[3], 1)
    end
    return w
end

-- The player a map or minimap is shown to (nil where it names none): the one whose position, menus and context it uses.
local function viewer(map)
    return Select.characterOf(map.playerNum)
end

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

-- Preparing a leg to be drawn ----------------------------------------------------------------------------------------------
-- The route's line is drawn from what is worked out from every point of a leg, and a leg of 28 km has thousands: the box
-- around it, its stretches through discovered and undiscovered country, and those simplified for a zoom. Each is a job in
-- steps (MapLayer.boxJob, runsJob, lodJob: `step, out = make(...)`, and `step()` is true once `out` holds the answer), a
-- step bounded by a count of points (and by the clock, Work.slice) whatever the length of the leg. They wait in one queue
-- (`Prep`) that one Work job ("mapprep") goes through. A frame draws what is ready: until the stretches for its zoom are
-- made, those of the zoom next to it if it has them, or for a stretch worked out again, those of the old stretches inside
-- it; with none, or before the box or the stretches through undiscovered country are known, a straight dotted line from
-- one end to the other, drawn so it is not taken for the dashes of country not discovered. Such a frame is not kept to be
-- drawn again (`map.mapRouteKey`).
local BOX_STEP = 320      -- points of a leg looked at a step for its box
local RUNS_STEP = 22      -- places along a leg asked whether they are discovered (Game.known: the setting looked up and a call to the game each); measured with the real Game.known and Options.get, 32 places took 10,354 instructions on a short dense known diagonal (8,274 unknown), over a step's 8,000, so 22 keeps it inside
local SIMPLIFY_STEP = 64  -- points begun and distances from a point to a piece measured a step, simplifying a stretch for a zoom
local STRETCH_STEP = 5    -- pieces of up to STRETCH + 1 points made a step
local MATCH_STEP = 100    -- stretches of a leg compared a step with those it had (200 took 12,600 instructions)
local WAS_UNITS = 8       -- of those, one kept to stand in for a new one (wasIn): counted as one, a step of them took
                          -- 35,000 instructions in the tests (a step's 2 ms are 8,000)
local STRETCH = 24
local PIECE = 40
local GROUP = 32          -- neighbours in a long list (a leg's stretches, a stretch's pieces) under one box

-- A box (x1, y1, x2, y2) at b[k .. k + 3] grown to take in another.
local function grow(b, k, x1, y1, x2, y2)
    if not b[k] then b[k], b[k + 1], b[k + 2], b[k + 3] = x1, y1, x2, y2 return end
    if x1 < b[k] then b[k] = x1 end
    if y1 < b[k + 1] then b[k + 1] = y1 end
    if x2 > b[k + 2] then b[k + 2] = x2 end
    if y2 > b[k + 3] then b[k + 3] = y2 end
end

-- A list of things with boxes (x1, y1, x2, y2) keeps the box around each GROUP of neighbours (`list.groups`) and around each
-- GROUP of groups (`list.blocks`), flat, four values a box, so a frame looks only at those that can be on the panel
-- (`visible`) and not at every one of a leg of thousands. The i-th thing is taken in once its box is final.
local function boxIn(list, i, item)
    local groups, blocks = list.groups, list.blocks
    if not groups then groups, blocks = {}, {} list.groups, list.blocks = groups, blocks end
    local g = math.floor((i - 1) / GROUP)
    grow(groups, g * 4 + 1, item.x1, item.y1, item.x2, item.y2)
    grow(blocks, math.floor(g / GROUP) * 4 + 1, item.x1, item.y1, item.x2, item.y2)
end

-- The box around a leg's points: { x1, y1, x2, y2 }.
local function boxJob(p)
    local out, b, k, last = {}, { p[1], p[2], p[1], p[2] }, 3, #p - 1
    return function()
        local stop = math.min(last, k + BOX_STEP * 2 - 2)
        for j = k, stop, 2 do
            local px, py = p[j], p[j + 1]
            if px < b[1] then b[1] = px elseif px > b[3] then b[3] = px end
            if py < b[2] then b[2] = py elseif py > b[4] then b[4] = py end
        end
        k = stop + 2
        if k <= last then return false end
        out.box = b
        return true
    end, out
end
MapLayer.boxJob = boxJob

-- The stretches of a leg the player may see and those through undiscovered country, of which only the two ends are shown
-- (`out.runs`; `out.hidden` whether any is undiscovered; each has a box, and boxIn the boxes of its groups). Neighbours
-- share the boundary place. A whole piece crossing a gap Game.known finds between two discovered places is hidden as a
-- stretch of its own, without inserting vertices. A stretch begun counts as RUN_UNITS places against the step's RUNS_STEP,
-- as does each extra probe Game.known reports (its third result), so probes and run starts are charged.
local RUN_UNITS = 4
local function runsJob(pts)
    local out, n = {}, #pts / 2
    -- Origin ordinals for the trip cut: a fog boundary belongs to both runs. A long segment can have extra
    -- samples between two trip vertices. Until the first such segment the two numbering systems are identical.
    local runs, run, hiddenAny, sample = {}, nil, false, 0
    -- The place before, while it is discovered (nil otherwise): the piece to this one is asked about only then.
    local prevX, prevY
    local function extend(r, x, y)
        r.pts[#r.pts + 1], r.pts[#r.pts + 2] = x, y
        if x < r.x1 then r.x1 = x elseif x > r.x2 then r.x2 = x end
        if y < r.y1 then r.y1 = y elseif y > r.y2 then r.y2 = y end
    end
    -- Ends the stretch in progress and begins the next at the place (x, y), which both share: the end of an undiscovered
    -- stretch is the discovered place that follows it, the start of one is the place before.
    local function turn(x, y, known)
        local last = run
        run = { first = (not last or known) and sample or sample - 1, known = known, pts = {}, lod = {}, x1 = x, y1 = y, x2 = x, y2 = y }
        if last then
            if known then extend(last, x, y) end
            boxIn(runs, #runs, last)
            local lx, ly = last.pts[#last.pts - 1], last.pts[#last.pts]
            run.pts[1], run.pts[2] = lx, ly
            run.x1, run.y1, run.x2, run.y2 = lx, ly, lx, ly
        end
        runs[#runs + 1] = run
    end
    -- How many stretches were begun. `gap`: undiscovered country lies inside the piece from the place before to this one,
    -- both discovered.
    local function add(x, y, known, gap)
        sample = sample + 1
        local begun = 0
        if gap and known and run and run.known then
            turn(x, y, false)
            hiddenAny, begun = true, 1
        end
        local shared = false
        if not run or run.known ~= known then
            shared = run ~= nil and known
            turn(x, y, known)
            begun = begun + 1
        end
        if not shared then
            extend(run, x, y)
            if not known then hiddenAny = true end
        end
        if known then prevX, prevY = x, y else prevX, prevY = nil, nil end
        return begun
    end
    local i, p, pieces, ax, ay, bx, by = 2, 0, 0, nil, nil, nil, nil
    local begun = false
    return function()
        local over, units = Work.slice(8), 0
        if not begun then
            begun, units = true, 1
            add(pts[1], pts[2], Game.known(pts[1], pts[2]))
        end
        while i <= n do
            if p >= pieces then
                ax, ay, bx, by = pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2]
                pieces, p = math.max(1, math.ceil(Geom.dist(ax, ay, bx, by) / PIECE)), 0
                if pieces > 1 or runs.origins then
                    runs.origins = runs.origins or {}
                    runs.origins[i] = sample + pieces
                end
            end
            p = p + 1
            local f = p / pieces
            local x, y = ax + (bx - ax) * f, ay + (by - ay) * f
            local known, gap, probes = Game.known(x, y, prevX, prevY)
            units = units + RUN_UNITS * add(x, y, known, gap) + (probes or 0)
            if p >= pieces then i = i + 1 end
            units = units + 1
            if units >= RUNS_STEP or over() then return false end
        end
        boxIn(runs, #runs, run)
        out.runs, out.hidden = runs, hiddenAny
        return true
    end, out
end
MapLayer.runsJob = runsJob

-- A stretch for a zoom level: simplified (points that stray less than the level's tolerance from the line are left out,
-- each dropped point checked against the piece that replaces it, and a long gentle run cut now and then so the check stays
-- short), then cut into pieces with the box around each, so those off screen are left out at once. `out.list`.
local function lodJob(src, level)
    local out, tolerance, n0 = {}, level == 0 and 0 or 2 ^ (level - 1), #src / 2
    -- A simplified vertex still names its sample in the original stretch.
    local pts, indices, from, i = src, nil, nil, nil
    if n0 > 2 and tolerance >= 0.5 then pts, indices, from, i = { src[1], src[2] }, { 1 }, 1, 2 end
    local list, at, n = nil, 1, nil
    return function()
        local over, units = Work.slice(16), 0
        if from then
            while i <= n0 - 1 do
                -- A point is checked against up to 24 before it: begun only if they all fit in the step (or it is the first).
                -- The point itself is a unit too, so a sharp zigzag (every point kept at its first check) is not a step of 64
                -- points (the GPT review: 9,261 instructions).
                if units > 0 and units + 1 + i - from > SIMPLIFY_STEP then return false end
                units = units + 1
                local far = false
                local fx, fy, nx, ny = src[from * 2 - 1], src[from * 2], src[i * 2 + 1], src[i * 2 + 2]
                for k = from + 1, i do
                    units = units + 1
                    if Geom.project(src[k * 2 - 1], src[k * 2], fx, fy, nx, ny) > tolerance then far = true break end
                end
                if far or i - from >= 24 then
                    pts[#pts + 1], pts[#pts + 2] = src[i * 2 - 1], src[i * 2]
                    indices[#indices + 1] = i
                    from = i
                end
                i = i + 1
                if over() then return false end
            end
            indices[#indices + 1] = n0
            pts[#pts + 1], pts[#pts + 2] = src[n0 * 2 - 1], src[n0 * 2]
            from = nil
            return false
        end
        if not list then list, n = {}, #pts / 2 end
        local made = 0
        while at < n do
            local last = math.min(at + STRETCH, n)
            local s = { first = at, indices = indices, joined = at > 1, pts = {}, x1 = pts[at * 2 - 1], y1 = pts[at * 2], x2 = pts[at * 2 - 1], y2 = pts[at * 2] }
            for k = at, last do
                local x, y = pts[k * 2 - 1], pts[k * 2]
                s.pts[#s.pts + 1], s.pts[#s.pts + 2] = x, y
                s.x1, s.x2, s.y1, s.y2 = math.min(s.x1, x), math.max(s.x2, x), math.min(s.y1, y), math.max(s.y2, y)
            end
            list[#list + 1] = s
            boxIn(list, #list, s)
            at = last
            made = made + 1
            if made >= STRETCH_STEP or over() then return false end
        end
        out.list = list
        return true
    end, out
end
MapLayer.lodJob = lodJob

-- The zoom level a scale is drawn at: one per doubling of it.
local function levelOf(scale)
    local level, tolerance = 0, (scale < 0.5 and 1.5 or 0.8) / scale
    while tolerance > 1 and level < 8 do level, tolerance = level + 1, tolerance / 2 end
    return level
end

-- The queue. A task is one question: the box of these points, the stretches of these points as discovered now, a
-- stretch simplified for a level. It is kept on what it is about (leg.mapBoxTask, leg.mapRunsTask, run.lodWant[level]:
-- `t.owner`, `t.key`) while it waits, so it is asked once, and let go from there once over, unless it failed. It is
-- checked before each step and given up, with a line in the log, when the answer would no longer be the one asked for:
-- the leg has other points or left the route, the setting or what is discovered changed, the stretches it was
-- simplifying were worked out again, or no frame has asked for it for STALE rounds of drawing (STALE_LOD for a zoom
-- level: a zoom left is let go at once, before the one drawn now waits behind it) or for STALE_MS (the map was closed).
-- A round is a frame of the game (`Prep.round`: a new one begins with Work.frame, or when a map draws again within a
-- frame), however many maps draw the route, the minimaps of a split screen too. A task that fails is not asked again
-- for the same question for RETRY_MS (its leg keeps what it has).
-- Two lanes: what a frame is waiting for to draw (`Prep.now`: boxes, stretches never worked out, zoom levels), and the
-- stretches of a leg that has some worked out again to see what was discovered since (`Prep.later`), taken only while the
-- first is empty, so a refresh that takes many steps never holds back what is on screen. Each lane is a chain of blocks of
-- BLOCK tasks: one is added at the end of the last block (a new block when it is full), the first is taken from the head
-- of the first (`at`), and a block whose tasks are all taken is let go, or begun again when it is the only one. Adding
-- and taking are each a few operations however many wait.
local JOB, STALE, STALE_LOD, STALE_MS, BLOCK = "mapprep", 12, 3, 5000, 64
MapLayer.runsRev = 0
local function lane() local b = { at = 1, n = 0 } return { first = b, last = b } end
local Prep = { round = 0, frame = -1, epoch = 0, lods = 0, held = 0, maps = 0, mapsBefore = 0, mapsSeen = 0, now = lane(), later = lane() }
MapLayer.preparing = false

local function laneHead(q) local b = q.first return b[b.at] end
local function head() return laneHead(Prep.now) or laneHead(Prep.later) end

local function push(q, t)
    local b = q.last
    if b.n == BLOCK then
        local fresh = { at = 1, n = 0 }
        b.next, q.last, b = fresh, fresh, fresh
    end
    b.n = b.n + 1
    b[b.n] = t
end

local function pop(q)
    local b = q.first
    b[b.at] = nil
    b.at = b.at + 1
    if b.at > b.n then
        if b.next then q.first = b.next else b.at, b.n = 1, 0 end
    end
end

-- How many tasks wait (for tests and the log): a walk over the blocks, not used while drawing.
function MapLayer.queued()
    local n = 0
    for _, q in ipairs({ Prep.now, Prep.later }) do
        local b = q.first
        while b do n, b = n + b.n - b.at + 1, b.next end
    end
    return n
end

local function inRoute(leg)
    local legs = Route.legs
    for i = 1, #legs do if legs[i] == leg then return true end end
    return false
end

-- A task is over (done, given up or failed): it lets go of its steps and their answer, which hold the points it walked and,
-- for stretches compared with those a leg had, the old ones; what it found is the leg's now. What it was about lets go of
-- it too, unless it failed (it says when, so the question waits RETRY_MS: `asked`).
local function over(t)
    if laneHead(t.lane) == t then pop(t.lane) end
    if t.live and t.kind == "lod" then Prep.lods = Prep.lods - 1 end
    t.live, t.step, t.out, t.check, t.runs = false, nil, nil, nil, nil
    if not t.failedAt and t.owner[t.key] == t then t.owner[t.key] = nil end
    if Prep.current == t then Prep.current = nil end
end

local function prepStep()
    local t = head()
    if not t then return true end
    Prep.current = t
    local why
    if Prep.round - t.wanted > (t.kind == "lod" and STALE_LOD or STALE) then why = "not drawn any more"
    elseif Clock.wallMs() - t.wantedAt > STALE_MS then why = "not drawn for 5 s"
    elseif t.leg.pts ~= t.pts then why = "the leg has other points"
    elseif not inRoute(t.leg) then why = "the leg is no longer on the route"
    elseif t.check then why = t.check(t) end
    if why then
        log:detail("map", { what = "route drawing: work given up", kind = t.kind, why = why, points = #t.pts / 2, steps = t.steps, level = t.level })
        over(t)
    else
        t.steps = t.steps + 1
        if t.step() then
            t.apply(t)
            log:detail("map", { what = "route drawing: ready", kind = t.kind, points = #t.pts / 2, steps = t.steps, level = t.level })
            over(t)
        end
    end
    Prep.current = nil
    return head() == nil
end

-- The task that was being worked on when the job failed (its step, its check or applying its answer), if any: its leg keeps
-- what it has (a dotted line while it has nothing) and the question is asked again after RETRY_MS, not every frame, nor
-- never. A job that did not run at all (the log's guard resting it) failed no task.
local RETRY_MS = 30000
local function prepFailed()
    local t = Prep.current
    if not t then return end
    t.failedAt = Clock.wallMs()
    over(t)
    log:warn("map", { what = "route drawing: work failed; the leg keeps what it has, asked again in 30 s", kind = t.kind, points = #t.pts / 2, steps = t.steps, level = t.level })
end

local function queue(t, later)
    t.wanted, t.wantedAt, t.live, t.steps = Prep.round, Clock.wallMs(), true, 0
    t.lane = later and Prep.later or Prep.now
    if t.kind == "lod" then Prep.lods = Prep.lods + 1 end
    push(t.lane, t)
end

-- Starts the job when there is work and it is not running (a job that failed or was cancelled leaves the rest queued).
-- The functions below only queue what they need; drawRoute calls this once for each kind of work it queued (the boxes,
-- then the stretches, then the zoom levels, each needing the one before), so a frame starts the job at most three
-- times. Not once a request: a job that finishes in its first slice begins again at the next call, and a slice shorter
-- than the clock's millisecond counts as nothing against the frame's budget (Work), so a frame of many short tasks
-- would take far more. (The first two serve only what a frame waits for: prepNow.) The job lives only inside the
-- drawing that started it: `rest` ends it there, so it never stays in Work's front lane for the frames after, where it
-- would hold back the jobs behind it and every background job (Work.tick runs those only while the front lane is
-- empty). Its slices are the first slices of Work.now, out of what the frame has left. A drawing serves only what a frame
-- waits for (`Prep.now`), and the job ends when none of it is left. The later lane (refreshes) is a background job
-- (LATER_JOB, Work.add), which Work.tick runs at the start of a frame, before any map draws, and only while nothing waits in
-- `Prep.now` (it ends itself if something does, and a drawing that finds work in the later lane adds it again): so a
-- refresh never takes a slice before the zoom levels any map asked for, whichever map draws first or last, however many
-- draw, and a map that stops drawing holds nothing back.
local LATER_JOB = "mapprep later"
local function prepNow()
    if not laneHead(Prep.now) then return true end
    prepStep()
    return laneHead(Prep.now) == nil
end
local function prepLater()
    if laneHead(Prep.now) or not laneHead(Prep.later) then return true end
    prepStep()
    return laneHead(Prep.later) == nil
end
local function serve()
    if not Work.busy(JOB) and laneHead(Prep.now) then Work.now(JOB, prepNow, nil, prepFailed) end
    -- Added only with nothing waiting in `Prep.now` (it would end itself at once, a line in the log each frame).
    if not Work.busy(LATER_JOB) and laneHead(Prep.later) and not laneHead(Prep.now) then Work.add(LATER_JOB, prepLater, nil, prepFailed) end
end
local function rest()
    if Work.busy(JOB) then Work.cancel(JOB) end
end

-- Every task let go at once (the route was cleared: nothing is drawn to ask for them any more), said once.
function MapLayer.dropWork(why)
    if not head() then return end
    rest()
    local n = 0
    while head() do over(head()) n = n + 1 end
    log:detail("map", { what = "route drawing: work given up", why = why, tasks = n })
end

-- The route cleared with every map closed: nothing would draw to give its work up. Put in when the module installs, and taken
-- away when it is switched off (nothing is set at load).
local function routeCleared() MapLayer.dropWork("the route was cleared") end
function MapLayer.install() Route.onCleared = routeCleared end
function MapLayer.off() if Route.onCleared == routeCleared then Route.onCleared = nil end end

-- Whether a task for the same question is queued (asked for again: kept) or failed less than RETRY_MS ago (not asked again
-- yet).
local function wantedNow(t) t.wanted, t.wantedAt = Prep.round, Clock.wallMs() end
local function asked(t, pts)
    if not (t and t.pts == pts) then return false end
    if t.live then wantedNow(t) return true end
    return t.failedAt ~= nil and Clock.wallMs() - t.failedAt < RETRY_MS
end
local function failedLately(t, pts, now) return t ~= nil and t.pts == pts and t.failedAt ~= nil and now - t.failedAt < RETRY_MS end

local function applyBox(t) t.leg.mapBox, t.leg.mapBoxPts = t.out.box, t.pts end

-- The box of a leg's points, or nil while it is worked out (queued).
local function boxOf(leg)
    if leg.mapBoxPts == leg.pts and leg.mapBox then return leg.mapBox end
    if not asked(leg.mapBoxTask, leg.pts) then
        local step, out = boxJob(leg.pts)
        local t = { kind = "box", leg = leg, pts = leg.pts, step = step, out = out, apply = applyBox, owner = leg, key = "mapBoxTask" }
        leg.mapBoxTask = t
        queue(t)
    end
    if leg.mapBoxPts == leg.pts then return leg.mapBox end
    return nil
end

-- A leg's stretches as worked out: what is known of a leg changed (or it was never worked out), so drawings kept of it, on
-- either map, are stale, unless they are the same as before (as many, each discovered or not as before and as long, so the
-- same points), when the old ones are kept with the zoom levels made of them.
local function setRuns(leg, runs, all, hidden, same)
    if not same then MapLayer.runsRev = MapLayer.runsRev + 1 end
    leg.runs, leg.runsAll, leg.runsAt, leg.runsDone, leg.runsPts = runs, all, Clock.wallMs(), not hidden, leg.pts
end

local function runsCheck(t)
    if Options.get("unexplored") == true then return "every stretch is shown now" end
    if t.epoch ~= Prep.epoch then return "what is discovered was forgotten" end
    return nil
end

local function applyRuns(t) setRuns(t.leg, t.out.runs, false, t.out.hidden, t.out.same) end

-- An old stretch wholly inside a new discovered one that is not one of the old (made of the same places along the same
-- points), kept with the new one (`run.was`) to stand in for it while its own zoom levels are made: the old one's levels if
-- it was discovered (false if not: drawn dotted, end to end), the places where it begins and ends (`at`), and its box
-- (`box`, and those of its groups: boxIn), so a frame looks only at those that can be on the panel. Flat, a few values
-- each, and nothing of the old stretch itself (its points); let go once the new one has a zoom level of its own (applyLod).
-- An old stretch that had no level yet and stood in itself passes on what stood in for it, up to CARRY of them (and the
-- places of it they did not cover, dotted), so joined again before it was drawn it is not drawn dotted; one with more is
-- kept as itself (dotted), so what is kept never grows from one refresh to the next. How many were kept.
local CARRY = 32
local BOXED = {}
local function wasEntry(r, lod, ax, ay, bx, by, x1, y1, x2, y2)
    local was = r.was
    if not was then was = { n = 0, lod = {}, at = {}, box = {} } r.was = was end
    local n = was.n + 1
    local q, at, box = (n - 1) * 4, was.at, was.box
    was.n, was.lod[n] = n, lod
    at[q + 1], at[q + 2], at[q + 3], at[q + 4] = ax, ay, bx, by
    box[q + 1], box[q + 2], box[q + 3], box[q + 4] = x1, y1, x2, y2
    BOXED.x1, BOXED.y1, BOXED.x2, BOXED.y2 = x1, y1, x2, y2
    boxIn(was, n, BOXED)
end
-- What an old stretch passes on (wasIn), or nil to be kept as itself.
local function carried(o)
    local lod = o.lod
    for l = 0, 8 do if lod[l] then return nil end end
    local w = o.known and o.was
    if w and w.n <= CARRY then return w end
    return nil
end
local function wasIn(r, o)
    local p, lod = o.pts, o.lod
    -- A discovered place alone between undiscovered ones (runsJob): no piece, nothing to stand in.
    if #p < 4 then return 0 end
    local w = carried(o)
    if not w then
        wasEntry(r, o.known and lod or false, p[1], p[2], p[#p - 1], p[#p], o.x1, o.y1, o.x2, o.y2)
        return 1
    end
    local at, box, e = w.at, w.box, w.n * 4
    local kept = w.n
    if at[1] ~= p[1] or at[2] ~= p[2] then
        wasEntry(r, false, p[1], p[2], at[1], at[2], o.x1, o.y1, o.x2, o.y2)
        kept = kept + 1
    end
    for i = 1, w.n do
        local q = (i - 1) * 4
        wasEntry(r, w.lod[i], at[q + 1], at[q + 2], at[q + 3], at[q + 4], box[q + 1], box[q + 2], box[q + 3], box[q + 4])
    end
    if at[e - 1] ~= p[#p - 1] or at[e] ~= p[#p] then
        wasEntry(r, false, at[e - 1], at[e], p[#p - 1], p[#p], o.x1, o.y1, o.x2, o.y2)
        kept = kept + 1
    end
    return kept
end

-- The stretches of a leg worked out afresh, then compared with those it had (made the same way, from the same points): the
-- same, the old list is kept; otherwise a new stretch that is one of the old (it begins at the same place along the leg,
-- is as long and as discovered) takes over the zoom levels made of it, so they are not made again, and what stood in for
-- it; one that is not is given the old stretches wholly inside it to stand in for it (wasIn).
local function runsTask(leg)
    local pts = leg.pts
    local sample, sampled = runsJob(pts)
    local t = { kind = "runs", leg = leg, pts = pts, epoch = Prep.epoch, check = runsCheck, apply = applyRuns, owner = leg, key = "mapRunsTask" }
    local matching, runs, old, k, j, fromNew, fromOld, same = false
    local function oldRuns() return leg.runsPts == pts and leg.runsAll == false and leg.runs or nil end
    -- How many places along the leg a stretch adds: all its points, but the one it shares with the stretch before.
    local function own(list, m) return #list[m].pts / 2 - (m > 1 and 1 or 0) end
    local function restart()
        old, k, j, fromNew, fromOld = oldRuns(), 1, 1, 1, 1
        same = old ~= nil and #old == #runs
    end
    t.step = function()
        if not matching then
            if not sample() then return false end
            matching, runs = true, sampled.runs
            restart()
            return false
        end
        -- Replaced between two steps (every stretch shown and hidden again): compared again with what it has now.
        if oldRuns() ~= old then restart() end
        local units = 0
        while k <= #runs or (old and j <= #old) do
            local o = old and old[j]
            if o and (k > #runs or fromOld < fromNew) then
                -- The old stretch's own places begin inside the new one before (k - 1: the old ones that began before it were
                -- passed then): wholly inside it if they end there too.
                local ends = fromOld + own(old, j)
                local r = runs[k - 1]
                if r and r.known and r.lod ~= o.lod and ends <= fromNew then
                    -- What it passes on taken whole in one step: the next step if it does not fit in this one.
                    local w = carried(o)
                    if w and units > 0 and units + WAS_UNITS * (w.n + 2) > MATCH_STEP then return false end
                    units = units + math.max(1, WAS_UNITS * wasIn(r, o)) - 1
                end
                fromOld, j = ends, j + 1
            else
                local r = runs[k]
                r.was = nil
                if same and not (old[k].known == r.known and #old[k].pts == #r.pts) then same = false end
                if o and fromOld == fromNew and o.known == r.known and #o.pts == #r.pts then r.lod, r.was = o.lod, o.was end
                fromNew, k = fromNew + own(runs, k), k + 1
            end
            units = units + 1
            if units >= MATCH_STEP then return false end
        end
        t.out = { runs = same and old or runs, hidden = sampled.hidden, same = same }
        return true
    end
    return t
end

local function wantRuns(leg)
    local t = leg.mapRunsTask
    if not (asked(t, leg.pts) and t.epoch == Prep.epoch) then
        t = runsTask(leg)
        leg.mapRunsTask = t
        -- A leg drawn from stretches of its own already is being refreshed: the later lane.
        queue(t, leg.runs ~= nil and leg.runsAll == false and leg.runsPts == leg.pts)
    end
end

-- The stretches of a leg to draw, or nil while they are worked out (queued). With every stretch shown (the setting) they are
-- the leg's own points, at once. `refresh` asks for them afresh though there are some (they are drawn meanwhile).
local function readyRuns(leg, all, refresh)
    -- Worked out from these points: a leg whose points were replaced (made again from part of an old one) is worked out again.
    if leg.runsPts ~= leg.pts then leg.runs, leg.runsDone = nil, nil end
    local have = leg.runs ~= nil and leg.runsAll == all
    if have and not refresh then return leg.runs end
    if all then
        if not have then
            -- The leg's own box: asked only for a leg found on the panel, so it has one; without it, not ready (dotted).
            local b = leg.mapBoxPts == leg.pts and leg.mapBox
            if not b then return nil end
            local old = leg.runs
            local run = { known = true, pts = leg.pts, lod = {}, x1 = b[1], y1 = b[2], x2 = b[3], y2 = b[4] }
            local runs = { run }
            boxIn(runs, 1, run)
            setRuns(leg, runs, true, false, old ~= nil and #old == 1 and old[1].known == true and #old[1].pts == #leg.pts)
        end
        return leg.runs
    end
    wantRuns(leg)
    if leg.runs and leg.runsAll == all then return leg.runs end
    return nil
end

-- What is known of the world was let go (the map's Forget, which empties WorldMapVisited): every leg's stretches are
-- worked out again, those found wholly discovered too (they are otherwise never asked about again), what was drawn
-- from them is not replayed, and stretches being worked out from before are given up. Only the map's own button is seen
-- (ISWorldMap:onConfirmForget, Install); a reset of the record made any other way is not.
function MapLayer.forgetKnown()
    for _, leg in ipairs(Route.legs) do leg.runs, leg.runsAll, leg.runsAt, leg.runsDone = nil, nil, nil, nil end
    MapLayer.runsRev = MapLayer.runsRev + 1
    Prep.epoch = Prep.epoch + 1
    log:event("map", { what = "discovery forgotten: the route's stretches worked out again", legs = #Route.legs })
end

local function lodCheck(t)
    if t.leg.runs ~= t.runs then return "the leg's stretches were worked out again" end
    return nil
end

-- A level of a stretch's own: what stood in for it (wasIn) is let go, whether or not the stretch is drawn again.
local function applyLod(t) t.run.lod[t.level], t.run.was = t.out.list, nil end

-- The pieces of a stretch for a zoom level asked for (stretchesOf), and (nearest) how near the level standing in for it
-- while they are made (queued) is: a coarser level first, the nearest ("coarser" if it strays from the road by no more
-- than half the road's width at this scale; "rough" if more, drawn so: polyline),
-- else the nearest finer one ("finer": more lines than this zoom draws, so drawRoute takes them only within FINER
-- a round of drawing, shared among the maps), else nil (dotted, or the old stretches inside it standing in: wasIn). At
-- most LOD_WAIT of these tasks wait at once (a leg zoomed out through land discovered and not by turns has thousands of
-- stretches on the panel), so neither a frame's making of them nor the queue grows with the leg; the others are asked for
-- by later frames as those are done, and drawn meanwhile as they would be while their task waited (`Prep.held` counts
-- them in a frame).
local LOD_WAIT = 32

-- The pieces of a stretch's zoom levels (`lod`) nearest a level, and how near: nil for that level's own, else as above,
-- a coarser level "coarser" (drawn as the road) only if its tolerance (2 ^ (l - 1) tiles, lodJob) is at most `tol` tiles,
-- what half the road's width is at this scale, so it strays from the road by no more than the road is wide; "rough" if not.
local function nearest(lod, level, tol)
    local list = lod[level]
    if list then return list, nil end
    for l = level + 1, 8 do
        list = lod[l]
        if list then return list, 2 ^ (l - 1) <= tol and "coarser" or "rough" end
    end
    for l = level - 1, 0, -1 do
        list = lod[l]
        if list then return list, "finer" end
    end
    return nil, nil
end

local function stretchesOf(leg, run, level)
    if run.lod[level] or #run.pts < 4 then return end
    local want = run.lodWant
    if not want then want = {} run.lodWant = want end
    if not asked(want[level], leg.pts) then
        if Prep.lods < LOD_WAIT then
            local step, out = lodJob(run.pts, level)
            local t = { kind = "lod", leg = leg, pts = leg.pts, runs = leg.runs, run = run, level = level, step = step, out = out, check = lodCheck, apply = applyLod, owner = want, key = level }
            want[level] = t
            queue(t)
        else Prep.held = Prep.held + 1 end
    end
end

-- Where a box is, as projected, against the panel: 0 off it, 1 partly on it, 2 wholly on it. Nothing of the route is drawn
-- outside the panel (line cuts every line to it), so a box off it by however little draws nothing and is left out.
local function boxPlace(to, x1, y1, x2, y2, w, h)
    local ax, ay = to(x1, y1)
    local bx, by = to(x2, y1)
    local cx, cy = to(x1, y2)
    local dx, dy = to(x2, y2)
    local left, right, top, bottom = math.min(ax, bx, cx, dx), math.max(ax, bx, cx, dx), math.min(ay, by, cy, dy), math.max(ay, by, cy, dy)
    if right < 0 or left > w or bottom < 0 or top > h then return 0 end
    if left >= 0 and right <= w and top >= 0 and bottom <= h then return 2 end
    return 1
end

-- How far across a box is on the panel (the diagonal of the box around its corners, as projected), in pixels.
local function boxAcross(to, x1, y1, x2, y2)
    local ax, ay = to(x1, y1)
    local bx, by = to(x2, y1)
    local cx, cy = to(x1, y2)
    local dx, dy = to(x2, y2)
    return Geom.dist(math.min(ax, bx, cx, dx), math.min(ay, by, cy, dy), math.max(ax, bx, cx, dx), math.max(ay, by, cy, dy))
end

-- Stretches (or old ones standing in) closer together on the panel than DENSE pixels each, on average over their group, are
-- not drawn one by one while waiting: the group is one dotted mark, which shows as much at that size and costs a line, not
-- a stretch's work each (zoomed far out a stretch is a fraction of a pixel).
local DENSE = 4

-- Whether any of a stretch can be on the panel (the box around it, as projected).
local function stretchOnPanel(to, stretch, w, h) return boxPlace(to, stretch.x1, stretch.y1, stretch.x2, stretch.y2, w, h) > 0 end

-- The things of a list (boxIn) whose boxes can be on the panel, in order, into `out` from `out[from]`; the index of the last.
-- A block off the panel leaves out its groups and a group its things, unseen; a block or group wholly on it takes in all of
-- them, unseen too: the map projects in straight lines (projector), so the box on screen of anything inside another box is
-- inside that box's, and each is where its things' boxes are.
local function visible(list, to, w, h, out, from)
    local n, groups, blocks = from - 1, list.groups, list.blocks
    if not groups then return n end
    local count, ng = #list, #groups / 4
    for b = 0, #blocks / 4 - 1 do
        local k = b * 4
        local inBlock = boxPlace(to, blocks[k + 1], blocks[k + 2], blocks[k + 3], blocks[k + 4], w, h)
        if inBlock == 2 then
            for i = b * GROUP * GROUP + 1, math.min((b + 1) * GROUP * GROUP, count) do n = n + 1 out[n] = list[i] end
        elseif inBlock == 1 then
            for g = b * GROUP, math.min(b * GROUP + GROUP, ng) - 1 do
                k = g * 4
                local inGroup = boxPlace(to, groups[k + 1], groups[k + 2], groups[k + 3], groups[k + 4], w, h)
                if inGroup > 0 then
                    for i = g * GROUP + 1, math.min(g * GROUP + GROUP, count) do
                        local it = list[i]
                        if inGroup == 2 or boxPlace(to, it.x1, it.y1, it.x2, it.y2, w, h) > 0 then n = n + 1 out[n] = it end
                    end
                end
            end
        end
    end
    return n
end

-- The groups of a leg's stretches that can be on the panel (boxIn), each one entry, -(its number + 1), in order, into `out`,
-- with `part[n]` true for one only partly on the panel (its stretches each looked at: groupRuns). How many. Expanded, the
-- same stretches in the same order as `visible`.
local function shownRuns(list, to, w, h, out, part)
    local n, groups, blocks = 0, list.groups, list.blocks
    if not groups then return 0 end
    local ng = #groups / 4
    for b = 0, #blocks / 4 - 1 do
        local k = b * 4
        local inBlock = boxPlace(to, blocks[k + 1], blocks[k + 2], blocks[k + 3], blocks[k + 4], w, h)
        if inBlock > 0 then
            for g = b * GROUP, math.min(b * GROUP + GROUP, ng) - 1 do
                k = g * 4
                local inGroup = inBlock == 2 and 2 or boxPlace(to, groups[k + 1], groups[k + 2], groups[k + 3], groups[k + 4], w, h)
                if inGroup > 0 then
                    n = n + 1
                    out[n], part[n] = -(g + 1), inGroup == 1
                end
            end
        end
    end
    return n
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

-- One dashed line, in screen coordinates, `period` pixels from one dash to the next. A line standing in for one still being
-- worked out (`style` "pending") is dotted, thinner and fainter, so it is not taken for country not discovered (whose
-- stretches are dashed) nor for a leg with no road (dashed too); a rough stand-in ("rough") is short thin faint dashes close
-- together, traced along its road (polyline).
local STYLES = { walk = { 0.23, 4, 1 }, pending = { 0.2, 2, 0.6 }, rough = { 0.6, 2, 0.6 } }
local PLAIN = { 0.55, 3, 0.9 }
local function dashed(map, ax, ay, bx, by, c, period, style, exact)
    local st = STYLES[style] or PLAIN
    local part, width, alpha = st[1], st[2], st[3]
    local w, h = map.width, map.height
    local d = Geom.dist(ax, ay, bx, by)
    local n = math.floor(d / period) + 1
    local first, last = 0, n - 1
    -- A rough line comes cut to the panel already (polyline), so its dashes keep their length: thinning them would make them
    -- as long as the plain ones and the two would look alike (Opus review).
    if n > 60 and style ~= "rough" then
        -- The middle of the panel is nearest to this far along.
        local _, _, _, t = Geom.project(w / 2, h / 2, ax, ay, bx, by)
        local reach = (w + h) / d / 2
        first, last = math.max(0, math.floor((t - reach) * n)), math.min(n - 1, math.ceil((t + reach) * n))
        local skip = math.ceil((last - first + 1) / 90)
        if skip > 1 then n, first, last = math.ceil(n / skip), math.floor(first / skip), math.ceil(last / skip) end
    end
    -- One step along the line per dash, and a dash `part` of a step long, never past the
    -- end; a dash wholly on screen goes straight to the game, only those across an edge
    -- are cut first. Something still worked out ("pending") is spaced so its last dot ends where it ends (what it stands
    -- for ends there: a leg, the last gap of an old stretch); one too short for two dots has one at each end (both on what
    -- it stands for, where a dot across it could be far from it), or under 16 pixels one dash its length. Where the line is what it stands for (`exact`, straight)
    -- and no dot would fall on its part on the panel (a corner, dots far apart in a crowded view: the GPT review) a square
    -- is drawn at that part's middle; a line between the ends of something bent is not, for there it may not be.
    local steps = n
    if style == "pending" and n == 1 and not exact then
        -- Under 16 pixels one dash the length of it (a dash across so short a line is near what it stands for); longer,
        -- a dot at each end. (A line that is what it stands for is one dash its length, below: it is on it.)
        if d < 16 then line(map, ax, ay, bx, by, width, c, alpha) return end
        local qx, qy = (bx - ax) * part, (by - ay) * part
        line(map, ax, ay, ax + qx, ay + qy, width, c, alpha)
        line(map, bx - qx, by - qy, bx, by, width, c, alpha)
        return
    end
    if style == "pending" then
        steps = n - 1 + part
        -- Its first dot begins where it begins and its last ends where it ends: with either end on the panel a dot is.
        local t0, t1
        if exact and not ((ax >= 0 and ax <= w and ay >= 0 and ay <= h) or (bx >= 0 and bx <= w and by >= 0 and by <= h)) then
            t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
        end
        if t0 then
            -- Dot i covers [i, i + part] steps along; one shows on the panel if it overlaps the part there by 2 pixels or
            -- more (a sliver of a dot is not seen: the Sonnet review).
            local u0, u1 = t0 * steps, t1 * steps
            local need = 2 * steps / d
            local seen = false
            for i = math.max(0, math.ceil(u0 - part)), math.min(n - 1, math.floor(u1)) do
                if math.min(i + part, u1) - math.max(i, u0) >= need then seen = true break end
            end
            if not seen then
                local tm = (t0 + t1) / 2
                local mx, my = ax + (bx - ax) * tm, ay + (by - ay) * tm
                drawRectKept(map, math.max(0, math.min(w - 2, mx - 1)), math.max(0, math.min(h - 2, my - 1)), 2, 2, alpha, c[1], c[2], c[3])
                return
            end
        end
    end
    local sx, sy = (bx - ax) / steps, (by - ay) / steps
    local ex, ey = sx * part, sy * part
    local r, g, b = c[1], c[2], c[3]
    local x1, y1 = ax + sx * first, ay + sy * first
    for i = first, math.min(last, n - 1) do
        local x2, y2 = x1 + ex, y1 + ey
        if i + part > n then x2, y2 = bx, by end
        if x1 >= 0 and x1 <= w and y1 >= 0 and y1 <= h and x2 >= 0 and x2 <= w and y2 >= 0 and y2 <= h then
            drawLineKept(map, x1, y1, x2, y2, width, alpha, r, g, b)
        else
            line(map, x1, y1, x2, y2, width, c, alpha)
        end
        x1, y1 = x1 + sx, y1 + sy
    end
end

-- Something still worked out drawn along its own points (`sp`: projected x, y pairs, `lens` the length of each segment and
-- `len` the whole), dotted as one line: dots `period` apart along it, spaced so the last ends where it ends, so the dots
-- are as many as its length on the panel asks, however many segments it has (a dot can span a bend). One too short for two
-- dots is one dash its length. Where no dot falls on the panel though the line crosses it (`seen`: its first point on
-- the panel, as found when it was added), a square is drawn there.
local function dottedPoly(map, sp, lens, len, c, period, seen)
    local st = STYLES.pending
    local part, width, alpha = st[1], st[2], st[3]
    local w, h = map.width, map.height
    local n = math.floor(len / period) + 1
    local steps = n - 1 + part
    local step = len / steps
    local dl = part * step
    local onPanel = false
    -- Segment by segment, only the part of each on the panel, and only the dots that meet that part (a long line mostly off
    -- the panel costs what is on it: the Sonnet review found a dot loop over the whole length, 50 times the old cost).
    local kStart = 0
    for k = 1, #lens do
        local L = lens[k]
        if L > 0 then
            local x1, y1, x2, y2 = sp[k * 2 - 1], sp[k * 2], sp[k * 2 + 1], sp[k * 2 + 2]
            local t0, t1 = onScreenPart(w, h, x1, y1, x2, y2)
            if t0 then
                local v0, v1 = kStart + t0 * L, kStart + t1 * L
                for i = math.max(0, math.ceil((v0 - dl) / step)), math.min(n - 1, math.floor(v1 / step)) do
                    local s0, s1 = math.max(i * step, kStart), math.min(i * step + dl, kStart + L, len)
                    if s1 > s0 then
                        local a, b = (s0 - kStart) / L, (s1 - kStart) / L
                        onPanel = true
                        line(map, x1 + (x2 - x1) * a, y1 + (y2 - y1) * a, x1 + (x2 - x1) * b, y1 + (y2 - y1) * b, width, c, alpha)
                    end
                end
            end
        end
        kStart = kStart + L
    end
    if not onPanel and seen then
        drawRectKept(map, math.max(0, math.min(w - 2, seen[1] - 1)), math.max(0, math.min(h - 2, seen[2] - 1)), 2, 2, alpha, c[1], c[2], c[3])
    end
end

-- A stretch's pieces as the road: a dark edge, then the colour. A rough stand-in (a zoom much coarser than the one drawn,
-- strays from the road by more than the line is wide) is a thin faint broken line along it instead, short dashes ROUGH
-- pixels apart (dashed, "rough"), so it is not taken for the road itself, nor for the dots of a leg still worked out.
local ROUGH = 6
local SX, SY = {}, {}
local function polyline(map, to, stretch, scale, wide, narrow, dark, c, rough)
    local w, h = map.width, map.height
    if not stretchOnPanel(to, stretch, w, h) then return end
    local pts = stretch.pts
    local n = #pts / 2
    for i = 1, n do SX[i], SY[i] = to(pts[i * 2 - 1], pts[i * 2]) end
    if rough then
        for i = 2, n do
            local ax, ay, bx, by = SX[i - 1], SY[i - 1], SX[i], SY[i]
            local t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
            local d = t0 and Geom.dist(ax, ay, bx, by) or 0
            if t0 and d > 0 then
                -- Cut to the part on the panel, the first dash on the grid of ROUGH pixels from the segment's start, so the
                -- dashes do not crawl as the map moves and their number is bounded by the panel, not the segment.
                local f0 = math.floor(t0 * d / ROUGH) * ROUGH / d
                dashed(map, ax + (bx - ax) * f0, ay + (by - ay) * f0, ax + (bx - ax) * t1, ay + (by - ay) * t1, c, ROUGH, "rough")
            end
        end
        return
    end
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

-- How many dashes polyline draws for a stretch as a rough stand-in (dashed: one a step of ROUGH pixels from the grid point
-- before the part of each piece on the panel to its end), so a frame can keep them within a budget before drawing them.
local function roughDashes(to, stretch, w, h)
    if not stretchOnPanel(to, stretch, w, h) then return 0 end
    local pts = stretch.pts
    local n, count = #pts / 2, 0
    for i = 1, n do SX[i], SY[i] = to(pts[i * 2 - 1], pts[i * 2]) end
    for i = 2, n do
        local ax, ay, bx, by = SX[i - 1], SY[i - 1], SX[i], SY[i]
        local t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
        local d = t0 and Geom.dist(ax, ay, bx, by) or 0
        if t0 and d > 0 then
            local f0 = math.floor(t0 * d / ROUGH) * ROUGH / d
            count = count + math.floor((t1 - f0) * d / ROUGH) + 1
        end
    end
    return count
end

-- What a frame waits for of a leg's stretches on the panel (`shown`, `n` of them: shownRuns, a group wholly on the panel
-- one entry), asked for (stretchesOf): a group whose discovered stretches all have the level drawn is marked so
-- (`runs.ready[level]`, which only ever fills: a level once made is kept with the list) and passed over from then on; the
-- walk ends once zoom work is held back (enough waits). So it looks at no more than the groups, and the stretches of
-- those that wait or were just asked for, not at every stretch of the leg. Whether it stopped, and whether a group is not
-- ready (the frame then waits, and draws its groups within EXPAND: drawRoute).
local function request(leg, runs, shown, part, ok, n, level, to, w, h)
    local ready = runs.ready
    if not ready then ready = {} runs.ready = ready end
    local done = ready[level]
    if not done then done = {} ready[level] = done end
    local count, waits = #runs, false
    for k = 1, n do
        local g = -shown[k] - 1
        if done[g] then ok[k] = true
        else
            -- Ready for this frame when those of its stretches on the panel are (`ok`); marked ready for good only when all
            -- of them are.
            local all, seen, partly = true, true, part[k]
            for i = g * GROUP + 1, math.min(g * GROUP + GROUP, count) do
                local run = runs[i]
                if run.known and not run.lod[level] and #run.pts >= 4 then
                    all = false
                    if not partly or boxPlace(to, run.x1, run.y1, run.x2, run.y2, w, h) > 0 then
                        seen = false
                        stretchesOf(leg, run, level)
                    end
                end
            end
            if all then done[g] = true end
            ok[k] = seen
            if not seen then waits = true end
        end
        if Prep.held > 0 then return true, waits end
    end
    return false, waits
end

-- The walk stopped (request): the zoom tasks waiting for this level are kept asked for, as the walk would have, without it.
local function keepAsked(level, to, w, h)
    local b = Prep.now.first
    while b do
        for i = b.at, b.n do
            local t = b[i]
            -- Only for stretches that can be on the panel: a pan's old view is let go as the walk would (the GPT review).
            local r = t and t.run
            if t and t.live and t.kind == "lod" and t.level == level and r and boxPlace(to, r.x1, r.y1, r.x2, r.y2, w, h) > 0 then wantedNow(t) end
        end
        b = b.next
    end
end

local DARK = { 0.03, 0.05, 0.1 }

local LATER = { 0.35, 0.5, 0.75 }

-- Stand-ins drawn as the road a round of drawing (a frame: Prep.round) may take, in points (FINER): a finer zoom's pieces
-- (more lines than this zoom draws) and the old stretches' levels standing in for a new one (wasIn), each piece two lines
-- (edge and colour) a point after its first; and rough stand-ins in dashes (ROUGH_DASHES; a ready frame draws a piece in a
-- line or two where a rough one draws a dash every ROUGH pixels across the panel). Past either, a piece is dotted from its
-- first point to its last, and the old stretches left of a group (wasIn) one dotted mark. Shared out among the maps: each
-- takes what is left of the round's, split among it and the maps still to draw this frame: for a map that needed it last
-- frame those that needed it too (`before`, of which `seen` have drawn), so a map drawn ready (needing none) takes no
-- share; for one that did not, every map that drew last frame (`Prep.mapsBefore`, of which `Prep.mapsSeen` have drawn;
-- one that did not draw counts itself on top), so maps that begin to need it in the same frame share it, whichever draws
-- first. What one leaves goes to those after it, and the round's total stays within the budget however many maps draw.
-- Nothing is kept back from a map drawn alone: a map that comes in drawn after one that needed it the frame before has
-- what that one left for that one frame (its stand-ins dotted, past the budget), and its share from the next.
local FINER = { total = 1000, spent = 0, need = 0, before = 0, seen = 0, key = "mapFiner" }
local ROUGH_DASHES = { total = 600, spent = 0, need = 0, before = 0, seen = 0, key = "mapRough" }
-- ROUGH_DASHES is for a panel of 800 x 600: a larger one draws as many more as its width and height are larger (`wide`),
-- a dash counting for 1 / wide of one, so a coarse piece across a large panel can still be drawn rough.
local ROUGH_PANEL = 1400

-- Stretches not ready (or old stretches standing in, wasIn) a map drawn while it waits for some draws one by one; past it
-- a group of them, wholly or partly on the panel, is one dotted mark. A group found ready is drawn as it is when ready,
-- whatever is left of EXPAND (what was ready stays the road while the panel moves). So a waiting frame draws what the same
-- view draws ready of what is ready, no more than EXPAND stretches of the rest, a mark a group and its budgets above (a
-- stand-in's pieces past a budget one mark): the rest of a long leg is marks, not drawing, though finding which of a zoom
-- level's pieces are on the panel (visible) still walks those that are.
local EXPAND = 32

-- A leg of at most this many points, while it is worked out, is dotted along its own segments; a longer one end to end
-- (and its box), its box being the first thing worked out.
local LEG_ALONG = 64
-- Runs of tiny pieces past a budget are joined within this many pixels (restMarked).
local RUN_PX = 8
-- Up to ALONG_FEW points a segment each; more, one dotted line along them, ALONG_POINTS points of them a frame.
local ALONG_FEW, ALONG_POINTS = 8, 512
-- Points of long waiting legs looked at a round (a frame, across the maps), to find whether one passes through the panel
-- and is straight.
local SAMPLES = 256

-- Work a waiting frame may spend on the old stretches standing in for stretches worked out again (wasIn), in units: a box
-- looked at, a line added, a point of a piece drawn, and STANDIN_EACH more for each old stretch drawn (standIn). Checked
-- before each block, group and old stretch, so it is passed by one old stretch's drawing (its points within FINER) and,
-- once spent, a look at each block left (a block on the panel is then one mark, its groups not looked at).
local STANDIN, STANDIN_EACH = 400, 8

-- A map's share of a budget this round (drawn now; `drew` whether it drew last round), and the map noted as needing it
-- (`needs`, when it comes to it).
local function shareOf(b, map, drew)
    local split, left = nil, b.total - b.spent
    if map[b.key] == Prep.round - 1 then
        split = math.max(1, b.before - b.seen)
        b.seen = b.seen + 1
    elseif drew then split = math.max(1, Prep.mapsBefore - Prep.mapsSeen)
    else split = math.max(0, Prep.mapsBefore - Prep.mapsSeen) + 1 end
    return math.max(0, math.floor(left / split))
end
local function needs(b, map)
    if map[b.key] ~= Prep.round then map[b.key], b.need = Prep.round, b.need + 1 end
end

-- Only the first piece still ahead can straddle the survivor. Cut a scratch copy of that one piece, never
-- the leg, its visibility runs, or a zoom cache shared with another panel. The rest are still drawn as prepared.
local function ahead(pieces, count, cut, v)
    for i = 1, count do
        local pc = pieces[i]
        local pts, first, ix = pc.pts, pc.first, pc.indices
        local last = first + #pts / 2 - 1
        if (ix and ix[last] or last) > cut then
            if (ix and ix[first] or first) < cut then
                local q, ax, ay, bx, by = { v.px, v.py }, v.px, v.py, v.px, v.py
                for j = first + 1, last do
                    if (ix and ix[j] or j) > cut then
                        local k = (j - first) * 2
                        local x, y = pts[k + 1], pts[k + 2]
                        q[#q + 1], q[#q + 2] = x, y
                        ax, ay, bx, by = math.min(x, ax), math.min(y, ay), math.max(x, bx), math.max(y, by)
                    end
                end
                pieces[i] = { pts = q, joined = false, x1 = ax, y1 = ay, x2 = bx, y2 = by }
            end
            return i
        end
    end
    return count + 1
end

-- Only count and mark visible spans. Carry the spacing over piece boundaries: one dot per short
-- segment looks like a solid line, and a single segment may run thousands of pixels off screen.
local function footsteps(map, to, op, walk)
    local p, c = op.stretch.pts, op.c
    local ax, ay = to(p[1], p[2])
    local length, nextDot, period, size = walk.length, walk.nextDot, walk.period, walk.size
    -- Start the active leg at the survivor even when later legs are on the same panel.
    if walk.color ~= c then walk.color, nextDot = c, length end
    for i = 3, #p, 2 do
        local bx, by = to(p[i], p[i + 1])
        local u, v = onScreenPart(map.width, map.height, ax, ay, bx, by)
        if u then
            local d = Geom.dist(ax, ay, bx, by)
            local last = length + d * (v - u)
            if period then
                while nextDot < last do
                    local t = u + (nextDot - length) / d
                    local x = math.max(1, math.min(map.width - size - 1, ax + (bx - ax) * t - size / 2))
                    local y = math.max(1, math.min(map.height - size - 1, ay + (by - ay) * t - size / 2))
                    drawRectKept(map, x - 1, y - 1, size + 2, size + 2, 1, DARK[1], DARK[2], DARK[3])
                    drawRectKept(map, x, y, size, size, 1, c[1], c[2], c[3])
                    nextDot = nextDot + period
                end
            end
            length = last
        end
        ax, ay = bx, by
    end
    walk.length, walk.nextDot = length, nextDot
end

local function drawRouteNow(map, to, scale, mini, view)
    local x, y = Game.position(viewer(map))
    local all, now = Options.get("unexplored") == true, Clock.wallMs()
    if Prep.frame ~= Work.frame or map.mapRound == Prep.round then
        Prep.round, Prep.frame, Prep.mapsBefore, Prep.maps, Prep.mapsSeen = Prep.round + 1, Work.frame, Prep.maps, 0, 0
        for _, b in ipairs({ FINER, ROUGH_DASHES }) do b.before, b.need, b.seen, b.spent = b.need, 0, 0, 0 end
        Prep.alongLeft, Prep.sampleLeft = ALONG_POINTS, SAMPLES
    end
    local drew = map.mapRound == Prep.round - 1
    local wide = math.max(1, (map.width + map.height) / ROUGH_PANEL)
    local finerLeft, roughLeft, expandLeft = shareOf(FINER, map, drew), shareOf(ROUGH_DASHES, map, drew) * wide, EXPAND
    local standLeft = STANDIN
    map.mapRound, Prep.maps = Prep.round, Prep.maps + 1
    if drew then Prep.mapsSeen = Prep.mapsSeen + 1 end
    local legs = Route.legs
    -- Set when something drawn is not yet what it will be (a leg's line still being worked out).
    local pending = false
    -- The boxes of the legs first (a short leg's at once, a long one's over frames).
    for _, leg in ipairs(legs) do if not leg.direct then boxOf(leg) end end
    serve()
    -- Where each leg is: "off" the panel (the box around its points, as projected), "on" it, or "box" while its box is
    -- worked out. A leg off the panel is left out before anything is worked out for it, its stretches included; its gaps
    -- are dashed lines, cut on their own.
    local w, h = map.width, map.height
    local places = {}
    local function placeOf(i, leg)
        local p = places[i]
        if p then return p end
        local b = boxOf(leg)
        if not b then p = "box"
        else
            local ax, ay = to(b[1], b[2])
            local bx, by = to(b[3], b[2])
            local cx, cy = to(b[1], b[4])
            local dx, dy = to(b[3], b[4])
            local off = math.max(ax, bx, cx, dx) < -10 or math.min(ax, bx, cx, dx) > w + 10 or math.max(ay, by, cy, dy) < -10 or math.min(ay, by, cy, dy) > h + 10
            p = off and "off" or "on"
        end
        places[i] = p
        return p
    end
    -- One leg at a time gets its undiscovered stretches worked out afresh (one never worked out first, else the one due a
    -- refresh longest), whether or not the route is drawn afresh; between refreshes the list is not even looked at. While a
    -- leg's are being worked out (its task waits) no other is begun, and that one is kept asked for, so it is never given up
    -- half done for a leg that came due after it. A leg whose work failed lately is passed over until it may be asked again.
    -- The time the next leg is due holds while the legs, the setting, what is discovered (the map's Forget: Prep.epoch) and
    -- the view (which legs are on the panel) stay the same.
    local still = view and table.concat({ view, math.floor(x), math.floor(y), map.width, map.height, scale }, "|")
    local dueFor = tostring(still) .. ":" .. tostring(Route.version) .. ":" .. tostring(Route.legSerial) .. ":" .. tostring(all) .. ":" .. Prep.epoch
    if map.mapDueFor ~= dueFor then map.mapNextDue, map.mapDueFor = nil, dueFor end
    if not (map.mapNextDue and now < map.mapNextDue) then
        local fresh, due, dueAt, nextDue, unsure, busy = nil, nil, math.huge, math.huge, false, false
        for i, leg in ipairs(legs) do
            if not leg.direct then
                local p = placeOf(i, leg)
                if p == "box" then unsure = true
                elseif p == "on" then
                    local t = leg.mapRunsTask
                    if t and t.live and t.pts == leg.pts and t.epoch == Prep.epoch then
                        wantedNow(t)
                        busy = true
                    elseif failedLately(t, leg.pts, now) then
                        if t.failedAt + RETRY_MS < nextDue then nextDue = t.failedAt + RETRY_MS end
                    elseif not (leg.runs and leg.runsAll == all and leg.runsPts == leg.pts) then
                        fresh, nextDue = fresh or i, 0
                    elseif not leg.runsDone then
                        local at = leg.runsAt + 4000 + i * 350
                        if at <= now and at < dueAt then due, dueAt = i, at end
                        if at < nextDue then nextDue = at end
                    end
                end
            end
        end
        local pick = fresh or (not busy and due)
        if pick then readyRuns(legs[pick], all, true) map.mapNextDue = nil
        -- A leg being worked out is kept asked for every frame; one whose box is not known yet may be on the panel: both
        -- looked at again next frame.
        elseif busy or unsure then map.mapNextDue = nil
        else map.mapNextDue = nextDue end
    end
    -- The same view, route, position, setting, knowledge of the stretches and second as a
    -- frame before: its calls again. Once a second they are worked out afresh anyway.
    local key = still and table.concat({ still, Route.version, Route.legSerial or 0, #legs, math.floor(now / 1000),
        MapLayer.runsRev, all and 1 or 0 }, "|")
    local trip = Trip.current()
    if key then
        -- Include sub-tile movement, mode and cue, even when the panel didn't pan.
        key = key .. "|" .. Theme.version .. "|" .. Guidance.version
        if trip then key = table.concat({ key, trip.index, trip.fraction, trip.x, trip.y, trip.driving and 1 or 0, Trip.approach(trip) or -1 }, "|") end
    end
    if key and map.mapRouteKey == key then
        serve()
        replay(map, map.mapRouteCalls, map.mapRouteN)
        MapLayer.preparing = false
        return
    end
    -- The stretches of every leg on the panel (found once a frame for each list of stretches, `shown` by leg: the list,
    -- its stretches on the panel, a group wholly on it as one entry, and how many), then the zoom levels of those
    -- discovered asked for until enough wait (request); a leg with a group not ready, or not looked at because enough
    -- waited before it, waits (`summary`: its groups drawn within EXPAND); otherwise they are drawn stretch by stretch.
    local level = levelOf(scale)
    local tol = (mini and 5 or 7) / 2 / scale
    local pieces, shown, summary, stopped = {}, {}, {}, false
    for i, leg in ipairs(legs) do if not leg.direct and placeOf(i, leg) == "on" then readyRuns(leg, all) end end
    serve()
    Prep.held = 0
    for i, leg in ipairs(legs) do
        local runs = not leg.direct and placeOf(i, leg) == "on" and readyRuns(leg, all) or nil
        if runs then
            local sh = { of = runs, list = {}, part = {}, ok = {} }
            sh.n = shownRuns(runs, to, w, h, sh.list, sh.part)
            shown[i] = sh
            if stopped then summary[i] = true
            else stopped, summary[i] = request(leg, runs, sh.list, sh.part, sh.ok, sh.n, level, to, w, h) end
            if stopped then summary[i] = true end
        end
    end
    if stopped then keepAsked(level, to, w, h) end
    -- Said when this map begins holding zoom work back (enough waits) and when it stops, not every frame between.
    if (Prep.held > 0) ~= (map.mapHeld == true) then
        map.mapHeld = Prep.held > 0
        log:detail("map", { what = Prep.held > 0 and "route drawing: zoom work left for later frames, enough waits" or "route drawing: no zoom work held back",
            waiting = Prep.lods, held = Prep.held, level = level })
    end
    serve()
    -- Kept only once the view (not the route) has stayed the same for a frame: while it
    -- moves (following the player) every frame is new, and keeping its calls would be wasted.
    if still and map.mapLastView == still then REC, RECN = {}, 0 else REC, RECN = nil, 0 end
    map.mapLastView = still
    -- First what to draw, in order (later legs under the next one); then how far apart the
    -- dashes go for how much dashed line is on screen in this view; then the drawing. A line under 2 pixels is left out,
    -- but a dotted one (something still worked out) is a dot of 2 pixels at its middle, so it is not lost zoomed out.
    -- Whether anything was added.
    local ops, total = {}, 0
    local function dash(x1, y1, x2, y2, c, stand, exact)
        local ax, ay = to(x1, y1)
        local bx, by = to(x2, y2)
        local d = Geom.dist(ax, ay, bx, by)
        if d < 2 then
            if stand ~= "pending" then return false end
            -- A square of 2 pixels, drawn as it is (a dotted line of 2 pixels would be a dot of 0.4).
            local mx, my = (ax + bx) / 2, (ay + by) / 2
            if mx < 0 or my < 0 or mx > w or my > h then return false end
            ops[#ops + 1] = { square = true, mx - 1, my - 1, c }
            return true, true
        end
        local t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
        if not t0 then return false end
        total = total + d * (t1 - t0)
        ops[#ops + 1] = { ax, ay, bx, by, c, stand, exact }
        return true, false, d
    end
    local edged = {}
    -- Something still worked out, dotted from one place to another (every stand-in past a budget and every mark goes
    -- through here); where that line is off the panel though what it stands for can be on it (its box: a leg or stretch
    -- that bends away and back), or much shorter than its box (a loop, a hairpin), the box's sides are dotted too. Never
    -- the panel's own edges: they marked legs nowhere near the panel (a long leg is looked for by its points instead).
    -- `exact`: the line is what it stands for (a straight leg, stretch or piece of two points), so a dot must fall on its
    -- part on the panel; otherwise it is a line between where something begins and ends, and only its ends are on it.
    local function waiting(ax, ay, bx, by, c, x1, y1, x2, y2, exact)
        -- A line under 2 pixels is a square; where what it stands for is much larger on the panel than the line (a loop,
        -- a hairpin, a U whose ends are near), its box's sides are dotted too (the Sonnet reviews).
        local drawn, square, d = dash(ax, ay, bx, by, c, "pending", exact)
        -- A line that is what it stands for marks it where it is on the panel (dashed sees a dot falls there), and is not
        -- on the panel where the line is not: never its box's sides nor the panel's edges, which would be off it (the
        -- Sonnet review: a straight leg mostly off the panel had its box dotted, 413 pixels from it).
        if exact then return end
        if drawn then
            if not x1 then return end
            -- Against the line's whole length (judged by what shows, a bent leg's box was dotted far from it: the GPT
            -- review), continuous in it (no jump between a square and a line of 2 pixels). A leg of few points is drawn
            -- along itself instead (drawRouteNow), so its box is not needed.
            local limit = math.max(4, 4 * (square and 0 or d) - 4)
            -- The box's diagonal in tiles times the scale is at most 1.2 times its size on the panel (exact top-down,
            -- 0.79 to 1.12 in the isometric view): only a box that could be larger than the limit is projected.
            if Geom.dist(x1, y1, x2, y2) * scale * 1.2 <= limit or boxAcross(to, x1, y1, x2, y2) <= limit then return end
        end
        if x1 then
            dash(x1, y1, x2, y1, c, "pending")
            dash(x2, y1, x2, y2, c, "pending")
            dash(x2, y2, x1, y2, c, "pending")
            dash(x1, y2, x1, y1, c, "pending")
        end
    end
    -- A leg or stretch of few points (at most LEG_ALONG) still worked out: dotted along its own points as one line
    -- (dottedPoly), so its marks are where it is, as many as its length on the panel asks (the reviews: a line between a
    -- bent leg's ends clipped corners it never reaches; a mark a segment made squares by the thousand).
    local function along(pts, c)
        -- Straight on the panel (every point within 0.8 pixels of the line from its first to its last, in tiles times the
        -- scale: the GPT review found half a tile was pixels zoomed in): that line is it (waiting, exact), at the cost of one.
        local np = #pts
        local ax, ay, bx, by = pts[1], pts[2], pts[np - 1], pts[np]
        local straight, tol2 = true, 0.8 / scale
        for k = 3, np - 2, 2 do
            if Geom.project(pts[k], pts[k + 1], ax, ay, bx, by) > tol2 then straight = false break end
        end
        if straight then return waiting(ax, ay, bx, by, c, nil, nil, nil, nil, true) end
        -- A few points: each segment a line of its own (a mark or two each, no tables).
        if np <= ALONG_FEW * 2 then
            for k = 1, np - 3, 2 do waiting(pts[k], pts[k + 1], pts[k + 2], pts[k + 3], c, nil, nil, nil, nil, true) end
            return
        end
        -- More: one dotted line along them, while the round's ALONG_POINTS last (across the maps); past them, the line between
        -- its ends, so a frame of many short bent legs does not walk them all (the Sonnet and GPT reviews).
        if (Prep.alongLeft or ALONG_POINTS) < np / 2 then
            -- Past the budget: the line between its ends only (no box: its sides were dotted far from it, the GPT review).
            return waiting(ax, ay, bx, by, c, nil, nil, nil, nil, false)
        end
        Prep.alongLeft = (Prep.alongLeft or ALONG_POINTS) - np / 2
        local sp, lens, len, seen, vis = {}, {}, 0, nil, 0
        local px, py, pin
        for k = 1, #pts - 1, 2 do
            local x, y = to(pts[k], pts[k + 1])
            sp[#sp + 1], sp[#sp + 2] = x, y
            local inside = x >= 0 and x <= w and y >= 0 and y <= h
            if px then
                local d = Geom.dist(px, py, x, y)
                lens[#lens + 1] = d
                len = len + d
                -- On the panel, roughly, for the dots' spacing: a segment with an end on it.
                if inside or pin then vis = vis + d end
            end
            if inside and not seen then seen = { x, y } end
            px, py, pin = x, y, inside
        end
        if not seen then
            -- No point on the panel: a segment may still cross it (cut against it only then).
            for k = 1, #sp - 3, 2 do
                local t0, t1 = onScreenPart(w, h, sp[k], sp[k + 1], sp[k + 2], sp[k + 3])
                if t0 then
                    local tm = (t0 + t1) / 2
                    seen = { sp[k] + (sp[k + 2] - sp[k]) * tm, sp[k + 1] + (sp[k + 3] - sp[k + 1]) * tm }
                    vis = vis + lens[(k + 1) / 2] * (t1 - t0)
                    break
                end
            end
        end
        if not seen or len <= 0 then return end
        total = total + vis
        ops[#ops + 1] = { poly = sp, lens = lens, len = len, seen = seen, c = c }
    end
    -- A zoom level's pieces on the panel, `near` the level drawn (nearest): as the road; rough, while this map's share of
    -- the round's ROUGH_DASHES lasts; for a finer level or an old stretch's (`borrowed`), as the road while its share of
    -- FINER lasts; the pieces past a budget one dotted mark.
    -- The pieces on the panel from the m-th to the np-th, past a budget, dotted: each piece DENSE pixels across or more its
    -- own mark (so every one that shows leaves a mark in its box), and each run of smaller ones one mark from where the first
    -- begins to where the last ends, so a long stretch's many tiny pieces zoomed out are not a mark each (the Sonnet review).
    -- A run is pieces that follow on (each begins where the one before ended: not across a part of the route off the
    -- panel) within RUN_PX pixels across, so its line strays from the route by less than that (the Sonnet re-review: a U's
    -- two arms were joined by one line; GPT's: a run of 16 cut a small U's open side); a mark a RUN_PX of route, not a point.
    local function restMarked(m, np, c)
        local from, x1, y1, x2, y2
        local function flush(final)
            local a, z = pieces[from].pts, pieces[final].pts
            waiting(a[1], a[2], z[#z - 1], z[#z], c, x1, y1, x2, y2)
            from = nil
        end
        for k = m, np do
            local pc = pieces[k]
            local pp = pc.pts
            if boxAcross(to, pc.x1, pc.y1, pc.x2, pc.y2) >= DENSE then
                if from then flush(k - 1) end
                waiting(pp[1], pp[2], pp[#pp - 1], pp[#pp], c, pc.x1, pc.y1, pc.x2, pc.y2, #pp == 4)
            else
                if from then
                    local q = pieces[k - 1].pts
                    local nx1, ny1 = math.min(x1, pc.x1), math.min(y1, pc.y1)
                    local nx2, ny2 = math.max(x2, pc.x2), math.max(y2, pc.y2)
                    if q[#q - 1] ~= pp[1] or q[#q] ~= pp[2] or boxAcross(to, nx1, ny1, nx2, ny2) > RUN_PX then flush(k - 1)
                    else x1, y1, x2, y2 = nx1, ny1, nx2, ny2 end
                end
                if not from then from, x1, y1, x2, y2 = k, pc.x1, pc.y1, pc.x2, pc.y2 end
            end
        end
        if from then flush(np) end
    end
    local function piecesOf(list, near, c, borrowed, cut)
        local np = visible(list, to, w, h, pieces, 1)
        local first = cut and ahead(pieces, np, cut, trip) or 1
        if first > np then return end
        if near == "rough" then
            if np > 0 then needs(ROUGH_DASHES, map) end
            for m = first, np do
                local pc = pieces[m]
                local more = roughDashes(to, pc, w, h)
                if more <= roughLeft then
                    roughLeft, ROUGH_DASHES.spent = roughLeft - more, ROUGH_DASHES.spent + more / wide
                    ops[#ops + 1] = { stretch = pc, c = c, rough = true }
                else
                    roughLeft = 0
                    restMarked(m, np, c)
                    break
                end
            end
        elseif near == "finer" or borrowed then
            if np > 0 then needs(FINER, map) end
            for m = first, np do
                local pc = pieces[m]
                local more = #pc.pts / 2
                if more <= finerLeft then
                    finerLeft, FINER.spent = finerLeft - more, FINER.spent + more
                    ops[#ops + 1] = { stretch = pc, c = c }
                else
                    finerLeft = 0
                    restMarked(m, np, c)
                    break
                end
            end
        else
            for m = first, np do ops[#ops + 1] = { stretch = pieces[m], c = c } end
        end
    end
    -- A stretch with no zoom level of its own yet, drawn from the old stretches wholly inside it (wasIn) that can be on the
    -- panel, block by block and group by group (boxIn): each from its own zoom levels as any stretch is (piecesOf, within
    -- FINER), or dotted end to end when it has none (it was not discovered, or none was made), while this map's STANDIN
    -- lasts (a unit for each box looked at, each line added, each point of a piece drawn, STANDIN_EACH an old stretch);
    -- once it or FINER is spent, or where they are closer than DENSE pixels each, a block wholly on the panel is one dotted
    -- mark from where its first begins to where its last ends, and each group of one partly on it the same (its box's sides
    -- where that line is off the panel). The places of the stretch before the first and after the last are dotted too.
    local function standIn(run, c)
        local was, rp = run.was, run.pts
        local at, e = was.at, was.n * 4
        if at[1] ~= rp[1] or at[2] ~= rp[2] then waiting(rp[1], rp[2], at[1], at[2], c, run.x1, run.y1, run.x2, run.y2) end
        if at[e - 1] ~= rp[#rp - 1] or at[e] ~= rp[#rp] then waiting(at[e - 1], at[e], rp[#rp - 1], rp[#rp], c, run.x1, run.y1, run.x2, run.y2) end
        local lods, box, groups, blocks, count = was.lod, was.box, was.groups, was.blocks, was.n
        local ng = #groups / 4
        local function mark(first, final, b1, b2, b3, b4)
            local q, z = (first - 1) * 4, final * 4
            waiting(at[q + 1], at[q + 2], at[z - 1], at[z], c, b1, b2, b3, b4)
        end
        for b = 0, #blocks / 4 - 1 do
            local k = b * 4
            local inBlock = boxPlace(to, blocks[k + 1], blocks[k + 2], blocks[k + 3], blocks[k + 4], w, h)
            standLeft = standLeft - 1
            if inBlock > 0 then
                local first, final = b * GROUP * GROUP + 1, math.min((b + 1) * GROUP * GROUP, count)
                if standLeft <= 0 or (inBlock == 2 and (finerLeft <= 0
                    or boxAcross(to, blocks[k + 1], blocks[k + 2], blocks[k + 3], blocks[k + 4]) < DENSE * (final - first + 1))) then
                    mark(first, final, blocks[k + 1], blocks[k + 2], blocks[k + 3], blocks[k + 4])
                else
                    for g = b * GROUP, math.min(b * GROUP + GROUP, ng) - 1 do
                        -- Spent within the block: the rest of it one mark, its groups not looked at.
                        if standLeft <= 0 then
                            local bk = b * 4
                            mark(g * GROUP + 1, final, blocks[bk + 1], blocks[bk + 2], blocks[bk + 3], blocks[bk + 4])
                            break
                        end
                        k = g * 4
                        local inGroup = inBlock == 2 and 2 or boxPlace(to, groups[k + 1], groups[k + 2], groups[k + 3], groups[k + 4], w, h)
                        if inBlock ~= 2 then standLeft = standLeft - 1 end
                        if inGroup > 0 then
                            local first, final = g * GROUP + 1, math.min(g * GROUP + GROUP, count)
                            if standLeft <= 0 or finerLeft <= 0
                                or boxAcross(to, groups[k + 1], groups[k + 2], groups[k + 3], groups[k + 4]) < DENSE * (final - first + 1) then
                                mark(first, final, groups[k + 1], groups[k + 2], groups[k + 3], groups[k + 4])
                            else
                                for i = first, final do
                                    -- Spent within the group: the rest of it one mark, so STANDIN is passed by one old
                                    -- stretch's drawing at most.
                                    if standLeft <= 0 then
                                        mark(i, final, groups[k + 1], groups[k + 2], groups[k + 3], groups[k + 4])
                                        break
                                    end
                                    local q = (i - 1) * 4
                                    local on = inGroup == 2
                                    if not on then
                                        on = boxPlace(to, box[q + 1], box[q + 2], box[q + 3], box[q + 4], w, h) > 0
                                        standLeft = standLeft - 1
                                    end
                                    if on then
                                        local before, list, near = #ops, nil, nil
                                        if lods[i] then list, near = nearest(lods[i], level, tol) end
                                        if list then piecesOf(list, near, c, true, nil)
                                        else waiting(at[q + 1], at[q + 2], at[q + 3], at[q + 4], c, box[q + 1], box[q + 2], box[q + 3], box[q + 4]) end
                                        standLeft = standLeft - STANDIN_EACH
                                        for o = before + 1, #ops do
                                            local op = ops[o]
                                            standLeft = standLeft - (op.stretch and #op.stretch.pts / 2 or 1)
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    -- A discovered or undiscovered stretch, as it is drawn (a discovered place alone between undiscovered ones has no piece
    -- of road to draw: runsJob).
    local function drawRun(run, c, at)
        local rp = run.pts
        local cut = at and at - (run.first or 1) + 1
        if #rp < 4 or (cut and cut >= #rp / 2) then return end
        if cut and cut <= 1 then cut = nil end
        if run.known then
            local list, near = nearest(run.lod, level, tol)
            if not (list and near == nil) then pending = true end
            if list then
                -- A level of its own: what stood in for it before it had one is let go.
                if run.was then run.was = nil end
                piecesOf(list, near, c, false, cut)
            elseif cut then waiting(trip.px, trip.py, rp[#rp - 1], rp[#rp], c, nil, nil, nil, nil, nil)
            elseif run.was then standIn(run, c)
            elseif #rp <= LEG_ALONG * 2 then
                -- A stretch of few points dotted along itself, as a leg of few points is.
                along(rp, c)
            else waiting(rp[1], rp[2], rp[#rp - 1], rp[#rp], c, run.x1, run.y1, run.x2, run.y2, false) end
        elseif cut then
            -- Never disclose a projection onto a road in the fog.
            dash(trip.x, trip.y, rp[#rp - 1], rp[#rp], c)
        else dash(rp[1], rp[2], rp[#rp - 1], rp[#rp], c) end
    end
    for i = #legs, 1, -1 do
        local leg = legs[i]
        local current = i == 1 and trip
        local c = i == 1 and Guidance.color(current) or LATER
        local pts = leg.pts
        local n = #pts
        if leg.direct then
            local walk = trip and not trip.driving and not leg.waiting and (leg.why == "close" or leg.why == "shorter on foot")
            dash(current and current.x or pts[1], current and current.y or pts[2], pts[3], pts[4], c, walk and "walk" or nil)
        else
            local p = placeOf(i, leg)
            local runs = p == "on" and readyRuns(leg, all) or nil
            local sh = shown[i]
            if runs and not (sh and sh.of == runs) then
                -- Worked out again since it was asked for (the job's last slice): found afresh, and waiting.
                sh = { of = runs, list = {}, part = {}, ok = {} }
                sh.n = shownRuns(runs, to, w, h, sh.list, sh.part)
                summary[i] = true
            end
            if runs then
                local at
                if current then
                    local idx, origins = current.index, runs.origins
                    local a = origins and origins[idx] or idx
                    local b = origins and origins[idx + 1] or idx + 1
                    at = a + (b - a) * current.fraction
                end
                local list, part, ok, count = sh.list, sh.part, sh.ok, #runs
                -- A group's stretches on the panel, as drawn ready (those of one partly on it each looked at).
                local function group(k)
                    local g = -list[k] - 1
                    for r = g * GROUP + 1, math.min(g * GROUP + GROUP, count) do
                        local run = runs[r]
                        if not part[k] or boxPlace(to, run.x1, run.y1, run.x2, run.y2, w, h) > 0 then drawRun(run, c, at) end
                    end
                end
                if not summary[i] then
                    for k = 1, sh.n do group(k) end
                else
                    -- Waiting: groups found ready as when ready; the others one by one while EXPAND lasts (a group counted
                    -- whole) and they are DENSE pixels apart or more; in each group left, its stretches that are ready are
                    -- drawn as when ready (what was ready stays the road while the panel moves) and each run of those that
                    -- are not is one dotted mark from where its first begins to where its last ends (the group's box's
                    -- sides where that line is off the panel). Telling them apart is what the ready frame does for each of
                    -- them anyway.
                    pending = true
                    local done = runs.ready and runs.ready[level] or {}
                    local groups = runs.groups
                    for k = 1, sh.n do
                        local g = -list[k] - 1
                        local first, final = g * GROUP + 1, math.min(g * GROUP + GROUP, count)
                        local q = g * 4
                        if at and (runs[final].first or 1) + #runs[final].pts / 2 - 1 <= at then
                            -- The whole group is behind us; don't even show a stand-in for it.
                        elseif ok[k] or done[g] or (at and (runs[first].first or 1) < at) then group(k)
                        elseif final - first + 1 <= expandLeft
                            and boxAcross(to, groups[q + 1], groups[q + 2], groups[q + 3], groups[q + 4]) >= DENSE * (final - first + 1) then
                            expandLeft = expandLeft - (final - first + 1)
                            group(k)
                        else
                            -- Each run of stretches not ready is marked with the box around those stretches, not the
                            -- group's (a short run inside a larger group is no larger than it is).
                            -- (Written out, not a closure a group: this runs for each group a waiting frame shows.)
                            local from, bx1, by1, bx2, by2
                            for r = first, final do
                                local run = runs[r]
                                local rp = run.pts
                                -- Of a group partly on the panel, only its stretches that can be on it (a mark for one off
                                -- it would fall back to the panel's edges: the GPT review).
                                local off = part[k] and boxPlace(to, run.x1, run.y1, run.x2, run.y2, w, h) == 0
                                -- Ready as drawRun draws it: undiscovered (dashed), too short, or this zoom's own level.
                                local list, near = nil, nil
                                if not off and run.known and #rp >= 4 then list, near = nearest(run.lod, level, tol) end
                                -- Drawn as drawRun draws it when it has any level (its own, or a nearer one standing in within
                                -- the budgets: the GPT review found a cached finer level turned into marks); marked only when
                                -- it has none.
                                local ready = not off and (not run.known or #rp < 4 or list ~= nil or run.was ~= nil)
                                if from and (off or ready) then
                                    local a, e = runs[from].pts, runs[r - 1].pts
                                    -- One stretch of two points: the line is it (the GPT review: a corner line in a dense group).
                                    if from == r - 1 and #a == 4 then waiting(a[1], a[2], a[3], a[4], c, nil, nil, nil, nil, true)
                                    else waiting(a[1], a[2], e[#e - 1], e[#e], c, bx1, by1, bx2, by2) end
                                    from = nil
                                end
                                if off then
                                    -- nothing of it here
                                elseif ready then
                                    if not run.known then
                                        if #rp >= 4 then dash(rp[1], rp[2], rp[#rp - 1], rp[#rp], c) end
                                    elseif list then
                                        if near ~= nil then pending = true elseif run.was then run.was = nil end
                                        piecesOf(list, near, c, false, nil)
                                    elseif run.was then
                                        standIn(run, c)
                                    end
                                elseif not from then from, bx1, by1, bx2, by2 = r, run.x1, run.y1, run.x2, run.y2
                                else
                                    if run.x1 < bx1 then bx1 = run.x1 end
                                    if run.y1 < by1 then by1 = run.y1 end
                                    if run.x2 > bx2 then bx2 = run.x2 end
                                    if run.y2 > by2 then by2 = run.y2 end
                                end
                            end
                            if from then
                                local a, e = runs[from].pts, runs[final].pts
                                if from == final and #a == 4 then waiting(a[1], a[2], a[3], a[4], c, nil, nil, nil, nil, true)
                                else waiting(a[1], a[2], e[#e - 1], e[#e], c, bx1, by1, bx2, by2) end
                            end
                        end
                    end
                end
            elseif current and p ~= "off" then
                pending = true
                waiting(current.x, current.y, pts[n - 1], pts[n], c, nil, nil, nil, nil, nil)
            elseif p ~= "off" then
                -- Its box or its stretches are being worked out: the leg as a straight dotted line, end to end (its box's
                -- sides where that line is off the panel and the box is not).
                pending = true
                -- What is discovered along it is not known yet, so nothing of its shape is drawn (a ready frame shows a
                -- stretch through undiscovered country as a straight line between its ends: the Sonnet review found
                -- waiting marks tracing a road through it). The line between its ends, as before; it is the leg (exact)
                -- when the leg is straight: two points, or up to 64 of its points looked at (the round's SAMPLES) all
                -- within 0.8 pixels of it. Where that line misses the panel or is a point (a loop) but a point looked at is
                -- on it, the panel's edges are dotted, once a frame in its colour: the leg passes through this view, not where.
                local exact, through, spread = n == 4, false, 0
                if n > 4 and (Prep.sampleLeft or SAMPLES) > 0 then
                    local stride = math.max(1, math.ceil(n / 2 / 64))
                    local ax, ay, bx, by, tol = pts[1], pts[2], pts[n - 1], pts[n], 0.8 / scale
                    local straight = true
                    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
                    for k = 1, n - 1, stride * 2 do
                        Prep.sampleLeft = (Prep.sampleLeft or SAMPLES) - 1
                        if straight and Geom.project(pts[k], pts[k + 1], ax, ay, bx, by) > tol then straight = false end
                        local sx, sy = to(pts[k], pts[k + 1])
                        if sx >= 0 and sx <= w and sy >= 0 and sy <= h then through = true end
                        if sx < x1 then x1 = sx end
                        if sx > x2 then x2 = sx end
                        if sy < y1 then y1 = sy end
                        if sy > y2 then y2 = sy end
                        if Prep.sampleLeft <= 0 then break end
                    end
                    exact = straight and Prep.sampleLeft > 0
                    if x2 >= x1 then spread = Geom.dist(x1, y1, x2, y2) end
                end
                waiting(pts[1], pts[2], pts[n - 1], pts[n], c, nil, nil, nil, nil, exact)
                if through and not exact and not edged[c] then
                    local px, py = to(pts[1], pts[2])
                    local qx, qy = to(pts[n - 1], pts[n])
                    -- That line off the panel, or far shorter than the points looked at spread (a loop, its ends together
                    -- or near): it does not stand for the leg here.
                    if not onScreenPart(w, h, px, py, qx, qy) or Geom.dist(px, py, qx, qy) * 4 < spread then
                        edged[c] = true
                        for _, side in ipairs({ { 2, 2, w - 2, 2 }, { w - 2, 2, w - 2, h - 2 }, { w - 2, h - 2, 2, h - 2 }, { 2, h - 2, 2, 2 } }) do
                            total = total + Geom.dist(side[1], side[2], side[3], side[4])
                            ops[#ops + 1] = { side[1], side[2], side[3], side[4], c, "pending" }
                        end
                    end
                end
            end
            if i == 1 and leg.startGap > 3 and (not current or (current.index == 1 and current.fraction == 0)) then
                dash(current and current.x or Route.originX or x, current and current.y or Route.originY or y, pts[1], pts[2], c)
            end
            if leg.endGap > 3 then
                local arrived = current and current.direct
                dash(arrived and current.x or pts[n - 1], arrived and current.y or pts[n], leg.stop.x, leg.stop.y, c)
            end
        end
    end
    local period, walk = math.max(14, total / DASHES), nil
    if trip and not trip.driving then
        -- Measure only the part on screen to keep the number of marks near DASHES; paint in the usual layer order.
        walk = { length = 0, size = mini and 3 or 4 }
        for _, op in ipairs(ops) do if op.stretch and not op.rough then footsteps(map, to, op, walk) end end
        walk.period, walk.length, walk.color = math.max(mini and 8 or 10, walk.length / DASHES), 0, nil
    end
    for _, op in ipairs(ops) do
        if op.stretch then
            if walk and not op.rough then footsteps(map, to, op, walk)
            else polyline(map, to, op.stretch, scale, mini and 5 or 7, mini and 3 or 4, DARK, op.c, op.rough) end
        elseif op.poly then dottedPoly(map, op.poly, op.lens, op.len, op.c, period, op.seen)
        elseif op.square then
            local c = op[3]
            drawRectKept(map, op[1], op[2], 2, 2, STYLES.pending[3], c[1], c[2], c[3])
        else dashed(map, op[1], op[2], op[3], op[4], op[5], period, op[6], op[7]) end
    end
    if REC and not pending then map.mapRouteKey, map.mapRouteCalls, map.mapRouteN = key, REC, RECN
    else map.mapRouteKey = nil end
    REC, RECN = nil, 0
    MapLayer.preparing = pending
    -- What this frame spent of STANDIN (read by the tests).
    MapLayer.standInSpent = STANDIN - standLeft
end

-- The map's job is ended however the drawing ends, an error included (it would otherwise stay in Work's front lane), and
-- calls are no longer kept from it; the error goes on to the caller's guard.
local function drawRoute(map, to, scale, mini, view)
    local ok, err = pcall(drawRouteNow, map, to, scale, mini, view)
    rest()
    if not ok then
        REC, RECN = nil, 0
        error(err, 0)
    end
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
        -- A colour is {r, g, b} (saved places, stops) or a palette colour {r =, g =, b =} (a selected pin: Targets.pinColor).
        local left, top, r, g, b = x - half, y - half, c[1] or c.r, c[2] or c.g, c[3] or c.b
        local shown = not map.isCollapsed
        if shown then jo:DrawTextureScaledColor(nil, left, top, size, size, 0.06, 0.06, 0.07, 0.9) end
        jo:DrawTextureScaledColor(nil, left, top, 1, size, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + 1, top, size - 2, 1, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + size - 1, top, 1, size, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + 1, top + size - 1, size - 2, 1, r, g, b, 1)
        if icon then jo:DrawTextureScaledAspect(Theme.icon(icon), left + 3, top + 3, size - 6, size - 6, r, g, b, 1)
        elseif label and shown then
            local m = Theme.metrics()
            jo:DrawTextCentre(m.small, label, x, y - m.smallH / 2, 1, 1, 1, 1)
        end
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
    MapLayer.installIcons()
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

    if #Route.legs > 0 then drawRoute(map, to, scale, false, view) else MapLayer.dropWork("there is no route") end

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
        if g.n > 1 and rect then chip(map, tostring(g.n), rect.x2 - 4, rect.y1 - 6, shades().text) end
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
                    local floor = Words.floor(place.z)
                    local label = floor and (place.name .. "  (" .. floor .. ")") or place.name
                    if scale > 0.5 and labels then chip(map, label, x, rect.y2 + 2, shades().text, true) end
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
            local rect = pin(map, x, y, stop.done and (stop.skipped and "map_x" or "map_checkmark") or nil, stop.done and shades().dim or { 0.55, 0.75, 1 }, SIZE, not stop.done and tostring(number) or nil)
            if rect then
                if not stop.done and scale > 0.3 and labels then chip(map, stop.name, x, rect.y2 + 2, shades().text, true) end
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
    local menu = map.playerNum ~= nil and getPlayerContextMenu(map.playerNum) or nil
    if not map:isMouseOverChild() and not (menu and menu:isAnyVisible()) then
        local target = MapLayer.hitTest(map:getMouseX(), map:getMouseY())
        if target then chip(map, target.name, map:getMouseX() + 16, map:getMouseY() + 10, shades().accent) end
    end
end

-- Minimap: only what helps while moving.
function MapLayer.drawMini(map)
    if not Options.get("minimap") then return end
    MapLayer.installIcons()
    if #Route.legs == 0 and #Select.pins == 0 then return end
    local to, view = projector(map)
    if #Route.legs > 0 then drawRoute(map, to, map.mapAPI:getWorldScale(), true, view) else MapLayer.dropWork("there is no route") end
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

-- One projection for both radii. The first nearest hit of the wider search
-- is also the first of the narrower one if in reach (same cells, same ties).
function MapLayer.contextJob(map, x, y)
    local wx, wy = map.mapAPI:uiToWorldX(x, y), map.mapAPI:uiToWorldY(x, y)
    local ctx = { surface = "map", x = wx, y = wy, focus = map }
    ctx.target = MapLayer.hitTest(x, y)
    ctx.known = Game.known(wx, wy)
    if not ctx.target and World.ready and ctx.known then
        local b = World.at(wx, wy)
        if b then ctx.target = Targets.building(b) end
    end
    local request = { ctx = ctx }
    if ctx.target then return request end
    if not ctx.known then
        ctx.target = { kind = "point", name = Words.t("unexplored"), x = wx, y = wy, z = 0, icon = "map_target" }
    elseif not Roads.ready then
        ctx.target = Targets.pointAt(wx, wy, nil)
    else
        local api = map.mapAPI
        local scale = api:getWorldScale()
        -- Easier to hit when zoomed out. A nearby road can still name a point without being hit.
        local reach = math.max(4, 10 / scale)
        request.job = Roads.nearJob(wx, wy, 1, math.max(reach, Targets.POINT_REACH))
        request.current = function()
            return api == map.mapAPI and scale == api:getWorldScale() and wx == api:uiToWorldX(x, y) and wy == api:uiToWorldY(x, y)
                and not (map.symbolsUI and map.symbolsUI.currentTool) and Game.known(wx, wy)
                and not MapLayer.hitTest(x, y) and not (World.ready and World.at(wx, wy))
        end
        request.finish = function(hit)
            ctx.road = hit and hit.d <= reach and Game.known(hit.x, hit.y) and hit.edge or nil
            ctx.target = Targets.pointAt(wx, wy, hit)
        end
    end
    return request
end

-- Callers that need the whole answer at once; the installed menus use the job.
function MapLayer.context(map, x, y)
    local request = MapLayer.contextJob(map, x, y)
    if request.job then
        Work.finish(request.job.step)
        request.finish(request.job.hits[1])
    end
    return request.ctx
end

return MapLayer
