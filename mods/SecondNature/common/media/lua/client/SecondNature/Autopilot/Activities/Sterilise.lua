-- Sterilise: makes the clean bandages and rags the survivor carries sterile, with the game's own recipes (DisinfectRag with
-- alcohol; DisinfectBandage in hot water already in a pot that is carried), found by their exact names. The alcohol is
-- borrowed like any other supply and goes back where it came from. Dressings.lua reads the recipes and holds the game's calls.
local Chores = require "SecondNature/Autopilot/Chores"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local function dressings() return require "SecondNature/Autopilot/Dressings" end

-- Alcohol to pour: rubbing alcohol, vodka or whiskey, exactly what the recipe takes.
Wants.define{id = "spirit", label = "rubbing alcohol or a spirit", match = function(_, item) return dressings().roles.spirit.match(item) end}

-- Clean bandages and rags (a recipe's own first input: not dirty ones, not strips of denim or leather).
local function plain(ctx)
    local D, list = dressings(), {}
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        if D.roles.plain.match(entry.item) and not Chores.inUse(entry.item) then list[#list + 1] = entry.item end
    end
    -- Only rags and bandages beyond the last five of their kind.
    return Chores.surplus(ctx.player, list)
end

-- Whether the game would pour from a bottle that is the player's own (a favourite): then none is used.
local function allowed(logic)
    if not logic then return nil end
    for _, input in ipairs(Chores.inputsOf(logic)) do
        if Chores.inUse(input) then return nil end
    end
    return logic
end

local function count(ctx) return #plain(ctx) end

local function litres(ctx)
    local D, total = dressings(), 0
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        local item = entry.item
        if D.roles.spirit.match(item) and not Chores.inUse(item) then
            local fluid = Safe.call(item, "getFluidContainer")
            total = total + (fluid and Num.of(Safe.call(fluid, "getAmount"), 0) or 0)
        end
    end
    return total
end

local function choose(ctx)
    local D, player = dressings(), ctx.player
    local list = plain(ctx)
    if #list == 0 then return nil, "No clean bandages or rags to sterilise" end
    local spirit, boil = D.recipes.spirit, D.recipes.boil
    -- Alcohol first: 0.1 of a litre a rag, so no more are queued than it covers. Hot water in a carried pot: one at a time.
    if allowed(D.logic(player, spirit, list[1])) then
        local per = D.recipe(spirit).liters or 0.1
        local n = math.min(Chores.batch(8), #list, math.max(1, math.floor(litres(ctx) / per + 1e-6)))
        local crafts = {}
        for index = 1, n do
            local anchor = list[index]
            crafts[index] = {anchor = anchor, make = function(p) return allowed(D.logic(p, spirit, anchor)) end}
        end
        return {label = "Sterilise " .. n .. (n == 1 and " dressing" or " dressings") .. " with alcohol", crafts = crafts}
    end
    if allowed(D.logic(player, boil, list[1])) then
        local anchor = list[1]
        return {label = "Sterilise a dressing in hot water", crafts = {{anchor = anchor, make = function(p) return allowed(D.logic(p, boil, anchor)) end}}}
    end
    local why = "Needs rubbing alcohol, vodka or whiskey: none carried (it looks in nearby containers when it can)"
    return nil, why, "spirit", why
end

return Chores.entry{
    id = "sterilise", title = "Sterilise dressings",
    color = {r = 0.55, g = 0.82, b = 0.78, a = 1}, icon = "Sterilise", iconStock = "Item_AlcoholWipes",
    summary = "Sterilises the clean bandages and rags you carry beyond the last five of each, with alcohol, then puts the bottle back.",
    ready = function(n) return n .. (n == 1 and " dressing to sterilise" or " dressings to sterilise") end,
    nothing = "No clean bandages or rags to sterilise (the last five of each are kept)",
    count = count, choose = choose, unitMs = 2000,
    step = function(ctx, setup) return Chores.craftStep(ctx, setup, "sterilise", 2000) end,
    tally = function(n) return "Sterilised " .. n .. (n == 1 and " dressing." or " dressings.") end,
    phases = {sterilise = "Sterilising dressings"},
}
