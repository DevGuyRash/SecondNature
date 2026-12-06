-- Capacity: what a character can carry and what a container takes. Two limits are the game's, and they are not the same:
--   * the hard limit: ItemContainer.hasRoomFor against the main inventory's effective capacity (50, 65 for the Organized
--     trait). Past it the game refuses a pick-up, or (a craft's products, a part taken off a car) puts the item on the floor
--     under the character instead.
--   * what the character can carry: getMaxWeight. Past it the Heavy Load moodle rises (Capacity.HEAVY_LINES, as a share of it:
--     1, 1.25, 1.5, 1.75), and at its third tier (Capacity.STRAIN, 1.5 times what can be carried) the hands and arms lose
--     health, so work that carries things stays under it.
-- A bag changes what its contents weigh: a worn or attached bag counts less (its weight reduction, or the hotbar's reduced
-- weight), which is the carry factor of a container.
--
--   Capacity.room(character, container, what)        -> the game's own hasRoomFor (an item or a weight) for any container: true,
--                                                       false, or nil when it could not be asked
--   Capacity.limit(character, container)             -> what a container may hold (its effective capacity for this character),
--                                                       nil when unknown
--   Capacity.used(container)                         -> what it holds now, 0 when unknown
--   Capacity.space(character, container, rounded, signed) -> what is left (never below 0 unless `signed`: an over-full bag is negative); `rounded` reads the weight as the game does
--                                                       when it checks for room (to hundredths)
--   Capacity.FLOOR, Capacity.onFloor(square)         -> what a square's floor holds (50), and the weight lying there now
--   Capacity.unlimited(character)                    -> whether carry is unlimited (a cheat)
--   Capacity.maxWeight(character)                    -> what the character can carry, 0 when unknown
--   Capacity.carried(character)                      -> the weight the moodle counts (getInventoryWeight)
--   Capacity.under(character)                        -> whether the character is carrying less than it can
--   Capacity.load(character)                         -> the main inventory's weight and its hard limit (math.huge: unlimited)
--   Capacity.strains(character, load)                -> whether `load` is in the tier that hurts
--   Capacity.fits(character, weight, heavy, freed)   -> true, or false and "room" (the game would refuse or drop it) or
--                                                       "load" (with `heavy`: past what can be carried); `freed` is what
--                                                       would be set down first
--   Capacity.factor(character, container)            -> the share of an item's weight that counts while it is in the
--                                                       container (1 outside the character's bags)
--   Capacity.delta(character, item, destination)     -> the weight the carried total gains when `item` moves into
--                                                       `destination` (0 when the destination is not carried)
--   Capacity.takes(character, container, item)       -> true, or nil and "inside" / "allowed" / "capacity": whether the
--                                                       container may hold it and has the room (an item is not put into
--                                                       itself)
--   Capacity.accepts(character, item, source, destination) -> whether the server would take the move (it compares exact
--                                                       weights where hasRoomFor rounds, and refuses in silence)
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"

local call = Safe.call
local Capacity = {}

Capacity.HEAVY_LINES = {1, 1.25, 1.5, 1.75}
-- A square's floor holds this much weight (ISDropWorldItemAction:isValid).
Capacity.FLOOR = 50

-- What lies on a square's floor, by weight (the game's own total).
function Capacity.onFloor(square)
    return square and Num.of(call(square, "getTotalWeightOfItemsOnFloor"), 0) or 0
end
Capacity.STRAIN = 1.5

function Capacity.room(character, container, what)
    -- (The game's transfer to a floor container asks nothing: it puts the item down, ISInventoryTransferAction:isValid.)
    if call(container, "getType") == "floor" then return true end
    return call(container, "hasRoomFor", character, what)
end

function Capacity.limit(character, container)
    local limit = call(container, "getEffectiveCapacity", character)
    return limit ~= nil and Num.of(limit, 0) or nil
end

function Capacity.used(container)
    return Num.of(call(container, "getCapacityWeight"), 0)
end

function Capacity.space(character, container, rounded, signed)
    local used = Capacity.used(container)
    if rounded then used = math.floor(used * 100 + 0.5) / 100 end
    local space = (Capacity.limit(character, container) or 0) - used
    return signed and space or math.max(0, space)
end

function Capacity.unlimited(character)
    return Safe.read(function() return character:isUnlimitedCarry() end, false) == true
end

function Capacity.maxWeight(character)
    return Num.of(Safe.read(function() return character:getMaxWeight() end, 0), 0)
end

function Capacity.carried(character)
    return Num.of(Safe.read(function() return character:getInventoryWeight() end, 0), 0)
end

function Capacity.under(character)
    local limit = Capacity.maxWeight(character)
    return limit <= 0 or Capacity.carried(character) < limit
end

function Capacity.load(character)
    local inventory = character:getInventory()
    local maximum = Capacity.unlimited(character) and math.huge or inventory:getEffectiveCapacity(character)
    return Capacity.used(inventory), maximum
end

function Capacity.strains(character, load)
    if Capacity.unlimited(character) then return false end
    local max = Capacity.maxWeight(character)
    return max > 0 and load >= max * Capacity.STRAIN
end

function Capacity.fits(character, weight, heavy, freed)
    if Capacity.unlimited(character) then return true end
    local inventory = Safe.read(function() return character:getInventory() end, nil)
    if not inventory then return false, "room" end
    freed = freed or 0
    -- The game's own check (carried weight plus this within the effective capacity); with bags set down, that much less.
    if Safe.read(function() return inventory:hasRoomFor(character, weight - freed) end, false) ~= true then return false, "room" end
    if heavy then
        local max = Capacity.maxWeight(character)
        if max > 0 and Capacity.carried(character) - freed + weight > max + 0.001 then return false, "load" end
    end
    return true
end

function Capacity.factor(character, container)
    local inventory, seen = call(character, "getInventory"), {}
    while container and container ~= inventory and not seen[container] do
        seen[container] = true
        local bag = call(container, "getContainingItem")
        if not bag then return 1 end
        local parent = call(bag, "getContainer")
        if parent == inventory then
            local equipped = call(character, "isEquipped", bag) == true
            if (call(bag, "getAttachedSlot") or -1) >= 0 and not equipped then
                local raw, attached = call(bag, "getUnequippedWeight"), call(bag, "getHotbarEquippedWeight")
                return raw and raw > 0 and attached and math.max(0, attached / raw) or 1
            end
            if equipped or call(bag, "isFakeEquipped", character) == true then
                return math.max(0, 1 - (call(bag, "getWeightReduction") or 0) / 100)
            end
            return 1
        end
        container = parent
    end
    return 1
end

function Capacity.delta(character, item, destination)
    if not ContainerKey.owns(character, destination) then return 0 end
    local source = call(item, "getContainer")
    local previous = ContainerKey.owns(character, source) and Capacity.factor(character, source) or 0
    return math.max(0, call(item, "getUnequippedWeight") or 0) * (Capacity.factor(character, destination) - previous)
end

function Capacity.takes(character, container, item)
    if call(container, "isInside", item) then return nil, "inside" end
    if not call(container, "isItemAllowed", item) then return nil, "allowed" end
    -- The floor holds 50 a tile; the game picks one with room.
    if call(container, "getType") ~= "floor" and not call(container, "hasRoomFor", character, item) then return nil, "capacity" end
    return true
end

function Capacity.accepts(character, item, source, destination)
    if not isClient() or type(isItemTransactionConsistent) ~= "function" then return true end
    return isItemTransactionConsistent(item, source, destination, nil, character) == true
end

return Capacity
