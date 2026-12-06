-- Things a feature may ask the item scans to find (`Items/Find`), each one a registered predicate over
-- items: the registry and the families live here, the definitions in the features that need them. A leaf of the core
-- (it needs only the log), so every scan can ask it.
--
--   Wants.define{id="gun", label="a firearm", match=function(player, item) ... end}
--   (bulk=true: many items of one type are fetched together, as rounds are; stock=true: the
--   game recreates these items, so a loan of them goes back by type and count, not by item)
--   Wants.family("rounds", function(param) return {label=..., match=...} end)
--
-- A family makes the wants whose id is "<base>:<param>", such as "rounds:Base.Bullets9mm"
-- or "magazine:Base.9mmClip", the first time one is asked for. The id is also the kind
-- the supply and scout machinery passes around, next to "food", "water" and the rest.
local Log = require "SecondNature/Core/Runtime/Log"
local Wants = {}
-- Every refusal, newest last: {id, problem}. Nothing here throws.
Wants.rejected = {}
local defined, families, bound, boundCount = {}, {}, {}, 0
local boundLimit = 64

local function refuse(id, problem)
    local name = type(id) == "string" and id or "?"
    Wants.rejected[#Wants.rejected + 1] = {id=name, problem=problem}
    Log.module("core"):warn("wants.refused", {id = name, problem = problem})
    return false
end

local function text(value) return type(value) == "string" and value ~= "" end

-- The id's two halves: "rounds:Base.Bullets9mm" is "rounds" and "Base.Bullets9mm".
function Wants.split(id)
    if type(id) ~= "string" then return nil end
    local base, param = id:match("^([^:]+):(.+)$")
    return base or id, param
end

function Wants.id(base, param) return param ~= nil and (base .. ":" .. tostring(param)) or base end

function Wants.define(want)
    if type(want) ~= "table" then return refuse(nil, "not a table") end
    local id, label, match = rawget(want, "id"), rawget(want, "label"), rawget(want, "match")
    if not text(id) then return refuse(id, "missing id") end
    if defined[id] then return refuse(id, "already defined") end
    if type(match) ~= "function" then return refuse(id, "match is not a function") end
    if not text(label) then return refuse(id, "missing label") end
    local base, param = Wants.split(id)
    defined[id] = {id=id, base=base, param=param, label=label, match=match, bulk=rawget(want, "bulk") == true,
        stock=rawget(want, "stock") == true}
    return true
end

-- make(param) returns {label=, match=}, or nil for a param it cannot use.
function Wants.family(base, make)
    if not text(base) or type(make) ~= "function" then return refuse(base, "bad family") end
    if families[base] then return refuse(base, "family already defined") end
    families[base] = make
    return true
end

function Wants.get(id)
    if type(id) ~= "string" then return nil end
    if defined[id] then return defined[id] end
    if bound[id] then return bound[id] end
    local base, param = Wants.split(id)
    local make = param and families[base]
    if not make then return nil end
    local ok, made = pcall(make, param)
    if not ok or type(made) ~= "table" or type(made.match) ~= "function" or not text(made.label) then return nil end
    if boundCount >= boundLimit then bound, boundCount = {}, 0 end
    local want = {id=id, base=base, param=param, label=made.label, match=made.match, bulk=made.bulk == true, stock=made.stock == true or made.bulk == true}
    bound[id], boundCount = want, boundCount + 1
    return want
end

function Wants.bind(base, param) return Wants.get(Wants.id(base, param)) end

-- A list of ids as wants, dropping any that are unknown; and the sorted ids joined,
-- which is what a scan's cache is keyed on.
function Wants.resolve(ids)
    local list, names = {}, {}
    for _, id in ipairs(ids or {}) do
        local want = Wants.get(id)
        if want then list[#list + 1] = want; names[#names + 1] = want.id end
    end
    table.sort(names)
    return list, table.concat(names, ",")
end

-- Every want an item satisfies, among these.
function Wants.matching(player, item, list)
    local found
    for _, want in ipairs(list) do
        local ok, hit = pcall(want.match, player, item)
        if ok and hit then found = found or {}; found[#found + 1] = want.id end
    end
    return found
end

return Wants
