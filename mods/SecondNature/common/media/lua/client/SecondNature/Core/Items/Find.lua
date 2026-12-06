-- Find: what the character may touch, where the things are, and the one walk that looks for them. A search is a walk over tiles
-- (a scope: what is in reach, a circle, a room, a floor, a building, an area; the order is nearest first, by whatever measure the
-- scope gives) under a budget, and on each square the same things hold: the safehouse rules say whether it may be used, what is
-- on it is the objects' own containers, a body's (never one that is about to get up), a car's storage, a bag lying on the floor
-- and the items lying there, and a container is unknown until the game has explored it (only the game's own adjacent interaction
-- may request or generate its contents), empty once explored with nothing in it and otherwise stocked. In multiplayer too, a
-- container that has streamed in explored with its contents is empty when it has none. What the features add on top (what
-- counts as food, a label, a ranking, which car doors may be opened) is theirs, and reaches the walk as options.
--
-- Permission
--   Find.permitted(character, square, mode)  whether the safehouse rules allow it: "take" (the default; the survivor may
--                                            interact and loot: what taking or using something needs), "interact" (no
--                                            taking), "loot" (the loot window's own rule: only looting). Everything is allowed
--                                            outside multiplayer, and a client that has no rules to ask refuses
--   Find.safeCorpse(body[, animals])         a human body that is not about to get up (not fake dead, not reanimating); with
--                                            `animals` an animal's too
--
-- Reach: can this character act on this square or container from where it stands
--   Find.beside(a, b)                        two squares one tile apart, or the same, on one floor
--   Find.reach(character, square, opts)      the loot window's rule (ISInventoryPage.refreshBackpacks, which every stock transfer
--                                            relies on): the square under the character or one of the eight round it, on the
--                                            same floor, with nothing between (IsoGridSquare.canReachTo; a square that cannot
--                                            say counts as open). opts.from: a square to stand on instead (a goal tile; the
--                                            character is then only who acts). opts.within: the walk-to rule of the game's own luautils.walkAdj,
--                                            by where the character stands: within that many tiles (1.6) of the square's
--                                            centre. opts.walls: and not through a wall (ISGrabItemAction.isValid)
--   Find.here(character)                     the squares of the loot window's 3x3 that can be reached, row by row (the character's
--                                            own among them)
--   Find.access(character, container, opts)  a container: a car's storage by the game's own canAccessContainer, a body's pockets
--                                            while the body is safe, anything else by its square (a carried bag is not
--                                            one: the character owns it, and asks Find.reach of nothing). opts.mode: the
--                                            safehouse rule a car's storage is asked under ("take" by default). opts.reach gives the answer for a square container (default Find.reach
--                                            of its square), opts.part(part) the car and the square of a car's part (the
--                                            feature's rules for which storage counts, default the car and the part's own area)
--   Find.accessPart(character, part, rule, mode)  a car's storage part by that same rule (rule(part) -> the car and the square)
--   Find.partOf(container), Find.bodyOf(container)   the car part or the dead body a container belongs to, or nil
--   Find.squareOf(container[, rule])         where a container is: its own square, or that of the bag lying on the floor; nothing for
--                                            a car's storage or a body's pockets unless rule(part) -> car, square says (a car's
--                                            container answers `getSquare` with the car's, which would make a trunk look like a
--                                            shelf on the floor), and then the body's own square
--
-- The walk
--   Find.scan(character, spec) -> step, state  a budgeted walk, nearest first as the scope gives it, resumable: `step(units,
--                                            over)` reads up to `units` tiles (all by default) or until `over()` says stop, and
--                                            gives `finished, state`, the shape Runtime/Work and Lang/Sort jobs have, so a caller
--                                            can run it as a Work step, a frame at a time. state = {tiles, unloaded, denied,
--                                            truncated, done} is filled as it goes. spec:
--                                              tiles    function() -> x, y, z, room (nil at the end): Find.disc, Find.rect,
--                                                       Places.tiles; or -> square (Find.list: squares already in hand)
--                                              budget   at most this many tiles (a tile is a tile whether it is loaded,
--                                                       permitted or read: the budget is one number for every scope)
--                                              mode     the safehouse rule of a square (Find.permitted; "take" by default)
--                                              skip     function(x, y, z, room) -> true leaves the tile unread, before the
--                                                       game is asked for its square (it counts against the budget)
--                                              only     function(square, x, y, z, room) -> false leaves a loaded square
--                                                       unread (it counts against the budget, and is neither read nor refused)
--                                              visit    function(square, x, y, z, room) for a loaded, permitted square
--                                              missing  function(x, y, z, room) for a tile with no square (not loaded)
--                                              denied   function(square, x, y, z, room) for a square the rules refuse
--   Find.sweep(character, spec) -> state     the same, run to its end now
--   Find.waypoint(character, x1, y1, x2, y2, z, opts) -> best, unloaded   the loaded, free tile nearest the middle of a rectangle to
--                                            stand on, and how many of its tiles are not loaded (opts: mode, only(square),
--                                            accept(square), unloaded(x, y, z))
--   Find.disc(x, y, z, radius)               the tiles of a circle on one floor, x then y (every tile whose offset has
--                                            dx*dx + dy*dy <= radius*radius)
--   Find.rect(x1, y1, x2, y2, z[, keep])     the tiles of [x1, x2) x [y1, y2), row by row; keep(x, y) = false skips a tile
--                                            (it is not given at all)
--   Find.points(points)                      the tiles of a list of {x, y, z}, in its order
--   Find.list(squares)                       the squares of a list, in its order
--   Find.distance(character)                 function(square) -> how far the square is, squared: a floor counts 10 tiles (math.huge
--                                            for no square)
--   Find.byDistance(character, squares)      the squares sorted nearest the character first by that
--
-- What a square holds
--   Find.square(character, square, h)        reads one square, in the order its objects, bodies, cars, then what lies on the
--                                            floor. h.loot: whether the loot rule is known to allow it (asked when nil); without
--                                            it only h.object is called. h.object(object, square) is told of each object and
--                                            true leaves it out; h.container(container, info) gets each container once, none
--                                            that is locked to the character: its objects' (info.kind "object", info.object), a
--                                            body's ("corpse", info.body; h.animals: an animal's too), a car's storage
--                                            ("vehicle", info.vehicle, info.part) and a bag lying on the floor ("bag", info.holder
--                                            is the bag, info.world its world object; h.objects = false leaves the objects out);
--                                            h.floor(item, world) each item lying
--                                            there, before the container it may be; h.vehicles(square) the cars to read, under
--                                            the feature's own permission (the ones whose centre is on the square, when the loot
--                                            rule allows it, by default), h.vehicle(vehicle) told of each
--                                            (false leaves it out), h.parts(vehicle, give) the car's storage by the feature's own
--                                            rules (every part by default)
--   Find.lying(character, square, visit)     what lies on a square, one level into bags and the pockets of a safe body:
--                                            visit(item, container, world, holder, body); container is nil for an item on the
--                                            floor itself
--   Find.around(character, radius, visit, openAir)  each permitted square of the circle that is in the character's own
--                                            building, visit(square, dx, dy); openAir: the open air counts too
--   Find.contents(container, visit, bags)    visit(item, source, id) for the items of a container, and (bags) of the bags in it
--                                            and theirs, each item once; returns the containers it read in order
--   Find.state(container)                    "unknown", "empty" or "stocked"
--   Find.pane(character[, opts])             the containers the loot window lists (the game's own list: what is reachable here),
--                                            or nil without the window. opts.refresh: "stale" to rebuild the window's list when
--                                            it is 30 s old or the character moved, "arriving" after 1 s: looking needs none, but
--                                            arriving somewhere does (in multiplayer it is what requests the contents)
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"
local Sort = require "SecondNature/Core/Lang/Sort"

local call = Safe.call
local size = Tables.size
local Find = {}

local function at(list, index)
    if type(list) == "table" and not list.get then return list[index + 1] end
    return call(list, "get", index)
end

local function instance(object, class)
    return object and instanceof and instanceof(object, class) or false
end

-- ------------------------------------------------------------------ permission

function Find.permitted(character, square, mode)
    -- (The game's own check answers yes for no square at all, as the loot window asks it; taking and using need a square.)
    if square == nil and mode ~= "loot" then return false end
    -- Safehouses are a multiplayer rule: where nothing is shared everything is allowed.
    if not (isClient and isClient()) then return true end
    if mode == "loot" then
        if not (SafeHouse and SafeHouse.isSafehouseAllowLoot) then return false end
        return SafeHouse.isSafehouseAllowLoot(square, character) == true
    end
    if not (SafeHouse and SafeHouse.isSafehouseAllowInteract and SafeHouse.isSafehouseAllowLoot) then return false end
    return SafeHouse.isSafehouseAllowInteract(square, character)
        and (mode == "interact" or SafeHouse.isSafehouseAllowLoot(square, character)) or false
end

function Find.safeCorpse(body, animals)
    return instance(body, "IsoDeadBody") and (animals or call(body, "isAnimal") ~= true)
        and call(body, "isFakeDead") ~= true and (call(body, "getReanimateTime") or -1) < 0
end

-- ------------------------------------------------------------------ reach

local function standing(character)
    return call(character, "getCurrentSquare") or call(character, "getSquare")
end

-- Two squares one tile apart, or the same, on one floor (no wall asked about).
function Find.beside(a, b)
    return a ~= nil and b ~= nil and call(a, "getZ") == call(b, "getZ")
        and math.abs(call(a, "getX") - call(b, "getX")) <= 1 and math.abs(call(a, "getY") - call(b, "getY")) <= 1
end

function Find.reach(character, square, opts)
    local here = opts and opts.from or standing(character)
    if not here or not square then return false end
    if here == square then return true end
    if call(here, "getZ") ~= call(square, "getZ") then return false end
    local within = opts and opts.within
    if within then
        if math.abs((call(character, "getX") or 0) - call(square, "getX") - 0.5) > within
            or math.abs((call(character, "getY") or 0) - call(square, "getY") - 0.5) > within then return false end
    elseif not Find.beside(here, square) then
        return false
    end
    -- (A square that cannot say whether there is a wall in between is taken as open.)
    local test = here.canReachTo
    if test and not test(here, square) then return false end
    if opts and opts.walls and call(square, "isBlockedTo", here) == true then return false end
    return true
end

function Find.here(character)
    local here = standing(character)
    local result = {}
    if not here then return result end
    local x, y, z = call(here, "getX"), call(here, "getY"), call(here, "getZ")
    local cell = getCell()
    for dy = -1, 1 do
        for dx = -1, 1 do
            local square = cell:getGridSquare(x + dx, y + dy, z)
            if square and (square == here or Find.reach(character, square)) then result[#result + 1] = square end
        end
    end
    return result
end

local function outermost(container)
    return container.getOutermostContainer and container:getOutermostContainer() or container
end

function Find.partOf(container)
    local outer = outermost(container)
    return outer.getVehiclePart and outer:getVehiclePart()
end

function Find.bodyOf(container)
    container = outermost(container)
    local parent = container.getParent and container:getParent()
    return parent and instance(parent, "IsoDeadBody") and parent or nil
end

function Find.squareOf(container, rule)
    local square = container:getSourceGrid()
    if square then return square end
    local holder = container:getContainingItem()
    local world = holder and holder:getWorldItem()
    if world then return world:getSquare() end
    -- A car's storage and a body's pockets have no square of their own (the container of a car part answers with the car's):
    -- where they are is the feature's rule (the part's), and the body's.
    if not rule then return nil end
    local part = Find.partOf(container)
    if part then
        local _, partSquare = rule(part)
        return partSquare
    end
    local body = Find.bodyOf(container)
    return body and body:getSquare() or nil
end

-- A car's storage part: the game's own canAccessContainer, from a permitted square on the character's floor. rule(part) gives the
-- car and the square of the part where the feature has rules of its own for which storage counts.
function Find.accessPart(character, part, rule, mode)
    local vehicle, square
    if rule then vehicle, square = rule(part)
    else
        vehicle = call(part, "getVehicle")
        square = vehicle and call(vehicle, "getSquareForArea", call(part, "getArea"))
    end
    local here = standing(character)
    return vehicle ~= nil and square ~= nil and Find.permitted(character, square, mode) and Find.permitted(character, call(vehicle, "getSquare"), mode)
        and here ~= nil and call(here, "getZ") == call(square, "getZ")
        and call(vehicle, "canAccessContainer", call(part, "getIndex"), character) == true
end

function Find.access(character, container, opts)
    opts = opts or {}
    local part = Find.partOf(container)
    if part then return Find.accessPart(character, part, opts.part, opts.mode) end
    local body = Find.bodyOf(container)
    if body and (not Find.safeCorpse(body) or not Find.permitted(character, call(body, "getSquare"))) then return false end
    if opts.reach ~= nil then return opts.reach == true end
    local square = Find.squareOf(container)
    return square ~= nil and Find.reach(character, square)
end

-- ------------------------------------------------------------------ the walk

-- Tiles of a circle on one floor, x then y.
function Find.disc(x, y, z, radius)
    local reach = radius * radius
    local px, py = x - radius, y - radius - 1
    return function()
        while true do
            py = py + 1
            if py > y + radius then
                px, py = px + 1, y - radius
                if px > x + radius then return nil end
            end
            if (px - x) * (px - x) + (py - y) * (py - y) <= reach then return px, py, z end
        end
    end
end

-- Tiles of [x1, x2) x [y1, y2) on a floor, row by row.
function Find.rect(x1, y1, x2, y2, z, keep)
    local x, y = x1 - 1, y1
    if x1 >= x2 or y1 >= y2 then return function() return nil end end
    return function()
        while true do
            x = x + 1
            if x >= x2 then x, y = x1, y + 1 end
            if y >= y2 then return nil end
            if not keep or keep(x, y) ~= false then return x, y, z end
        end
    end
end

-- The tiles of a list of {x, y, z}.
function Find.points(points)
    local index = 0
    return function()
        index = index + 1
        local point = points[index]
        if point then return point.x, point.y, point.z end
    end
end

function Find.list(squares)
    local index = 0
    return function()
        index = index + 1
        return squares[index]
    end
end

function Find.distance(character)
    local px, py, pz = call(character, "getX") or 0, call(character, "getY") or 0, call(character, "getZ") or 0
    return function(square)
        if not square then return math.huge end
        local dx, dy = px - (call(square, "getX") or 0), py - (call(square, "getY") or 0)
        local dz = pz - (call(square, "getZ") or 0)
        return dx * dx + dy * dy + dz * dz * 100
    end
end

function Find.byDistance(character, squares)
    return Sort.sortBy(squares, Find.distance(character))
end

function Find.scan(character, spec)
    local nextTile, budget = spec.tiles, spec.budget or math.huge
    local state = {tiles = 0, unloaded = 0, denied = 0, truncated = false, done = spec.done}
    local cell = getCell()
    local finished = false
    local skip, only, visit, missing, denied, mode = spec.skip, spec.only, spec.visit, spec.missing, spec.denied, spec.mode
    local function step(units, over)
        if finished then return true, state end
        units = units or math.huge
        -- (Safehouses are a multiplayer rule: where nothing is shared no square is asked.)
        local rules = isClient and isClient()
        while units > 0 do
            units = units - 1
            local x, y, z, room = nextTile()
            if x == nil then finished = true; return true, state end
            if state.tiles >= budget then state.truncated, finished = true, true; return true, state end
            state.tiles = state.tiles + 1
            -- (A generator of squares already in hand, Find.list, gives the square in place of its coordinates.)
            local square
            if type(x) == "number" then
                if not (skip and skip(x, y, z, room) == true) then square = cell:getGridSquare(x, y, z) or false end
            else square, x = x, nil end
            if square == false then
                state.unloaded = state.unloaded + 1
                if missing then missing(x, y, z, room) end
            elseif square and (not only or only(square, x, y, z, room) ~= false) then
                if not rules or Find.permitted(character, square, mode) then
                    if visit then visit(square, x, y, z, room) end
                else
                    state.denied = state.denied + 1
                    if denied then denied(square, x, y, z, room) end
                end
            end
            if over and over() then return false, state end
        end
        return false, state
    end
    return step, state
end

-- The loaded, free tile nearest the middle of [x1, x2) x [y1, y2) on a floor that the character could stand on, and how many of the
-- tiles are not loaded: best, unloaded. opts.mode (the safehouse rule), opts.only(square) false leaves a loaded square out,
-- opts.accept(square) false says it is no place to stand, opts.unloaded(x, y, z) false says an unloaded tile is no loss (open air
-- above loaded ground, for one feature's reading of it).
function Find.waypoint(character, x1, y1, x2, y2, z, opts)
    opts = opts or {}
    local cx, cy = (x1 + x2 - 1) / 2, (y1 + y2 - 1) / 2
    local best, score, unloaded = nil, nil, 0
    Find.sweep(character, {tiles = Find.rect(x1, y1, x2, y2, z), mode = opts.mode, only = opts.only,
        missing = function(x, y)
            if not opts.unloaded or opts.unloaded(x, y, z) then unloaded = unloaded + 1 end
        end,
        visit = function(square, x, y)
            if call(square, "isFree", false) ~= false and (not opts.accept or opts.accept(square)) then
                local value = (cx - x) ^ 2 + (cy - y) ^ 2
                if not score or value < score then best, score = square, value end
            end
        end})
    return best, unloaded
end

function Find.sweep(character, spec)
    local step, state = Find.scan(character, spec)
    while not step() do end
    return state
end

-- ------------------------------------------------------------------ what a square holds

local function isBag(item)
    return call(item, "getCategory") == "Container" or instance(item, "InventoryContainer")
end

-- (A scan reads thousands of squares: what a square holds is read by direct calls, one lookup each, where Safe.call would add
-- two protected calls to every one, and nothing is made for a square that holds none. A feature runs a scan inside its own guard.)
local function listOf(square, method)
    local read = square[method]
    return read and read(square) or nil
end

-- One container, once a square: told to the feature unless it was met already on this square or is locked to the character. What
-- it is is `info` (a table that is reused: it is the feature's to read while it is told, not to keep).
local info = {}
local function add(character, h, found, container, kind, a, b)
    if container and not (found and found[container]) and call(container, "isLockedToCharacter", character) ~= true then
        found = found or {}
        found[container] = true
        info.kind, info.object, info.body, info.vehicle, info.part, info.holder, info.world = kind, nil, nil, nil, nil, nil, nil
        if kind == "object" then info.object = a
        elseif kind == "corpse" then info.body = a
        elseif kind == "vehicle" then info.vehicle, info.part = a, b
        else info.holder, info.world = a, b end
        h.container(container, info)
    end
    return found
end

local EMPTY = {}

function Find.square(character, square, h)
    h = h or EMPTY
    local found
    local loot = h.loot
    if loot == nil then loot = Find.permitted(character, square, "loot") end
    local onObject, onContainer = h.object, loot and h.container
    local objects = h.objects ~= false and listOf(square, "getObjects") or nil
    for index = 0, (objects and objects:size() or 0) - 1 do
        local object = objects:get(index)
        if not (onObject and onObject(object, square) == true) and onContainer then
            local count = object.getContainerCount
            for slot = 0, (count and count(object) or 0) - 1 do
                found = add(character, h, found, object:getContainerByIndex(slot), "object", object)
            end
        end
    end
    if onContainer then
        local bodies = listOf(square, "getStaticMovingObjects")
        for index = 0, (bodies and bodies:size() or 0) - 1 do
            local body = bodies:get(index)
            if Find.safeCorpse(body, h.animals) then found = add(character, h, found, call(body, "getContainer"), "corpse", body) end
        end
    end
    local cars
    if h.vehicles then cars = h.vehicles(square)
    elseif loot then
        local moving = listOf(square, "getMovingObjects")
        for index = 0, (moving and moving:size() or 0) - 1 do
            local vehicle = moving:get(index)
            if instance(vehicle, "BaseVehicle") then cars = cars or {}; cars[#cars + 1] = vehicle end
        end
    end
    for _, vehicle in ipairs(cars or EMPTY) do
        if not h.vehicle or h.vehicle(vehicle, square) ~= false then
            local function part(container, found_) found = add(character, h, found, container, "vehicle", vehicle, found_) end
            if h.parts then h.parts(vehicle, part, square)
            elseif onContainer then
                for slot = 0, (call(vehicle, "getPartCount") or 0) - 1 do
                    local piece = call(vehicle, "getPartByIndex", slot)
                    part(call(piece, "getItemContainer"), piece)
                end
            end
        end
    end
    if not loot then return end
    local ground = listOf(square, "getWorldObjects")
    for index = 0, (ground and ground:size() or 0) - 1 do
        local world = ground:get(index)
        local item = call(world, "getItem")
        if h.floor then h.floor(item, world) end
        if onContainer and isBag(item) then found = add(character, h, found, call(item, "getInventory"), "bag", item, world) end
    end
end

local function noCars() return nil end

-- What lies on a square: the pockets of a human body (not one about to get up), every item on the floor and what is in the bags
-- lying there, one level: visit(item, container, world, holder, body). container is nil for an item on the floor itself (world
-- is its world object); holder is the world object of the bag it is in, body the body whose pockets it is in.
function Find.lying(character, square, visit)
    Find.square(character, square, {loot = true, objects = false, vehicles = noCars,
        container = function(container, info)
            Find.contents(container, function(item) visit(item, container, nil, info.world, info.body) end)
        end,
        floor = function(item, world) if item then visit(item, nil, world) end end})
end

-- Each loaded, permitted square within a radius on the character's floor and in its building (nobody crosses the street for a
-- bed), the circle's columns first: visit(square, dx, dy). openAir: the open air counts too, and from outdoors any building
-- nearby (the grill in the yard, the kitchen through the back door).
function Find.around(character, radius, visit, openAir)
    local here = standing(character)
    if not here then return end
    local x0, y0, z = here:getX(), here:getY(), here:getZ()
    local building = here.getBuilding and here:getBuilding()
    Find.sweep(character, {tiles = Find.disc(x0, y0, z, radius),
        only = function(square)
            local inside = square.getBuilding and square:getBuilding()
            return inside == building or (openAir == true and (building == nil or inside == nil))
        end,
        visit = function(square, x, y) visit(square, x - x0, y - y0) end})
end

function Find.contents(container, visit, bags)
    local visited, seen, pending, cursor = {}, {}, {container}, 1
    while cursor <= #pending do
        local source = pending[cursor]
        cursor = cursor + 1
        if source and not visited[source] then
            visited[source] = true
            local items = call(source, "getItems")
            for index = 0, size(items) - 1 do
                local item = at(items, index)
                local id = call(item, "getID")
                id = id ~= nil and tostring(id) or nil
                if item and not seen[id or item] then
                    seen[id or item] = true
                    visit(item, source, id)
                    if bags and isBag(item) then pending[#pending + 1] = call(item, "getInventory") end
                end
            end
        end
    end
    return pending
end

function Find.state(container)
    if call(container, "isExplored") == false then return "unknown" end
    if size(call(container, "getItems")) == 0 then return "empty" end
    return "stocked"
end

-- ------------------------------------------------------------------ the loot window's list

local STALE_MS, ARRIVING_MS = 30000, 1000
local refreshed = {}  -- by player number: a character is never kept

function Find.pane(character, opts)
    local index = call(character, "getPlayerNum")
    local loot = getPlayerLoot and getPlayerLoot(index)
    if opts and opts.refresh then
        if not (getPlayerInventory and getPlayerInventory(index)) or not loot then return nil end
        local now, square = getTimestampMs(), standing(character)
        local previous = refreshed[index]
        if not previous or previous.square ~= square or now < previous.time
                or now - previous.time >= (opts.refresh == "arriving" and ARRIVING_MS or STALE_MS) then
            loot:refreshBackpacks()
            refreshed[index] = {square = square, time = now}
        end
    end
    return ISInventoryPaneContextMenu and ISInventoryPaneContextMenu.getContainers(character) or nil
end

return Find
