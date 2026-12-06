-- Items/Wants: the registry of named item predicates and the families that make them on first ask. Expected values are the
-- contract in the file's header: an id "<base>:<param>" is a family member; a bad definition is refused, never thrown.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Wants = S.fresh "SecondNature/Core/Items/Wants"

local function item(kind) return {type = kind} end
local function match(_, thing) return thing.type == "gun" end

-- split and id are each other's inverse; a bare id has no parameter.
local base, param = Wants.split("rounds:Base.Bullets9mm")
S.eq(base, "rounds", "split base")
S.eq(param, "Base.Bullets9mm", "split param")
base, param = Wants.split("gun")
S.eq(base, "gun", "a bare id is its own base")
S.eq(param, nil, "a bare id has no param")
S.eq(Wants.split(5), nil, "a non-text id splits to nothing")
S.eq(Wants.id("rounds", "Base.Bullets9mm"), "rounds:Base.Bullets9mm", "id joins")
S.eq(Wants.id("gun"), "gun", "id without a param")

-- define: the good one is kept with its flags; refusals are listed and nothing throws.
S.check(Wants.define{id = "gun", label = "a firearm", match = match}, "a good definition is taken")
local gun = Wants.get("gun")
S.eq(gun.label, "a firearm", "label kept")
S.eq(gun.bulk, false, "bulk is off unless asked")
S.eq(gun.stock, false, "stock is off unless asked")
S.eq(Wants.define{id = "gun", label = "again", match = match}, false, "a second definition of an id is refused")
S.eq(Wants.define{id = "x", label = "", match = match}, false, "no label is refused")
S.eq(Wants.define{id = "x", label = "x", match = "no"}, false, "a match that is not a function is refused")
S.eq(Wants.define{label = "x", match = match}, false, "no id is refused")
S.eq(Wants.define("gun"), false, "a non-table is refused")
S.eq(#Wants.rejected, 5, "every refusal is listed, newest last")
S.eq(Wants.rejected[1].problem, "already defined", "the first refusal says why")
S.eq(Wants.get("nothing"), nil, "an unknown id is nothing")

-- family: made on first ask, bound for the next, bulk wants are stock wants too.
local made = 0
S.check(Wants.family("rounds", function(kind)
    if kind == "bad" then return nil end
    made = made + 1
    return {label = "rounds of " .. kind, match = function(_, thing) return thing.type == kind end, bulk = true}
end), "a family is taken")
S.eq(Wants.family("rounds", function() end), false, "a second family of a base is refused")
local rounds = Wants.get("rounds:Base.Bullets9mm")
S.eq(rounds.label, "rounds of Base.Bullets9mm", "family label")
S.eq(rounds.base, "rounds", "family base")
S.eq(rounds.param, "Base.Bullets9mm", "family param")
S.check(rounds.bulk and rounds.stock, "bulk makes a stock want")
S.eq(Wants.get("rounds:Base.Bullets9mm"), rounds, "the made want is bound, not made again")
S.eq(made, 1, "made once")
S.eq(Wants.get("rounds:bad"), nil, "a param the family cannot use is nothing")
S.eq(Wants.bind("rounds", "Base.Bullets9mm"), rounds, "bind is get of the joined id")

-- resolve: unknown ids dropped, ids sorted into the cache key.
local list, key = Wants.resolve({"rounds:Base.Bullets9mm", "nope", "gun"})
S.eq(#list, 2, "unknown ids are dropped")
S.eq(key, "gun,rounds:Base.Bullets9mm", "the key is the sorted ids")
list, key = Wants.resolve(nil)
S.eq(#list, 0, "no ids, no wants")
S.eq(key, "", "no ids, an empty key")

-- matching: every want the item satisfies, a throwing match counts as no.
local found = Wants.matching({}, item("gun"), {gun, rounds})
S.same(found, {"gun"}, "matching names the wants that hit")
S.eq(Wants.matching({}, item("pan"), {gun, rounds}), nil, "nothing matches")
local broken = {id = "broken", match = function() error("boom") end}
S.eq(Wants.matching({}, item("gun"), {broken}), nil, "a match that throws is a miss")

-- the registry keeps at most 64 made wants, then starts over: the old ids still answer.
for n = 1, 70 do Wants.get("rounds:T" .. n) end
S.check(Wants.get("rounds:T1") ~= nil, "an id made before the registry cycled is made again")
S.pass("items/wants")
