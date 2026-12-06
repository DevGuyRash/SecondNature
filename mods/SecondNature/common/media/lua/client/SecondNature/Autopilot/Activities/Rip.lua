-- Rip: tears the clothes the survivor carries into rags, denim strips and leather strips with the game's own rip recipes,
-- matched by their exact names. A favourite, something worn, held or on the belt is never torn up.
local Chores = require "SecondNature/Autopilot/Chores"
local Wants = require "SecondNature/Core/Items/Wants"

-- What the recipes are for, by the tags of what they take (the game's own: "base:ripclothingcotton" and the two for denim).
local rules = {
    {recipe = "RipClothing", tags = {"RIP_CLOTHING_COTTON"}},
    {recipe = "RipDenimClothing", tags = {"RIP_CLOTHING_DENIM", "RIP_CLOTHING_LEATHER"}, tool = true},
}

local function isCutter(item) return Chores.tag(item, "SCISSORS") or Chores.tag(item, "SHARP_KNIFE") end
Wants.define{id = "cutter", label = "scissors or a sharp knife", match = function(_, item) return isCutter(item) end}

-- Things to tear up: carried, not protected, with one of the rip tags, with the recipe that takes them.
local function candidates(ctx)
    local list, found, recipes = {}, {}, {}
    local rule_of = {}
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        local item = entry.item
        for _, rule in ipairs(rules) do
            local hit = false
            for _, tag in ipairs(rule.tags) do if Chores.tag(item, tag) then hit = true end end
            if hit and not Chores.inUse(item) then
                found[#found + 1], rule_of[item] = item, rule
                break
            end
        end
    end
    -- Only what is beyond the last five garments of its kind.
    for _, item in ipairs(Chores.surplus(ctx.player, found)) do
        local rule = rule_of[item]
        recipes[rule.recipe] = recipes[rule.recipe] or Chores.recipe(rule.recipe)
        if recipes[rule.recipe] then list[#list + 1] = {recipe = recipes[rule.recipe], anchor = item, tool = rule.tool} end
    end
    return list
end

local function count(ctx) return #candidates(ctx) end

local function choose(ctx)
    local list = candidates(ctx)
    if #list == 0 then return nil, "No clothes to rip" end
    local crafts = Chores.probe(ctx, list, Chores.batch(8))
    if #crafts > 0 then
        return {label = "Rip " .. #crafts .. (#crafts == 1 and " garment" or " garments") .. " into rags and strips", crafts = crafts}
    end
    -- Denim and leather need scissors or a knife that is not dull; fetch one when only those are left.
    local tools = false
    for _, entry in ipairs(Chores.carried(ctx.player).items) do if isCutter(entry.item) then tools = true end end
    local needsTool = false
    for _, craft in ipairs(list) do if craft.tool then needsTool = true end end
    if needsTool and not tools then
        local why = "Needs scissors or a sharp knife: none carried (it looks in nearby containers when it can)"
        return nil, why, "cutter", why
    end
    return nil, "The game would not rip what is carried (the tool may be dull)"
end

return Chores.entry{
    id = "rip", title = "Rip clothes",
    color = {r = 0.84, g = 0.58, b = 0.50, a = 1}, icon = "Rip", iconStock = "Item_Rag",
    summary = "Tears the clothes you carry into rags and strips, keeping the last five of each kind. Favourites and anything worn or held are kept.",
    ready = function(n) return n .. (n == 1 and " garment to rip" or " garments to rip") end,
    nothing = "No clothes to rip (the last five of a kind, favourites, worn and held ones are kept)",
    count = count, choose = choose, unitMs = 1500,
    step = function(ctx, setup) return Chores.craftStep(ctx, setup, "rip", 1500) end,
    tally = function(n) return "Ripped " .. n .. (n == 1 and " garment." or " garments.") end,
    phases = {rip = "Ripping clothes"},
}
