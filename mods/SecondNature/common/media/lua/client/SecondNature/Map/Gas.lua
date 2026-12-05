-- Gas stations near the route still to go, and what is known of their pumps.
--
-- Where the game has fuel pumps, from what the engine and the index hold (read from the engine,
-- see docs/developing.md):
--   a station is a building with a room of a kind the game names for one (Names.categories, the
--   "Gas station" kind), from the index, loaded or not;
--   a pump is an object whose sprite has the property `fuelAmount` (what IsoObject.getPipedFuelAmount
--   asks), found only on loaded squares, outside the building as well as in it.
-- A pump's fuel is what the game keeps in the object's own mod data under `fuelAmount`. The game
-- rolls that number the first time anything asks `getPipedFuelAmount`: with power it draws random
-- numbers, may add a sign object (addTileObject) to a neighbouring square, writes the level into
-- the mod data and transmits it (javap). That call is never made here: a pump with no number kept
-- is a pump whose fuel is NOT KNOWN, not empty and not full. Only the sandbox's "pumps never run
-- dry" (FuelStationGasInfinite) makes every pump known to have fuel.
--
-- Only what is left of the route counts: the line from where the player is on the leg being
-- followed (Route.lineStepper) to the end. Every station of the world that lies near it is measured
-- against that line, how far off it (`off`) and how far along it (`ahead`); one behind the player is
-- left out. They are ranked by the way there (`way`: ahead along the route and then straight off it),
-- the first Gas.LIMIT are kept, so a station behind never takes a place, and one a long way to the
-- side ranks after those on or near the route; but up to Gas.REACH off the route all are measured, and
-- when more than Gas.LIMIT lie near, the farthest by that way are not listed (out.found says how many).
--
-- It is a job in steps, each a count of units, a unit being about 300 Lua VM instructions (counted with
-- debug.sethook: 16 points taken in about 2,400, 16 blocks' boxes about 350, a block of 32 segments
-- measured about 1,800), so a step costs about the same wherever it lands and none grows with the
-- length of the line (tests/spec/route_fuel_dusk.lua counts the busiest step at 800, 4,000 and 12,000 points):
--   the line is taken in a few points at a time, with its length so far and a box for every block of
--   32 segments;
--   a station is measured by the distance to every block's box, then exactly in the nearest block and
--   in each block whose box is nearer than the best found (as Route.along does), a block a step at most;
--   the shortlist keeps the nearest few along the route as it goes;
--   then the shortlist is looked at square by square.
-- Nothing is measured while a leg is still being worked out (the line is a placeholder): the job ends
-- at once with `working` set, so it never holds up the work that finishes the route; the player looks
-- again once the route is ready. If the route
-- changes while it works it starts again; Gas.publish says whether a finished answer is still for the
-- route as it is, and moves it on to where the player has got to and the tank as it is now.
local Names = require "SecondNature/Map/Names"
local World = require "SecondNature/Map/World"
local Geom = require "SecondNature/Core/Lang/Geom"
local Work = require "SecondNature/Core/Runtime/Work"
local Gas = {
    -- The game and the route, set by Game.lua: the square at x, y, z (nil when not loaded), whether
    -- every pump has fuel, the line still to go taken a table of points at a time, a text that changes
    -- when the route or its legs do, how far along the leg being followed the player is, whether a leg
    -- is still being worked out, and where the player is.
    env = { square = function() return nil end, infinite = function() return false end,
        lineStepper = function() return function() return nil end end, version = function() return nil end,
        progress = function() return 0 end, busy = function() return false end, position = function() return 0, 0 end },
    PROP = "fuelAmount",
    SCAN = 6,       -- tiles round a station's building that are looked at for pumps
    REACH = 1500,   -- tiles from the route beyond which a station is not offered
    LIMIT = 8,      -- stations offered
    UNITS = 40,     -- units of work a step
    BLOCK = 32,     -- segments of the line to a block
    CHUNK = 16,     -- points of the line taken in at a time
    BOXES = 16,     -- blocks whose boxes are compared in a unit
    COST = { station = 1, chunk = 8, measure = 6, square = 1 },
}

local function stationRooms()
    for _, category in ipairs(Names.categories) do
        if category.id == "fuel" then return category.rooms end
    end
    return {}
end

-- The pumps on one loaded square, added to `found` as { x, y, level }: level is the number the
-- game keeps for it, nil when none is kept (not known).
function Gas.pumpsOn(square, found)
    local list = square:getObjects()
    if not list then return end
    for i = 0, list:size() - 1 do
        local object = list:get(i)
        local sprite = object:getSprite()
        local props = sprite and sprite:getProperties()
        if props and props:has(Gas.PROP) then
            local level = nil
            -- hasModData first: getModData() makes the table on an object that has none.
            if object:hasModData() then
                local kept = object:getModData()[Gas.PROP]
                if type(kept) == "number" and kept >= 0 then level = kept end
            end
            found[#found + 1] = { x = square:getX(), y = square:getY(), level = level }
        end
    end
end

-- Whether a station is past what the tank reaches. `lower` is the least way to it there can be: the
-- straight line from the vehicle, which no road is shorter than, so a route that comes back past it
-- does not make it far; `estimate` is the way by the route, ahead along it and then a straight line
-- from the route to the station (the road from the route is not worked out; the vehicle may find a
-- shorter way). `reach` = { lo, est, hi } tiles, or nil (not known). "range": even the most the tank
-- reaches falls short of the straight line; "low": by the route the way is past the least the tank
-- reaches (it may not be reached that way); "estimate": the same where there is only one estimate.
function Gas.past(lower, estimate, reach)
    if not reach then return nil end
    if reach.hi and lower > reach.hi then return "range" end
    if reach.lo then
        if estimate > reach.lo then return "low" end
        return nil
    end
    if reach.est and (lower > reach.est or estimate > reach.est) then return "estimate" end
    return nil
end

-- A station's flag against the tank as it is now and the vehicle where it is now.
local function flag(s, reach)
    local x, y = Gas.env.position()
    local straight = Geom.dist(x, y, s.building.cx, s.building.cy)
    return Gas.past(straight, s.ahead + s.off, reach)
end

-- The job: Gas.job(known) returns the step function and a table that fills in. `known(b)` says whether
-- the player knows the building (an undiscovered place is not offered). When the step returns true,
-- out.list is { { building, off (tiles from the route still to go), ahead (tiles along it), loaded,
-- squares, skipped, pumps = { {x, y, level} } } } the shortest way there first (way = ahead + off), at most Gas.LIMIT,
-- out.found how many were within reach and ahead, out.behind how many lay behind, out.hidden how many
-- more lay within reach and ahead in places the player has not discovered (not offered), out.version the
-- route's number and out.progress how far along the leg the player was when it was begun.
function Gas.job(known)
    local out = { list = {}, found = 0, behind = 0, hidden = 0, hiddenAhead = {}, restarts = 0 }
    local C = Gas.COST
    local st
    -- The step's own clock, made at the top of each step: its units stop it (Gas.UNITS) and so does the time it has had
    -- (Work.slice, looked at after a unit, every 2nd time; a unit is up to a block of segments or a square asked of the game,
    -- which took the step to 4 ms in lab batch 4). It is looked at after a unit, never before the first, so a step always does one.
    local over = Work.slice(2)
    local function begin()
        out.list, out.found, out.behind, out.hidden, out.hiddenAhead, out.version, out.progress = {}, 0, 0, 0, {}, Gas.env.version(), Gas.env.progress()
        st = { phase = "line", feed = Gas.env.lineStepper(), pts = {}, cum = { 0 }, n = 0, nb = 0, bx1 = {}, by1 = {}, bx2 = {}, by2 = {},
            rooms = stationRooms(), r = 1, i = 1, seen = {}, short = {}, look = 1 }
    end
    begin()

    -- The line, a few points at a time, with the length so far and the box of each block of segments.
    local function addPoint(x, y)
        local n = st.n + 1
        st.n = n
        st.pts[n * 2 - 1], st.pts[n * 2] = x, y
        if n == 1 then st.minx, st.maxx, st.miny, st.maxy = x, x, y, y
        else
            st.minx, st.maxx, st.miny, st.maxy = math.min(st.minx, x), math.max(st.maxx, x), math.min(st.miny, y), math.max(st.maxy, y)
            local ax, ay = st.pts[n * 2 - 3], st.pts[n * 2 - 2]
            st.cum[n] = st.cum[n - 1] + Geom.dist(ax, ay, x, y)
            local b = math.floor((n - 2) / Gas.BLOCK) + 1
            if b > st.nb then
                st.nb = b
                st.bx1[b], st.by1[b], st.bx2[b], st.by2[b] = math.min(ax, x), math.min(ay, y), math.max(ax, x), math.max(ay, y)
            else
                st.bx1[b], st.by1[b] = math.min(st.bx1[b], x), math.min(st.by1[b], y)
                st.bx2[b], st.by2[b] = math.max(st.bx2[b], x), math.max(st.by2[b], y)
            end
        end
    end
    local function takeLine(units)
        while units < Gas.UNITS do
            local chunk = st.feed(Gas.CHUNK)
            if not chunk then st.phase = "stations" return units end
            for k = 1, #chunk, 2 do addPoint(chunk[k], chunk[k + 1]) end
            units = units + C.chunk
            if over() then return units end
        end
        return units
    end

    -- A station against the line: the nearest point of it (`best`), how far along that is, and whether
    -- the station lies behind the start of the line, on the side away from where it goes.
    local function measure(c, blk)
        local pts, first, last = st.pts, (blk - 1) * Gas.BLOCK + 1, math.min(blk * Gas.BLOCK, st.n - 1)
        local px, py = c.b.cx, c.b.cy
        for p = first, last do
            local ax, ay, bx, by = pts[p * 2 - 1], pts[p * 2], pts[p * 2 + 1], pts[p * 2 + 2]
            local d, _, _, t = Geom.project(px, py, ax, ay, bx, by)
            if not c.best or d < c.best then
                c.best, c.aheadAt = d, st.cum[p] + t * (st.cum[p + 1] - st.cum[p])
                c.drop = p == 1 and t == 0 and ((px - ax) * (bx - ax) + (py - ay) * (by - ay)) < 0
            end
        end
    end
    local function boxDist(blk, px, py)
        local dx = math.max(st.bx1[blk] - px, 0, px - st.bx2[blk])
        local dy = math.max(st.by1[blk] - py, 0, py - st.by2[blk])
        return math.sqrt(dx * dx + dy * dy)
    end
    -- A measured station goes into the shortlist, the nearest along the route first.
    local function keep(c)
        if not c.best or c.best > Gas.REACH then return end
        if c.drop and c.unknown then return end
        if c.drop then out.behind = out.behind + 1 return end
        -- A station in a place the player has not discovered is not offered, but is counted, so that
        -- an empty list can say why (and how many there are) instead of "none".
        -- How far along each lies is kept, one number each, so the count can be moved on as the listed ones are. There are
        -- no more of them than there are gas stations in the map (buildings with a gas station room, a few dozen in a
        -- map of this size; not counted on the game's own map here), so the array is not capped.
        if c.unknown then
            out.hidden = out.hidden + 1
            out.hiddenAhead[#out.hiddenAhead + 1] = c.aheadAt
            return
        end
        out.found = out.found + 1
        local entry = { building = c.b, off = c.best, ahead = c.aheadAt, way = c.best + c.aheadAt, loaded = false, pumps = {}, squares = 0, skipped = 0 }
        local short = st.short
        local at = #short + 1
        while at > 1 and (short[at - 1].way > entry.way or (short[at - 1].way == entry.way and tostring(short[at - 1].building.id) > tostring(entry.building.id))) do at = at - 1 end
        if at > Gas.LIMIT then return end
        table.insert(short, at, entry)
        if #short > Gas.LIMIT then short[#short] = nil end
    end
    local function advance(units)
        local c = st.cur
        local px, py = c.b.cx, c.b.cy
        if c.phase == "a" then
            local last = math.min(c.k + Gas.BOXES - 1, st.nb)
            for blk = c.k, last do
                local d = boxDist(blk, px, py)
                c.dist[blk] = d
                if not c.min or d < c.min then c.min, c.minb = d, blk end
            end
            units, c.k = units + 1, last + 1
            if c.k > st.nb then c.phase = "b" end
        elseif c.phase == "b" then
            measure(c, c.minb)
            units, c.phase, c.k = units + C.measure, "c", 1
        else
            local scanned = 0
            while c.k <= st.nb and units < Gas.UNITS do
                local blk = c.k
                c.k = blk + 1
                scanned = scanned + 1
                if blk ~= c.minb and c.dist[blk] < c.best then
                    measure(c, blk)
                    units = units + C.measure
                end
                if scanned >= Gas.BOXES then units, scanned = units + 1, 0 end
                if over() then break end
            end
            if c.k > st.nb then keep(c) st.cur = nil end
        end
        return units
    end
    local function stations(units)
        while units < Gas.UNITS do
            if st.cur then units = advance(units)
            else
                local list = st.rooms[st.r] and World.byRoom[st.rooms[st.r]]
                if not st.rooms[st.r] then
                    out.list, st.phase, st.look = st.short, "look", 1
                    return units
                end
                if not list or not list[st.i] then st.r, st.i = st.r + 1, 1
                else
                    local index = list[st.i]
                    st.i = st.i + 1
                    if not st.seen[index] then
                        st.seen[index] = true
                        local b = World.buildings[index]
                        units = units + C.station
                        -- Not near the line at all: left out at once, by the box of the whole line.
                        if b and st.n > 0 and b.cx >= st.minx - Gas.REACH and b.cx <= st.maxx + Gas.REACH
                            and b.cy >= st.miny - Gas.REACH and b.cy <= st.maxy + Gas.REACH then
                            local c = { b = b, phase = "a", k = 1, dist = {}, unknown = (known and not known(b)) or nil }
                            if st.nb == 0 then
                                -- A line of one point: how far it is from that.
                                c.best, c.aheadAt, c.drop = Geom.dist(b.cx, b.cy, st.pts[1], st.pts[2]), 0, false
                                keep(c)
                            else st.cur = c end
                        end
                    end
                end
            end
            if over() then return units end
        end
        return units
    end

    local function scan(units)
        while units < Gas.UNITS do
            local s = out.list[st.look]
            if not s then st.phase = "done" return units end
            local b = s.building
            if not st.sx then
                -- A station whose middle is not on a loaded square is not looked at: its pumps are not known.
                units = units + C.square
                if Gas.env.square(math.floor(b.cx), math.floor(b.cy), 0) == nil then st.look = st.look + 1
                else s.loaded, st.sx, st.sy = true, b.x - Gas.SCAN, b.y - Gas.SCAN end
            else
                local square = Gas.env.square(st.sx, st.sy, 0)
                units = units + C.square
                s.squares = s.squares + 1
                -- A square that is not there (outside what is loaded, or empty) is counted, not passed over.
                if square then Gas.pumpsOn(square, s.pumps) else s.skipped = s.skipped + 1 end
                st.sx = st.sx + 1
                if st.sx >= b.x2 + Gas.SCAN then
                    st.sx, st.sy = b.x - Gas.SCAN, st.sy + 1
                    if st.sy >= b.y2 + Gas.SCAN then st.sx, st.sy, st.look = nil, nil, st.look + 1 end
                end
            end
            if over() then return units end
        end
        return units
    end
    local function step()
        -- A leg still being worked out is a placeholder line: nothing is measured on it. Ending at once, not
        -- waiting, because a job that waits stays at the head of the work queue and the very work it waits
        -- for (the route's legs) is queued behind it.
        over = Work.slice(2)
        if Gas.env.busy() then out.working, st.phase = true, "done" return true end
        -- The route changed under it: what was measured is of the old one.
        if out.version ~= Gas.env.version() then
            out.restarts = out.restarts + 1
            begin()
        end
        if st.phase == "line" then takeLine(0)
        elseif st.phase == "stations" then stations(0)
        elseif st.phase == "look" then scan(0) end
        if st.phase == "look" and not out.list[st.look] then st.phase = "done" end
        return st.phase == "done"
    end
    return step, out
end

-- Whether a finished answer is still for the route as it is (its legs worked out, none changed).
function Gas.valid(out) return out.version == Gas.env.version() end

-- A finished answer made current, to be shown: nil and why ("working": a leg is being worked out;
-- "stale": the route changed since) when it cannot be, else true. The player has moved on since it was
-- begun: each station's way ahead is less by what has been driven, and one now behind is dropped. Each
-- one's flag against the tank is made again from the tank as it is now (`reach`, nil when not known).
function Gas.publish(out, reach)
    if out.working or Gas.env.busy() then return nil, "working" end
    if not Gas.valid(out) then return nil, "stale" end
    local moved = (Gas.env.progress() or 0) - (out.progress or 0)
    if moved ~= 0 then
        local kept = {}
        for _, s in ipairs(out.list) do
            s.ahead = s.ahead - moved
            s.way = s.ahead + s.off
            if s.ahead < 0 then out.behind = out.behind + 1 else kept[#kept + 1] = s end
        end
        out.list, out.progress = kept, out.progress + moved
        -- Those in places not discovered, moved on the same way: one now behind is not counted.
        local ahead = {}
        for _, a in ipairs(out.hiddenAhead) do if a - moved >= 0 then ahead[#ahead + 1] = a - moved end end
        out.hiddenAhead = ahead
        out.hidden = #ahead
    end
    for _, s in ipairs(out.list) do s.past = flag(s, reach) end
    return true
end

-- What is known of a station's pumps, counted: { pumps = n, fuel = with fuel, empty, unknown }.
-- Where the sandbox says pumps never run dry every pump seen has fuel.
function Gas.count(station)
    local c = { pumps = #station.pumps, fuel = 0, empty = 0, unknown = 0 }
    local infinite = Gas.env.infinite()
    for _, p in ipairs(station.pumps) do
        if infinite or (p.level and p.level > 0) then c.fuel = c.fuel + 1
        elseif p.level == 0 then c.empty = c.empty + 1
        else c.unknown = c.unknown + 1 end
    end
    return c
end

-- The words for what is known of the pumps, nothing claimed that was not seen. Squares that were
-- not there are said: pumps on them were not counted.
function Gas.pumpsText(station, say)
    local infinite = Gas.env.infinite()
    if not station.loaded then
        if infinite then return say("gasNotLoadedInfinite") end
        return say("gasNotLoaded")
    end
    local c = Gas.count(station)
    local text
    if c.pumps == 0 then text = say("gasNoPumps")
    else text = say(c.pumps == 1 and "gasPumpsOne" or "gasPumps", tostring(c.pumps), tostring(c.fuel), tostring(c.empty), tostring(c.unknown)) end
    if station.skipped and station.skipped > 0 then text = text .. "; " .. say("gasPartly", tostring(station.skipped), tostring(station.squares)) end
    return text
end

-- Where a station lies along the route and against the tank's reach, in words: how far ahead, and
-- past which end of the range it is (nothing said when it is within reach or the reach is not known).
function Gas.aheadText(station, say, distance)
    local text = say("gasAhead", distance(station.ahead))
    if station.past == "range" then return text .. ", " .. say("gasPastRange") end
    if station.past == "low" then return text .. ", " .. say("gasPastLow") end
    if station.past == "estimate" then return text .. ", " .. say("gasPastEstimate") end
    return text
end

return Gas
