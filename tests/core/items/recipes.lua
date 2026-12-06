-- Items/Recipes: the game's crafting recipes read into plain data. Expected values are what the recipe scripts say and the game's
-- own rules for them: a kept tool is not consumed, a slot whose every item is a drainable takes uses and not the item, a mapper's
-- itemMapper lines say which input makes which result, and a craft's output weighs what its items weigh times the most it can make.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Recipes = S.fresh "SecondNature/Core/Items/Recipes"
ResourceType = {Item = "Item", Fluid = "Fluid"}

local function list(values)
    return {size = function() return #values end, get = function(_, i) return values[i + 1] end}
end
local function script(fullName, weight)
    return {getFullName = function() return fullName end, getActualWeight = function() return weight or 0 end}
end
-- An input line: the kinds it takes, what it keeps, which of them are drainables, the line as the script says it.
local function input(spec)
    local kinds = {}
    for _, name in ipairs(spec.kinds) do kinds[#kinds + 1] = script(name) end
    local line = {}
    function line:getResourceType() return ResourceType.Item end
    function line:getPossibleInputItems() return list(kinds) end
    function line:isKeep() return spec.keep == true end
    function line:isTool() return false end
    function line:isUsesPartialItem(item) return (spec.drainable or {})[item:getFullName()] == true end
    function line:getOriginalLine() return spec.line or "" end
    function line:getIntAmount() return spec.count or 1 end
    function line:getAmount(kind) return (spec.amounts or {})[kind] or spec.count or 1 end
    return line
end
local function output(spec)
    local kinds = {}
    for _, item in ipairs(spec.items) do kinds[#kinds + 1] = item end
    local line = {}
    function line:getResourceType() return ResourceType.Item end
    function line:getPossibleResultItems() return list(kinds) end
    function line:getIntAmount() return spec.count or 1 end
    function line:getIntMaxAmount() return spec.max or spec.count or 1 end
    function line:getChance() return spec.chance or 1 end
    function line:getItem() return spec.picked end
    return line
end
local function recipe(spec)
    local r = {}
    function r:getName() return spec.name end
    function r:getTranslationName() return "T " .. spec.name end
    function r:getTime() return spec.time or 50 end
    function r:getXPAwardCount() return #(spec.xp or {}) end
    function r:getXPAward(i) local a = spec.xp[i + 1]; return {getPerk = function() return {getId = function() return a[1] end} end, getAmount = function() return a[2] end} end
    function r:getRequiredSkillCount() return #(spec.skills or {}) end
    function r:getRequiredSkill(i) local a = spec.skills[i + 1]; return {getPerk = function() return {getId = function() return a[1] end} end, getLevel = function() return a[2] end} end
    function r:getTags() return list(spec.tags or {}) end
    function r:isAnySurfaceCraft() return spec.surface == true end
    function r:isCanBeDoneFromFloor() return spec.floor == true end
    function r:requiresSpecificWorkstation() return spec.station == true end
    function r:getInputs() return list(spec.inputs) end
    function r:getOutputs() return list(spec.outputs) end
    function r:getLoadedScriptBodies() return list(spec.bodies or {}) end
    return r
end

-- A plain recipe: a nail and a plank with a hammer kept, a nail's worth of Woodwork.
local plain = Recipes.read(recipe({name = "Plank", time = 80, xp = {{"Woodwork", 3}, {"Woodwork", 2}}, skills = {{"Woodwork", 2}},
    tags = {"InHandCraft", "CanBeDoneInDark"}, floor = true,
    inputs = {input({kinds = {"Base.Plank"}, count = 2}), input({kinds = {"Base.Hammer", "Base.HammerStone"}, keep = true})},
    outputs = {output({items = {script("Base.Door", 5)}, count = 1, chance = 0.5})}}))
S.eq(plain.name, "Plank", "name"); S.eq(plain.title, "T Plank", "title"); S.eq(plain.time, 80, "time")
S.eq(plain.perks.Woodwork, 5, "experience adds up by skill")
S.eq(plain.levels.Woodwork, 2, "the skill it needs")
S.check(plain.inHand and plain.dark and plain.floor, "its tags and the floor")
S.check(plain.free and not plain.station, "no bench: done in the hands")
S.eq(#plain.slots, 2, "two slots")
S.eq(plain.slots[1].types[1], "Base.Plank", "what the first takes"); S.eq(plain.slots[1].count, 2, "how many")
S.check(plain.slots[2].keep and not plain.slots[2].uses, "a kept tool")
S.eq(plain.outputs[1].type, "Base.Door", "what it makes"); S.eq(plain.outputs[1].chance, 0.5, "how often")
S.check(plain.consumed["Base.Plank"] and not plain.consumed["Base.Hammer"], "the plank is used up and the hammer is not")
S.check(plain.tools["Base.Hammer"] and plain.tools["Base.HammerStone"] and not plain.tools["Base.Plank"], "the tools")

-- A drainable slot takes uses, never the item; fuel is told by the line; a kind of its own amount is told apart.
local drain = Recipes.read(recipe({name = "Light", inputs = {
    input({kinds = {"Base.Lighter"}, drainable = {["Base.Lighter"] = true}, line = "item 1 tags[startfire]"}),
    input({kinds = {"Base.Charcoal"}, line = "item 2 [Base.Charcoal] charcoal"}),
    input({kinds = {"Base.Log", "Base.Twig"}, count = 4, amounts = {["Base.Twig"] = 2}})},
    outputs = {output({items = {script("Base.Fire")}})}}))
S.check(drain.slots[1].uses, "a slot of drainables takes uses")
S.check(drain.fire, "a fire starter makes it a fire")
S.check(not drain.consumed["Base.Lighter"], "the lighter is not used up")
S.check(drain.slots[2].fuel and drain.burns and drain.fuel["Base.Charcoal"], "charcoal is fuel and burns")
S.eq(drain.slots[3].count, 4, "the most the slot takes")
S.eq(drain.slots[3].per["Base.Twig"], 2, "a kind with an amount of its own")
S.eq(drain.slots[3].per["Base.Log"], nil, "and the other at the slot's")

-- A recipe that takes fluid is set aside; a mapped one has a vague output, split by its mapper's lines.
local fluid = Recipes.read(recipe({name = "Wet", inputs = {{getResourceType = function() return ResourceType.Fluid end}}, outputs = {}}))
S.check(fluid.skip, "an input that is no item")
local body = "mappers[rabbitMapper] itemMapper rabbitMapper\n{\n  Base.RabbitMeat = Base.DeadRabbit,\n  Base.BirdMeat = Base.DeadBird,\n}\n mapper:rabbitMapper"
local mapped = Recipes.read(recipe({name = "Butcher", bodies = {body}, inputs = {
    input({kinds = {"Base.DeadRabbit", "Base.DeadBird"}, line = "item mappers[rabbitMapper] 1"})},
    outputs = {output({items = {script("Base.RabbitMeat"), script("Base.BirdMeat")}, count = 3, chance = 0.8})}}))
S.check(mapped.vague, "two possible results are a vague output")
S.eq(#mapped.outputs, 0, "and none a straight craft can count on")
S.eq(#mapped.mapped.results, 2, "each result of the mapper")
S.eq(mapped.mapped.results[1].type, "Base.RabbitMeat", "the first result"); S.eq(mapped.mapped.results[1].pattern[1], "Base.DeadRabbit", "made by a rabbit")
S.eq(mapped.mapped.results[2].pattern[1], "Base.DeadBird", "and the second by a bird")
S.eq(mapped.mapped.count, 3, "three of it"); S.eq(mapped.mapped.chance, 0.8, "by the output's chance")
local variant = Recipes.variant(mapped, mapped.mapped.results[2])
S.eq(variant.name, "Butcher@Base.BirdMeat", "a variant named for its result"); S.eq(variant.base, "Butcher", "keeps the recipe's name apart")
S.eq(variant.slots[1].types[1], "Base.DeadBird", "its slot narrowed to what makes the result"); S.eq(#variant.slots[1].types, 1, "and only that")
S.eq(variant.outputs[1].type, "Base.BirdMeat", "its output is the result"); S.eq(variant.outputs[1].count, 3, "counted")
S.check(not variant.vague and variant.mapped == nil, "no longer vague")
S.eq(#mapped.slots[1].types, 2, "the recipe itself is as it was")
S.eq(Recipes.variant(plain, {type = "Base.Door", pattern = {"Base.Plank"}}), nil, "a recipe with no mapped slot has no variant")

-- A craft in progress: the picked item of the logic's data (a mapped output) or the first possible one, times the most it makes.
local crate = script("Base.Crate", 0.5)
local nail = script("Base.Nail", 0.2)
local making = recipe({name = "Two", inputs = {}, outputs = {output({items = {script("Base.Other", 9), crate}, count = 2, picked = crate}),
    output({items = {nail}, count = 1, max = 3})}})
local data = {getRecipe = function() return making end}
local logic = {getRecipeData = function() return data end}
local made, from = Recipes.ofLogic(logic)
S.eq(made, making, "the logic's recipe"); S.eq(from, data, "and its data")
S.eq(Recipes.weight(Recipes.ofLogic(logic)), 0.5 * 2 + 0.2 * 3, "the picked crate twice and the nail three times")
S.eq(Recipes.weight(making), 9 * 2 + 0.2 * 3, "without data, the first possible item of each")
local kinds = Recipes.kinds(Recipes.ofLogic(logic))
S.check(kinds["Base.Crate"] and kinds["Base.Nail"] and kinds["Base.Other"], "every full type it can make, the picked one too")
S.eq(Recipes.count(making), 3, "three items: two and one")
S.eq(Recipes.weight(nil), 0, "no recipe weighs nothing")
S.pass("items/recipes")
