-- CraftKit: crafting skills trained from every recipe the game has loaded, vanilla and mods alike, with nothing in this file
-- naming a recipe, an item or a mod.
--
-- The game, in short (CraftRecipe and its scripts, HandcraftLogic, ISHandcraftAction):
--   * getScriptManager():getAllCraftRecipes() lists every craftRecipe of every loaded mod. A recipe reads out as: getXPAward(i)
--     (a perk and a flat amount, paid when the craft completes), getRequiredSkill(i), getInputs() and getOutputs() (an InputScript
--     lists the item types it may take, a count, whether it is a tool kept (isKeep, isTool) and whether it takes uses of a
--     drainable (isUsesPartialItem); an OutputScript lists the item types it may make and how many) and getTime().
--   * HandcraftLogic is the game's own can-craft test: isRecipeAvailableForCharacter (learned, skilled) and
--     canPerformCurrentRecipe (the inputs are in the survivor's containers). An any-surface craft also needs a table or counter
--     within two tiles (findCraftSurface).
--
-- What this module does with them:
--   * The catalogue: every recipe, read once.
--   * Straight methods: the recipe the game lets the survivor make now whose chain pays most XP for the skill per scarce unit
--     it uses up (a chain: what the recipe makes is the next recipe's input, up to three recipes on, so a plank counts for the
--     handles, spoons and forks it can become), then by XP a minute.
--   * Loops: sets of two or three recipes that, run a whole number of times each, give back everything they use up. The only
--     net cost allowed is uses of drainable items (torch propane, thread). Found from the catalogue by the same rule for every
--     recipe, so a mod's pair of recipes is found as the vanilla ones are. The first cycle's result is checked in the world,
--     and a loop that came back short is set aside, with the reason, for good.
--   * What a craft may use up is Chores.probe's surplus rule: never a favourite, something worn or held, never the last five of
--     a kind (counted with what lies at the source of borrowed stock), except what this plan itself made.
--   * Station recipes (release 11: the forge, furnace, kilns, pottery wheel, press and bench, Stations.lua) count when a station
--     that makes them stands in the roaming circle: the survivor walks to it first, then crafts there with the game's own check of
--     the station. Fuel (charcoal, a fire starter) is an input like any other, kept above the player's fuel allowance (Options
--     stationFuel: the last five by default, or none burnt at all); a loop may spend it as it spends a torch's uses. A recipe that
--     lights a fire (the furnace melt) runs only while the player is at the controls. A recipe a station makes that pays no XP
--     but fills the charge another recipe draws on (glass melted into a crucible for the glass-blowing recipes) is made when that
--     charge is all that recipe lacks.
local Chores = require "SecondNature/Autopilot/Chores"
local Watch = require "SecondNature/Core/Items/Watch"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"

local CraftKit = {}

-- Uses of a drainable that a loop leaves; how many times a recipe may repeat in a loop; how many recipes a chain follows on;
-- the most work the loop search does (it runs once, on the whole catalogue).
CraftKit.reserve, CraftKit.maxRepeat, CraftKit.depth, CraftKit.budget = 5, 6, 3, 400000
-- Milliseconds a unit of a recipe's time takes (the same as the Tailoring loop's).
CraftKit.msPerTime = 33

-- ------------------------------------------------------------------ the catalogue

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

function CraftKit.read(recipe)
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
    CraftKit.consumption(rec)
    return rec
end

-- What it uses up, by full type, for the surplus rule, and the fuel among it. A fire starter that is a drainable (a lighter) gives
-- uses, kept in reserve, not itself; other slots that may take a whole item stay guarded by the last five (a roll of tape).
function CraftKit.consumption(rec)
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
local function variantOf(rec, result)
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
    return CraftKit.consumption(variant)
end

local catalog
-- Every recipe the game has loaded, read once: {list, byName, count, variants (a mapped recipe once for each result), sources (the
-- recipes, variants too, that make each kind)}.
function CraftKit.catalog()
    if catalog then return catalog end
    local built = {list = {}, byName = {}, takers = {}, makers = {}, variants = {}, sources = {}, count = 0}
    local all = Safe.read(function() return getScriptManager():getAllCraftRecipes() end)
    for index = 0, all and all:size() - 1 or -1 do
        local rec = CraftKit.read(all:get(index))
        if rec then
            built.list[#built.list + 1] = rec
            built.byName[rec.name] = rec
            built.count = built.count + 1
            -- The recipes that use up each kind, for the chains.
            if (rec.free or rec.station) and not rec.skip then
                for kind in pairs(rec.consumed) do
                    built.takers[kind] = built.takers[kind] or {}
                    table.insert(built.takers[kind], rec)
                end
            end
            -- The station recipes that pay no XP and make one known thing: what fills another recipe's charge.
            if rec.station and not rec.skip and not rec.vague then
                local pays = false
                for _, amount in pairs(rec.perks) do if amount > 0 then pays = true end end
                if not pays then
                    for _, output in ipairs(rec.outputs) do
                        built.makers[output.type] = built.makers[output.type] or {}
                        table.insert(built.makers[output.type], rec)
                        -- What the charge turns back into when it is used up (a crucible of glass is an empty crucible again) is not
                        -- used up by making it.
                        local back = Safe.read(function() return getScriptManager():getItem(output.type):getReplaceOnDeplete() end)
                        if type(back) == "string" and back ~= "" then
                            if not back:find(".", 1, true) then back = (output.type:match("^(.-)%.") or "Base") .. "." .. back end
                            rec.consumed[back] = nil
                        end
                    end
                end
            end
        end
    end
    for _, rec in ipairs(built.list) do
        for _, result in ipairs(rec.mapped and not rec.skip and rec.mapped.results or {}) do
            local variant = variantOf(rec, result)
            if variant then
                built.variants[#built.variants + 1] = variant
                built.byName[variant.name] = variant
            end
        end
    end
    -- The recipes that make each kind for sure: where a lead-in looks for what a loop is short of.
    for _, group in ipairs({built.list, built.variants}) do
        for _, rec in ipairs(group) do
            if (rec.free or rec.station) and not rec.skip and not rec.vague then
                for _, output in ipairs(rec.outputs) do
                    if output.chance >= 1 then
                        built.sources[output.type] = built.sources[output.type] or {}
                        table.insert(built.sources[output.type], rec)
                    end
                end
            end
        end
    end
    -- A recipe's products may be set down on the floor (Carry) when it can be done from the floor and no recipe that is not done from
    -- the floor uses them up and pays XP (a rider, such as Carving on planks, works from what is carried and would not find them).
    for _, rec in ipairs(CraftKit.all(built)) do
        rec.setDown = rec.floor
        for _, output in ipairs(rec.outputs) do
            for _, taker in ipairs(built.takers[output.type] or {}) do
                local pays = false
                for _, amount in pairs(taker.perks) do if amount > 0 then pays = true end end
                if not taker.floor and pays then rec.setDown = false end
            end
        end
    end
    -- A drainable that holds no more uses than the reserve when full (a sandbag: 4) could never keep that reserve: such a slot is guarded
    -- by the last five bags instead, as whole items are. A charge a station fills is not (it is used to the end).
    for _, rec in ipairs(CraftKit.all(built)) do
        for _, slot in ipairs(rec.slots) do
            if slot.uses then
                for _, kind in ipairs(slot.types) do
                    local delta = not built.makers[kind] and Num.of(Safe.read(function() return getScriptManager():getItem(kind):getUseDelta() end, 0))
                    if delta and delta > 0 and 1 / delta <= CraftKit.reserve + 0.001 then
                        slot.whole = slot.whole or {}
                        slot.whole[kind], rec.consumed[kind] = true, true
                    end
                end
            end
        end
    end
    -- Every kind some recipe keeps as a tool.
    built.toolKinds = {}
    for _, rec in ipairs(built.list) do for kind in pairs(rec.tools) do built.toolKinds[kind] = true end end
    if built.count > 0 then catalog = built end
    return built
end

-- The recipes and the variants of the mapped ones, in one list.
function CraftKit.all(built)
    local all = {}
    for _, rec in ipairs(built.list) do all[#all + 1] = rec end
    for _, rec in ipairs(built.variants) do all[#all + 1] = rec end
    return all
end

local keepsakes = {}
function CraftKit.reset() catalog, CraftKit.loopCache, CraftKit.available, keepsakes = nil, nil, {}, {}; if CraftKit.forgetAdmit then CraftKit.forgetAdmit() end; if CraftKit.forgetChoice then CraftKit.forgetChoice() end end
CraftKit.available = {}

-- ------------------------------------------------------------------ loops

-- Whether these recipes, each run the given number of times, give back everything they use up. Returns what each full type
-- was used up and made (the cycle's), and the uses of drainables it spent; nil when anything comes back short. A slot that
-- takes one of several types counts against the one the cycle makes most of.
-- How many items of a kind a slot takes.
function CraftKit.takes(slot, kind)
    return slot.per and slot.per[kind] or slot.count
end

local function balance(recs, repeats)
    local made = {}
    for n, rec in ipairs(recs) do
        for _, output in ipairs(rec.outputs) do made[output.type] = (made[output.type] or 0) + repeats[n] * output.count end
    end
    local used, uses, picks = {}, 0, {}
    for n, rec in ipairs(recs) do
        picks[n] = {}
        for index, slot in ipairs(rec.slots) do
            -- Uses of a drainable, and fuel burnt (charcoal, a fire starter), are what a loop costs.
            if slot.uses or (slot.fuel and not slot.keep) then
                uses = uses + repeats[n] * slot.count
            elseif not slot.keep then
                local pick, most = slot.types[1], -1
                for _, kind in ipairs(slot.types) do
                    if (made[kind] or 0) > most then pick, most = kind, made[kind] or 0 end
                end
                if pick then
                    used[pick] = (used[pick] or 0) + repeats[n] * CraftKit.takes(slot, pick)
                    picks[n][index] = pick
                end
            end
        end
    end
    for kind, count in pairs(used) do
        if (made[kind] or 0) < count then return nil end
    end
    return used, made, uses, picks
end

-- The smallest repeat counts (fewest crafts in all, up to maxRepeat each) that balance these recipes.
local function repeatsFor(recs, maxRepeat)
    local best, bestSum, bestUsed, bestMade, bestUses, bestPicks
    local repeats, count = {}, #recs
    local function walk(at, sum)
        if at > count then
            if best and sum >= bestSum then return end
            local used, made, uses, picks = balance(recs, repeats)
            if used then
                best, bestSum, bestUsed, bestMade, bestUses, bestPicks = {}, sum, used, made, uses, picks
                for n = 1, count do best[n] = repeats[n] end
            end
            return
        end
        for times = 1, maxRepeat do
            repeats[at] = times
            walk(at + 1, sum + times)
        end
    end
    walk(1, 0)
    return best, bestUsed, bestMade, bestUses, bestPicks
end

-- Every loop among these recipes (plain records: name, slots, outputs, perks, time): sets of two or three recipes where each
-- makes something another takes, and some whole-number repeat of each gives back all that the set uses up. Each loop is
-- {key, names, repeats, recs, uses, xp (per perk, one cycle), ms, types (what it uses up and gives back), picks (for each recipe, the kind
-- the balance takes for each slot)}.
function CraftKit.cycles(recs, options)
    options = options or {}
    local maxLen, maxRepeat, budget = options.maxLen or 3, options.maxRepeat or CraftKit.maxRepeat, options.budget or CraftKit.budget
    local takers = {}
    for index, rec in ipairs(recs) do
        local seen = {}
        for _, slot in ipairs(rec.slots) do
            if not slot.keep and not slot.uses and not slot.fuel then
                for _, kind in ipairs(slot.types) do
                    if not seen[kind] then
                        seen[kind] = true
                        takers[kind] = takers[kind] or {}
                        takers[kind][#takers[kind] + 1] = index
                    end
                end
            end
        end
    end
    -- succ[i][j]: recipe i makes something recipe j takes.
    local succ = {}
    for index, rec in ipairs(recs) do
        for _, output in ipairs(rec.outputs) do
            if output.chance >= 1 then
                for _, other in ipairs(takers[output.type] or {}) do
                    if other ~= index then
                        succ[index] = succ[index] or {}
                        succ[index][other] = true
                    end
                end
            end
        end
    end
    local found, byKey, steps = {}, {}, 0
    local function evaluate(indexes)
        local set = {}
        for n, index in ipairs(indexes) do set[n] = recs[index] end
        local xp, any = {}, false
        for _, rec in ipairs(set) do
            for perk, amount in pairs(rec.perks) do xp[perk] = true; any = any or amount > 0 end
        end
        if not any then return end
        -- A loop that makes what its own steps keep as tools (tongs forged and smelted down) spends its tools: not a loop to run.
        local kept, made = {}, {}
        for _, rec in ipairs(set) do
            for kind in pairs(rec.tools or {}) do kept[kind] = true end
            for _, output in ipairs(rec.outputs) do made[output.type] = true end
        end
        for kind in pairs(made) do if kept[kind] then return end end
        local repeats, _, _, uses, picks = repeatsFor(set, maxRepeat)
        if not repeats then return end
        local sorted = {}
        for n, rec in ipairs(set) do sorted[n] = rec.name end
        table.sort(sorted)
        local key = table.concat(sorted, "+")
        if byKey[key] then return end
        local loop = {key = key, names = {}, repeats = repeats, recs = set, uses = uses, xp = {}, ms = 0, types = {}, picks = picks}
        for n, rec in ipairs(set) do
            loop.names[n] = rec.name
            loop.ms = loop.ms + repeats[n] * rec.time * CraftKit.msPerTime
            for perk, amount in pairs(rec.perks) do loop.xp[perk] = (loop.xp[perk] or 0) + repeats[n] * amount end
        end
        -- What the loop cycles, for the check of its first cycle: the kinds its steps use up that its steps also make. Other kinds a
        -- slot takes (scrap in a sheet's slot) are feedstock, which the loop does not give back and the first cycle does not judge.
        local watched, gives = {}, made
        for _, rec in ipairs(set) do
            for _, slot in ipairs(rec.slots) do
                if not slot.keep and not slot.fuel then
                    for _, kind in ipairs(slot.types) do
                        if gives[kind] and not watched[kind] then watched[kind] = true; loop.types[#loop.types + 1] = kind end
                    end
                end
            end
        end
        table.sort(loop.types)
        byKey[key] = loop
        found[#found + 1] = loop
    end
    local function inside(indexes)
        -- A set that holds a smaller loop is that loop with something added.
        for skip = 1, #indexes do
            local part = {}
            for n, index in ipairs(indexes) do if n ~= skip then part[#part + 1] = recs[index].name end end
            if #part >= 2 then
                table.sort(part)
                if byKey[table.concat(part, "+")] then return true end
            end
        end
        return false
    end
    -- Two recipes that feed each other first, then rings of three (one that holds a loop already is skipped).
    local pred = {}
    for index, out in pairs(succ) do
        for other in pairs(out) do
            pred[other] = pred[other] or {}
            pred[other][index] = true
        end
    end
    for first = 1, #recs do
        for second in pairs(succ[first] or {}) do
            steps = steps + 1
            if second > first and succ[second] and succ[second][first] then evaluate({first, second}) end
        end
    end
    if maxLen >= 3 then
        for first = 1, #recs do
            local out, back = succ[first], pred[first]
            if out and back then
                for second in pairs(out) do
                    local onward = succ[second]
                    if second > first and onward then
                        -- Walk the smaller side: what the second makes something of, or what feeds the first.
                        for third in pairs(back) do
                            steps = steps + 1
                            if steps > budget then break end
                            if third > first and third ~= second and onward[third] then
                                local indexes = {first, second, third}
                                if not inside(indexes) then evaluate(indexes) end
                            end
                        end
                    end
                end
            end
        end
    end
    found.truncated = steps > budget
    table.sort(found, function(a, b) return a.key < b.key end)
    return found
end

-- The loops of the loaded recipes, in the hands, on a surface or at a station (found once; a station loop runs only where a
-- station stands). A recipe that takes fluid or energy never takes part; one that makes one of many items by a mapper takes part once
-- for each result it can make (CraftKit.variants); a recipe whose many items cannot be told apart does not.
function CraftKit.loops()
    if CraftKit.loopCache then return CraftKit.loopCache end
    local usable = {}
    for _, rec in ipairs(CraftKit.all(CraftKit.catalog())) do
        if (rec.free or rec.station) and not rec.skip and not rec.vague and #rec.outputs > 0 then usable[#usable + 1] = rec end
    end
    CraftKit.loopCache = CraftKit.cycles(usable)
    return CraftKit.loopCache
end

-- The loops that award a perk (its id: "MetalWelding").
function CraftKit.loopsFor(perk)
    local list = {}
    for _, loop in ipairs(CraftKit.loops()) do
        if (loop.xp[perk] or 0) > 0 then list[#list + 1] = loop end
    end
    return list
end

-- A loop set aside for good, with the reason (kept with the survivor, through Data/State's "Loops").
function CraftKit.blocked(player, key)
    if not player then return nil end
    local State = require "SecondNature/Core/Data/State"
    local rows = State.get(player, "Loops")
    return type(rows) == "table" and rows[key] or nil
end

function CraftKit.block(player, key, reason)
    local State = require "SecondNature/Core/Data/State"
    local rows = State.get(player, "Loops")
    rows = type(rows) == "table" and rows or {}
    rows[key] = reason
    State.set(player, "Loops", rows)
end

-- ------------------------------------------------------------------ chains

-- The XP a recipe pays a perk, plus what it makes can pay when it is the input of the next recipe, up to `depth` recipes on.
-- A recipe that makes a count of something is followed once for every whole set of that thing the next recipe takes. `follow`
-- says which recipes may come next and what each takes (see CraftKit.follow).
function CraftKit.chainXp(rec, perk, depth, follow, seen)
    local xp = rec.perks[perk] or 0
    if depth <= 0 then return xp end
    seen = seen or {}
    seen[rec.name] = true
    local more = 0
    for _, output in ipairs(rec.outputs) do
        local best = 0
        for _, next in ipairs(follow(output.type)) do
            if not seen[next.rec.name] then
                local value = math.floor(output.count / next.takes) * CraftKit.chainXp(next.rec, perk, depth - 1, follow, seen)
                if value > best then best = value end
            end
        end
        more = more + best
    end
    seen[rec.name] = nil
    return xp + more
end

-- The units of a scarce thing one run of a recipe uses up: its items and its uses of drainables (tools are kept).
function CraftKit.units(rec)
    local total = 0
    for _, slot in ipairs(rec.slots) do
        if not slot.keep then total = total + slot.count end
    end
    return total
end

-- ------------------------------------------------------------------ what the survivor has

local function drainable(item) return instanceof(item, "DrainableComboItem") == true end

-- The game's floor container for this survivor (what the loot window shows of the squares around), and the items lying beside the
-- survivor: its items and whatever lies on its own square (Carry).
local function floorOf(player) return require("SecondNature/Autopilot/Carry").floorOf(player) end
local function hereItems(player, floor) return require("SecondNature/Autopilot/Carry").hereItems(player, floor) end

-- What the survivor holds of each full type, carried and beside it: what a loop's first cycle is judged by.
local function holdings(player)
    local all = Chores.totals(player)
    for _, item in ipairs(hereItems(player, floorOf(player))) do
        local kind = Safe.call(item, "getFullType")
        if kind then all[kind] = (all[kind] or 0) + 1 end
    end
    return all
end

local function survey(ctx)
    ctx.cache = ctx.cache or {}
    if ctx.cache.kit then return ctx.cache.kit end
    local player = ctx.player
    local carried = Chores.carried(player)
    local s = {carried = carried, have = {}, free = {}, here = {}, hereFree = {}, stock = {}, made = ctx.plan and ctx.plan.made or {},
        floor = floorOf(player)}
    -- The craft surface within two tiles, found once for every recipe that wants one.
    s.surface = Safe.read(function() return HandcraftLogic.new(player, nil, nil):findCraftSurface(player, 2) end)
    local function count(item, have, free)
        local kind = Safe.call(item, "getFullType")
        if not kind then return end
        have[kind] = (have[kind] or 0) + 1
        if not Chores.guarded(item) and not Chores.fullBag(item) then
            free[kind] = free[kind] or {}
            free[kind][#free[kind] + 1] = item
        end
    end
    for _, entry in ipairs(carried.items) do count(entry.item, s.have, s.free) end
    for kind, list in pairs(s.free) do
        s.hereFree[kind] = {}
        for _, item in ipairs(list) do table.insert(s.hereFree[kind], item) end
    end
    for kind, n in pairs(s.have) do s.here[kind] = n end
    for _, item in ipairs(hereItems(player, s.floor)) do
        count(item, s.here, s.hereFree)
        local kind = Safe.call(item, "getFullType")
        if kind then s.stock[kind] = (s.stock[kind] or 0) + 1 end
    end
    -- What lies at the source of stock borrowed for this plan counts toward the last five.
    for _, loan in ipairs(ctx.state and ctx.state.loans or {}) do
        if loan.plan and loan.fungible and loan.origin then
            local held = Safe.read(function() return loan.origin:getItems() end)
            local n = 0
            for index = 0, held and held:size() - 1 or -1 do
                if Safe.call(held:get(index), "getFullType") == loan.fullType then n = n + 1 end
            end
            s.stock[loan.fullType] = (s.stock[loan.fullType] or 0) + n
        end
    end
    ctx.cache.kit = s
    return s
end

-- What is at hand for a recipe: carried, and beside the survivor for a craft that can be done from the floor.
local function haveFor(s, rec) return rec.floor and s.here or s.have end
local function freeFor(s, rec) return rec.floor and s.hereFree or s.free end

-- The stations in the roaming circle, looked at once a survey and only when a station recipe is asked about.
local function stationsOf(ctx, s)
    if s.stations == nil then
        local Stations = require "SecondNature/Autopilot/Stations"
        s.stations = Stations.near(ctx.player, ctx.state) or {}
    end
    return s.stations
end

-- The station nearest the survivor that makes the recipe, or nil.
local function stationFor(ctx, s, rec)
    local Stations = require "SecondNature/Autopilot/Stations"
    return Stations.pick(stationsOf(ctx, s), rec.base or rec.name, ctx.player)
end

-- How many of a fuel kind a craft leaves (the player's allowance), or nil when no fuel is to be burnt at all.
function CraftKit.fuelKeep()
    local ok, Options = pcall(require, "SecondNature/Autopilot/Options")
    if not ok or type(Options) ~= "table" or type(Options.fuelKeep) ~= "function" then return Chores.keep end
    return Options.fuelKeep()
end

-- The keep floors of a recipe's fuel, for Chores.probe.
local function keepOf(rec)
    if not rec.fuel then return nil end
    local floor, out = CraftKit.fuelKeep() or Chores.keep, {}
    for kind in pairs(rec.fuel) do out[kind] = floor end
    return out
end

-- Whether the player is away from the controls (a recipe that lights a fire waits for them).
local function away(player)
    return require("SecondNature/Core/Body/Presence").level(require("SecondNature/Core/Body/Body").of(player)) == "away"
end

-- Whether a recipe can be made here at all now: in the hands or on a surface, or at a station in the circle; not one that burns fuel
-- when the allowance burns none; not one that lights a fire while the player is away.
-- A crafting skill that keeps still (all but the station skills) uses a station only where the survivor already stands at one.
local function usable(ctx, s, rec)
    if rec.skip then return false end
    if rec.burns and CraftKit.fuelKeep() == nil then return false end
    if rec.fire and away(ctx.player) then return false end
    -- The game's craft action stops in the dark unless the recipe says otherwise (ISHandcraftAction:update).
    if not rec.dark and Safe.call(ctx.player, "tooDarkToRead") == true then s.dark = true; return false end
    if rec.free then return true end
    if not rec.station then return false end
    local station = stationFor(ctx, s, rec)
    if not station then return false end
    if ctx.entry and ctx.entry.exposure == "still" then return require("SecondNature/Autopilot/Stations").reach(ctx.player, station) end
    return true
end

-- Whether the game lets this survivor make the recipe (learned, skilled), for a short while after it was asked.
local function available(ctx, rec)
    local player, at = ctx.player, getTimestampMs()
    local row = CraftKit.available[rec.name]
    if row and row.level == ctx.level and row.player == player and at >= row.at and at - row.at < 20000 then return row.ok end
    local logic = Safe.read(function() return HandcraftLogic.new(player, nil, nil) end)
    -- Known and skilled, whatever is carried (the game's isRecipeAvailableForCharacter also asks that the inputs are at hand).
    local ok = logic ~= nil and Safe.read(function() return logic:isValidRecipeForCharacter(rec.recipe) end, false) == true
    CraftKit.available[rec.name] = {ok = ok, at = at, level = ctx.level, player = player}
    return ok
end

-- Whether something of every kind a recipe takes is at hand (a quick look before asking the game).
local function stocked(rec, have)
    for _, slot in ipairs(rec.slots) do
        if #slot.types < 200 then
            local any = false
            for _, kind in ipairs(slot.types) do if (have[kind] or 0) > 0 then any = true; break end end
            if not any then return false, slot end
        end
    end
    return true
end

-- Like stocked, but the stuff a recipe uses up must have something to spare (more than the last five, or made by the plan): what
-- only the reserve is carried of has to be fetched.
local function stockedSpare(s, rec)
    local have = haveFor(s, rec)
    for _, slot in ipairs(rec.slots) do
        if #slot.types < 200 then
            local any = false
            for _, kind in ipairs(slot.types) do
                local n = have[kind] or 0
                local floor = rec.fuel and rec.fuel[kind] and (CraftKit.fuelKeep() or Chores.keep) or Chores.keep
                -- A tool, uses of a drainable, or what comes back (an empty crucible a charge turns back into): one is enough.
                if slot.keep or slot.uses or not rec.consumed[kind] then any = n > 0
                else any = n + (s.stock[kind] or 0) - floor >= slot.count or (s.made[kind] or 0) >= slot.count end
                if any then break end
            end
            if not any then return false, slot end
        end
    end
    return true
end

-- Whether what one craft of the recipe takes is at hand, counted and unprotected, with no floor kept: the gate for a loop's walk to
-- a station or table.
local function stockedCount(s, rec)
    local free = freeFor(s, rec)
    for _, slot in ipairs(rec.slots) do
        if #slot.types < 200 then
            local takes = (slot.keep or slot.uses) and 1 or slot.count
            local most = 0
            for _, kind in ipairs(slot.types) do most = math.max(most, free[kind] and #free[kind] or 0) end
            if most < takes then return false end
        end
    end
    return true
end

-- What a loop's steps give back, by full type.
local function loopGives(loop)
    local gives = {}
    for _, other in ipairs(loop.recs) do
        for _, output in ipairs(other.outputs) do gives[output.type] = true end
    end
    return gives
end

-- What a step of a loop uses up that the loop does not give back, for the surplus rule (#253): the kinds its own steps output are
-- the loop's to cycle, so the last five of them need not stay; every other kind the slot accepts (scissors in a steel slot, a mail
-- bag in a sack slot) keeps the rule, and so do fuel and whole or mixed drainable items.
function CraftKit.loopConsumed(rec, loop)
    local gives, out = loopGives(loop), {}
    for kind in pairs(rec.consumed) do
        local whole = false
        for _, slot in ipairs(rec.slots) do if slot.whole and slot.whole[kind] then whole = true end end
        if not gives[kind] or whole or (rec.fuel and rec.fuel[kind]) then out[kind] = true end
    end
    return out
end

-- Whether a kind has a use beyond being material: a tool some recipe keeps, or anything the game does not list as a material (a container,
-- cookware, clothing, a weapon or tool, food, a keepsake). Loops and lead-ins use these up only when the player allows it (Options
-- craftKeepsakes), and always what the plan itself made. A kind with no script (a test's) is material.
function CraftKit.keepsake(kind)
    if keepsakes[kind] ~= nil then return keepsakes[kind] end
    local result = CraftKit.catalog().toolKinds[kind] == true
    if not result then
        local category = Safe.read(function() return getScriptManager():getItem(kind):getDisplayCategory() end)
        result = type(category) == "string" and category ~= "" and category ~= "Material" and category ~= "MaterialWeapon"
    end
    keepsakes[kind] = result
    return result
end

local function mayUseUp(s, kind, n)
    if not CraftKit.keepsake(kind) or (s.made[kind] or 0) >= n then return true end
    local ok, Options = pcall(require, "SecondNature/Autopilot/Options")
    return ok and type(Options) == "table" and type(Options.craftKeepsakes) == "function" and Options.craftKeepsakes() == true
end

-- A craft of the recipe started from this anchor, as Chores.probe takes it. `leave`: the uses of a drainable the craft must
-- leave behind it (a reserve, or the rest of a loop's cycle). `spare`: the surplus rule applies (a loop that has proved itself
-- gives back what it uses, so it does not; its fuel is still kept above the allowance). station: where a station recipe is made.
-- A step of a loop takes only what the loop gives back (and its fuel): feedstock goes in through a lead-in (`lead`), which keeps the
-- rule for every kind the loop does not give back.
local function craftOf(s, rec, anchor, leave, loop, spare, station, lead)
    local consumed = rec.consumed
    if not spare then consumed = loop and CraftKit.loopConsumed(rec, loop) or rec.fuel or {} end
    local craft = {recipe = rec.recipe, anchor = anchor, rec = rec, loop = loop, consumed = consumed, tools = rec.tools,
        station = station}
    if station then
        local Stations = require "SecondNature/Autopilot/Stations"
        craft.before = function(player) return Stations.claim(player, station.object) end
    end
    craft.make = function(player, containers)
        local list = containers
        if rec.floor and s.floor then
            list = {}
            for _, container in ipairs(containers) do list[#list + 1] = container end
            list[#list + 1] = s.floor
        end
        -- A loop's step supplies the kinds the balance chose, all it takes of them, so that the game does not fill the rest of a slot from
        -- whatever its containers hold first (scrap, chunks); a lead-in supplies all it takes of the kind it starts from.
        local chosen
        if loop and not spare then
            local free, at = freeFor(s, rec), nil
            for n, other in ipairs(loop.recs) do if other == rec then at = n end end
            local anchorKind = anchor and Safe.call(anchor, "getFullType")
            chosen = {}
            for index, slot in ipairs(rec.slots) do
                if not slot.keep and not slot.uses and not slot.fuel and #slot.types < 200 then
                    local kind = not lead and at and loop.picks and loop.picks[at][index]
                    if not kind and anchorKind then for _, t in ipairs(slot.types) do if t == anchorKind then kind = t end end end
                    if kind then
                        local items, takes = {}, CraftKit.takes(slot, kind)
                        if anchor and anchorKind == kind then items[1] = anchor end
                        for _, item in ipairs(free[kind] or {}) do
                            if #items < takes and item ~= anchor then items[#items + 1] = item end
                        end
                        if #items < takes then return nil end
                        chosen[#chosen + 1] = {index = index, items = items}
                    end
                end
            end
        end
        local logic, inputs = Chores.logic(player, rec.recipe, anchor, list, rec.surface and (s.surface or true), station, chosen)
        if not logic then return nil end
        local gives = loop and not spare and not lead and loopGives(loop)
        local tally = {}
        for _, input in ipairs(inputs or {}) do
            local taken = Safe.call(input, "getFullType")
            if taken and loop and rec.consumed[taken] then tally[taken] = (tally[taken] or 0) + 1 end
            if gives and taken and rec.consumed[taken] and not gives[taken] and not (rec.fuel and rec.fuel[taken]) then return nil end
            -- Uses of a drainable: what is left after this craft must stay above what the cycle or the reserve asks. Only a real
            -- drainable has uses to count (an ordinary item reports one).
            -- A charge a station fills (a crucible of glass) is used to the end: it is made again, not kept in reserve.
            if leave > 0 and drainable(input) and not CraftKit.catalog().makers[Safe.call(input, "getFullType") or ""] then
                local left, kind = Num.of(Safe.call(input, "getCurrentUses"), 0), Safe.call(input, "getFullType")
                for _, slot in ipairs(rec.slots) do
                    if (slot.uses or (slot.fuel and slot.partial and slot.partial[kind])) and not (slot.whole and slot.whole[kind]) and left - slot.count < leave then
                        for _, t in ipairs(slot.types) do if t == kind then return nil end end
                    end
                end
            end
        end
        for kind, n in pairs(tally) do if not mayUseUp(s, kind, n) then return nil end end
        return logic, inputs
    end
    -- It is done when the game's craft action ran (craft.performed, set where it is queued) and its anchor is used up: neither carried
    -- nor lying beside the survivor (not by its container, which an item taken from the loot window's floor keeps after it is used
    -- up); or, with nothing used up, when the XP comes. A survivor who has walked off leaves an untouched anchor behind: that is not a
    -- craft made.
    if anchor then
        local id = Chores.idOf(anchor)
        craft.gone = function(player)
            if craft.performed == false then return false end
            if Chores.find(player, id) then return false end
            for _, item in ipairs(hereItems(player, floorOf(player))) do
                if Chores.idOf(item) == id then return false end
            end
            return true
        end
    end
    return craft
end

-- A craft of this recipe the game accepts now and the surplus rule allows, or nil. rider: only what the plan made may be used.
-- A station recipe with its station out of reach gives {walk = station} instead, when what it needs is at hand to spare.
local function craftNow(ctx, s, rec, leave, loop, perk, spare, rider, lead)
    -- Every craft, a loop's too: the fuel allowance, the melt that waits for the player, the dark.
    if not usable(ctx, s, rec) then return nil end
    if rec.surface and not s.surface then
        -- Away from the table it worked at before a walk to a station: back to that table, when what it needs is at hand.
        local at = ctx.plan and ctx.plan.craftSurface
        local square = at and getCell and Safe.read(function() return getCell():getGridSquare(at.x, at.y, at.z) end)
        if not square or rider or not (spare and stockedSpare(s, rec) or not spare and stockedCount(s, rec)) then return nil end
        return {walk = {square = square, x = at.x, y = at.y, z = at.z, title = "work surface it used before"}, rec = rec}
    end
    local station
    if rec.station then
        station = stationFor(ctx, s, rec)
        if not station then return nil end
        local Stations = require "SecondNature/Autopilot/Stations"
        if not Stations.reach(ctx.player, station) then
            if rider or not (spare and stockedSpare(s, rec) or not spare and stockedCount(s, rec)) then return nil end
            return {walk = station, rec = rec}
        end
    end
    local have, free = haveFor(s, rec), freeFor(s, rec)
    local anchors, any = {}, false
    -- A loop's step (or a lead-in) starts from what it cycles, not from its fuel: the game fills the rest of the recipe around the item
    -- it is given, and what the survivor holds beside the loop's metal (feedstock) is not to be picked in its stead.
    local from
    if loop then
        for _, slot in ipairs(rec.slots) do
            if not slot.keep and not slot.uses and not slot.fuel then from = slot; break end
        end
    end
    for _, slot in ipairs(rec.slots) do
        if not slot.keep and not slot.uses and (not from or slot == from) then
            any = true
            local kinds = {}
            for _, kind in ipairs(slot.types) do
                if (have[kind] or 0) > 0 and free[kind] and (not rider or (s.made[kind] or 0) > 0) then kinds[#kinds + 1] = kind end
            end
            -- The kind there is most of first: it is the one with something to spare.
            -- A loop's own kinds first: what it gives back is the one to start from; a lead-in starts from what the loop does not
            -- give back, and a step of the loop takes nothing else when it has the kinds it gives back to take.
            local gives = loop and loopGives(loop) or {}
            local given = false
            for _, kind in ipairs(kinds) do if gives[kind] then given = true end end
            if loop and not spare and not lead and given then
                local only = {}
                for _, kind in ipairs(kinds) do if gives[kind] then only[#only + 1] = kind end end
                kinds = only
            end
            -- Nothing the player may want to keep (a tool, a cup, a coin purse) is where a loop or lead-in begins.
            if loop then
                local fit = {}
                for _, kind in ipairs(kinds) do if mayUseUp(s, kind, 1) then fit[#fit + 1] = kind end end
                kinds = fit
            end
            local first = not lead
            Sort.sort(kinds, function(a, b)
                if (gives[a] or false) ~= (gives[b] or false) then return (gives[a] or false) == first end
                return (have[a] or 0) > (have[b] or 0)
            end)
            for index = 1, math.min(#kinds, 4) do
                anchors[#anchors + 1] = craftOf(s, rec, free[kinds[index]][1], leave, loop, spare, station, lead)
            end
            break
        end
    end
    if not any and not rider then
        -- Nothing is used up (sharpening a blade, mending a saw: both inputs are tools): the game picks them, and the XP shows it.
        local craft = craftOf(s, rec, nil, leave, loop, spare, station, lead)
        local perkObject = Perks and Perks[perk]
        craft.measure = function(player) return -Num.of(Safe.call(player:getXp(), "getXP", perkObject), 0) end
        anchors[1] = craft
    end
    if #anchors == 0 then return nil end
    local probe = {player = ctx.player, stock = s.stock, made = s.made, only = rider, keep = keepOf(rec)}
    return Chores.probe(probe, anchors, 1)[1]
end

-- ------------------------------------------------------------------ choosing

local function titleOf(perk)
    local Look = require "SecondNature/Autopilot/Look"
    return Look.skillName(perk)
end

-- The recipes that could use what a recipe makes, with what they take of it: the rest of what they need is at hand.
local function followOf(ctx, s, kit)
    local memo = {}
    return function(kind)
        if memo[kind] then return memo[kind] end
        local out = {}
        for _, rec in ipairs(kit.takers[kind] or {}) do
            local takes, rest = 1, true
            for _, slot in ipairs(rec.slots) do
                local this = false
                for _, t in ipairs(slot.types) do if t == kind then this = true end end
                if this and not slot.keep and not slot.uses then takes = slot.count
                elseif not this and #slot.types < 200 then
                    local any = false
                    for _, t in ipairs(slot.types) do if (haveFor(s, rec)[t] or 0) > 0 then any = true; break end end
                    if not any then rest = false end
                end
            end
            if rest and usable(ctx, s, rec) and available(ctx, rec) then out[#out + 1] = {rec = rec, takes = takes} end
        end
        memo[kind] = out
        return out
    end
end

-- Whether every recipe of a loop could run once the one before has: its tools and inputs are at hand (or made by the loop), so that
-- a loop is never begun that cannot give back what it takes (the cut sheet with no torch to weld it, the sack with no thread).
local function loopReady(ctx, s, loop, extra)
    local made = {}
    for _, rec in ipairs(loop.recs) do for _, output in ipairs(rec.outputs) do made[output.type] = true end end
    for _, rec in ipairs(loop.recs) do
        if not usable(ctx, s, rec) or not available(ctx, rec) or (rec.surface and not s.surface) then return false end
        local free = freeFor(s, rec)
        for _, slot in ipairs(rec.slots) do
            if #slot.types < 200 then
                local ok = false
                for _, kind in ipairs(slot.types) do
                    if made[kind] or free[kind] then ok = true; break end
                end
                if not ok then return false end
            end
        end
    end
    -- The fuel the whole cycle burns must be there to spare beyond the allowance, or a cycle begun could not give the metal back.
    local burns, kinds = 0, {}
    for n, rec in ipairs(loop.recs) do
        for _, slot in ipairs(rec.slots) do
            local counts = false
            for _, kind in ipairs(slot.types) do
                if rec.fuel and rec.fuel[kind] then kinds[kind], counts = true, true end
            end
            if counts then burns = burns + loop.repeats[n] * slot.count end
        end
    end
    if burns > 0 then
        local floor = CraftKit.fuelKeep()
        if not floor then return false end
        local spare = 0
        for kind in pairs(kinds) do spare = spare + math.max(0, (s.have[kind] or 0) + (s.stock[kind] or 0) - floor) end
        if spare < burns + (extra or 0) then return false end
    end
    return true
end

-- The uses of drainables and fuel one craft of the recipe spends (what balance counts as a loop's cost).
local function usesOf(rec)
    local total = 0
    for _, slot in ipairs(rec.slots) do
        if slot.uses or (slot.fuel and not slot.keep) then total = total + slot.count end
    end
    return total
end

-- Whether a loop stands between two whole cycles: every recipe has run the same whole number of times its repeat count (none yet counts).
local function between(loop, runs)
    if not runs then return true end
    local cycles
    for n, name in ipairs(loop.names) do
        local times = (runs.ran[name] or 0) / loop.repeats[n]
        if times ~= math.floor(times) or (cycles and times ~= cycles) then return false end
        cycles = times
    end
    return true
end

-- What a recipe makes weighs: a variant of a mapped recipe, what it makes for its own result.
function CraftKit.weightOf(rec)
    if not rec.base then return require("SecondNature/Autopilot/Carry").recipeWeight(rec.recipe) end
    local total = 0
    for _, output in ipairs(rec.outputs) do
        total = total + output.count * Num.of(Safe.read(function() return getScriptManager():getItem(output.type):getActualWeight() end, 0), 0)
    end
    return total
end

-- Whether what every step of a cycle makes fits on the survivor, so that a cycle never begins that cannot finish (two tires made into a
-- double that fits, whose split then makes a load that does not). The steps' outputs are counted together, as each step's inputs are
-- still carried when its output is added; a floor recipe's heavy products are set down at once, so they are counted only while they
-- are carried, and need room on the square instead (Carry.verdict, with the inputs a step uses up credited). Products a cut batch
-- left carried are set down first.
local function loopFits(ctx, loop)
    local Carry = require "SecondNature/Autopilot/Carry"
    local held, freed = 0, 0
    local owed = ctx.entry and Carry.owedItems(ctx.player, ctx.entry.id) or {}
    if #owed > 0 then freed = Carry.canSetDown(ctx.player, owed) or 0 end
    for n, rec in ipairs(loop.recs) do
        local weight = CraftKit.weightOf(rec) * loop.repeats[n]
        if weight > 0 then
            local verdict, why = Carry.verdict(ctx.player, weight, held, 0, rec, freed, true)
            if not verdict then survey(ctx).heavyWhy = Carry.words[why]; return false end
            if verdict == "carry" then held = held + weight end
        end
    end
    return true
end

-- ------------------------------------------------------------------ lead-in

-- The most of one kind (of `only`, when given) that lies free for a slot.
local function mostFree(free, slot, only)
    local most = 0
    for _, kind in ipairs(slot.types) do
        if not only or only[kind] then most = math.max(most, free[kind] and #free[kind] or 0) end
    end
    return most
end

-- What a slot has to spare for a craft that uses it up: the most of one kind that lies free, less the last five of a kind the loop does
-- not give back (the fuel allowance for fuel), as Chores.probe will keep them, except what the plan itself made.
local function spareOf(s, rec, slot, gives)
    local free, have = freeFor(s, rec), haveFor(s, rec)
    local plain = not slot.keep and not slot.uses
    local most = 0
    for _, kind in ipairs(slot.types) do
        local n = free[kind] and #free[kind] or 0
        if plain and not gives[kind] then
            local floor = rec.fuel and rec.fuel[kind] and (CraftKit.fuelKeep() or Chores.keep) or Chores.keep
            -- What this plan made is its own to use up, the last five or not.
            n = math.min(n, math.max((have[kind] or 0) + (s.stock[kind] or 0) - floor, s.made[kind] or 0))
        end
        most = math.max(most, n)
    end
    return most
end

-- What keeps a step of a loop from beginning: the one slot of it that holds none of what the loop gives back (or too little), as
-- {slot, short, kinds (what would fill it: the loop's own kinds the slot takes, else any it takes)}. nil when the step has all it
-- takes; false when more than one slot is short, or what is short is a tool, uses of a drainable or fuel (no lead-in makes those).
local function startGap(s, rec, gives)
    local free = freeFor(s, rec)
    local gap
    for _, slot in ipairs(rec.slots) do
        if #slot.types < 200 then
            local plain = not slot.keep and not slot.uses and not slot.fuel
            local only
            for _, kind in ipairs(plain and slot.types or {}) do
                if gives[kind] then only = only or {}; only[kind] = true end
            end
            local takes = plain and slot.count or 1
            local most = mostFree(free, slot, only)
            if most < takes then
                if not plain or gap then return false end
                local kinds = {}
                for _, kind in ipairs(slot.types) do if not only or only[kind] then kinds[#kinds + 1] = kind end end
                gap = {slot = slot, short = takes - most, kinds = kinds}
            end
        end
    end
    return gap
end

-- The craft to make now toward `short` more of one of these kinds, from what the survivor has to spare: a recipe that makes one
-- (CraftKit.catalog().sources) and whose own inputs are at hand, or at hand but for one slot that another recipe can fill, up to
-- CraftKit.depth recipes deep (jewellery to scrap to sheet). Each recipe is counted once over the whole chain. {rec, depth} for the
-- recipe whose inputs are all at hand, the nearest there is (and the fuel the whole chain burns); out.lacks gets what the nearest chain with feedstock in hand still lacks (a
-- tool, fuel).
local function reach(ctx, s, gives, kinds, avoid, short, depth, seen, fuel, out)
    local sources = CraftKit.catalog().sources
    local best
    for _, kind in ipairs(kinds) do
        for _, rec in ipairs(sources[kind] or {}) do
            -- Never from what fills the very slot that is short (coins scrapped for the scrap that a sheet takes in place of coins).
            local feeds = false
            for consumed in pairs(rec.consumed) do if avoid[consumed] then feeds = true; break end end
            if not seen[rec.name] and not feeds and usable(ctx, s, rec) and available(ctx, rec) then
                local made = 0
                for _, output in ipairs(rec.outputs) do if output.type == kind then made = made + output.count end end
                local crafts = math.ceil(short / math.max(1, made))
                local gaps, lacks, burn = {}, {}, 0
                for _, slot in ipairs(rec.slots) do
                    if slot.fuel and not slot.keep then burn = burn + slot.count * crafts end
                    if #slot.types < 200 then
                        local most = spareOf(s, rec, slot, gives)
                        if slot.keep or slot.uses then
                            if most < 1 then lacks[#lacks + 1] = slot end
                        elseif most < slot.count * crafts then
                            if slot.fuel then lacks[#lacks + 1] = slot else gaps[#gaps + 1] = {slot = slot, short = slot.count * crafts - most} end
                        end
                    end
                end
                if #lacks == 0 and #gaps == 0 then
                    if not best or depth < best.depth then best = {rec = rec, depth = depth, fuel = fuel + burn} end
                elseif #gaps == 0 and out and (not out.lacks or #lacks < #out.lacks) then
                    out.lacks = {}
                    for _, slot in ipairs(lacks) do out.lacks[#out.lacks + 1] = {rec = rec, slot = slot} end
                elseif #lacks == 0 and #gaps == 1 and depth < CraftKit.depth and (not best or depth + 1 < best.depth) then
                    local deeper = {}
                    for name in pairs(seen) do deeper[name] = true end
                    deeper[rec.name] = true
                    local now = {}
                    for _, kind in ipairs(gaps[1].slot.types) do now[kind] = true end
                    local sub = reach(ctx, s, gives, gaps[1].slot.types, now, gaps[1].short, depth + 1, deeper, fuel + burn, out)
                    if sub and (not best or sub.depth < best.depth) then best = sub end
                end
            end
        end
    end
    return best
end

-- The lead-in of a loop that cannot begin: the craft toward the one thing its first step lacks (the recipe to make now, the nearest
-- there is), or nil. Second: what the nearest lead-in with feedstock in hand lacks of tools or fuel (slots of its recipe).
local function leadIn(ctx, s, loop)
    local gives, out, best = loopGives(loop), {}, nil
    for _, rec in ipairs(loop.recs) do
        local gap = startGap(s, rec, gives)
        if gap == nil then return nil end
        if gap then
            local avoid = {}
            for _, kind in ipairs(gap.slot.types) do avoid[kind] = true end
            local found = reach(ctx, s, gives, gap.kinds, avoid, gap.short, 1, {[rec.name] = true}, 0, out)
            if found and (not best or found.depth < best.depth) then best = found end
        end
    end
    return best, out.lacks
end

-- Straight and loop methods for a perk, best first: {craft, rec, xp (chain or cycle), units, ms, loop}.
local function candidates(ctx, perk)
    local s = survey(ctx)
    local kit = CraftKit.catalog()
    local list = {}
    local follow = followOf(ctx, s, kit)
    for _, rec in ipairs(kit.list) do
        if (rec.perks[perk] or 0) > 0 and (rec.levels[perk] or 0) <= ctx.level and usable(ctx, s, rec)
                and stocked(rec, haveFor(s, rec)) and available(ctx, rec) then
            local craft = craftNow(ctx, s, rec, CraftKit.reserve, nil, perk, true, ctx.rider)
            if craft then
                local xp = CraftKit.chainXp(rec, perk, CraftKit.depth, follow)
                list[#list + 1] = {craft = craft, rec = rec, xp = xp, units = CraftKit.units(rec), ms = rec.time * CraftKit.msPerTime}
            end
        end
    end
    -- The charge a recipe draws on, made at a station when that charge is all the recipe lacks (glass melted into a crucible for
    -- the glass-blowing recipes). Only where nothing else can be made: what it makes is used by the next steps.
    if #list == 0 and not ctx.rider then
        local seen = {}
        for _, rec in ipairs(kit.list) do
            if (rec.perks[perk] or 0) > 0 and (rec.levels[perk] or 0) <= ctx.level and usable(ctx, s, rec) and available(ctx, rec) then
                local have, missing = haveFor(s, rec), {}
                for _, slot in ipairs(rec.slots) do
                    if #slot.types < 200 then
                        local any = false
                        for _, kind in ipairs(slot.types) do if (have[kind] or 0) > 0 then any = true; break end end
                        if not any then missing[#missing + 1] = slot end
                    end
                end
                -- Only when what it fills can be poured: the recipe's table is at hand, or the one it used before the walk.
                if #missing == 1 and missing[1].uses and (not rec.surface or s.surface or (ctx.plan and ctx.plan.craftSurface)) then
                    for _, kind in ipairs(missing[1].types) do
                        for _, maker in ipairs(kit.makers[kind] or {}) do
                            -- The melt waits for the player: said so when nothing else can be made.
                            if maker.fire and away(ctx.player) then s.fireWait = maker end
                            if not seen[maker.name] and usable(ctx, s, maker) and stocked(maker, haveFor(s, maker)) and available(ctx, maker) then
                                seen[maker.name] = true
                                local craft = craftNow(ctx, s, maker, CraftKit.reserve, nil, perk, true, false)
                                if craft then
                                    list[#list + 1] = {craft = craft, rec = maker, xp = rec.perks[perk], units = CraftKit.units(maker),
                                        ms = maker.time * CraftKit.msPerTime, feeds = rec}
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    -- A cycle under way keeps its materials, and a plan stays with the loop it began (and its lead-in) while that can go on: nothing else
    -- (another loop, another loop's lead-in, a straight craft) is made meanwhile, so that what the loop gives back is never taken for
    -- another's feedstock between its cycles.
    local active
    for _, loop in ipairs(ctx.rider and {} or CraftKit.loopsFor(perk)) do
        local runs = ctx.plan and ctx.plan.loops and ctx.plan.loops[loop.key]
        if runs and runs.count > 0 and not CraftKit.blocked(ctx.player, loop.key) then
            if not between(loop, runs) then active = loop
            elseif not active and ctx.plan.lastLoop == loop.key then active = loop end
        end
    end
    for _, loop in ipairs(ctx.rider and {} or CraftKit.loopsFor(perk)) do
        if not CraftKit.blocked(ctx.player, loop.key) then
            local runs = ctx.plan and ctx.plan.loops and ctx.plan.loops[loop.key]
            local proven = runs ~= nil and runs.verified == true
            local midway = runs ~= nil and runs.count > 0 and not proven
            -- A loop proves itself on one whole cycle first: the recipe furthest behind its repeat count goes next, never one that has
            -- had its share, and a cycle is begun only when all of it can run.
            -- `left`: the crafts each recipe still has in the cycle under way (its repeat count when between cycles).
            local cycles
            for n, rec in ipairs(loop.recs) do
                local whole = math.floor((runs and runs.ran[rec.name] or 0) / loop.repeats[n])
                cycles = cycles and math.min(cycles, whole) or whole
            end
            local left, order = {}, {}
            for n, rec in ipairs(loop.recs) do
                left[n] = math.max(0, loop.repeats[n] - ((runs and runs.ran[rec.name] or 0) - cycles * loop.repeats[n]))
                if proven or left[n] > 0 then order[#order + 1] = {n = n, rec = rec, behind = left[n]} end
            end
            table.sort(order, function(a, b) if a.behind ~= b.behind then return a.behind > b.behind end return a.n < b.n end)
            -- A cycle begins only when all of it can run, its fuel included, and what its steps make fits; one under way goes on.
            local begun = false
            if not between(loop, runs) or (loopReady(ctx, s, loop) and loopFits(ctx, loop)) then
                for _, row in ipairs(order) do
                    local rec = row.rec
                    if stocked(rec, haveFor(s, rec)) and available(ctx, rec) then
                        -- The uses of a drainable the rest of this cycle still takes after this craft stay behind it, with the reserve.
                        local after = 0
                        for n, other in ipairs(loop.recs) do
                            local crafts = n == row.n and left[n] - 1 or left[n]
                            after = after + math.max(0, crafts) * usesOf(other)
                        end
                        local leave = midway and 0 or CraftKit.reserve + after
                        -- No last-five surplus rule on a loop's inputs it gives back, proven or not (#253): a failed first cycle costs
                        -- one cycle's worth, and Chores.probe still refuses favourites, worn and held items. Fuel keeps its own rule.
                        local craft = craftNow(ctx, s, rec, leave, loop, perk, false, false)
                        if craft then
                            list[#list + 1] = {craft = craft, rec = rec, xp = loop.xp[perk], units = loop.uses, ms = loop.ms, loop = loop}
                            begun = true
                            break
                        end
                    end
                end
            end
            -- A loop that cannot begin from what it gives back may begin from feedstock the survivor has to spare: the lead-in
            -- (a one-way recipe, or a short chain of them) makes what its first step lacks, and then the loop runs. It is made only when
            -- the fuel of the whole chain and a full first cycle's are there beyond the allowance: it never leaves the loop unable to start.
            if not begun and not midway and between(loop, runs) then
                local step = leadIn(ctx, s, loop)
                if step and loopReady(ctx, s, loop, step.fuel) and loopFits(ctx, loop) then
                    local craft = craftNow(ctx, s, step.rec, CraftKit.reserve + loop.uses, loop, perk, false, false, true)
                    if craft then
                        list[#list + 1] = {craft = craft, rec = step.rec, xp = loop.xp[perk], units = loop.uses,
                            ms = loop.ms + step.rec.time * CraftKit.msPerTime, lead = loop}
                    end
                end
            end
        end
    end
    if active then
        local mine = {}
        for _, entry in ipairs(list) do if entry.loop == active or entry.lead == active then mine[#mine + 1] = entry end end
        if #mine > 0 then return mine end
    end
    return list
end

-- Better first: more XP for each scarce unit (a loop that uses nothing beats any that does), then more XP a minute.
local function better(a, b)
    local ra = a.units > 0 and a.xp / a.units or math.huge
    local rb = b.units > 0 and b.xp / b.units or math.huge
    local close = ra == rb or (ra ~= math.huge and rb ~= math.huge and math.abs(ra - rb) <= 0.01 * math.max(ra, rb))
    if not close then return ra > rb end
    -- Alike in cost, the one that gives its metal back (a loop, or the lead-in to one) is the better.
    local looped, other = (a.loop or a.lead) ~= nil, (b.loop or b.lead) ~= nil
    if looped ~= other then return looped end
    return a.xp / math.max(1, a.ms) > b.xp / math.max(1, b.ms)
end

-- The setup the plan's craft method works from: one craft, the best there is, with what it will do in words; or nil and why.
local recent = {}
function CraftKit.forgetChoice() recent = {} end
function CraftKit.choose(ctx, perk, options)
    options = options or {}
    -- Asked about every second while a plan waits: the answer stands for a moment, until something is carried or crafted.
    local s = survey(ctx)
    local key = perk .. (options.loopsOnly and ":loops" or "") .. (ctx.rider and ":rider" or "")
    local at, row = getTimestampMs(), recent[key]
    -- What is carried, the level, and where the survivor stands (a walk to a station ends somewhere else).
    local stamp = #s.carried.items .. "|" .. ctx.level .. "|" .. math.floor(Num.of(Safe.call(ctx.player, "getX"), 0)) .. ","
        .. math.floor(Num.of(Safe.call(ctx.player, "getY"), 0))
    if row and row.player == ctx.player and row.plan == ctx.plan and row.stamp == stamp and at >= row.at and at - row.at < 1500 then
        s.fireWait = row.fireWait
        return row.setup, row.why
    end
    local setup, why = CraftKit.pick(ctx, perk, options)
    recent[key] = {at = at, player = ctx.player, plan = ctx.plan, stamp = stamp, setup = setup, why = why, fireWait = s.fireWait}
    return setup, why
end

function CraftKit.pick(ctx, perk, options)
    local list = candidates(ctx, perk)
    if options.loopsOnly then
        local loops = {}
        for _, entry in ipairs(list) do if entry.loop or entry.lead then loops[#loops + 1] = entry end end
        list = loops
    end
    local best
    for _, entry in ipairs(list) do
        if not best or better(entry, best) then best = entry end
    end
    if not best then return nil, CraftKit.why(ctx, perk, options) end
    local rec = best.rec
    local label = rec.title
    if best.feeds then label = label .. " (for " .. best.feeds.title .. ")"
    elseif best.loop then label = label .. " (" .. #best.loop.names .. "-recipe loop, items come back)"
    elseif best.lead then
        local titles = {}
        for n, other in ipairs(best.lead.recs) do titles[n] = other.title end
        label = label .. " (to start the " .. table.concat(titles, " and ") .. " loop from what is spare)"
    elseif best.xp > (rec.perks[perk] or 0) then label = label .. " and what it makes" end
    local setup = {label = label, crafts = {best.craft}, rec = rec, loop = best.loop, lead = best.lead, xp = best.xp, units = best.units, ms = best.ms}
    -- The station is out of reach: the step walks to it first, and the next choice crafts there.
    if best.craft.walk then
        setup.walk, setup.crafts = best.craft.walk, {}
        -- The table it stands at now, to come back to for the surface crafts after the station.
        local here = survey(ctx).surface
        local square = here and Safe.read(function() return here:getSquare() end)
        if square then setup.surfaceAt = {x = square:getX(), y = square:getY(), z = square:getZ()} end
        setup.label = "Walking to the " .. tostring(best.craft.walk.title) .. " to make " .. label
    end
    return setup
end

-- An item kind as the player knows it: its script's DisplayName.
local function kindName(kind)
    local name = Safe.read(function() return getScriptManager():getItem(kind):getDisplayName() end, nil)
        or (type(getItemDisplayName) == "function" and Safe.read(function() return getItemDisplayName(kind) end, nil))
    return name or tostring(kind):gsub("^.*%.", "")
end

-- What a loop's slot lacks, in words, or nil when it has what a cycle takes. `fuelKeep`: what the fuel allowance leaves.
local function lackOf(s, rec, slot, loop, gives)
    local free = freeFor(s, rec)
    -- A step of a loop takes what the loop gives back, never feedstock (that goes in through a lead-in): holding some of that does not
    -- cover the slot, though it is what the survivor is nearest with.
    local most, given, hasGiven = 0, 0, false
    for _, kind in ipairs(slot.types) do
        local n = free[kind] and #free[kind] or 0
        most = math.max(most, n)
        if gives[kind] then hasGiven, given = true, math.max(given, n) end
    end
    local covers = (not slot.keep and not slot.uses and not slot.fuel and hasGiven) and given or most
    local takes = (slot.keep or slot.uses) and 1 or slot.count
    local more = false
    if slot.fuel and not slot.keep then
        -- The cycle's whole burn, and the allowance above it (loopReady's rule), over every kind of fuel the loop burns.
        local floor, burns = CraftKit.fuelKeep(), 0
        if not floor then return nil, most end
        for n, other in ipairs(loop.recs) do
            for _, o in ipairs(other.slots) do if o.fuel and not o.keep then burns = burns + loop.repeats[n] * o.count end end
        end
        local total = 0
        for _, kind in ipairs(slot.types) do total = total + (free[kind] and #free[kind] or 0) end
        if total >= burns + floor then return nil, most end
        takes, most, more = burns + floor, total, true
    elseif covers >= takes then
        return nil, most
    end
    -- A broad slot is named by a kind the loop itself makes (the one it cycles), the first it takes only if none.
    local kind = slot.types[1]
    for _, candidate in ipairs(slot.types) do if gives[candidate] then kind = candidate; break end end
    local text = (takes > 1 and (takes .. " ") or "") .. kindName(kind)
    if more and takes > 1 then return text, most end
    if #slot.types > 1 then text = text .. (takes > 1 and " of one kind" or " or something like it") end
    -- Feedstock a lead-in may begin from (coins or scrap: the scrap becomes the first sheet) is named too, when a few kinds.
    if #slot.types > 1 and #slot.types <= 3 and gives[kind] then
        local feed = {}
        for _, candidate in ipairs(slot.types) do if not gives[candidate] then feed[#feed + 1] = kindName(candidate) end end
        -- A lead-in uses feedstock only beyond the last five of it: the slot's amount and those five.
        if #feed > 0 then text = text .. " (or " .. ((slot.count or 1) + Chores.keep) .. " " .. table.concat(feed, " or ") .. " to start)" end
    end
    return text, most
end

-- What the closest open loop for the perk lacks to start, in words ("2 Tire - Old, Lug Wrench"), or nil when it lacks nothing carried or
-- nearby that it could start from (its trouble is a station, the light, ...). The loop lacking the fewest kinds is the closest, in the
-- step of its cycle nearest to stocked; a step that lacks no input is the one it would start with, and its blocker is named.
function CraftKit.loopNeeds(ctx, s, perk)
    local best, bestNear
    for _, loop in ipairs(CraftKit.loopsFor(perk)) do
        local open = not CraftKit.blocked(ctx.player, loop.key)
        for _, rec in ipairs(loop.recs) do
            if (rec.levels[perk] or 0) > ctx.level then open = false end
        end
        if open then
            local gives, ready = loopGives(loop), false
            local pick, pickNear
            for _, rec in ipairs(loop.recs) do
                local lacks, near = {}, 0
                for _, slot in ipairs(rec.slots) do
                    if #slot.types < 200 then
                        local text, most = lackOf(s, rec, slot, loop, gives)
                        if text then lacks[#lacks + 1] = text; near = near + most end
                    end
                end
                if #lacks == 0 then
                    ready = true
                    -- The step it would begin with has everything it takes: what stops it is the table.
                    if rec.surface and not s.surface then pick, pickNear = {"a work surface within reach"}, math.huge; break end
                elseif not pick or #lacks < #pick or (#lacks == #pick and near > pickNear) then pick, pickNear = lacks, near end
            end
            -- A step that can begin means the loop is not waiting for inputs.
            if ready and not (pick and pickNear == math.huge) then pick = nil end
            -- With feedstock in hand for a lead-in, what the loop waits for is what the lead-in lacks (a tool, fuel).
            if pick then
                local _, near = leadIn(ctx, s, loop)
                if near and #near > 0 then
                    pick, pickNear = {}, 1
                    for _, row in ipairs(near) do
                        local text = lackOf(s, row.rec, row.slot, loop, gives)
                        if text then pick[#pick + 1] = text end
                    end
                    if #pick == 0 then pick = nil end
                end
            end
            if pick and (not best or #pick < #best or (#pick == #best and pickNear > bestNear)) then best, bestNear = pick, pickNear end
        end
    end
    return best and table.concat(best, ", ") or nil
end

-- Why nothing can be made now, in one sentence.
function CraftKit.why(ctx, perk, options)
    local kit = CraftKit.catalog()
    local s = survey(ctx)
    local any, level, reach, burns, fire = false, false, false, false, false
    for _, rec in ipairs(kit.list) do
        if (rec.perks[perk] or 0) > 0 and (rec.free or rec.station) and not rec.skip then
            any = true
            if (rec.levels[perk] or 0) <= ctx.level then
                level = true
                if usable(ctx, s, rec) then reach = true
                elseif rec.burns and CraftKit.fuelKeep() == nil then burns = true
                elseif rec.fire then fire = true end
            end
        end
    end
    local name = titleOf(perk)
    if not any then return "No loaded recipe gives " .. name .. " XP" end
    if options and options.loopsOnly then
        local text = "No loop of recipes gives " .. name .. " XP with what is carried and the stations in reach"
        local need = CraftKit.loopNeeds(ctx, s, perk)
        if s.heavyWhy then text = text .. " (" .. s.heavyWhy .. ")" end
        return need and (text .. ": needs " .. need) or text
    end
    if not level then return "No recipe for " .. name .. " is open at this level" end
    if s.fireWait then return tostring(s.fireWait.title) .. " lights a fire, which is done only while you are at the controls" end
    if not reach then
        if s.dark then return "Too dark to craft here: the game stops these crafts in the dark" end
        if burns then return "Its recipes burn fuel, and the fuel allowance is set to burn none" end
        if fire then return "Its recipes light a fire, which is done only while you are at the controls" end
        local Roam = require "SecondNature/Autopilot/Roam"
        return "Its recipes need a station (a forge, furnace, pottery wheel or the like): none within " .. Roam.distance() .. " tiles of the roaming origin"
    end
    local text = "Nothing carried makes a " .. name .. " recipe the game allows (a tool may be dull, something is missing, or the last five are kept)"
    local need = CraftKit.loopNeeds(ctx, s, perk)
    return need and (text .. "; its loops need " .. need) or text
end

-- Whether the skill can be trained from recipes at all: some loaded recipe pays it XP without a workbench (or, with loopsOnly,
-- some loop does), or at a station that stands in the roaming circle. The recipes are asked once (the Start list refreshes often);
-- the stations each time, from Stations' short-lived look.
local admitted = {}
function CraftKit.forgetAdmit() admitted = {} end
function CraftKit.admit(perk, options, player)
    local key = perk .. ((options and options.loopsOnly) and ":loops" or "")
    local row = admitted[key]
    if not row then
        local ok, reason, at, stationed = false, nil, {}, false
        if options and options.loopsOnly then
            ok = #CraftKit.loopsFor(perk) > 0
        else
            for _, rec in ipairs(CraftKit.catalog().list) do
                if (rec.perks[perk] or 0) > 0 and not rec.skip then
                    if rec.free then ok = true; break end
                    if rec.station then at[rec.name], stationed = true, true end
                end
            end
        end
        if not ok and not stationed then
            if CraftKit.catalog().count == 0 then
                -- Not remembered: the recipes may simply not be loaded yet.
                return false, "The game's recipes are not loaded yet."
            end
            reason = "No loaded recipe gives " .. titleOf(perk) .. " XP."
        end
        row = {ok = ok, reason = reason, at = not ok and stationed and at or nil}
        admitted[key] = row
    end
    if row.ok or not row.at then return row.ok, row.reason end
    -- Only station recipes pay it: a station that makes one must stand in the circle. The answer stands five seconds for the survivor,
    -- wherever it walks meanwhile (the Start list asks often, and the circle around a walking survivor moves every tile).
    if player then
        local at = getTimestampMs()
        if row.seen and row.seen.player == player and at >= row.seen.at and at - row.seen.at < 5000 then
            if row.seen.ok then return true end
        else
            local Stations = require "SecondNature/Autopilot/Stations"
            local ok = false
            for _, station in ipairs(Stations.near(player, nil)) do
                for name in pairs(station.recipes) do if row.at[name] then ok = true end end
            end
            row.seen = {player = player, at = at, ok = ok}
            if ok then return true end
        end
    end
    local Roam = require "SecondNature/Autopilot/Roam"
    return false, titleOf(perk) .. " is made at a station (a forge, furnace, pottery wheel or the like): none within " .. Roam.distance() .. " tiles of the roaming origin."
end

-- The want that would let the best recipe run: its missing tool first, else its missing stuff. nil when no recipe is worth
-- fetching for. (id, reason, how many to fetch)
function CraftKit.need(ctx, perk, options)
    local s = survey(ctx)
    -- What is missing is made by a melt that waits for the player: nothing to fetch, and the wait is the reason.
    if s.fireWait then return nil end
    local kit = CraftKit.catalog()
    local follow = followOf(ctx, s, kit)
    local list = {}
    for _, rec in ipairs(kit.list) do
        if (rec.perks[perk] or 0) > 0 and (rec.levels[perk] or 0) <= ctx.level and not (options and options.loopsOnly)
                and usable(ctx, s, rec) and available(ctx, rec) then
            local ok, slot = stockedSpare(s, rec)
            if not ok then
                local missing
                for index, row in ipairs(rec.slots) do if row == slot then missing = index end end
                list[#list + 1] = {rec = rec, slot = slot, index = missing, weight = slot.keep and 0 or 1,
                    value = CraftKit.chainXp(rec, perk, CraftKit.depth, follow) / math.max(1, CraftKit.units(rec))}
            end
        end
    end
    -- The tool before the stuff (a tool is one item, and the stuff is wanted only once it can be used), then the recipe whose chain
    -- pays most for each unit.
    Sort.sort(list, function(a, b)
        if a.weight ~= b.weight then return a.weight < b.weight end
        if a.value ~= b.value then return a.value > b.value end
        return a.rec.name < b.rec.name
    end)
    -- The first of them that something nearby can answer; with none, the first (a trip may find it). Stuff is wanted by the one
    -- kind found, so that what is borrowed is one kind and goes back as it came.
    local Options = require "SecondNature/Autopilot/Options"
    local Supplies = require "SecondNature/Autopilot/Supplies"
    local state = ctx.state
    local collect = state and (state.collectNearby or Options.searchNearby() or state.excursion ~= nil)
    local pick, kind
    for _, row in ipairs(list) do
        local found = state and Supplies.chooseWant(ctx.player, "craft:" .. row.rec.name .. ":" .. row.index, collect, state.rejected, nil, 10)
        if found then
            pick, kind = row, not row.slot.keep and Safe.call(found.item, "getFullType") or nil
            break
        end
    end
    if not pick then pick = list[1] end
    if not pick then return nil end
    local want = "craft:" .. pick.rec.name .. ":" .. pick.index .. (kind and (":" .. kind) or "")
    local label = Wants.get(want) and Wants.get(want).label or "what the recipe needs"
    local why = "Needs " .. label .. ": none carried (it looks in nearby containers when it can)"
    return want, why, (not pick.slot.keep) and 10 or nil
end

-- ------------------------------------------------------------------ wants

local function labelOf(slot)
    local first = slot.types[1] or "something"
    local name = type(getItemDisplayName) == "function" and getItemDisplayName(first) or first
    if #slot.types > 1 then return name .. " or something like it" end
    return name
end

-- "craft:<recipe>:<slot>": any item the recipe's slot takes, not a favourite or something worn or held. With ":<full type>" on
-- the end, many of that one kind (what a recipe uses up is borrowed by type and count, a tool as the item itself).
Wants.family("craft", function(param)
    local name, index, only = tostring(param):match("^(.+):(%d+):(.+)$")
    if not name then name, index = tostring(param):match("^(.+):(%d+)$") end
    local rec = name and CraftKit.catalog().byName[name]
    local slot = rec and rec.slots[tonumber(index)]
    if not slot then return nil end
    local set = {}
    for _, kind in ipairs(slot.types) do set[kind] = not only or kind == only end
    local many = only ~= nil and not slot.keep and not slot.uses
    return {label = only and labelOf({types = {only}}) or labelOf(slot), stock = not slot.keep, bulk = many,
        match = function(_, item) return set[Safe.call(item, "getFullType")] == true and not Chores.inUse(item) end}
end)

-- ------------------------------------------------------------------ one craft

-- Every full type among the carried items of these types, counted.
local function countOf(player, types)
    local total = 0
    local all = Chores.totals(player)
    for kind in pairs(types) do total = total + (all[kind] or 0) end
    return total
end

-- What this craft's batch changed that the plan keeps track of: what it made is the plan's own to use up; a loop's first
-- cycle is checked against what it began with; stock borrowed for it that is used up stops being owed; and what it made goes
-- back to the shelf the stock came from.
function CraftKit.settle(ctx, setup, before, units)
    local player, plan, state, rec = ctx.player, ctx.plan, ctx.state, setup.rec
    if not plan then return end
    if units < 1 then return end
    plan.made = plan.made or {}
    local Supplies = require "SecondNature/Autopilot/Supplies"
    CraftKit.forgetChoice()
    local kinds = {}
    for _, output in ipairs(rec.outputs) do kinds[output.type] = true end
    -- What it made: new items of its outputs' kinds (any kind for a recipe that maps its input to its output, a rabbit to its meat),
    -- carried or dropped beside the survivor when the pack was full.
    local made = {}
    local function scan(items)
        for _, item in ipairs(items) do
            local id, kind = Chores.idOf(item), Safe.call(item, "getFullType")
            if id and not before[id] and kind and (rec.vague or kinds[kind]) then made[#made + 1] = item; before[id] = true end
        end
    end
    scan(Watch.made(player, before, function(item)
        local kind = Safe.call(item, "getFullType")
        return kind ~= nil and (rec.vague or kinds[kind])
    end, "main"))
    if rec.floor then scan(hereItems(player, floorOf(player))) end
    plan.madeBy = plan.madeBy or {}
    local count = {}
    for _, item in ipairs(made) do
        local kind = item:getFullType()
        count[kind] = (count[kind] or 0) + 1
        plan.made[kind] = (plan.made[kind] or 0) + 1
        plan.madeBy[kind] = ctx.entry.id
    end
    -- What it used up of the plan's own made things is no longer its own.
    for _, slot in ipairs(rec.slots) do
        if not slot.keep and not slot.uses then
            local left = slot.count
            for _, kind in ipairs(slot.types) do
                local own = plan.made[kind] or 0
                if left > 0 and own > 0 and not count[kind] then
                    local take = math.min(left, own)
                    plan.made[kind], left = own - take, left - take
                end
            end
        end
    end
    local loop = setup.loop
    local runs = loop and plan.loops and plan.loops[loop.key]
    if runs then
        runs.count = runs.count + 1
        plan.lastLoop = loop.key
        runs.ran[rec.name] = (runs.ran[rec.name] or 0) + 1
        -- Whole cycles only: every recipe has run the same whole number of times its repeat count (a join twice and a split once
        -- is not back where it began).
        local whole, cycles = true, nil
        for n, name in ipairs(loop.names) do
            local times = (runs.ran[name] or 0) / loop.repeats[n]
            if times < 1 or times ~= math.floor(times) or (cycles and times ~= cycles) then whole = false; break end
            cycles = times
        end
        if whole and not runs.verified then
            local now = holdings(player)
            local short
            for _, kind in ipairs(loop.types) do
                if (now[kind] or 0) < (runs.base[kind] or 0) then short = {kind = kind, by = (runs.base[kind] or 0) - (now[kind] or 0)} end
            end
            if short then
                local name = type(getItemDisplayName) == "function" and getItemDisplayName(short.kind) or short.kind
                local reason = "its first cycle ended with " .. short.by .. " fewer " .. name .. " than it began with"
                CraftKit.block(player, loop.key, reason)
                plan.notes = plan.notes or {}
                plan.notes[#plan.notes + 1] = "Set aside the loop " .. table.concat(loop.names, ", ") .. ": " .. reason .. "."
            end
            runs.verified = true
        end
    end
    -- Borrowed stock the craft used up is no longer owed; what is left is. Products go where the stock they were made of came
    -- from: this activity's own borrowing, or the producer's when a rider used what the producer made.
    local loans = state and state.loans or {}
    local inventory = player:getInventory()
    local source
    for _, held in ipairs(loans) do
        if held.plan and held.fungible then
            local loose, items = 0, inventory:getItems()
            for index = 0, items:size() - 1 do
                if items:get(index):getFullType() == held.fullType then loose = loose + 1 end
            end
            held.count = math.max(0, math.min(held.count or 0, loose - (held.keep or 0)))
            local ours = held.activity == ctx.entry.id
            local theirs = false
            for kind in pairs(rec.consumed) do
                if plan.madeBy[kind] and held.activity == plan.madeBy[kind] then theirs = true end
            end
            if (ours or theirs) and rec.consumed[held.fullType] or theirs and held.origin then source = source or held.origin end
        end
    end
    if not source then return end
    -- Products go to the shelf the stock came from, as a loan that goes back with the rest.
    local byType = {}
    for _, item in ipairs(made) do
        byType[item:getFullType()] = byType[item:getFullType()] or {}
        table.insert(byType[item:getFullType()], item)
    end
    local Receipt = require "SecondNature/Autopilot/Receipt"
    for kind, items in pairs(byType) do
        local loan
        for _, held in ipairs(loans) do
            if held.product and held.fullType == kind and held.origin == source and held.activity == ctx.entry.id then loan = held end
        end
        if loan then
            loan.count = (loan.count or 0) + #items
            for _, item in ipairs(items) do loan.ids[#loan.ids + 1] = item:getID() end
        else
            loan = Supplies.loanStock(player, items, source, 0)
            loan.fetching, loan.count, loan.product = nil, #items, true
            loan.plan, loan.activity, loan.held, loan.defer = true, ctx.entry.id, true, true
            loans[#loans + 1] = loan
            state.loanActivities = state.loanActivities or {}
            state.loanActivities[loan.activity] = true
        end
    end
    Receipt.syncLoans(player, ctx.entry.id, loans, state.waitingLoans)
end

-- The walk to a station out of reach: the game's own walk beside it, judged by the survivor coming within reach.
local function walkStep(ctx, setup)
    local player, station = ctx.player, setup.walk
    local Stations = require "SecondNature/Autopilot/Stations"
    local Roam = require "SecondNature/Autopilot/Roam"
    local from = Stations.distance(player, station)
    local step = {unitMs = 5000}
    step.phase = ctx.entry.id .. "-walk"
    step.message = setup.label .. "."
    step.queue = function()
        if ctx.plan and setup.surfaceAt and not ctx.plan.craftSurface then ctx.plan.craftSurface = setup.surfaceAt end
        luautils.walkAdj(player, station.square, true)
    end
    step.progress = function() return Roam.motion(player) end
    step.units = function() return 0 end
    step.settled = function()
        if Stations.reach(player, station) or Stations.distance(player, station) < from - 1 then return true end
        return false, "the way to the " .. tostring(station.title) .. " is blocked"
    end
    return step
end

-- The step for a setup: the game's own craft, queued with a logic made when it is queued, judged by the anchor used up. A craft at
-- a station gives the station back when the step ends, however it ends.
function CraftKit.step(ctx, setup)
    if setup.walk then return walkStep(ctx, setup) end
    local player = ctx.player
    local plan = ctx.plan
    local Supplies = require "SecondNature/Autopilot/Supplies"
    local loop = setup.loop
    if loop and plan then
        plan.loops = plan.loops or {}
        if not plan.loops[loop.key] then plan.loops[loop.key] = {count = 0, ran = {}, base = holdings(player)} end
    end
    CraftKit.forgetChoice()
    local before = Supplies.inventoryIDs(player)
    for _, item in ipairs(hereItems(player, floorOf(player))) do before[Chores.idOf(item)] = true end
    local step = Chores.craftStep(ctx, setup, ctx.entry.id .. "-craft", setup.rec.time * CraftKit.msPerTime)
    local Stations = require "SecondNature/Autopilot/Stations"
    step.done = function()
        if setup.rec.station then Stations.release(player) end
        CraftKit.settle(ctx, setup, before, step.units())
        local Carry = require "SecondNature/Autopilot/Carry"
        Carry.noteSetDown(ctx)
        Carry.settleOwed(player, ctx.entry.id)
    end
    return step
end

-- ------------------------------------------------------------------ declarations

-- The plan's method for a perk. options.loopsOnly: only loops of recipes (a skill with its own straight method).
function CraftKit.method(perk, options)
    return {id = "craft", label = "Craft by recipe", levels = {0, 10},
        choose = function(ctx) local setup, why = CraftKit.choose(ctx, perk, options); return setup, why end,
        rate = function(_, setup) return {xp = setup.xp, ms = setup.ms} end,
        step = CraftKit.step}
end

-- Which entry trains which perk, for the chains between them.
CraftKit.perks = {}

-- An entry's phase names: its crafts and its walks to a station.
function CraftKit.phasesOf(spec)
    local phases = {}
    phases[spec.id .. "-craft"] = spec.phase
    phases[spec.id .. "-walk"] = "Walking to a station"
    phases[spec.id .. "-restore"] = "Setting down what it made"
    return phases
end

-- A crafting skill's declaration: an activity file passes its words and gets the table the registry takes.
function CraftKit.entry(spec)
    CraftKit.perks[spec.id] = spec.perk
    local entry = {
        id = spec.id, kind = "training", title = spec.title, skills = {spec.perk}, color = spec.color, icon = spec.icon, iconStock = spec.iconStock,
        -- It walks to a work surface or a station in the circle: the Controller does not take that for the player. A station skill
        -- (spec.stations) may work at a forge outdoors, so the safety ladder takes it for outdoor work; the others keep still.
        exposure = spec.stations and "outdoor" or "still", unattended = true, restful = true, walks = true, summary = spec.summary,
        admit = function(player) return CraftKit.admit(spec.perk, {loopsOnly = spec.loopsOnly}, player) end,
        need = function(ctx)
            local want, why, limit = CraftKit.need(ctx, spec.perk, {loopsOnly = spec.loopsOnly})
            return want, why, limit
        end,
        methods = {CraftKit.method(spec.perk, {loopsOnly = spec.loopsOnly})},
        restore = function(ctx, record, options) return require("SecondNature/Autopilot/Carry").restoreMade(ctx, record, options) end,
        differences = function(record) return require("SecondNature/Autopilot/Carry").differences(record) end,
        phases = CraftKit.phasesOf(spec),
    }
    return entry
end

return CraftKit
