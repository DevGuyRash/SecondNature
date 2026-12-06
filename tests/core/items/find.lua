-- Items/Find: what the character may touch and which containers a square holds. Expected values are the rules of the
-- service's header: the safehouse rules are a multiplayer rule and decide by what is asked (taking needs both interact and
-- loot); a body about to get up is no container; a container is unknown until the game has explored it, empty when explored with
-- nothing in it; each container and item is met once.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Find = S.fresh "SecondNature/Core/Items/Find"

local client = false
function isClient() return client end
function instanceof(object, kind) return type(object) == "table" and object.kind == kind end
local me = {}

-- permitted: single player allows all; a client asks the game. Build 42's rule (SafeHouse.isSafehouseAllowInteract/Loot): a member
-- may interact; loot is allowed to everyone when the server's SafehouseAllowLoot is on, and to members alone when it is off.
local lootEveryone = false
SafeHouse = {isSafehouseAllowInteract = function(_, who) return who.member == true end,
    isSafehouseAllowLoot = function(_, who) return lootEveryone or who.member == true end}
local square = {}
local member, outsider = {member = true}, {member = false}
S.check(Find.permitted(outsider, square) and Find.permitted(outsider, square, "loot"), "single player has no safehouses")
S.eq(Find.permitted(member, nil), false, "taking needs a square")
S.check(Find.permitted(member, nil, "loot"), "the loot window's own rule is the game's yes for no square")
client = true
for _, everyone in ipairs({false, true}) do
    lootEveryone = everyone
    S.check(Find.permitted(member, square) and Find.permitted(member, square, "interact") and Find.permitted(member, square, "loot"), "a member may do all (loot for everyone: " .. tostring(everyone) .. ")")
end
lootEveryone = false
S.eq(Find.permitted(outsider, square), false, "an outsider may not take")
S.eq(Find.permitted(outsider, square, "interact"), false, "nor interact")
S.eq(Find.permitted(outsider, square, "loot"), false, "nor loot, with loot for members only")
lootEveryone = true
S.eq(Find.permitted(outsider, square), false, "with loot for everyone an outsider still may not take, which needs interact too")
S.eq(Find.permitted(outsider, square, "interact"), false, "nor interact")
S.check(Find.permitted(outsider, square, "loot"), "but may loot")
SafeHouse = nil
S.eq(Find.permitted(member, square), false, "a client without the game's rules to ask refuses")
S.eq(Find.permitted(member, square, "loot"), false, "for the loot window's rule too")
client = false

-- safeCorpse: a human body that is not fake dead and is not reanimating.
local function body(fields)
    local b = {kind = "IsoDeadBody"}
    b.isAnimal = function() return fields.animal == true end
    b.isFakeDead = function() return fields.fake == true end
    b.getReanimateTime = function() return fields.rising or -1 end
    b.getContainer = function() return fields.container end
    return b
end
S.check(Find.safeCorpse(body({})), "a dead body")
S.check(not Find.safeCorpse(body({animal = true})), "not an animal's")
S.check(not Find.safeCorpse(body({fake = true})), "not one that is only playing dead")
S.check(not Find.safeCorpse(body({rising = 4})), "not one that is about to get up")
S.check(not Find.safeCorpse({kind = "IsoZombie"}), "not a living one")

-- containers on a square, once each, locked ones not, in the order objects, bodies, cars, bags.
local function list(values)
    return {size = function() return #values end, get = function(_, i) return values[i + 1] end}
end
local function container(name, locked) return {name = name, isLockedToCharacter = function() return locked == true end} end
local shelf, crate, locked = container("shelf"), container("crate"), container("locked", true)
local object = {getContainerCount = function() return 3 end, getContainerByIndex = function(_, i) return ({shelf, crate, locked})[i + 1] end}
local safe, unsafe, animalBox = container("body"), container("rising body"), container("animal body")
local seat, trunk = container("seat"), container("trunk")
local car = {kind = "BaseVehicle", getPartCount = function() return 2 end,
    getPartByIndex = function(_, i) local p = ({{c = seat}, {c = trunk}})[i + 1]; p.getItemContainer = function() return p.c end; return p end}
local bagItem = {getCategory = function() return "Container" end, inventory = container("floor bag")}
function bagItem:getInventory() return self.inventory end
local pebble = {getCategory = function() return "Junk" end}
local function lying(held) return {getItem = function() return held end} end
local square = {
    getObjects = function() return list({object}) end,
    getStaticMovingObjects = function() return list({body({container = safe}), body({container = unsafe, rising = 3}), body({container = animalBox, animal = true})}) end,
    getMovingObjects = function() return list({car, {kind = "IsoZombie"}}) end,
    getWorldObjects = function() return list({lying(bagItem), lying(pebble), lying(nil)}) end}
local seen, kinds, cars, floor = {}, {}, 0, {}
local function read(h)
    seen, kinds, cars, floor = {}, {}, 0, {}
    h.container = h.container or function(c, info) seen[#seen + 1] = c.name; kinds[#kinds + 1] = info.kind end
    Find.square(me, square, h)
end
read({loot = true, animals = true, vehicle = function(v) cars = cars + 1; S.eq(v, car, "the car is told of") end})
S.eq(table.concat(seen, ","), "shelf,crate,body,animal body,seat,trunk,floor bag", "every container once, objects then bodies (an animal's too when asked, not one about to get up) then cars then bags")
S.eq(table.concat(kinds, ","), "object,object,corpse,corpse,vehicle,vehicle,bag", "and what each is")
S.eq(cars, 1, "the car is told of once")
read({loot = true})
S.eq(table.concat(seen, ","), "shelf,crate,body,seat,trunk,floor bag", "a human body's, not an animal's, unless the feature asks for animals")
-- A feature with rules of its own for a car's parts takes them over, and says which cars (a car may be left out).
read({loot = true, parts = function(v, give) S.eq(v, car, "its car"); give(trunk, {}); give(trunk, {}) end})
S.eq(table.concat(seen, ","), "shelf,crate,body,trunk,floor bag", "only the parts it gives, each once")
read({loot = true, vehicle = function() return false end})
S.eq(table.concat(seen, ","), "shelf,crate,body,floor bag", "a car it leaves out is not read")
read({loot = true, vehicles = function() return nil end})
S.eq(table.concat(seen, ","), "shelf,crate,body,floor bag", "nor one it says there is none of")
read({loot = true, objects = false})
S.eq(table.concat(seen, ","), "body,seat,trunk,floor bag", "the objects can be left out")
-- Everything lying on the floor is told, before the bag it may be.
local order = {}
Find.square(me, square, {loot = true, floor = function(item) order[#order + 1] = item == bagItem and "bag" or item == pebble and "pebble" or "nothing" end,
    container = function(c) order[#order + 1] = c.name end})
S.eq(table.concat(order, ","), "shelf,crate,body,seat,trunk,bag,floor bag,pebble,nothing", "an item then its container, the objects first")
-- Without the loot rule only the objects are told of.
local told = {}
Find.square(me, square, {loot = false, object = function(o) told[#told + 1] = o end, container = function(c) seen[#seen + 1] = "!" .. c.name end,
    floor = function() told[#told + 1] = "floor" end})
S.eq(#told, 1, "the objects only")
-- An object it says to leave out has no containers read.
seen = {}
Find.square(me, square, {loot = true, object = function() return true end, container = function(c) seen[#seen + 1] = c.name end})
S.eq(table.concat(seen, ","), "body,seat,trunk,floor bag", "the objects it left out hold nothing")
-- The loot rule is asked when it is not known.
client = true
SafeHouse = {isSafehouseAllowInteract = function() return true end, isSafehouseAllowLoot = function() return false end}
seen = {}
Find.square(me, square, {container = function(c) seen[#seen + 1] = c.name end})
S.eq(#seen, 0, "no loot there: no containers")
SafeHouse = nil
client = false
-- A container reached twice (the same bag in two lists) is met once.
local twice = {getObjects = function() return list({object, object}) end, getStaticMovingObjects = function() return list({}) end,
    getMovingObjects = function() return list({}) end, getWorldObjects = function() return list({}) end}
seen = {}
Find.square(me, twice, {loot = true, container = function(c) seen[#seen + 1] = c.name end})
S.eq(table.concat(seen, ","), "shelf,crate", "twice is once")

-- contents: each item once, bags too when asked, and the containers read.
local function item(id, inner)
    local thing = {id = id, inner = inner, getID = function(self) return self.id end}
    thing.getCategory = function() return inner and "Container" or "Junk" end
    if inner then thing.getInventory = function(self) return self.inner end end
    return thing
end
local function holds(...) local items = {...}; return {getItems = function() return list(items) end} end
local deep = holds(item(3), item(4))
local pack = holds(item(2, deep), item(1))
local main = holds(item(5, pack), item(1))
local order, read = {}, nil
read = Find.contents(main, function(thing, source, id) order[#order + 1] = id .. (source == main and "m" or source == pack and "p" or "d") end, true)
S.eq(table.concat(order, ","), "5m,1m,2p,3d,4d", "outermost first, bags after, an id met again (item 1 in two places) not twice")
S.eq(#read, 3, "three containers read")
order = {}
Find.contents(main, function(thing, _, id) order[#order + 1] = id end, false)
S.eq(table.concat(order, ","), "5,1", "without bags only the container's own")

-- state.
S.eq(Find.state({isExplored = function() return false end, getItems = function() return list({}) end}), "unknown", "not yet explored")
S.eq(Find.state({isExplored = function() return true end, getItems = function() return list({}) end}), "empty", "explored with nothing in it")
S.eq(Find.state({isExplored = function() return true end, getItems = function() return list({1}) end}), "stocked", "explored with something")
S.pass("items/find")
