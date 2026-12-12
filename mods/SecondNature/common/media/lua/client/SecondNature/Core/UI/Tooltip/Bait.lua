-- What a bait or lure catches: the one place that knows which items the game counts as fishing bait, when cooking ends
-- that, and which fish a bait brings in. The item card's "As bait" row (Formulas) and every section that lists the fish
-- (the food tooltip's, or the card's own when no section does) take it from here.
--
-- It reads the game's own fishing table (shared/Fishing/fishing_properties.lua: Fishing.lure, Fishing.fishes,
-- Fishing.Utils.skillSizeLimit) and follows Fish:getFishByLure, but never runs that roll (it resets the game speed and
-- draws random numbers). With a bait on the hook the game picks among the fish it can land in that water, each in
-- proportion to how much it likes the bait (its lure entry), so that share is what is shown: for this survivor's Fishing
-- level (heavier fish need more), and with a reel (the predators bite only on one). Nothing is named here but what the
-- game's tables name, so every bait of any mod that adds to those tables is covered the same way.
--
--   Bait.isBait(item)            whether the game counts the item's type as bait: Fishing.IsLure's answer when the game has it,
--                                else the type is in any of Fishing.lure's lists
--   Bait.cooked(item)            food that is cooked: still on the game's list, but no longer bait
--   Bait.rows(player, item)      the section rows (Sections) that say it, or nil when the item is no bait or the game's
--                                fishing table is not there
--   Bait.COOKED                  the row's words for a cooked bait
local Safe = require "SecondNature/Core/Lang/Safe"
local Sort = require "SecondNature/Core/Lang/Sort"
local Name = require "SecondNature/Core/Items/Name"

local Bait = { SHOWN = 3, COOKED = "Cooked, so it is no longer fishing bait." }

local function lureTable() return type(Fishing) == "table" and type(Fishing.lure) == "table" and Fishing.lure or nil end

-- The fishing table is filled once the game has loaded and not changed after, so what it says is kept per item type
-- (and Fishing level), keyed to the tables themselves in case another mod swaps them.
local known = {}
local function memory(lure)
    if known.lure ~= lure or known.fishes ~= Fishing.fishes then known = { lure = lure, fishes = Fishing.fishes, bait = {}, catches = {} } end
    return known
end

local function fullTypeOf(item) return Safe.read(function() return item:getFullType() end, nil) end

function Bait.isBait(item)
    local lure = lureTable()
    local fullType = lure and fullTypeOf(item)
    if not fullType then return false end
    -- The game's own answer (Fishing.IsLure reads the index it rebuilds when a game starts) is taken as it is, true or false
    -- and asked every time: a group entry the game's index no longer holds is not bait to it, so it is not here either.
    if type(Fishing.IsLure) == "function" then
        local native = Safe.read(function() return Fishing.IsLure(fullType) end, nil)
        if native ~= nil then return native == true end
    end
    -- Without that function, any of the named groups or the index says it.
    local seen = memory(lure).bait
    if seen[fullType] == nil then
        seen[fullType] = false
        for _, list in pairs(lure) do
            if type(list) == "table" and list[fullType] then seen[fullType] = true end
        end
    end
    return seen[fullType]
end

function Bait.cooked(item)
    if not instanceof(item, "Food") then return false end
    return Safe.read(function() return item:isCooked() end, false) == true
end

local function fishName(config)
    return Name.ofType(config.itemType, (tostring(config.itemType):gsub("^.*%.", "")))
end

-- {name, liking, predator, share} sorted by share, for the fish of this water that this Fishing level can land.
local function listCatches(fullType, level, water)
    local limit = Fishing.Utils and Fishing.Utils.skillSizeLimit and Fishing.Utils.skillSizeLimit[level]
    local list, total = {}, 0
    for _, config in ipairs(Fishing.fishes) do
        local liking = config.lure and config.lure[fullType]
        local lives = water == "river" and config.isRiver or water == "lake" and config.isLake
        if lives and liking and liking > 0 and (not limit or not config.maxWeight or config.maxWeight <= limit) then
            list[#list + 1] = { name = fishName(config), liking = liking, predator = config.isPredator == true }
            total = total + liking
        end
    end
    for _, fish in ipairs(list) do fish.share = fish.liking / total end
    Sort.sort(list, function(a, b) if a.share ~= b.share then return a.share > b.share end return a.name < b.name end)
    return list
end

local function catches(fullType, level, water)
    local key = fullType .. ":" .. tostring(level) .. ":" .. water
    local cache = memory(Fishing.lure).catches
    if not cache[key] then cache[key] = listCatches(fullType, level, water) end
    return cache[key]
end

local function catchText(list)
    local parts = {}
    for index = 1, math.min(Bait.SHOWN, #list) do
        local fish = list[index]
        parts[#parts + 1] = string.format("%s %d%%", fish.name, math.floor(fish.share * 100 + 0.5)) .. (fish.predator and " (reel)" or "")
    end
    if #list > Bait.SHOWN then parts[#parts + 1] = "+" .. (#list - Bait.SHOWN) .. " more" end
    return table.concat(parts, ", ")
end

local function note(text, tone) return { note = text, tone = tone } end

function Bait.rows(player, item)
    if not Bait.isBait(item) or type(Fishing.fishes) ~= "table" then return nil end
    if Bait.cooked(item) then return { note(Bait.COOKED, "dim") } end
    local fullType = fullTypeOf(item)
    local level = Safe.read(function() return player:getPerkLevel(Perks.Fishing) end, 0)
    local riverText, lakeText = catchText(catches(fullType, level, "river")), catchText(catches(fullType, level, "lake"))
    local lines = { note("As bait on a rod with a reel, of the fish you catch at Fishing " .. level .. ":", "dim") }
    if riverText == "" and lakeText == "" then
        lines[#lines + 1] = note("None that you can land yet takes it.", "warn")
    elseif riverText == lakeText then
        lines[#lines + 1] = note(riverText, "text")
    else
        lines[#lines + 1] = note("Rivers: " .. (riverText ~= "" and riverText or "none"), "text")
        lines[#lines + 1] = note("Lakes: " .. (lakeText ~= "" and lakeText or "none"), "text")
    end
    return lines
end

return Bait
