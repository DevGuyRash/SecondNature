-- Repack: puts loose rounds back into boxes with the game's place_ammo_in_box recipe (20, 25 or 50 rounds of a kind make a
-- box, as the recipe says). Rounds a magazine or gun holds are not loose; a favourite round is never packed.
local Chores = require "SecondNature/Autopilot/Chores"
local Safe = require "SecondNature/Core/Lang/Safe"

local recipeName = "place_ammo_in_box"

-- One candidate per kind of round carried: its first loose round, which the recipe is started from.
local function candidates(ctx)
    local types, seen, list = Chores.inputTypes(recipeName), {}, {}
    local recipe = Chores.recipe(recipeName)
    if not recipe then return list end
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        local full = Safe.call(entry.item, "getFullType")
        if types[full] and not seen[full] and not Chores.inUse(entry.item) then
            seen[full] = true
            -- Done when the loose rounds of its kind have fallen (the recipe takes 20, 25 or 50, not necessarily this one).
            local function measure(player)
                local loose = 0
                for _, other in ipairs(Chores.carried(player).items) do
                    if Safe.call(other.item, "getFullType") == full then loose = loose + 1 end
                end
                return loose
            end
            list[#list + 1] = {recipe = recipe, anchor = entry.item, measure = measure}
        end
    end
    return list
end

-- Kinds of round there are enough of to fill a box (the game's logic says so), once each: asked each look, a box at a time.
local function packable(ctx)
    ctx.cache = ctx.cache or {}
    if not ctx.cache.packable then ctx.cache.packable = Chores.probe(ctx, candidates(ctx), 64) end
    return ctx.cache.packable
end

local function count(ctx) return #packable(ctx) end

local function choose(ctx)
    local crafts = packable(ctx)
    if #crafts == 0 then return nil, "Not enough loose rounds of any kind to fill a box" end
    local limit = Chores.batch(#crafts)
    local list = {}
    for index = 1, math.min(limit, #crafts) do list[index] = crafts[index] end
    return {label = "Pack " .. #list .. (#list == 1 and " box" or " boxes") .. " of rounds", crafts = list}
end

return Chores.entry{
    id = "repack", title = "Pack ammo into boxes",
    color = {r = 0.70, g = 0.66, b = 0.52, a = 1}, icon = "Repack", iconStock = "Item_Parcel_Medium_Ammo",
    summary = "Packs the loose rounds you carry into boxes, a full box at a time, always leaving five loose of each kind.",
    ready = function(n) return "Rounds for " .. n .. (n == 1 and " kind of box" or " kinds of box") end,
    nothing = "Not enough loose rounds to fill a box",
    count = count, choose = choose, unitMs = 800,
    step = function(ctx, setup) return Chores.craftStep(ctx, setup, "repack", 800) end,
    tally = function(n) return "Packed " .. n .. (n == 1 and " box of rounds." or " boxes of rounds.") end,
    phases = {repack = "Packing rounds into boxes"},
}
