-- Inventory chores: one-off jobs that work on what the survivor carries (mend, rip, open, repack, sterilise, fill every
-- magazine, read recipe magazines). Each is a registry entry of kind "chore" that the plan runs like any other activity and
-- that ends when nothing is left to do. This module holds what they share: looking through the carried bags, the items a
-- chore must never touch, the game's own crafting logic for the recipe-made ones, and the builder that turns a few
-- functions into a declaration (an activity file never requires the Registry, which would be a require cycle).
--
--   Chores.entry{id, title, color, icon, iconStock, summary, ready, nothing,
--                count = function(ctx) -> how many things are left to do (cheap: it runs about every second),
--                choose = function(ctx) -> setup | nil, why, need (a want id), needWhy, limit,
--                step = function(ctx, setup) -> the Runner's step,
--                tally = function(n) -> a sentence for the card}
--
-- The game, in short (HandcraftLogic, ISHandcraftAction, the craftRecipe scripts):
--   * A recipe takes its inputs from the player's own containers (the main inventory and the bags in it) and puts what it
--     makes in the main inventory, or at the survivor's feet when that is full.
--   * A recipe starts from one of its inputs (setRecipeFromContextClick), which is how a chore says which item goes in.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Grid = require "SecondNature/Autopilot/Grid"
local Safe = require "SecondNature/Core/Lang/Safe"
local Recipes = require "SecondNature/Core/Items/Recipes"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Wants = require "SecondNature/Core/Items/Wants"
local Theme = require "SecondNature/Core/UI/Theme"
local Name = require "SecondNature/Core/Items/Name"

local Chores = {}

-- An item's id (its getID), or false for no item.
function Chores.idOf(item) return item and Num.of(Safe.call(item, "getID"), 0) or false end

-- Whether an item has one of the game's tags, by its ItemTag name ("THREAD", "SCISSORS").
function Chores.tag(item, name)
    local tag = ItemTag and ItemTag[name]
    return tag ~= nil and Safe.call(item, "hasTag", tag) == true
end

function Chores.name(item) return Name.of(item, Safe.call(item, "getFullType") or "an item") end

-- ------------------------------------------------------------------ what is carried

-- Every item in the main inventory and in the bags in it, as {item, holder}, with the bag containers too (found.containers)
-- and the bags as {item, container} (found.bags). Bags are looked into `maxDepth` deep (4 unless a caller needs less or more);
-- a bag one level past that is still listed as a container and a bag, but its own items are not read.
function Chores.carried(player, maxDepth)
    local inventory = player:getInventory()
    local found = {items = {}, containers = {inventory}, bags = {}, inventory = inventory}
    local seen, budget, limit = {}, 4096, maxDepth or 4
    local function walk(container, depth)
        if not container or seen[container] or depth > limit then return end
        seen[container] = true
        local list = container:getItems()
        for index = 0, list:size() - 1 do
            if budget <= 0 then found.truncated = true; return end
            budget = budget - 1
            local item = list:get(index)
            if item then
                found.items[#found.items + 1] = {item = item, holder = container}
                if instanceof(item, "InventoryContainer") then
                    local inner = item:getInventory()
                    found.containers[#found.containers + 1] = inner
                    found.bags[#found.bags + 1] = {item = item, container = inner}
                    walk(inner, depth + 1)
                end
            end
        end
    end
    walk(inventory, 0)
    return found
end

-- The first carried item `match` accepts: each container's own items are asked before the bags inside it, the main inventory
-- first, bags `maxDepth` deep (4 unless given), with no cap on how many items are read.
function Chores.firstCarried(player, match, maxDepth)
    local seen, limit = {}, maxDepth or 4
    local function walk(container, depth)
        if not container or seen[container] or depth > limit then return nil end
        seen[container] = true
        local list = container:getItems()
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item and match(item) then return item end
        end
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item and instanceof(item, "InventoryContainer") then
                local found = walk(item:getInventory(), depth + 1)
                if found then return found end
            end
        end
        return nil
    end
    return walk(player:getInventory(), 0)
end

-- Why a chore must leave this item alone, or nil: a favourite, something in the hands or on the belt, something worn.
function Chores.inUse(item)
    if Grid.favorite(item) then return "favourite" end
    -- Worn clothing counts as equipped too (IsoGameCharacter.isEquipped), so worn is asked first.
    if Safe.call(item, "isWorn") == true then return "worn" end
    if Safe.call(item, "isEquipped") == true then return "held" end
    local slot = Safe.call(item, "getAttachedSlot")
    if type(slot) == "number" and slot >= 0 then return "attached" end
    return nil
end

-- A repair or workbench cost counts uses for drainables. Borrow a single container
-- by identity, then check the remaining cost before fetching another.
Wants.family("material", function(kind)
    local script = type(getItem) == "function" and getItem(kind) or nil
    local byUse = Safe.try(function() return script:isItemType(ItemType.DRAINABLE) end) == true
    return {label = Name.ofType(kind), bulk = not byUse, stock = not byUse, match = function(_, item)
        if Safe.call(item, "getFullType") ~= kind and Safe.call(item, "getType") ~= kind then return false end
        return not Chores.inUse(item) and (not byUse or Num.of(Safe.call(item, "getCurrentUses"), 0) > 0)
    end}
end)

function Chores.material(kind)
    return Wants.id("material", kind)
end

-- Whether a chore must leave this item alone: it is in use (inUse), or in a favourite bag, however deep.
function Chores.guarded(item)
    local why = Chores.inUse(item)
    if why then return why end
    local holder = Safe.call(item, "getContainer")
    for _ = 1, 5 do
        local bag = holder and Safe.call(holder, "getContainingItem")
        if not bag then return nil end
        if Grid.favorite(bag) then return "in a favourite bag" end
        holder = Safe.call(bag, "getContainer")
    end
end

-- An item by its id anywhere in what is carried.
function Chores.find(player, id)
    for _, entry in ipairs(Chores.carried(player).items) do
        if Chores.idOf(entry.item) == id then return entry.item, entry.holder end
    end
end

-- Entries for the Runner's collect: these items, each brought into the main inventory from the bag it is in and put back
-- there after. Items already in the main inventory need nothing.
function Chores.gather(player, items, want)
    local inventory = player:getInventory()
    local known = Wants.get(want)
    -- Stock (strips, rounds) is borrowed by type and count, a bag's worth at a time; anything else is a loan of its own, one
    -- entry for each item, or the loan records would cover only the first of them.
    local grouped = known and (known.stock or known.bulk)
    local groups, order, list = {}, {}, {}
    for _, entry in ipairs(items) do
        local holder = entry.holder or entry.item:getContainer()
        if holder and holder ~= inventory then
            if grouped then
                local group = groups[holder]
                if not group then group = {container = holder, items = {}}; groups[holder] = group; order[#order + 1] = group end
                group.items[#group.items + 1] = entry.item
            else
                list[#list + 1] = {item = entry.item, items = {entry.item}, count = 1, container = holder, owned = true, want = want}
            end
        end
    end
    for _, group in ipairs(order) do
        list[#list + 1] = {item = group.items[1], items = group.items, count = #group.items, container = group.container,
            owned = true, want = want}
    end
    return list
end

-- The surplus rule: a chore that uses stock up or turns it into something else leaves the last five of a kind, and never a
-- favourite or something worn, held or on the belt.
Chores.keep = 5

-- How many of each full type are carried (everything, protected or not).
function Chores.totals(player)
    local totals = {}
    for _, entry in ipairs(Chores.carried(player).items) do
        local kind = Safe.call(entry.item, "getFullType")
        totals[kind] = (totals[kind] or 0) + 1
    end
    return totals
end

-- Of these unprotected items, those beyond the last five of their type.
function Chores.surplus(player, items)
    local totals, taken, out = Chores.totals(player), {}, {}
    for _, item in ipairs(items) do
        local kind = Safe.call(item, "getFullType")
        taken[kind] = (taken[kind] or 0) + 1
        if (totals[kind] or 0) - taken[kind] >= Chores.keep then out[#out + 1] = item end
    end
    return out
end

-- ------------------------------------------------------------------ the game's crafting logic

function Chores.recipe(name)
    return Safe.read(function() return getScriptManager():getCraftRecipe(name) end, nil)
end

-- The game's logic for this recipe started from this item, with the survivor's own containers, or nil when it cannot be
-- made: not known, not skilled, something missing. Also the items it would use up and the tools it keeps. surface: the
-- recipe is an any-surface craft, which the game starts beside a table or counter within two tiles: true finds one (nil when there
-- is none), an object is the one already found. station: {bench, object} for a recipe made at a station (the game then checks that
-- the station makes it and that the survivor stands within its reach). chosen: {index, items} for the input slots whose items the caller
-- picks (the game otherwise fills the rest of a slot from whatever its containers hold first).
function Chores.logic(player, recipe, anchor, containers, surface, station, chosen)
    local logic = Safe.read(function() return HandcraftLogic.new(player, station and station.bench or nil, station and station.object or nil) end, nil)
    if not logic then return nil end
    if surface then
        local object = surface
        if surface == true then object = Safe.read(function() return logic:findCraftSurface(player, 2) end, nil) end
        if not object then return nil end
        logic:setIsoObject(object)
    end
    local list = ArrayList.new()
    for _, container in ipairs(containers) do list:add(container) end
    logic:setContainers(list)
    logic:setRecipe(recipe)
    if not Safe.read(function() return logic:isRecipeAvailableForCharacter(recipe) end, false) then return nil end
    if anchor then logic:setRecipeFromContextClick(recipe, anchor) end
    local scripts = chosen and #chosen > 0 and Safe.read(function() return recipe:getInputs() end, nil)
    for _, row in ipairs(scripts and chosen or {}) do
        local script = Safe.read(function() return scripts:get(row.index - 1) end, nil)
        local items = ArrayList.new()
        for _, item in ipairs(row.items) do items:add(item) end
        if script and not Safe.read(function() return logic:setManualInputsFor(script, items) end, false) then return nil end
    end
    if not Safe.read(function() return logic:canPerformCurrentRecipe() end, false) then return nil end
    local inputs = {}
    local all = Safe.read(function() return logic:getRecipeData():getAllInputItems() end, nil)
    for index = 0, all and all:size() - 1 or -1 do inputs[#inputs + 1] = all:get(index) end
    -- The game's craft action is built from the logic's chosen inputs (ISHandcraftAction.FromLogic passes them on as a table; with none
    -- chosen it passes false, which fails): a craft that names no item of its own (a pour from a crucible, sharpening) starts from the
    -- first item the game picked, as the inventory menu starts a craft from the item clicked.
    if not anchor and inputs[1] then
        logic:setRecipeFromContextClick(recipe, inputs[1])
        if not Safe.read(function() return logic:canPerformCurrentRecipe() end, false) then return nil end
        inputs = Chores.inputsOf(logic)
    end
    return logic, inputs
end

-- The items a logic would use (tools included).
function Chores.inputsOf(logic)
    local inputs = {}
    local all = Safe.read(function() return logic:getRecipeData():getAllInputItems() end, nil)
    for index = 0, all and all:size() - 1 or -1 do inputs[#inputs + 1] = all:get(index) end
    return inputs
end

-- Queues the game's own craft action for a logic made by Chores.logic.
function Chores.queueCraft(player, logic, craft)
    local action = ISEntityUI.HandcraftStart(player, logic, false, true)
    if not action then return false end
    -- That the game's craft action ran is the evidence the craft was made (craft.performed), whatever happened to its inputs.
    if craft then
        local perform = action.perform
        action.perform = function(self, ...)
            craft.performed = true
            return perform(self, ...)
        end
    end
    action:setOnComplete(ISInventoryPaneContextMenu.OnNewCraftComplete, logic)
    logic:startCraftAction(action)
    return true
end

-- How many crafts one batch queues: the game's queue runs them one by one; a client's server round trips are slower, so
-- there it is one.
function Chores.batch(many)
    if isClient() then return 1 end
    return many or 8
end

-- The full types an input of a recipe can take (its first item input), as a set: how a chore knows what a recipe is for
-- without a list of its own.
local typeSets = {}
function Chores.inputTypes(name)
    if typeSets[name] then return typeSets[name] end
    local set = {}
    local recipe = Chores.recipe(name)
    local inputs = recipe and Safe.read(function() return recipe:getInputs() end, nil)
    for index = 0, inputs and inputs:size() - 1 or -1 do
        local input = inputs:get(index)
        if Safe.read(function() return input:getResourceType() == ResourceType.Item end, false) then
            local list = Safe.read(function() return input:getPossibleInputItems() end, nil)
            for k = 0, list and list:size() - 1 or -1 do
                local full = Safe.read(function() return list:get(k):getFullName() end, nil)
                if full then set[full] = true end
            end
            break
        end
    end
    if not Tables.isEmpty(set) then typeSets[name] = set end
    return set
end
function Chores.reset() typeSets = {} end

-- Crafts a chore has chosen: {recipe, anchor, make = function(player) -> logic}. The first `limit` that the game's logic
-- accepts, and none that would use up an item of the anchor's kind that must be left alone.
-- A bag, pack or box with something in it: a craft that uses it up would destroy what it holds.
function Chores.fullBag(item)
    if not (item and instanceof(item, "InventoryContainer")) then return false end
    local inner = Safe.call(item, "getInventory")
    local list = inner and Safe.call(inner, "getItems")
    return list ~= nil and Num.of(Safe.call(list, "size"), 0) > 0
end

-- A tool with so little condition left that its next use could break it (a craft that keeps a tool may still wear it).
Chores.toolFloor = 2
function Chores.toolWorn(item)
    local condition = Safe.call(item, "getCondition")
    return condition ~= nil and Num.of(condition, 0) <= Chores.toolFloor
end

-- A candidate may name `consumed`, the full types its recipe uses up: the last five are then kept of each of those kinds
-- (not only the anchor's), and none of them are tools. A context may carry `stock` (full type -> how many lie at the source
-- of what was borrowed, which counts toward the five) and `made` (full type -> how many this plan made, which are its own
-- to use up whatever else is carried). With `only` set, nothing is spare: only what the plan made may be used up. A candidate's
-- `tools` are the kinds it keeps: a tool near breaking is refused. A bag with something in it is never used up. A context's `keep`
-- (full type -> how many) leaves more than five of those kinds (the station fuel allowance).
function Chores.probe(ctx, candidates, limit)
    local player = ctx.player
    local containers = Chores.carried(player).containers
    local crafts, totals, used = {}, Chores.totals(player), {}
    for kind, count in pairs(ctx.stock or {}) do totals[kind] = (totals[kind] or 0) + count end
    local made = ctx.made or {}
    for _, candidate in ipairs(candidates) do
        if #crafts >= limit then break end
        local logic, inputs
        if candidate.make then logic, inputs = candidate.make(player, containers)
        else logic, inputs = Chores.logic(player, candidate.recipe, candidate.anchor, containers) end
        if logic then
            -- Nothing the game picked may be protected (a favourite, a worn or held knife), and what the craft uses up of the
            -- anchor's kind must leave the last five.
            local kind, ok = Safe.call(candidate.anchor, "getFullType"), true
            local takes = {}
            if not candidate.consumed and kind then takes[kind] = 0 end
            for _, input in ipairs(inputs or {}) do
                if Chores.guarded(input) then ok = false end
                local full = Safe.call(input, "getFullType")
                if candidate.tools and candidate.tools[full] and Chores.toolWorn(input) then ok = false end
                if (input == candidate.anchor or (candidate.consumed and candidate.consumed[full])) and Chores.fullBag(input) then ok = false end
                if candidate.consumed then
                    if candidate.consumed[full] then takes[full] = (takes[full] or 0) + 1 end
                elseif full == kind then
                    takes[full] = (takes[full] or 0) + 1
                end
            end
            for full, taken in pairs(takes) do
                local floor = ctx.keep and ctx.keep[full] or Chores.keep
                local spare = not ctx.only and (totals[full] or 0) - (used[full] or 0) - taken >= floor
                if not spare and (used[full] or 0) + taken > (made[full] or 0) then ok = false end
            end
            if ok then
                for full, taken in pairs(takes) do used[full] = (used[full] or 0) + taken end
                crafts[#crafts + 1] = candidate
            end
        end
    end
    return crafts
end

-- The step for a setup of crafts: each is queued with a logic made when it is queued, and the batch has moved on for every
-- anchor that has left what is carried (it was used up).
function Chores.craftStep(ctx, setup, phase, unitMs)
    local player = ctx.player
    -- A craft is done when its anchor is no longer carried, or (craft.measure) when what it measures has fallen.
    local rows = {}
    for _, craft in ipairs(setup.crafts) do
        rows[#rows + 1] = {id = Chores.idOf(craft.anchor), measure = craft.measure, base = craft.measure and craft.measure(player),
            gone = craft.gone}
    end
    local function gone()
        local count = 0
        for _, row in ipairs(rows) do
            if row.measure then
                if row.measure(player) < row.base then count = count + 1 end
            elseif row.gone then
                if row.gone(player) then count = count + 1 end
            elseif not Chores.find(player, row.id) then
                count = count + 1
            end
        end
        return count
    end
    -- What the batch makes must fit in the main inventory as each craft ends, or the game puts it on the floor
    -- (Actions.addOrDropItem), and must not load the survivor past what it can carry (Carry.verdict): a recipe that can be done from
    -- the floor has its products set down beside the survivor at once, any other is not made when they would hurt.
    local refused, netOnly
    local words = require("SecondNature/Autopilot/Carry").words
    return {phase = phase, message = setup.label .. ".", unitMs = unitMs or 1000,
        queue = function()
            local Carry = require "SecondNature/Autopilot/Carry"
            local containers = Chores.carried(player).containers
            local making, placing, kinds, expect = 0, 0, {}, 0
            refused, netOnly = nil, false
            -- Products still carried that were to be set down (a batch cut between a craft and its setting down) go down first, and
            -- the crafts wait for the next batch: their inputs are chosen from what is carried now.
            local id = ctx.entry and ctx.entry.id
            local owed = id and Carry.owedItems(player, id) or {}
            if #owed > 0 and Carry.canSetDown(player, owed) then
                netOnly = Carry.setDownItems(player, id, owed, ISTimedActionQueue.add) > 0
                if netOnly then return end
            end
            -- A craft sets its products down only where the entry restores them after a Stop; the set-down actions belong to the plan
            -- (ctx.adopt), so that nothing reads them as the player's own.
            local allowed = ctx.entry and ctx.entry.restore ~= nil
            for _, craft in ipairs(setup.crafts) do
                local logic
                if craft.make then logic = craft.make(player, containers)
                else logic = Chores.logic(player, craft.recipe, craft.anchor, containers) end
                local weight = logic and Recipes.weight(Recipes.ofLogic(logic)) or 0
                local verdict, why = "carry", nil
                if logic then verdict, why = Carry.verdict(player, weight, making, placing, craft.rec, 0, allowed) end
                if logic and not verdict then
                    refused = refused or why
                -- A craft at a station first holds the station for the survivor (the game's craft action needs that).
                elseif logic and (not craft.before or craft.before(player)) then
                    craft.performed = false
                    if verdict == "place" then
                        local recipe, data = Recipes.ofLogic(logic)
                        local made, count = Recipes.kinds(recipe, data), Recipes.count(recipe)
                        Carry.owe(player, id, made, count)
                        Chores.queueCraft(player, logic, craft)
                        ISTimedActionQueue.add(Carry.placer(player, id, count, ctx.adopt))
                        placing = placing + weight
                    else
                        making = making + weight
                        Chores.queueCraft(player, logic, craft)
                    end
                end
            end
        end,
        progress = gone, units = gone,
        refusal = function() return refused and words[refused] or nil end,
        settled = function()
            if gone() > 0 or netOnly then return true end
            return false, refused and words[refused] or "nothing was made"
        end}
end

-- ------------------------------------------------------------------ the declaration

-- A Start row's second line: what the chore is doing, or what it would do and why not.
local function describer(spec, peek)
    return function(player, status)
        local colors = Theme.colors
        local current = status.plan and status.plan.current
        if current and current.id == spec.id then
            local text = tostring(current.label)
            return {sub = text, subSpans = {{text, colors.text}}}
        end
        local found = peek(player)
        if found > 0 then
            local text = spec.ready(found)
            return {sub = text, subSpans = {{"Ready: ", colors.good}, {text, colors.dim}}}
        end
        local text = Chores.nothing(spec, player)
        return {sub = text, subSpans = {{text, colors.dim}}, tone = "warn"}
    end
end

-- Why a chore has nothing to do: its own sentence, or (a function) one about what it found (state: the running job's, if any).
function Chores.nothing(spec, player, state)
    if type(spec.nothing) == "function" then
        local ok, text = pcall(spec.nothing, player, state)
        if ok and type(text) == "string" and text ~= "" then return text end
        return "Nothing to do"
    end
    return spec.nothing
end

function Chores.entry(spec)
    local function count(ctx)
        local ok, value = pcall(spec.count, ctx)
        return ok and Num.of(value, 0) or 0
    end
    -- The one cache: the Start list asks on every refresh, which reads the bags, so a count is kept a couple of seconds
    -- (a start itself, fresh, looks again).
    local seen
    local function peek(player, fresh)
        local at = Clock.wallMs()
        if fresh or not (seen and seen.player == player and at >= seen.at and at - seen.at < 2000) then
            seen = {player = player, at = at, count = count({player = player, level = 0, cache = {}})}
        end
        return seen.count
    end
    local entry = {
        id = spec.id, kind = "chore", title = spec.title, color = spec.color, icon = spec.icon, iconStock = spec.iconStock,
        exposure = "still", summary = spec.summary, describe = describer(spec, peek),
        -- Nothing left: 0, and (spec.explain) why, for the card: a chore that roams says what lies outside its circle.
        remaining = function(ctx)
            local n = count(ctx)
            if n > 0 or not spec.explain then return n end
            return 0, Chores.nothing(spec, ctx.player, ctx.state)
        end,
        admit = function(player, fresh)
            if peek(player, fresh) > 0 then return true end
            return false, Chores.nothing(spec, player)
        end,
        need = function(ctx)
            local _, _, need, why, limit = spec.choose(ctx)
            return need, why, limit
        end,
        methods = {{id = "run", label = spec.title, levels = {0, 10},
            choose = function(ctx)
                local setup, why = spec.choose(ctx)
                return setup, why
            end,
            rate = function() return {xp = 0, ms = spec.unitMs or 1000} end,
            step = spec.step}},
        capture = spec.capture, restore = spec.restore, settleRestore = spec.settleRestore, differences = spec.differences,
        liveState = spec.liveState,
        tally = spec.tally, phases = spec.phases,
    }
    return entry
end

return Chores
