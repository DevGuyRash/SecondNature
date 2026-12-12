-- The places a local survivor was seen to leave particular items. A sighting, never
-- a permanent supply: world cleanup, another player or a moving vehicle can change it.
-- Only pending observations keep game objects; history contains plain data.
local Body = require "SecondNature/Core/Body/Body"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Num = require "SecondNature/Core/Lang/Num"
local Places = require "SecondNature/Core/World/Places"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"
local Watch = require "SecondNature/Core/Items/Watch"

local Locations = {}
local HISTORY = 128

-- A local flag alone can outlive a slot change. Never open a remote inventory.
function Locations.seat(player)
    if Safe.call(player, "isLocalPlayer") ~= true then return nil end
    local slot = Num.of(Safe.call(player, "getPlayerNum"))
    if slot and slot >= 0 and Safe.try(getSpecificPlayer, slot) == player then return slot end
end

-- False is a readable absence, nil an invalid target. A prior occupant under
-- the same ID or a square that has unloaded cannot serve as a new arrival.
local function atTarget(entry)
    local id, box = entry.row.id, entry.box
    if box then
        local player, square = entry.body.character, entry.squares[1]
        if not Places.loaded(square) or ContainerKey.owns(player, box) or not ContainerKey.valid(player, box)
                or ContainerKey.square(box) ~= square or ContainerKey.of(player, box) ~= entry.row.container then return nil end
        local item = box:getItemWithID(id)
        if not item then return false end
        if Watch.holds(box, item) then return item, square end
        return nil
    end
    -- The inventory pane's temporary floor container does not say where the item really is.
    local found, at
    for _, square in ipairs(entry.squares) do
        if not Places.loaded(square) then return nil end
        local worlds = square:getWorldObjects()
        for i = 0, worlds:size() - 1 do
            local world = worlds:get(i)
            local item = world and world:getItem()
            if item and Num.of(item:getID()) == id then
                if found or world:getSquare() ~= square or item:getWorldItem() ~= world then return nil end
                found, at = item, square
            end
        end
    end
    return found or false, at
end

-- Capture a carried item and an empty slot for its ID at a known target, not a location.
function Locations.expect(player, item, source, squares, box)
    if not Locations.seat(player) or not ContainerKey.owns(player, source) or not Watch.holds(source, item) then return nil end
    local id, kind = Num.of(item:getID()), item:getFullType()
    if not id or type(kind) ~= "string" or kind == "" then return nil end
    local key
    if box then
        if ContainerKey.owns(player, box) or not ContainerKey.valid(player, box) then return nil end
        key = ContainerKey.of(player, box)
        if not key then return nil end
        squares = {ContainerKey.square(box)}
    end
    if not squares or not squares[1] then return nil end
    local entry = {body = Body.of(player), item = item, source = source, box = box, squares = squares,
        row = {id = id, item = kind, location = box and "container" or "floor", container = key}}
    if atTarget(entry) == false then return entry end
end

-- IsoGridSquare checks the full type and the part before the first underscore.
-- A placement request alone cannot establish that the arriving object was exempted.
local function cleanup(row, item)
    local exempt = Safe.call(Safe.call(item, "getWorldItem"), "isIgnoreRemoveSandbox")
    if exempt == true then return "exempt" end
    local options = Safe.try(getSandboxOptions)
    local hours = Num.of(Safe.call(Safe.call(options, "getOptionByName", "HoursForWorldItemRemoval"), "getValue"))
    local inverse = Safe.call(Safe.call(options, "getOptionByName", "ItemRemovalListBlacklistToggle"), "getValue")
    if hours and hours <= 0 then return "disabled" end
    if exempt ~= false or not hours or type(inverse) ~= "boolean" then return row.cleanup end
    local listed = Safe.call(options, "worldItemRemovalListContains", row.item)
    local base = row.item:match("^([^_]+)_")
    local family = listed
    if base then family = Safe.call(options, "worldItemRemovalListContains", base) end
    if type(listed) ~= "boolean" or type(family) ~= "boolean" then return row.cleanup end
    if listed ~= inverse or family ~= inverse then
        row.removalHours = hours
        return "eligible"
    end
    return "outside_policy"
end

-- Return the observation once, after both sides agree. In MP a replica may replace
-- the object; in SP a different object with the same ID is not evidence.
function Locations.confirm(entry, scan, replacement)
    local body, row = entry.body, entry.row
    local player = body.character
    if entry.seen or Body.known(player) ~= body or Locations.seat(player) ~= body.num then return nil end
    -- A stock single-player placement can replace the lit object in the action.
    -- Accept only that exact replacement, never a nearby object of a similar type.
    if replacement and replacement ~= entry.item and row.action == "drop" and not Safe.try(isClient) then
        local id, kind = Num.of(replacement:getID()), replacement:getFullType()
        if not id or not kind or entry.source:contains(entry.item) then return nil end
        row.originalId, row.originalItem = row.id, row.item
        row.id, row.item, entry.item = id, kind, replacement
    end
    local arrived, square = atTarget(entry)
    if not arrived or Num.of(arrived:getID()) ~= row.id or arrived:getFullType() ~= row.item
            or (arrived ~= entry.item and not Safe.try(isClient)) then return nil end
    if not ContainerKey.owns(player, entry.source) or entry.source:contains(entry.item) then return nil end
    -- One carried scan for the whole batch, only once something has actually arrived.
    scan = scan or {}
    if not scan.ids then scan.ids = Watch.ids(player, "carried", scan) end
    if scan.incomplete or scan.ids[row.id] or scan.ids[row.originalId] then return nil end
    row.x, row.y, row.z = Num.of(square:getX()), Num.of(square:getY()), Num.of(square:getZ())
    if not row.x or not row.y or not row.z then return nil end
    if not entry.box then row.cleanup = cleanup(row, arrived) end
    local history = body.itemLocations or {}
    body.itemLocations, entry.seen = history, true
    history[#history + 1] = Tables.shallow(row)
    if #history > HISTORY then table.remove(history, 1) end
    return row
end

function Locations.recent(player, query)
    local body, rows = Body.known(player), {}
    if not (body and body.itemLocations and Locations.seat(player) == body.num) then return rows end
    for i = #body.itemLocations, 1, -1 do
        local row = body.itemLocations[i]
        if query == nil or row.id == query or row.item == query then rows[#rows + 1] = Tables.shallow(row) end
    end
    return rows
end

return Locations
