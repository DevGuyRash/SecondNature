-- Crafting stations (plan 5.2, release 11): the forges, furnaces, kilns, pottery wheels, presses and benches inside the roaming
-- circle, for CraftKit's station recipes.
--
-- The game, in short (Build 42.22.2: scripts/generated/entities/*/workstations, HandcraftLogic, BaseCraftingLogic,
-- ISHandcraftAction, GameEntity):
--   * A station is a world object whose entity has a CraftBench component (`object:getComponent(ComponentType.CraftBench)`); the
--     bench lists the recipes it makes (`bench:getRecipes()`, from its recipe tags such as PrimitiveForge or Furnace). None of the
--     vanilla stations has fuel, heat or a lit state: charcoal and a fire starter are ordinary inputs of the recipes that need them.
--   * HandcraftLogic.new(player, bench, object) checks the station itself: canPerformCurrentRecipe is false unless the bench lists the
--     recipe and the survivor stands less than 3 tiles from it (isCharacterInRangeOfWorkbench).
--   * ISHandcraftAction is valid at a bench only while the object's using player is the survivor (`setUsingPlayer`, which the game's
--     station window sets when it opens and clears when it closes; on a client it is sent to the server).
--
-- What this module does: finds the stations in the circle (kept a few seconds), says which is nearest for a recipe and whether the
-- survivor is close enough, and holds the using player for a craft: taken only when nobody holds it, given back when the craft step
-- ends or the plan stops, never taken from another player (or from the survivor's own open station window).
local Roam = require "SecondNature/Autopilot/Roam"
local Find = require "SecondNature/Core/Items/Find"
local Storage = require "SecondNature/Autopilot/Storage"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"

local Stations = {}
-- How long a look at the circle is kept (ms); how close the survivor must stand (the game's workstationInteractDistance).
Stations.lookMs, Stations.range = 5000, 3

-- The station an object is, or nil: its bench and the names of the recipes the bench makes.
function Stations.of(object)
    local kind = ComponentType and ComponentType.CraftBench
    local bench = kind and Safe.read(function() return object:getComponent(kind) end)
    if not bench then return nil end
    local recipes, list = {}, Safe.read(function() return bench:getRecipes() end)
    for index = 0, list and Num.of(list:size(), 0) - 1 or -1 do
        local name = Safe.read(function() return list:get(index):getName() end)
        if name then recipes[name] = true end
    end
    local title = Safe.read(function() return object:getEntityDisplayName() end) or Safe.read(function() return object:getName() end) or "station"
    return {object = object, bench = bench, recipes = recipes, title = tostring(title)}
end

-- Every station in the roaming circle, on the floors the circle covers, that the survivor may use (not in another's safehouse):
-- {object, bench, recipes, title, square, x, y, z}. The circle of a running plan stays where the plan first looked (its roaming
-- origin when it roams, else where it stood then), so walking to one station never brings another, further one into the circle.
function Stations.near(player, state, kind, identify)
    local plan = state and state.plan
    local origin = plan and (plan.roam and plan.roam.origin or plan.stationOrigin)
    if not origin then
        origin = Safe.read(function() return Roam.origin(player, state) end)
        if plan and origin then plan.stationOrigin = {x = origin.x, y = origin.y, z = origin.z} end
    end
    if not origin then return {} end
    return Roam.cached(kind or "stations", player, origin, Stations.lookMs, function()
        local list = {}
        Roam.squares(origin, function(square, x, y, z, inside)
            if not inside then return end
            local objects = Safe.read(function() return square:getObjects() end)
            for index = 0, objects and Num.of(objects:size(), 0) - 1 or -1 do
                local station = (identify or Stations.of)(objects:get(index))
                if station and Find.permitted(player, square, "interact") then
                    station.square, station.x, station.y, station.z = square, x, y, z
                    list[#list + 1] = station
                end
            end
        end)
        return list
    end)
end

-- Distance from the survivor to a station's square, as the game measures it (IsoGridSquare.DistToProper).
function Stations.distance(player, station)
    local d = Safe.read(function() return station.square:DistToProper(player) end)
    if d then return Num.of(d, 0) end
    return Geom.dist(station.x + 0.5, station.y + 0.5, Num.of(player:getX(), 0), Num.of(player:getY(), 0))
end

-- Whether the survivor stands close enough to craft at it (and on its floor).
function Stations.reach(player, station)
    return Num.of(player:getZ(), 0) == station.z and Stations.distance(player, station) < Stations.range
end

-- Whether another player holds it (its window is open, or they are crafting there).
function Stations.taken(player, station)
    local user = Safe.read(function() return station.object:getUsingPlayer() end)
    return user ~= nil and user ~= player
end

-- The nearest station in `list` that makes the recipe and nobody else holds, or nil.
function Stations.pick(list, name, player)
    local best, bestAway
    for _, station in ipairs(list or {}) do
        if station.recipes[name] and not Stations.taken(player, station) then
            local away = Stations.distance(player, station) + (Num.of(player:getZ(), 0) == station.z and 0 or 1000)
            if not best or away < bestAway then best, bestAway = station, away end
        end
    end
    return best
end

-- The using player, held for a craft: only when nobody holds it. Remembered so that only what this module took is given back.
local held = {}
function Stations.claim(player, object)
    local user = Safe.read(function() return object:getUsingPlayer() end)
    if user == player then return true end
    if user ~= nil then return false end
    if not pcall(function() object:setUsingPlayer(player) end) then return false end
    held[#held + 1] = {player = player, object = object}
    return true
end

-- Gives back what this module holds for the survivor (still its own: a window the player opened since keeps its hold).
function Stations.release(player)
    local keep = {}
    for _, row in ipairs(held) do
        if row.player == player then
            if Safe.read(function() return row.object:getUsingPlayer() end) == player then pcall(function() row.object:setUsingPlayer(nil) end) end
        else
            keep[#keep + 1] = row
        end
    end
    held = keep
end

-- Whether anything is held for the survivor.
function Stations.holding(player)
    for _, row in ipairs(held) do if row.player == player then return true end end
    return false
end

return Stations
