-- Items/Capacity: the hard limit (ItemContainer.hasRoomFor against the effective capacity), what the character can carry
-- (getMaxWeight, Heavy Load from the share 1 and its damaging third tier at 1.5), the carry factor of worn and attached bags and
-- what a container takes. Expected values are worked out by hand from those rules.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Capacity = S.fresh "SecondNature/Core/Items/Capacity"

-- The game's room check: what is carried plus this, within the effective capacity.
local function inventory(carried, effective)
    local inv = {carried = carried, effective = effective}
    function inv:getEffectiveCapacity() return self.effective end
    function inv:getCapacityWeight() return self.carried end
    function inv:hasRoomFor(_, weight)
        if type(weight) == "table" then weight = weight:getUnequippedWeight() end
        return self.carried + weight <= self.effective
    end
    function inv:getOutermostContainer() return self end
    function inv:getType() return "none" end
    return inv
end
local function character(carried, effective, max)
    local c = {inv = inventory(carried, effective), max = max, held = carried, equipped = {}}
    function c:getInventory() return self.inv end
    function c:getMaxWeight() return self.max end
    function c:getInventoryWeight() return self.held end
    function c:isUnlimitedCarry() return self.unlimited == true end
    function c:isEquipped(item) return self.equipped[item] == true end
    return c
end

-- load, under, strains: Heavy Load's lines and its damaging third tier.
local me = character(40, 50, 10)
local weight, hard = Capacity.load(me)
S.eq(weight, 40, "the inventory's weight"); S.eq(hard, 50, "and its hard limit")
S.eq(Capacity.HEAVY_LINES[3], 1.5, "the third Heavy Load line")
S.eq(Capacity.STRAIN, 1.5, "is where it hurts")
S.check(not Capacity.strains(me, 14.99), "just under 1.5 times 10 is no strain")
S.check(Capacity.strains(me, 15), "at 1.5 times 10 it hurts")
me.held = 9.99
S.check(Capacity.under(me), "9.99 of 10 is under what can be carried")
me.held = 10
S.check(not Capacity.under(me), "10 of 10 is not under")
local unknown = character(0, 50, 0)
S.check(Capacity.under(unknown), "an unknown limit is no limit")
me.unlimited = true
S.check(not Capacity.strains(me, 1000), "unlimited carry never strains")
local _, none = Capacity.load(me)
S.eq(none, math.huge, "and has no hard limit")
S.check(Capacity.fits(me, 1000, true), "and fits anything")
me.unlimited = nil

-- fits: room against the hard limit, then (heavy) against what can be carried; `freed` is set down first.
local c = character(40, 50, 8)
c.held = 5
S.check(Capacity.fits(c, 5), "10 more on 40 of 50 fits")
local ok, why = Capacity.fits(c, 15)
S.eq(ok, false, "15 more on 40 of 50 does not"); S.eq(why, "room", "for want of room")
S.check(Capacity.fits(c, 15, nil, 10), "with 10 set down first, it does")
S.check(Capacity.fits(c, 3, true), "3 more on 5 carried is within the 8 that can be carried")
ok, why = Capacity.fits(c, 4, true)
S.eq(ok, false, "4 more on 5 carried is past 8"); S.eq(why, "load", "for want of strength")
S.check(Capacity.fits(c, 4, true, 3), "with 3 set down first it is 6")
S.check(Capacity.fits(c, 4), "and without `heavy` the load is not asked")
S.eq(Capacity.fits({}, 1), false, "a character with no inventory has no room")

-- factor: a worn bag counts its contents at their reduced weight, an attached one at its hotbar weight, a carried one in full.
local function bag(parent, fields)
    local item = {parent = parent, fields = fields}
    function item:getContainer() return self.parent end
    function item:getAttachedSlot() return self.fields.slot or -1 end
    function item:getUnequippedWeight() return self.fields.raw or 0 end
    function item:getHotbarEquippedWeight() return self.fields.hotbar or 0 end
    function item:getWeightReduction() return self.fields.reduction or 0 end
    function item:isFakeEquipped() return self.fields.ring == true end
    local inside = {holder = item}
    function inside:getContainingItem() return self.holder end
    function inside:getOutermostContainer() return c.inv end
    function inside:getType() return "bag" end
    return item, inside
end
local worn, wornInside = bag(c.inv, {reduction = 20})
c.equipped[worn] = true
S.eq(Capacity.factor(c, wornInside), 0.8, "a worn bag with 20 percent off")
local nestedItem, nestedInside = bag(wornInside, {})
S.eq(Capacity.factor(c, nestedInside), 0.8, "a bag in it counts as the worn one does")
local loose, looseInside = bag(c.inv, {reduction = 20})
S.eq(Capacity.factor(c, looseInside), 1, "a carried bag that is not worn is in full")
local hung, hungInside = bag(c.inv, {slot = 1, raw = 4, hotbar = 2})
S.eq(Capacity.factor(c, hungInside), 0.5, "an attached bag counts its hotbar weight over its own")
local ring, ringInside = bag(c.inv, {ring = true, reduction = 50})
S.eq(Capacity.factor(c, ringInside), 0.5, "a key ring counts as worn")
S.eq(Capacity.factor(c, c.inv), 1, "the main inventory is in full")
S.eq(Capacity.factor(c, {getContainingItem = function() end}), 1, "so is a container that is no bag")
S.eq(Capacity.factor(c, nil), 1, "and nothing")

-- delta: what the carried total gains by a move: 2 weighs 1.6 in the worn bag, 2 from the main inventory to it is 0.4 less,
-- and into a container the character does not carry it is nothing.
local function thing(weight, container) return {getUnequippedWeight = function() return weight end, getContainer = function() return container end} end
local floor = {getOutermostContainer = function(self) return self end, getType = function() return "floor" end}
S.eq(Capacity.delta(c, thing(2, floor), wornInside), 1.6, "from the floor into the worn bag")
S.eq(math.floor(Capacity.delta(c, thing(2, c.inv), wornInside) * 1000 + 0.5) / 1000, -0.4, "from the inventory into it")
S.eq(Capacity.delta(c, thing(2, wornInside), floor), 0, "out onto the floor")

-- takes: a container does not take itself or what it will not allow, nor more than its room; the floor has no room to ask.
local function container(opts)
    local box = {kind = opts.kind or "crate"}
    function box:isInside() return opts.inside == true end
    function box:isItemAllowed() return opts.allowed ~= false end
    function box:hasRoomFor() return opts.room ~= false end
    function box:getType() return self.kind end
    return box
end
S.eq(Capacity.takes(c, container({}), {}), true, "a container with room")
local _, reason = Capacity.takes(c, container({inside = true}), {})
S.eq(reason, "inside", "not into itself")
_, reason = Capacity.takes(c, container({allowed = false}), {})
S.eq(reason, "allowed", "not what it will not allow")
_, reason = Capacity.takes(c, container({room = false}), {})
S.eq(reason, "capacity", "not past its room")
S.eq(Capacity.takes(c, container({room = false, kind = "floor"}), {}), true, "the floor has no room to ask")

-- accepts: a server compares exact weights; single player and a client without the game's check ask nothing.
isClient = function() return false end
S.check(Capacity.accepts(c, {}, nil, nil), "single player accepts")
isClient = function() return true end
isItemTransactionConsistent = nil
S.check(Capacity.accepts(c, {}, nil, nil), "a client without the check accepts")
isItemTransactionConsistent = function() return false end
S.eq(Capacity.accepts(c, {}, nil, nil), false, "a server that refuses")
isItemTransactionConsistent = function(_, _, _, _, who) return who == c end
S.check(Capacity.accepts(c, {}, nil, nil), "and one that agrees, asked for this character")
isClient, isItemTransactionConsistent = nil, nil

-- room asks the game for any container but the floor, which has no limit; space is signed for the one that holds more than it may.
do
    local full = {getType = function() return "crate" end, hasRoomFor = function() return false end,
        getEffectiveCapacity = function() return 10 end, getCapacityWeight = function() return 12.004 end}
    S.eq(Capacity.room(c, full, {}), false, "a full crate has no room")
    S.eq(Capacity.room(c, {getType = function() return "floor" end, hasRoomFor = function() return false end}, {}), true, "the floor is never asked")
    S.eq(Capacity.space(c, full), 0, "an over-full bag has nothing left")
    S.eq(Capacity.space(c, full, true, true), -2, "or, signed and rounded as the game rounds, 10 - 12 = -2")
end
S.pass("items/capacity")
