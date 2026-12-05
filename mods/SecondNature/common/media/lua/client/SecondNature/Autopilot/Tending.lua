-- What tending crops and animals share (plan 4.9 and 5.2): whose ground it is, the water poured from a watering can the survivor
-- carries (filled at water inside the roaming circle when it runs dry), and the fill itself.
--
-- The game, in short: a watering can (Base.WateredCan, 8 litres) holds water or tainted water; the stock farming menu waters from
-- an item whose fluid is either (ISFarmingMenu.getWaterUsesInteger: 0.2 litres a use, 10 points of a plant's water). Water is
-- taken from a world object that has water with ISTakeWaterAction(character, item, object), as the stock fill menu does.
local Chores = require "SecondNature/Autopilot/Chores"
local Find = require "SecondNature/Core/Items/Find"
local Roam = require "SecondNature/Autopilot/Roam"
local Storage = require "SecondNature/Autopilot/Storage"
local VehicleWork = require "SecondNature/Autopilot/VehicleWork"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Tending = {}
Tending.can = "Base.WateredCan"
-- A look for water inside the circle is kept this long (ms).
Tending.lookMs = 10000

Wants.define{id = "watering-can", label = "a watering can", match = function(_, item) return Safe.call(item, "getFullType") == Tending.can end}

-- Whether the survivor may work on this square: the safehouse rules let it take things there, and (on a server) no other player is
-- within 12 tiles of it, which keeps it off another player's plot or pen while they are about.
function Tending.mine(player, square, x, y)
    if not square or not Find.permitted(player, square) then return false end
    return not VehicleWork.near(player, x + 0.5, y + 0.5)
end

-- Litres of water (clean or tainted) in an item, 0 for anything else.
function Tending.liters(item)
    local fluid = Safe.call(item, "getFluidContainer")
    if not fluid or Safe.call(fluid, "isEmpty") == true then return 0 end
    local primary = Safe.call(fluid, "getPrimaryFluid")
    local name = primary and Safe.call(primary, "getFluidTypeString")
    if name ~= "Water" and name ~= "TaintedWater" then return 0 end
    return Num.of(Safe.call(fluid, "getAmount"), 0)
end

-- The watering cans carried, the fullest first: rows of item, holder and liters.
function Tending.cans(player)
    local rows = {}
    for _, entry in ipairs(Chores.carried(player).items) do
        if Safe.call(entry.item, "getFullType") == Tending.can then
            rows[#rows + 1] = {item = entry.item, holder = entry.holder, liters = Tending.liters(entry.item)}
        end
    end
    Sort.sort(rows, function(a, b) return a.liters > b.liters end)
    return rows
end

-- The can to pour from (holding at least the litres asked), or nil.
function Tending.pour(player, liters)
    local best = Tending.cans(player)[1]
    if best and best.liters >= (liters or 0.2) then return best end
    return nil
end

-- A can to fill: one that is not full (the emptiest first), or nil.
local function emptiest(player)
    local rows = Tending.cans(player)
    for index = #rows, 1, -1 do
        local fluid = Safe.call(rows[index].item, "getFluidContainer")
        if fluid and Num.of(Safe.call(fluid, "getAmount"), 0) < Num.of(Safe.call(fluid, "getCapacity"), 0) then return rows[index] end
    end
    return nil
end

local function waterFloor(square)
    return IsoFlagType ~= nil and Safe.call(Safe.call(square, "getFloor"), "hasProperty", IsoFlagType.water) == true
end

-- Objects inside the circle that have water to take, on the roaming floors (object, square, x, y, z). Open water only at its edge
-- (a survivor fills from the shore), and nothing on another's ground. Kept a few seconds by origin.
function Tending.sources(player, origin)
    return Roam.cached("tend-water", player, origin, Tending.lookMs, function()
        local cell = getCell and getCell()
        local found = {}
        if not cell then return found end
        Roam.squares(origin, function(square, x, y, z, inside)
            if not inside then return end
            local objects = Safe.call(square, "getObjects")
            for index = 0, objects and Num.of(Safe.call(objects, "size"), 0) - 1 or -1 do
                local object = objects:get(index)
                if Safe.call(object, "hasWater") == true and Num.of(Safe.call(object, "getFluidAmount"), 0) > 0 then
                    local edge = not waterFloor(square)
                    if not edge then
                        for dx = -1, 1 do
                            for dy = -1, 1 do
                                local other = (dx ~= 0 or dy ~= 0) and cell:getGridSquare(x + dx, y + dy, z)
                                if other and not waterFloor(other) then edge = true end
                            end
                        end
                    end
                    if edge and Tending.mine(player, square, x, y) then
                        found[#found + 1] = {object = object, square = square, x = x, y = y, z = z}
                    end
                    break
                end
            end
        end)
        return found
    end)
end

-- When work wants water and no can holds enough: a fill at the water nearest the survivor inside the circle, as a setup; or nil
-- and why not.
function Tending.fill(player, origin, plan)
    local can = emptiest(player)
    if not can then return nil, "no watering can to fill" end
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    local best, bestAway, bestKey
    for _, row in ipairs(Tending.sources(player, origin)) do
        local key = "water:" .. row.x .. ":" .. row.y .. ":" .. row.z
        if not Roam.failed(plan, key) then
            local away = Geom.dist2(px, py, row.x, row.y)
            if not bestAway or away < bestAway then best, bestAway, bestKey = row, away, key end
        end
    end
    if not best then return nil, "no water inside the roaming area to fill a watering can from" end
    return {kind = "fill", can = can.item, object = best.object, square = best.square, key = bestKey,
        gather = Chores.gather(player, {can}, "watering-can"),
        label = "Fill the watering can at " .. best.x .. ", " .. best.y}
end

-- The step for a fill: the walk beside the water and the game's own fill.
function Tending.fillStep(ctx, setup, phase)
    local player, can = ctx.player, setup.can
    local before = Tending.liters(can)
    local function filled() return Tending.liters(can) > before + 0.1 end
    return {phase = phase, message = setup.label .. ".", unitMs = 20000,
        queue = function()
            if not luautils.walkAdj(player, setup.square, true) then return end
            ISTimedActionQueue.add(ISTakeWaterAction:new(player, can, setup.object, false))
        end,
        progress = function() return Roam.motion(player) + math.floor(Tending.liters(can) * 10) * 1e11 end,
        units = function() return 0 end,
        done = function(cut)
            Roam.forget("tend-water")
            if not filled() then setup.left = Roam.miss(ctx.plan, setup.key, cut) end
        end,
        settled = function()
            if not filled() and not setup.left then return false, "the watering can was not filled" end
            return true
        end}
end

return Tending
