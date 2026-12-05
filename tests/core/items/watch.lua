-- Items/Watch: where an item is now, and what an action made. Expected values are the contract of the service's header: an item
-- is found by id wherever it now is (a multiplayer item can come back as a new object under the same id); what an action made is
-- what was not there before and the caller accepts, carried first, and on the character's own tile (where the game puts what
-- a full inventory cannot take) after it.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Watch = S.fresh "SecondNature/Core/Items/Watch"
local Log = require "SecondNature/Core/Runtime/Log"
Log.module("core"):setLevel("normal")

local squares = {}
function getCell() return {getGridSquare = function(_, x, y, z) return squares[x .. ":" .. y .. ":" .. z] end} end
local function list(values)
    return {size = function() return #values end, get = function(_, i) return values[i + 1] end}
end
local function container(items)
    local box = {items = items or {}}
    for _, thing in ipairs(box.items) do thing.holder = box end
    function box:getItems() return list(self.items) end
    function box:getItemWithID(id) for _, item in ipairs(self.items) do if item:getID() == id then return item end end end
    function box:contains(item) for _, x in ipairs(self.items) do if x == item then return true end end return false end
    return box
end
local function item(id, kind, inside)
    local thing = {id = id, kind = kind}
    function thing:getID() return self.id end
    function thing:getFullType() return self.kind end
    function thing:getContainer() return self.holder end
    if inside then thing.inner = inside; function thing:getInventory() return self.inner end end
    return thing
end
local function square(x, y, z, drops)
    local sq = {x = x, y = y, z = z, drops = drops or {}}
    function sq:getX() return self.x end
    function sq:getY() return self.y end
    function sq:getZ() return self.z end
    function sq:getWorldObjects()
        local objects = {}
        for index, thing in ipairs(self.drops) do objects[index] = {getItem = function() return thing end} end
        return list(objects)
    end
    squares[x .. ":" .. y .. ":" .. z] = sq
    return sq
end
local here = square(5, 5, 0)
local player = {main = container({}), at = here}
function player:getInventory() return self.main end
function player:getCurrentSquare() return self.at end
function player:getPrimaryHandItem() return self.primary end
function player:getSecondaryHandItem() return nil end

-- eachCarried: outermost first, into bags, until visit says so.
local inner = container({item(3, "Base.Spoon")})
local pack = item(2, "Base.Bag", inner)
player.main.items = {item(1, "Base.Axe"), pack}
local order = {}
Watch.eachCarried(player, function(thing, holder) order[#order + 1] = thing:getID() .. (holder == inner and "i" or "m") end)
S.eq(table.concat(order, ","), "1m,2m,3i", "the main inventory first, then the bag")
local stopped = Watch.eachCarried(player, function(thing) return thing:getID() == 2 end)
S.eq(stopped:getID(), 2, "visiting stops at the first yes")
local found, holder = Watch.findCarried(player, 3)
S.eq(found:getID(), 3, "an item in a bag is found by its id")
S.eq(holder, inner, "with its holder")
S.eq(Watch.findCarried(player, 99), nil, "an id that is not carried")

-- find: carried, then the containers given, then the ground beside.
local shelf = container({item(7, "Base.Pan")})
local lying = item(8, "Base.Fork")
square(5, 6, 0, {lying})
local _, _, where = Watch.find(player, 1)
S.eq(where, "carried", "carried")
_, _, where = Watch.find(player, 7, {shelf})
S.eq(where, "container", "in a container given")
local fork
fork, _, where = Watch.find(player, 8, {shelf})
S.eq(fork, lying, "on the ground"); S.eq(where, "ground", "beside the character")
S.eq(Watch.find(player, 404), nil, "nowhere")
S.check(Watch.holds(shelf, shelf.items[1]), "holds: the item is in the container and the container says so")
S.check(not Watch.holds(shelf, lying), "and an item lying on the ground is not")

-- watch: the original, kept under its id, once it is what was wanted; else the best new item.
local jar = item(20, "Base.Jar")
player.main.items = {jar}
local watch = Watch.watch(player, {item = jar, ready = function(thing) return thing:getFullType() == "Base.JarFull" end,
    makes = function(thing) return thing:getFullType() == "Base.JarFull" and 5 end})
S.eq(watch:find(), nil, "nothing made yet")
S.check(not watch:retired(), "the original is still there")
-- The game deletes the jar and makes a full one under another id; a poorer one lies on the ground.
local full = item(21, "Base.JarFull")
player.main.items = {full}
here.drops = {item(22, "Base.JarFull")}
local made, madeIn, original = watch:find()
S.eq(made, full, "the new item that is carried beats the one on the ground")
S.eq(madeIn, player.main, "in the main inventory")
S.eq(original, false, "and is not the original")
S.check(watch:retired(), "the original is gone")
-- The original kept under its id and made ready.
local same = item(30, "Base.Jar")
player.main.items = {same}
local kept = Watch.watch(player, {item = same, ready = function(thing) return thing.kind == "Base.JarFull" end})
S.eq(kept:find(), nil, "not ready yet")
same.kind = "Base.JarFull"
local result, _, isOriginal = kept:find()
S.eq(result, same, "the original once ready"); S.eq(isOriginal, true, "is the original")

-- ids and made.
local bag = container({item(51, "Base.Rag")})
local stock = item(50, "Base.Bag", bag)
player.main.items = {item(40, "Base.Nail"), stock}
local floorItem = item(41, "Base.Nail")
here.drops = {floorItem}
local main = Watch.ids(player, "main")
S.check(main[40] and main[50] and not main[51], "main: the main inventory's own items")
local carried = Watch.ids(player, "carried")
S.check(carried[51] and not carried[41], "carried: bags too, not the ground")
local beside = Watch.ids(player)
S.check(beside[51] and beside[41], "beside: and what lies on the tile")
table.insert(bag.items, item(52, "Base.Nail"))
table.insert(player.main.items, item(53, "Base.Nail"))
table.insert(here.drops, item(54, "Base.Nail"))
local function nails(thing) return thing:getFullType() == "Base.Nail" end
local ids = function(items) local t = {} for _, x in ipairs(items) do t[#t + 1] = x:getID() end return table.concat(t, ",") end
S.eq(ids(Watch.made(player, main, nails, "main")), "53", "main: the new nail in the main inventory")
S.eq(ids(Watch.made(player, carried, nails, "carried")), "53,52", "carried: and the one in the bag, outermost first")
S.eq(ids(Watch.made(player, beside, nails)), "53,52,54", "beside: and the one dropped on the character's tile")
S.eq(ids(Watch.made(player, beside, function() return false end)), "", "nothing accepted, nothing made")
S.pass("items/watch")
