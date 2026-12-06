-- The walk of one place, for what a scan cannot read: which sections have been looked at, and why a room was not reached.
-- Kept with the survivor's scout memory (never saved): a place walked end to end is not walked again for half an hour, and
-- stairs, doors and sections found closed stay recorded. What a place is, its sections and the loaded ground to walk to
-- are the core's (Core/World/Places); this is Autopilot's bookkeeping over them.
local Places = require "SecondNature/Core/World/Places"
local Safe = require "SecondNature/Core/Lang/Safe"

local Explore = {}

local EXPLORE_TTL_MS, MAX_HOPS = 30 * 60 * 1000, 6

local function now() return getTimestampMs() end

-- A missing tile of a room's own rectangle is not loaded yet at ground level and below (the room is there: a basement room's
-- tile has a square once its chunk is in), and above ground only where the ground is missing too: over loaded ground it is
-- open air, which a walk has nothing to do with.
local function unloaded(cell, x, y, z) return z <= 0 or cell:getGridSquare(x, y, 0) == nil end

-- The walk of one place: the record kept in the survivor's scout memory, started afresh after half an hour.
function Explore.progress(memory, scope)
    if type(memory) ~= "table" then return {visited = {}, failed = {}, hops = {}, tiles = {}, arrivals = {}, legs = 0, at = now()} end
    memory.explored = memory.explored or {}
    local record, stamp = memory.explored[scope.key], now()
    if not record or stamp < record.at or stamp - record.at >= EXPLORE_TTL_MS then
        record = {visited = {}, failed = {}, hops = {}, tiles = {}, arrivals = {}, legs = 0, at = stamp}
        memory.explored[scope.key] = record
    end
    return record
end

-- Whether the section's ground is loaded, and the loaded tile nearest its middle that a survivor could stand on. Open air
-- above ground does not count either way.
local function look(cell, section, permitted)
    local cx, cy = (section.x1 + section.x2 - 1) / 2, (section.y1 + section.y2 - 1) / 2
    local count, best, score = 0, nil, nil
    for y = section.y1, section.y2 - 1 do
        for x = section.x1, section.x2 - 1 do
            local square = cell:getGridSquare(x, y, section.z)
            if not square then
                if unloaded(cell, x, y, section.z) then count = count + 1 end
            elseif Safe.call(square, "isFree", false) ~= false and (not permitted or permitted(square)) then
                local value = (cx - x) ^ 2 + (cy - y) ^ 2
                if not score or value < score then best, score = square, value end
            end
        end
    end
    return count, best
end

-- Records why a section (and so a room) was not reached. A section is given up on, not retried.
function Explore.fail(progress, section, reason)
    progress.visited[section.id] = true
    local room = section.room
    local old = progress.failed[room.id]
    progress.failed[room.id] = {id = room.id, name = room.name, z = room.z, reason = old and old.reason or reason,
        sections = (old and old.sections or 0) + 1}
end

-- The next piece of the walk, nearest first (distance + 12 tiles a floor), or nil when every section has been looked at or
-- given up on. Sections whose ground is all loaded need no walk: the scan has already seen everything in them. A section with
-- unloaded ground is walked to; when none of it is loaded the target is a frontier tile of the place nearer to it, one floor
-- per hop. options.permitted(square) and options.skip(key) say what may not be walked to.
-- Returns {section, square, hop, key} and the number of sections left.
function Explore.next(scope, here, progress, options)
    if not scope or not here then return nil, 0 end
    local cell = getCell()
    local x, y, z = here:getX(), here:getY(), here:getZ()
    options = options or {}
    local order = {}
    for _, section in ipairs(Places.sections(scope)) do
        if not progress.visited[section.id] then
            -- Exact tiles: a section the circle does not touch is not looked at.
            if options.within and not options.within(section) then progress.visited[section.id] = true
            else order[#order + 1] = {section = section, away = Places.apart(section, x, y, z)} end
        end
    end
    table.sort(order, function(p, q)
        if p.away ~= q.away then return p.away < q.away end
        if p.section.z ~= q.section.z then return p.section.z < q.section.z end
        if p.section.y1 ~= q.section.y1 then return p.section.y1 < q.section.y1 end
        if p.section.x1 ~= q.section.x1 then return p.section.x1 < q.section.x1 end
        return p.section.id < q.section.id
    end)
    local left, scans = #order, 0
    local standing = {x = x, y = y, z = z}
    local function accept(square) return Safe.call(square, "isFree", false) ~= false and (not options.permitted or options.permitted(square)) end
    for _, entry in ipairs(order) do
        local section = entry.section
        local missing, waypoint = look(cell, section, options.permitted)
        local unscanned = options.unscanned and options.unscanned(section)
        if missing == 0 and unscanned and options.scan then
            -- Loaded, but past what the scan could read: read it now, a few at a time, and only then is it looked at.
            if scans >= (options.maxScans or 6) then return nil, left, true end
            scans = scans + 1
            options.scan(section)
            progress.visited[section.id] = true
            left = left - 1
        elseif missing == 0 then
            -- Fully loaded: everything in it is already in the scan.
            progress.visited[section.id] = true
            left = left - 1
        else
            local hops = progress.hops[section.id] or 0
            local key = "explore:" .. section.id
            if waypoint then
                if not (options.skip and options.skip(key)) then
                    return {section = section, square = waypoint, hop = false, key = key, unscanned = unscanned}, left
                end
                Explore.fail(progress, section, "no route found to it")
                left = left - 1
            elseif hops >= MAX_HOPS then
                Explore.fail(progress, section, "its ground never loaded after " .. hops .. " walks toward it")
                left = left - 1
            else
                local point = {x = (section.x1 + section.x2 - 1) / 2, y = (section.y1 + section.y2 - 1) / 2, z = section.z}
                -- A tile already walked to, or refused, is not chosen again: the next best is.
                local square, hopKey, refused
                local tiles = Places.frontier(scope.rooms, point, standing, {accept = accept, visited = progress.tiles, limit = 4, exact = true})
                for _, tile in ipairs(tiles) do
                    square = cell:getGridSquare(tile.x, tile.y, tile.z)
                    hopKey = "explore:" .. section.id .. ":" .. tile.x .. ":" .. tile.y .. ":" .. tile.z
                    if not (options.skip and options.skip(hopKey)) then
                        return {section = section, square = square, hop = true, key = hopKey}, left
                    end
                    progress.tiles[tile.x .. ":" .. tile.y .. ":" .. tile.z] = true
                    refused = true
                end
                Explore.fail(progress, section, refused and "no route found toward it" or "no loaded ground of the place leads toward it")
                left = left - 1
            end
        end
    end
    return nil, 0
end

-- The walk reached a waypoint. A hop's tile is noted so it is not chosen again; the section a waypoint belongs to has been
-- looked at, whatever else is still unloaded in it.
function Explore.arrived(progress, target)
    if not target or not target.section then return end
    progress.legs = progress.legs + 1
    if target.hop then
        progress.hops[target.section.id] = (progress.hops[target.section.id] or 0) + 1
        local square = target.square
        if square then progress.tiles[square:getX() .. ":" .. square:getY() .. ":" .. square:getZ()] = true end
    else
        -- A room the scan did not reach is looked at when its ground has loaded and been read; a second arrival ends the
        -- wait for ground that never loads.
        local n = (progress.arrivals[target.section.id] or 0) + 1
        progress.arrivals[target.section.id] = n
        if not target.unscanned or n >= 2 then progress.visited[target.section.id] = true end
    end
end

-- What the walk found, for the Log: how much of the place was looked at and every room that was not reached with its reason
-- (rooms behind a sealed door included).
function Explore.summary(scope, progress)
    local sections, visited = #Places.sections(scope), 0
    for _, section in ipairs(Places.sections(scope)) do if progress.visited[section.id] then visited = visited + 1 end end
    local unreached = {}
    for _, record in pairs(progress.failed) do
        unreached[#unreached + 1] = {id = record.id, name = record.name, z = record.z, reason = record.reason}
    end
    for _, record in ipairs(scope.place.walled) do unreached[#unreached + 1] = record end
    table.sort(unreached, function(a, b) return a.id < b.id end)
    return {rooms = #scope.rooms, floors = #scope.floors, sections = sections, visited = visited, legs = progress.legs,
        unreached = unreached}
end

return Explore
