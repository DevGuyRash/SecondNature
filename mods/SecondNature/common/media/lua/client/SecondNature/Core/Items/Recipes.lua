-- Recipes: what the game's crafting recipes take and make, read once into plain data. A recipe is the game's CraftRecipe
-- script; its inputs and outputs lines say which items are accepted and made, how many, whether a tool is kept and a drainable
-- only has uses taken from it. `read` makes one record:
--   slots   {types, count, keep (a tool, kept), uses (takes uses of a drainable), partial, fuel, mapped, per}
--   outputs {type, count, chance} for the outputs that make one known item (a recipe that maps its input to many outputs has a
--           vague output, which a straight craft counts on nothing of; a loop uses its variants instead, see `variant`)
--   mapped  {count, chance, results = {{type, pattern}}}: the one vague output of a recipe that maps its inputs to its results
--           (the game's OutputMapper), each result with the kinds whose use makes it, from the itemMapper lines of the recipe's
--           script text, or nil
-- and what a craft in progress makes, by weight, kind and count (what the survivor can carry away).
--
--   Recipes.read(recipe) -> record, or nil when it cannot be reasoned about (it takes fluid or energy)
--   Recipes.consumption(rec) -> rec with what it uses up (consumed), the tools (tools) and the fuel (fuel, burns)
--   Recipes.variant(rec, result) -> a mapped recipe as it runs for one of its results, or nil
--   Recipes.ofLogic(logic) -> recipe, data (the game's craft logic of a craft in progress)
--   Recipes.weight(recipe, data) -> what the outputs weigh: each output's item for the inputs the logic chose (OutputScript.
--           getItem follows the mapping: a box of .45 makes .45 rounds, not the first kind the recipe lists) when `data` is given,
--           else its first possible item, times the most it can make
--   Recipes.kinds(recipe, data) -> the full types it makes, as a set; Recipes.count(recipe) -> how many items it makes
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Recipes = {}

local function names(list)
    local out = {}
    for index = 0, list and list:size() - 1 or -1 do
        local name = Safe.read(function() return list:get(index):getFullName() end)
        if name then out[#out + 1] = name end
    end
    return out
end

local function isItem(script) return Safe.read(function() return script:getResourceType() == ResourceType.Item end, false) end

-- One recipe as plain data, or nil when it cannot be reasoned about (it takes fluid or energy).
--   slots   {types, count, keep (a tool, kept), uses (takes uses of a drainable)}
--   outputs {type, count, chance} for the outputs that make one known item (a recipe that maps its input to many outputs
--           has a vague output, which a straight craft counts on nothing of; a loop uses its variants instead, see CraftKit.variants)
--   mapped  {count, chance, results = {{type, pattern}}}: the one vague output of a recipe that maps its inputs to its results (the
--           game's OutputMapper): each result with the kinds whose use makes it, from the itemMapper lines of the recipe's script text
--           (OutputMapper.getPatternForResult keeps only the last line of a result named twice, and its entrees cannot be read from Lua),
--           or nil
local function mapping(recipe, slots)
    local bodies = Safe.read(function() return recipe:getLoadedScriptBodies() end)
    local text
    for index = 0, bodies and bodies:size() - 1 or -1 do
        local body = tostring(Safe.read(function() return bodies:get(index) end, ""))
        if body:find("itemMapper", 1, true) then text = body end
    end
    local name = text and text:match("mapper:([%w_]+)")
    local block = name and text:match("itemMapper%s+" .. name .. "%s*{(.-)}")
    if not block then return nil end
    -- Lines "Result = Base.A,": the kinds that make the result (several lines for one result add up). A line of several kinds needs one of each
    -- in as many mapped slots (OutputMapper.getOutputItem): not read here. What no line names falls to the default result.
    local order, byResult, claimed, default = {}, {}, {}, nil
    for line in block:gmatch("[^\r\n]+") do
        local key, value = line:match("^%s*([%w_.]+)%s*=%s*([^,]-)%s*,?%s*$")
        if key == "default" then default = value
        elseif key then
            if not byResult[key] then byResult[key] = {}; order[#order + 1] = key end
            local items = {}
            for item in value:gmatch("[^;%s]+") do items[#items + 1] = item; claimed[item] = true end
            if #items == 1 then table.insert(byResult[key], items[1]) end
        end
    end
    if default and not byResult[default] then byResult[default] = {}; order[#order + 1] = default end
    if default then
        for _, slot in ipairs(slots) do
            if slot.mapped then
                for _, kind in ipairs(slot.types) do if not claimed[kind] then table.insert(byResult[default], kind) end end
            end
        end
    end
    local results = {}
    for _, key in ipairs(order) do
        if #byResult[key] > 0 then results[#results + 1] = {type = key, pattern = byResult[key]} end
    end
    return #results > 0 and results or nil
end

function Recipes.read(recipe)
    local name = Safe.read(function() return recipe:getName() end)
    if not name then return nil end
    local rec = {recipe = recipe, name = name, perks = {}, levels = {}, slots = {}, outputs = {},
        title = Safe.read(function() return recipe:getTranslationName() end, name),
        time = Num.of(Safe.read(function() return recipe:getTime() end, 100), 0)}
    for index = 0, Num.of(Safe.read(function() return recipe:getXPAwardCount() end, 0), 0) - 1 do
        local award = Safe.read(function() return recipe:getXPAward(index) end)
        local id = award and Safe.read(function() return award:getPerk():getId() end)
        if id then rec.perks[id] = (rec.perks[id] or 0) + Num.of(Safe.read(function() return award:getAmount() end, 0), 0) end
    end
    for index = 0, Num.of(Safe.read(function() return recipe:getRequiredSkillCount() end, 0), 0) - 1 do
        local need = Safe.read(function() return recipe:getRequiredSkill(index) end)
        local id = need and Safe.read(function() return need:getPerk():getId() end)
        if id then rec.levels[id] = Num.of(Safe.read(function() return need:getLevel() end, 0), 0) end
    end
    local tags = Safe.read(function() return recipe:getTags() end)
    for index = 0, tags and tags:size() - 1 or -1 do
        local tag = Safe.read(function() return tags:get(index) end)
        if tag == "InHandCraft" then rec.inHand = true end
        if tag == "CanBeDoneInDark" then rec.dark = true end
    end
    rec.surface = Safe.read(function() return recipe:isAnySurfaceCraft() end, false) == true
    -- Some crafts are done from the items lying on the floor beside the survivor (the game's floor container).
    rec.floor = Safe.read(function() return recipe:isCanBeDoneFromFloor() end, false) == true
    -- No workbench, furnace or station: a craft in the hands or on any surface.
    rec.free = rec.inHand == true or rec.surface
    -- Made at a station whose bench lists it (the game's own test of the recipe's tags).
    rec.station = not rec.free and Safe.read(function() return recipe:requiresSpecificWorkstation() end, false) == true
    local inputs = Safe.read(function() return recipe:getInputs() end)
    for index = 0, inputs and inputs:size() - 1 or -1 do
        local input = inputs:get(index)
        if isItem(input) then
            local possible = Safe.read(function() return input:getPossibleInputItems() end)
            local keep = Safe.read(function() return input:isKeep() or input:isTool() end, false) == true
            -- A slot takes uses of a drainable only when every item it allows is one; a slot that also allows whole items (tape or
            -- a roll, thread or twine) uses those up, which the last-five rule then guards.
            local types = names(possible)
            local partial, uses = {}, not keep and possible ~= nil and possible:size() > 0
            for k = 0, (not keep and possible) and possible:size() - 1 or -1 do
                if Safe.read(function() return input:isUsesPartialItem(possible:get(k)) end, false) == true then
                    if types[k + 1] then partial[types[k + 1]] = true end
                else
                    uses = false
                end
            end
            -- Fuel, by the line's tags: charcoal or fire fuel burnt, or a fire starter (which also makes the recipe one that lights a
            -- fire).
            local line = tostring(Safe.read(function() return input:getOriginalLine() end, ""))
            local fire = line:find("startfire", 1, true) ~= nil
            local fuel = not keep and (fire or line:find("charcoal", 1, true) ~= nil or line:find("firefuel", 1, true) ~= nil)
            if fire then rec.fire = true end
            -- How many items of each kind the slot takes (getAmount of the kind): a line with kinds of their own amounts ("item 4 [Base.A;2:Base.B]")
            -- takes 4 of A or 2 of B, and no amount of its own.
            local per, count = nil, math.max(1, Num.of(Safe.read(function() return input:getIntAmount() end, 1), 0))
            local amounts = {}
            for _, kind in ipairs(keep and {} or types) do
                amounts[kind] = Num.of(Safe.read(function() return input:getAmount(kind) end, count), 0)
                count = math.max(count, amounts[kind])
            end
            for kind, each in pairs(amounts) do
                if each ~= count then per = per or {}; per[kind] = each end
            end
            rec.slots[#rec.slots + 1] = {types = types, count = count,
                keep = keep, uses = uses or false, partial = partial, fuel = fuel or nil, mapped = line:find("mappers[", 1, true) ~= nil or nil, per = per}
        else
            rec.skip = true
        end
    end
    local outputs = Safe.read(function() return recipe:getOutputs() end)
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        if isItem(output) then
            local kinds = names(Safe.read(function() return output:getPossibleResultItems() end))
            if #kinds == 1 then
                rec.outputs[#rec.outputs + 1] = {type = kinds[1], count = math.max(1, Num.of(Safe.read(function() return output:getIntAmount() end, 1), 0)),
                    chance = Num.of(Safe.read(function() return output:getChance() end, 1), 0)}
            else
                -- One mapped output can be split into a variant a result; with two, the results go with each other: left vague.
                local results = not rec.vague and mapping(recipe, rec.slots)
                rec.mapped = results and {count = math.max(1, Num.of(Safe.read(function() return output:getIntAmount() end, 1), 0)),
                    chance = Num.of(Safe.read(function() return output:getChance() end, 1), 0), results = results} or nil
                rec.vague = true
            end
        end
    end
    Recipes.consumption(rec)
    return rec
end

-- What it uses up, by full type, for the surplus rule, and the fuel among it. A fire starter that is a drainable (a lighter) gives
-- uses, kept in reserve, not itself; other slots that may take a whole item stay guarded by the last five (a roll of tape).
function Recipes.consumption(rec)
    rec.consumed, rec.tools, rec.fuel, rec.burns = {}, {}, nil, nil
    for _, slot in ipairs(rec.slots) do
        if not slot.keep and not slot.uses then
            for _, kind in ipairs(slot.types) do
                if not (slot.fuel and slot.partial and slot.partial[kind]) then
                    rec.consumed[kind] = true
                    if slot.fuel then rec.fuel = rec.fuel or {}; rec.fuel[kind] = true end
                end
            end
        end
        if slot.keep then for _, kind in ipairs(slot.types) do rec.tools[kind] = true end end
        if slot.fuel then rec.burns = true end
    end
    return rec
end

-- A mapped recipe as it runs for one of its results: the input slots the mapper reads narrowed to the items that make that result,
-- and that result as the output. nil when no slot narrows. It keeps the recipe's game object (the craft is the game's own, started
-- from an item of the narrowed kind) and its name apart: `base` is the recipe's, `name` the variant's.
function Recipes.variant(rec, result)
    local variant = {}
    for key, value in pairs(rec) do variant[key] = value end
    variant.base, variant.name, variant.vague, variant.mapped = rec.name, rec.name .. "@" .. result.type, nil, nil
    local set, narrowed = {}, false
    for _, kind in ipairs(result.pattern) do set[kind] = true end
    variant.slots = {}
    for index, slot in ipairs(rec.slots) do
        local types = {}
        if slot.mapped then
            for _, kind in ipairs(slot.types) do if set[kind] then types[#types + 1] = kind end end
        end
        if #types > 0 then
            local narrow = {}
            for key, value in pairs(slot) do narrow[key] = value end
            narrow.types, narrowed = types, true
            variant.slots[index] = narrow
        else
            variant.slots[index] = slot
        end
    end
    if not narrowed then return nil end
    variant.outputs = {}
    for _, output in ipairs(rec.outputs) do variant.outputs[#variant.outputs + 1] = output end
    variant.outputs[#variant.outputs + 1] = {type = result.type, count = rec.mapped.count, chance = rec.mapped.chance}
    return Recipes.consumption(variant)
end

-- ------------------------------------------------------------- a craft in progress

function Recipes.ofLogic(logic)
    local data = Safe.read(function() return logic:getRecipeData() end, nil)
    return data and Safe.read(function() return data:getRecipe() end, nil), data
end

function Recipes.weight(recipe, data)
    local outputs = recipe and Safe.read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local item = data and Safe.read(function() return output:getItem(data) end, nil)
        if not item then
            local items = Safe.read(function() return output:getPossibleResultItems() end, nil)
            item = items and items:size() > 0 and items:get(0) or nil
        end
        if item then
            local amount = math.max(1, tonumber(Safe.read(function() return output:getIntAmount() end, 1)) or 1,
                tonumber(Safe.read(function() return output:getIntMaxAmount() end, 1)) or 1)
            total = total + (tonumber(Safe.read(function() return item:getActualWeight() end, 0)) or 0) * amount
        end
    end
    return total
end

function Recipes.kinds(recipe, data)
    local outputs = recipe and Safe.read(function() return recipe:getOutputs() end, nil)
    local kinds = {}
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local picked = data and Safe.read(function() return output:getItem(data) end, nil)
        local list = {picked}
        local items = Safe.read(function() return output:getPossibleResultItems() end, nil)
        for i = 0, items and items:size() - 1 or -1 do list[#list + 1] = items:get(i) end
        for _, item in ipairs(list) do
            local kind = Safe.read(function() return item:getFullName() end, nil)
            if kind then kinds[kind] = true end
        end
    end
    return kinds
end

function Recipes.count(recipe)
    local outputs = recipe and Safe.read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        total = total + math.max(1, tonumber(Safe.read(function() return outputs:get(index):getIntAmount() end, 1)) or 1)
    end
    return total
end

return Recipes
