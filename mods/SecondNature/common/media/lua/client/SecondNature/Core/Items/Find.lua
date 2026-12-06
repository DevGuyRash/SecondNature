-- Find: what the character may touch and where the things are, walked the same way for every feature. A search is a walk over
-- squares (the scope: what is in reach, a room, a floor, a building, an area, from Core/World/Places; the walk and its budgets
-- are the feature's) and on each square the same things hold: the safehouse rules say whether it may be used, the containers
-- on it are the objects' own, a body's (never one that is about to get up), a bag lying on the floor and a car's storage, and a
-- container is unknown until the game has explored it (only the game's own adjacent interaction may request or generate its
-- contents), empty once explored with nothing in it and otherwise stocked. In multiplayer too, a container that has streamed in
-- explored with its contents is empty when it has none. What the features add on top (what counts as food, a label, a
-- budget, which car doors may be opened) is theirs.
--
--   Find.permitted(character, square, mode)   whether the safehouse rules allow it: "take" (the default; the survivor may
--                                             interact and loot: what taking or using something needs), "interact" (no
--                                             taking), "loot" (the loot window's own rule: only looting). Everything is
--                                             allowed outside multiplayer
--   Find.safeCorpse(body[, animals])          a human body that is not about to get up (not fake dead, not reanimating); with
--                                             `animals` an animal's too (Find.containers lists those)
--   Find.containers(character, square, visit, opts)
--                                             visit(container, info) for the containers on a square, once each, none that is
--                                             locked to the character: its objects' (info.kind "object"), a body's ("corpse",
--                                             info.body), a bag lying there ("bag", info.holder is the bag) and a car's storage
--                                             ("vehicle", info.vehicle, info.part). Objects first, then bodies, then cars, then
--                                             bags. opts.vehicle(vehicle) is told of each car on the square first, and
--                                             opts.parts(vehicle, visit) may take the car's parts over (to apply its own rules)
--   Find.contents(container, visit, bags)     visit(item, source, id) for the items of a container, and (bags) of the bags in it
--                                             and theirs, each item once; returns the containers it read in order
--   Find.state(container)                     "unknown", "empty" or "stocked"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"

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

local function isBag(item)
    return call(item, "getCategory") == "Container" or instance(item, "InventoryContainer")
end

function Find.containers(character, square, visit, opts)
    opts = opts or {}
    local seen = {}
    local function add(container, info)
        if container and not seen[container] and call(container, "isLockedToCharacter", character) ~= true then
            seen[container] = true
            visit(container, info)
        end
    end
    local objects = call(square, "getObjects")
    for index = 0, size(objects) - 1 do
        local object = at(objects, index)
        for slot = 0, (call(object, "getContainerCount") or 0) - 1 do add(call(object, "getContainerByIndex", slot), {kind = "object", object = object}) end
    end
    local bodies = call(square, "getStaticMovingObjects")
    for index = 0, size(bodies) - 1 do
        local body = at(bodies, index)
        if Find.safeCorpse(body, true) then add(call(body, "getContainer"), {kind = "corpse", body = body}) end
    end
    local moving = call(square, "getMovingObjects")
    for index = 0, size(moving) - 1 do
        local vehicle = at(moving, index)
        if instance(vehicle, "BaseVehicle") then
            if opts.vehicle then opts.vehicle(vehicle) end
            local function part(container, part)
                add(container, {kind = "vehicle", vehicle = vehicle, part = part})
            end
            if opts.parts then opts.parts(vehicle, part)
            else
                for slot = 0, (call(vehicle, "getPartCount") or 0) - 1 do
                    local found = call(vehicle, "getPartByIndex", slot)
                    part(call(found, "getItemContainer"), found)
                end
            end
        end
    end
    local ground = call(square, "getWorldObjects")
    for index = 0, size(ground) - 1 do
        local item = call(at(ground, index), "getItem")
        if isBag(item) then add(call(item, "getInventory"), {kind = "bag", holder = item}) end
    end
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

return Find
