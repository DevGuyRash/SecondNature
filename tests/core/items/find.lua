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

-- permitted: single player allows all; a client asks the game, by what is asked.
SafeHouse = {isSafehouseAllowInteract = function(sq) return not sq.noInteract end, isSafehouseAllowLoot = function(sq) return not sq.noLoot end}
local free, noLoot, noInteract = {}, {noLoot = true}, {noInteract = true}
S.check(Find.permitted(me, noLoot) and Find.permitted(me, noInteract), "single player has no safehouses")
S.eq(Find.permitted(me, nil), false, "taking needs a square")
S.check(Find.permitted(me, nil, "loot"), "the loot window's own rule is the game's yes for no square")
client = true
S.check(Find.permitted(me, free), "an ordinary square")
S.eq(Find.permitted(me, noLoot), false, "taking needs loot")
S.eq(Find.permitted(me, noInteract), false, "and interact")
S.check(Find.permitted(me, noLoot, "interact"), "interact alone does not ask for loot")
S.eq(Find.permitted(me, noInteract, "interact"), false, "but asks for interact")
S.check(Find.permitted(me, noInteract, "loot"), "the loot window asks only for loot")
S.eq(Find.permitted(me, noLoot, "loot"), false, "and for that")
SafeHouse = nil
S.check(Find.permitted(me, free) and Find.permitted(me, free, "loot"), "a client without the game's rules to ask allows")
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
local safe, unsafe = container("body"), container("rising body")
local seat, trunk = container("seat"), container("trunk")
local car = {kind = "BaseVehicle", getPartCount = function() return 2 end,
    getPartByIndex = function(_, i) local p = ({{c = seat}, {c = trunk}})[i + 1]; p.getItemContainer = function() return p.c end; return p end}
local bagItem = {getCategory = function() return "Container" end, inventory = container("floor bag")}
function bagItem:getInventory() return self.inventory end
local pebble = {getCategory = function() return "Junk" end}
local square = {
    getObjects = function() return list({object}) end,
    getStaticMovingObjects = function() return list({body({container = safe}), body({container = unsafe, rising = 3})}) end,
    getMovingObjects = function() return list({car, {kind = "IsoZombie"}}) end,
    getWorldObjects = function() return list({{getItem = function() return bagItem end}, {getItem = function() return pebble end},
        {getItem = function() return nil end}}) end}
local seen, kinds, cars = {}, {}, 0
Find.containers(me, square, function(c, info) seen[#seen + 1] = c.name; kinds[#kinds + 1] = info.kind end, {vehicle = function(v) cars = cars + 1; S.eq(v, car, "the car is told of") end})
S.eq(table.concat(seen, ","), "shelf,crate,body,seat,trunk,floor bag", "every container once, objects then bodies then cars then bags")
S.eq(table.concat(kinds, ","), "object,object,corpse,vehicle,vehicle,bag", "and what each is")
S.eq(cars, 1, "the car is told of once")
-- A feature with rules of its own for a car's parts takes them over.
seen = {}
Find.containers(me, square, function(c) seen[#seen + 1] = c.name end,
    {parts = function(v, give) S.eq(v, car, "its car"); give(trunk, {}) ; give(trunk, {}) end})
S.eq(table.concat(seen, ","), "shelf,crate,body,trunk,floor bag", "only the parts it gives, each once")
-- A container reached twice (the same bag in two lists) is met once.
local twice = {getObjects = function() return list({object, object}) end, getStaticMovingObjects = function() return list({}) end,
    getMovingObjects = function() return list({}) end, getWorldObjects = function() return list({}) end}
seen = {}
Find.containers(me, twice, function(c) seen[#seen + 1] = c.name end)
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
