-- Washing clothes (plan 5.1): the dirty or bloody clothes the survivor carries but is not wearing are washed at water within reach
-- with the game's own wash, as many at a time as the water there covers, read live. The survivor's own body is Lifestyle's
-- hygiene care, not this.
--
-- The game, in short (zombie.iso.ISWorldObjectContextMenuLogic.doWashClothingMenu, ISWorldObjectContextMenu.onWashClothing,
-- shared/TimedActions/ISWashClothing.lua):
--   * The menu offers the wash at an object that has water (hasWater) and is not a washer or dryer, in the survivor's building
--     (or outside when the survivor is outside), for clothing that is not hidden and has blood or dirt, and is not a kind that
--     breaks when wet.
--   * onWashClothing(character, object, soaps, items) walks beside the object and queues ISWashClothing for each item. An item
--     takes 4 + 3 x its blood + its dirt litres, rounded up (ISWashClothing.GetRequiredWater), and one use of soap for each
--     bloodied part while soap lasts (it washes without, slower). It leaves the item clean and wet. No XP.
--   * On a server the wash completes there.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Chores = require "SecondNature/Autopilot/Chores"
local Find = require "SecondNature/Core/Items/Find"
local Storage = require "SecondNature/Autopilot/Storage"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Washing = {}
-- How far from the survivor water counts (tiles, its floor), and how long a look is kept (ms).
Washing.reach, Washing.lookMs = 10, 2000
-- Litres left in the water it washes at (a rain barrel is drinking water too).
Washing.reserve = 20

-- What the wash menu lists: clothing, not hidden, with blood or dirt, not a kind that breaks when wet.
function Washing.dirty(item)
    if not instanceof(item, "Clothing") or Safe.call(item, "isHidden") == true then return false end
    if Safe.call(item, "hasBlood") ~= true and Safe.call(item, "hasDirt") ~= true then return false end
    return not Chores.tag(item, "BREAK_WHEN_WET")
end

Wants.define{id = "wash-clothes", label = "clothes to wash", match = function(_, item) return instanceof(item, "Clothing") end}

-- Not worn, in the hands or on the belt (a favourite is washed: washing takes nothing from it).
local function free(item)
    if Safe.call(item, "isWorn") == true or Safe.call(item, "isEquipped") == true then return false end
    local slot = Safe.call(item, "getAttachedSlot")
    return not (type(slot) == "number" and slot >= 0)
end

-- The carried clothes to wash, as carried rows.
function Washing.clothes(player)
    local rows = {}
    for _, entry in ipairs(Chores.carried(player).items) do
        if Washing.dirty(entry.item) and free(entry.item) then rows[#rows + 1] = entry end
    end
    return rows
end

-- Litres the game's wash takes for an item.
function Washing.water(item)
    local ok, value = pcall(function() return ISWashClothing.GetRequiredWater(item) end)
    return ok and Num.of(value, 0) or 10
end

local function washerOrDryer(object)
    return instanceof(object, "IsoClothingWasher") or instanceof(object, "IsoClothingDryer") or instanceof(object, "IsoCombinationWasherDryer")
end

-- Water within reach on the survivor's floor, in its building (or outside with it), that the menu would wash at: rows of object,
-- square, x, y and liters, nearest first.
function Washing.sources(player)
    local at = Clock.wallMs()
    local seen = Washing.seen
    if seen and seen.player == player and at >= seen.at and at - seen.at < Washing.lookMs then return seen.list end
    local list = {}
    local cell, here = getCell and getCell(), player:getSquare()
    if cell and here then
        local building = Safe.call(here, "getBuilding")
        local px, py, pz = here:getX(), here:getY(), here:getZ()
        for x = px - Washing.reach, px + Washing.reach do
            for y = py - Washing.reach, py + Washing.reach do
                local square = cell:getGridSquare(x, y, pz)
                if square and Safe.call(square, "getBuilding") == building and Find.permitted(player, square, "interact") then
                    local objects = Safe.call(square, "getObjects")
                    for index = 0, objects and Num.of(Safe.call(objects, "size"), 0) - 1 or -1 do
                        local object = objects:get(index)
                        if Safe.call(object, "hasWater") == true and not washerOrDryer(object) and Num.of(Safe.call(object, "getFluidAmount"), 0) > 0 then
                            list[#list + 1] = {object = object, square = square, x = x, y = y, liters = Num.of(Safe.call(object, "getFluidAmount"), 0),
                                away = Geom.dist2(px, py, x, y)}
                            break
                        end
                    end
                end
            end
        end
    end
    Sort.sort(list, function(a, b) return a.away < b.away end)
    Washing.seen = {player = player, at = at, list = list}
    return list
end

-- What the next wash would take: the clothes the nearest water covers.
function Washing.count(ctx)
    local setup = Washing.choose(ctx)
    return setup and #setup.items or 0
end

function Washing.nothing(player)
    if #Washing.clothes(player) == 0 then return "No dirty or bloody clothes carried that are not worn" end
    if #Washing.sources(player) == 0 then return "No water to wash with within " .. Washing.reach .. " tiles, in the survivor's building" end
    return "The water within reach is too little to wash any of the clothes"
end

function Washing.choose(ctx)
    local player = ctx.player
    local clothes = Washing.clothes(player)
    if #clothes == 0 then return nil, Washing.nothing(player) end
    for _, source in ipairs(Washing.sources(player)) do
        local left, batch = source.liters - Washing.reserve, {}
        for _, entry in ipairs(clothes) do
            local need = Washing.water(entry.item)
            if need <= left then
                batch[#batch + 1] = entry
                left = left - need
            end
        end
        if #batch > 0 then
            local items = {}
            for _, entry in ipairs(batch) do items[#items + 1] = entry.item end
            return {object = source.object, square = source.square, items = items, gather = Chores.gather(player, batch, "wash-clothes"),
                label = "Wash " .. #items .. (#items == 1 and " piece of clothing" or " pieces of clothing") .. " at the water at " .. source.x .. ", " .. source.y}
        end
    end
    return nil, Washing.nothing(player)
end

-- The soap the wash may use: the game's own list, only when none of it is a favourite or in the hands (the game's wash picks from the
-- list itself); else none, and the clothes are washed without soap, more slowly.
function Washing.soaps(player)
    local soaps = Safe.call(player:getInventory(), "getSoapList", nil, true)
    if not soaps or Num.of(Safe.call(soaps, "size"), 0) == 0 then return nil end
    for index = 0, Num.of(Safe.call(soaps, "size"), 0) - 1 do
        if Chores.inUse(soaps:get(index)) then return nil end
    end
    return soaps
end

function Washing.step(ctx, setup)
    local player = ctx.player
    local function washed()
        local n = 0
        for _, item in ipairs(setup.items) do if not Washing.dirty(item) then n = n + 1 end end
        return n
    end
    return {phase = "wash", message = setup.label .. ".", unitMs = 15000,
        queue = function()
            ISWorldObjectContextMenu.onWashClothing(player, setup.object, Washing.soaps(player), setup.items, nil)
        end,
        progress = function() return math.floor(Num.of(player:getX(), 0) * 2) * 100000 + math.floor(Num.of(player:getY(), 0) * 2) + washed() * 1e11 end,
        units = washed,
        done = function() Washing.seen = nil end,
        settled = function()
            if washed() < 1 then return false, "nothing was washed" end
            return true
        end}
end

return Washing
