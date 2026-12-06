-- The crafting side of the game as doubles, for the crafting tests: CraftRecipe objects that read out as the game's do
-- (getXPAward, getInputs, getOutputs, isUsesPartialItem...), HandcraftLogic over them (inputs picked from the survivor's
-- containers, starting from the clicked item; learned and skilled; a surface for the any-surface crafts), and the craft action
-- that uses things up and pays XP. Recipes come from hand-built tables or from the installed scripts (W.scripts parses
-- every media/scripts/generated file with a craftRecipe, and the items, so tests/autopilot/stock_craft.lua runs over the game's own recipes).
--
-- A recipe table: {name, title, time, perks = {Carving = 10}, levels = {Carving = 1}, inHand or surface, learned = false,
--   slots = {{types = {...}, count, keep, uses}}, outputs = {{type, count}}, vague = true (an output of many kinds),
--   outputMapper = {count, entrees = {{result, pattern = {full types}}}, default = full type} (an output made by an itemMapper: the game's
--   OutputMapper, with getResultItems, getPatternForResult and getEntrees as OutputMapper.class has them)}
local W = {}

local function listOf(items)
    return {size = function() return #items end, get = function(_, index) return items[index + 1] end, isEmpty = function() return #items == 0 end}
end
-- W.weights: full type -> kilograms an output weighs (Recipes.weight reads it from the script item).
W.weights = {}
local function scriptItem(full) return {getFullName = function() return full end, full = full, getActualWeight = function() return W.weights[full] or 0 end} end
W.listOf = listOf

-- A CraftRecipe as Lua sees it.
function W.recipe(def)
    local recipe = {def = def}
    function recipe:getName() return def.name end
    function recipe:getTranslationName() return def.title or def.name end
    function recipe:getTime() return def.time or 100 end
    local perks = {}
    for id in pairs(def.perks or {}) do perks[#perks + 1] = id end
    table.sort(perks)
    function recipe:getXPAwardCount() return #perks end
    function recipe:getXPAward(index)
        local id = perks[index + 1]
        return {getPerk = function() return {getId = function() return id end} end, getAmount = function() return def.perks[id] end}
    end
    local levels = {}
    for id in pairs(def.levels or {}) do levels[#levels + 1] = id end
    table.sort(levels)
    function recipe:getRequiredSkillCount() return #levels end
    function recipe:getRequiredSkill(index)
        local id = levels[index + 1]
        return {getPerk = function() return {getId = function() return id end} end, getLevel = function() return def.levels[id] end}
    end
    function recipe:getTags()
        local tags = {}
        if def.inHand then tags[#tags + 1] = "InHandCraft" end
        if def.surface then tags[#tags + 1] = "AnySurfaceCraft" end
        return listOf(tags)
    end
    function recipe:isAnySurfaceCraft() return def.surface == true end
    -- Made at a station: the game's CraftRecipe.requiresSpecificWorkstation (a tag that is not a hand, surface, entity or outdoors one).
    function recipe:requiresSpecificWorkstation() return def.station == true end
    function recipe:isCanBeDoneFromFloor() return def.floor == true end
    local inputs = {}
    for _, slot in ipairs(def.slots or {}) do
        local scripts = {}
        for _, kind in ipairs(slot.types) do scripts[#scripts + 1] = scriptItem(kind) end
        inputs[#inputs + 1] = {getResourceType = function() return "Item" end, getPossibleInputItems = function() return listOf(scripts) end,
            isKeep = function() return slot.keep == true end, isTool = function() return false end,
            -- The amount of one kind: a line's "2:Base.X" takes 2 of X where the line's own amount does not apply (getIntAmount is then 1).
            getAmount = function(_, kind) return slot.per and slot.per[kind] or slot.count or 1 end,
            isUsesPartialItem = function(_, item) if slot.partial then return slot.partial[item.full] == true end return slot.uses == true end, getIntAmount = function() return slot.per and 1 or slot.count or 1 end, slot = slot,
            getOriginalLine = function() return slot.line or "" end}
    end
    if def.fluid then
        inputs[#inputs + 1] = {getResourceType = function() return "Fluid" end}
    end
    function recipe:getInputs() return listOf(inputs) end
    -- The recipe's script text, as BaseScriptObject.getLoadedScriptBodies gives it (the mod it came from, then the text): the installed
    -- text for a parsed recipe, else the itemMapper block written out from the entrees.
    function recipe:getLoadedScriptBodies()
        local text = def.text
        if not text and def.outputMapper then
            local lines = {"craftRecipe " .. def.name, "{", "    outputs", "    {", "        item " .. def.outputMapper.count .. " mapper:m,", "    }", "    itemMapper m", "    {"}
            for _, entree in ipairs(def.outputMapper.entrees) do lines[#lines + 1] = "        " .. entree.result .. " = " .. table.concat(entree.pattern, ";") .. "," end
            if def.outputMapper.default then lines[#lines + 1] = "        default = " .. def.outputMapper.default .. "," end
            lines[#lines + 1], lines[#lines + 2] = "    }", "}"
            text = table.concat(lines, "\n")
        end
        return listOf(text and {"pz-vanilla", text} or {})
    end
    local outputs = {}
    for _, output in ipairs(def.outputs or {}) do
        local scripts = {scriptItem(output.type)}
        outputs[#outputs + 1] = {getResourceType = function() return "Item" end, getPossibleResultItems = function() return listOf(scripts) end,
            getIntAmount = function() return output.count or 1 end, getChance = function() return output.chance or 1 end}
    end
    for _ = 1, def.vague == true and 1 or tonumber(def.vague) or 0 do
        outputs[#outputs + 1] = {getResourceType = function() return "Item" end,
            getPossibleResultItems = function() return listOf({scriptItem("Base.A1"), scriptItem("Base.A2")}) end,
            getIntAmount = function() return 1 end, getChance = function() return 1 end}
    end
    if def.outputMapper then
        -- OutputMapper.OnPostWorldDictionaryInit: resultItems is the default's result first (when there is a default), then each entree's
        -- result, repeats included; entreeMap is keyed by result, so a result named by two lines keeps the last line's pattern.
        local mapped, results, byResult, scripts = def.outputMapper, {}, {}, {}
        local function script(full) scripts[full] = scripts[full] or scriptItem(full); return scripts[full] end
        if mapped.default then results[#results + 1] = script(mapped.default) end
        for _, entree in ipairs(mapped.entrees) do
            results[#results + 1] = script(entree.result)
            local pattern = {}
            for _, full in ipairs(entree.pattern) do pattern[#pattern + 1] = script(full) end
            byResult[entree.result] = pattern
        end
        local mapper = {
            getResultItems = function() return listOf(results) end,
            getPatternForResult = function(_, item) return listOf(byResult[item.full] or {}) end,
        }
        outputs[#outputs + 1] = {getResourceType = function() return "Item" end, getOutputMapper = function() return mapper end,
            getPossibleResultItems = function() return listOf(results) end,
            getIntAmount = function() return mapped.count end, getChance = function() return 1 end}
    end
    function recipe:getOutputs() return listOf(outputs) end
    return recipe
end

-- An item of a full type; a drainable has uses.
function W.item(T, fullType, extra)
    local item = T.item("InventoryItem", extra or {})
    item.fullType = fullType
    function item:getFullType() return self.fullType end
    function item:getType() return self.fullType:match("%.(.+)$") end
    function item:getDisplayName() return self.name or self.fullType end
    function item:getActualWeight() return W.weights[self.fullType] or 0 end
    function item:getUnequippedWeight() return W.weights[self.fullType] or 0 end
    function item:isFavorite() return self.favorite or false end
    function item:isEquipped() return self.held or false end
    function item:getAttachedSlot() return -1 end
    -- An ordinary item reports one use, as the game's InventoryItem does; only a drainable is one.
    function item:getCurrentUses() return self.uses or 1 end
    if item.uses then item.kind = "DrainableComboItem" end
    if item.condition then function item:getCondition() return self.condition end end
    return item
end

-- What a logic picks for a recipe, starting from `anchor`: one item for each unit a slot takes (an item that is not a favourite,
-- not already picked), the anchor first. A slot that takes uses gets the one drainable with enough. nil when it cannot be made.
-- manual: slot -> the items a caller chose for it (BaseCraftingLogic.setManualInputsFor); a slot with none is filled from the containers in
-- the order they hold things, after the clicked item, as the game fills the rest of an input.
local function resolve(def, containers, anchor, manual)
    -- A recipe that asks something of the item itself (dull, damaged): def.when says whether it is so now.
    if def.when and not def.when() then return nil end
    local carried = {}
    for _, container in ipairs(containers.items) do
        for _, item in ipairs(container.items) do carried[#carried + 1] = item end
    end
    local picked, inputs, reads = {}, {}, {}
    local function take(slot, item)
        picked[item] = true
        inputs[#inputs + 1] = item
        reads[#reads + 1] = {item = item, slot = slot}
    end
    for _, slot in ipairs(def.slots) do
        local set = {}
        for _, kind in ipairs(slot.types) do set[kind] = true end
        local function fits(item) return set[item:getFullType()] and not picked[item] and not item:isFavorite() end
        local function amount(item) return slot.per and slot.per[item:getFullType()] or slot.count or 1 end
        if slot.uses then
            local found
            for _, item in ipairs(carried) do
                if not found and fits(item) and (item.uses or 0) >= (slot.count or 1) then found = item end
            end
            if not found then return nil end
            take(slot, found)
        elseif slot.keep then
            local found
            for _, item in ipairs(carried) do if not found and fits(item) then found = item end end
            if not found then return nil end
            take(slot, found)
        elseif manual and manual[slot] then
            local list = manual[slot]
            for _, item in ipairs(list) do
                if not fits(item) then return nil end
                take(slot, item)
            end
            if #list == 0 or #list < amount(list[1]) then return nil end
        else
            local count, need = 0, nil
            -- The clicked item goes to the first slot that takes it (the game offers it to the recipe's inputs: any one will do).
            local own = anchor and not picked[anchor] and fits(anchor)
            if own then
                take(slot, anchor)
                count, need = 1, amount(anchor)
            end
            for _, item in ipairs(carried) do
                if (need == nil or count < need) and fits(item) then
                    need = need or amount(item)
                    take(slot, item)
                    count = count + 1
                end
            end
            if need == nil or count < need then return nil end
        end
    end
    if anchor and not picked[anchor] then return nil end
    return inputs, reads
end

-- Installs the game globals the crafting code reads. world: {defs, objects, surface (a table: a counter is within reach),
-- crafts (how many were made), made = {recipe name -> count}}.
function W.install(T, defs, items)
    local world = {defs = defs, objects = {}, list = {}, crafts = 0, made = {}, arriving = {}}
    -- One late product reaches the survivor's inventory (the server's answer arriving).
    function world.arrive(player, count)
        for _ = 1, count or 1 do
            local made = table.remove(world.arriving, 1)
            if made then T.add(player.inventory, made) end
        end
    end
    ResourceType = {Item = "Item", Fluid = "Fluid"}
    -- The game's floor container: what the loot window shows of the squares around the survivor.
    world.floor = T.container(0, 0)
    ISInventoryPage = {GetFloorContainer = function() return world.floor end}
    ArrayList = {new = function()
        local list = {items = {}}
        function list:add(item) self.items[#self.items + 1] = item end
        return list
    end}
    for _, def in ipairs(defs) do
        local recipe = W.recipe(def)
        world.objects[def.name] = recipe
        world.list[#world.list + 1] = recipe
    end
    function getScriptManager()
        local manager = {getAllCraftRecipes = function() return listOf(world.list) end, getCraftRecipe = function(_, name) return world.objects[name] end}
        -- An item script, for what a drainable turns back into when it is used up (ReplaceOnDeplete).
        manager.getItem = function(_, full)
            local script = items and items[full]
            if not script then return nil end
            return {getReplaceOnDeplete = function() return script.replaceOnDeplete end, getUseDelta = function() return script.useDelta end,
                getDisplayName = function() return script.displayName end, getDisplayCategory = function() return script.category end,
                getActualWeight = function() return W.weights[full] or 0 end}
        end
        return manager
    end
    HandcraftLogic = {new = function(player, bench, object)
        local logic = {player = player, bench = bench, object = object}
        function logic:setContainers(list) self.containers = list end
        function logic:setRecipe(recipe) self.recipe = recipe end
        function logic:setIsoObject(object) self.object = object end
        -- A table or counter within two tiles: world.surfaceNear(player) says whether the one there is in reach (everywhere when not given).
        function logic:findCraftSurface()
            if world.surfaceNear and not world.surfaceNear(player) then return nil end
            return world.surface
        end
        -- Known and skilled (isValidRecipeForCharacter); "available" also wants the inputs at hand, as the game's cached info has it.
        function logic:isValidRecipeForCharacter(recipe)
            local def = recipe.def
            if def.learned == false and not (world.known and world.known[def.name]) then return false end
            for id, level in pairs(def.levels or {}) do
                if player:getPerkLevel(Perks[id]) < level then return false end
            end
            return true
        end
        function logic:isRecipeAvailableForCharacter(recipe)
            if not self:isValidRecipeForCharacter(recipe) then return false end
            if recipe.def.surface and not self.object then return false end
            return self.containers ~= nil and resolve(recipe.def, self.containers, nil) ~= nil
        end
        -- A craft started from an item: the logic then holds chosen inputs (setManualSelectInputs(true) in the game).
        function logic:setRecipeFromContextClick(recipe, anchor) self.recipe, self.anchor, self.manual, self.chosen = recipe, anchor, true, {} end
        -- BaseCraftingLogic.setManualInputsFor: only while inputs are selected by hand; the items go to that input.
        function logic:setManualInputsFor(script, list)
            if not self.manual then return false end
            self.chosen[script.slot] = list.items
            return true
        end
        function logic:resolve()
            local def = self.recipe.def
            if def.surface and not self.object then return nil end
            -- A station recipe: the bench must make it and the survivor must stand within its reach (BaseCraftingLogic.hasRequiredWorkstation).
            if def.station and not (self.bench and self.object and self.bench.makes and self.bench.makes[def.name] and (not world.inReach or world.inReach(self.object))) then
                return nil
            end
            return resolve(def, self.containers, self.anchor, self.chosen)
        end
        function logic:canPerformCurrentRecipe() return self:resolve() ~= nil end
        function logic:getRecipeData()
            local inputs = self:resolve() or {}
            local recipe = self.recipe
            return {getAllInputItems = function() return listOf(inputs) end, getRecipe = function() return recipe end}
        end
        function logic:startCraftAction(action) ISTimedActionQueue.add(action) end
        return logic
    end}
    ISEntityUI = {HandcraftStart = function(player, logic)
        -- ISHandcraftAction.FromLogic hands its chosen inputs to convertToPZNetTable; with none chosen it hands it false.
        if not logic.manual then error("expected argument of type KahluaTable, got Boolean") end
        local def = logic.recipe.def
        local inputs, reads = logic:resolve()
        local action = T.action(player, "ISHandcraftAction", function()
            for _, read in ipairs(reads) do
                local item, slot = read.item, read.slot
                if slot.keep then
                    -- a tool stays
                elseif slot.uses then
                    item.uses = item.uses - (slot.count or 1)
                    if item.uses <= 0 then
                        -- Used up: the game swaps it for what its script names (ReplaceOnDeplete: a crucible of glass is an empty one).
                        local holder = item:getContainer()
                        T.remove(holder, item)
                        local script = items and items[item.fullType]
                        if script and script.replaceOnDeplete and holder then
                            local back = script.replaceOnDeplete
                            if not back:find(".", 1, true) then back = item.fullType:match("^(.-)%.") .. "." .. back end
                            T.add(holder, W.item(T, back))
                        end
                    end
                elseif item:getContainer() then
                    local holder = item:getContainer()
                    T.remove(holder, item)
                    -- The loot window's floor container is only refreshed by the pane: an item used up from it still names it.
                    if world.staleFloor and holder == world.floor then item.container = holder end
                end
            end
            for _, output in ipairs(def.outputs or {}) do
                for _ = 1, output.count or 1 do
                    -- A craft whose outputs do not fit drops them beside the survivor, into the floor container.
                    -- A drainable is made full: 1 / UseDelta uses (a crucible of glass at 0.25 holds 4).
                    local script = items and items[output.type]
                    local made = script and script.useDelta and W.item(T, output.type, {uses = math.floor(1 / script.useDelta + 0.5)}) or W.item(T, output.type)
                    -- On a server the products arrive after the craft's action ends: world.late keeps them back until world.arrive.
                    if world.late then world.arriving[#world.arriving + 1] = made
                    else T.add(world.dropOutputs and world.floor or player.inventory, made) end
                end
            end
            -- A recipe that maps what it takes to what it makes (a rabbit to its meat): def.mapped by the full type used up.
            if def.mapped then
                for _, read in ipairs(reads) do
                    if not read.slot.keep and not read.slot.uses and def.mapped[read.item.fullType] then
                        T.add(world.dropOutputs and world.floor or player.inventory, W.item(T, def.mapped[read.item.fullType]))
                        break
                    end
                end
            end
            -- A recipe whose output an itemMapper picks (OutputMapper.getOutputItem): the first entree, in the order of the script's lines, each of
            -- whose pattern items is the first item of a different mapped input; else the default.
            if def.outputMapper then
                local mapper, result = def.outputMapper, nil
                local firsts, seen = {}, {}
                for _, read in ipairs(reads) do
                    if not seen[read.slot] and (read.slot.line or ""):find("mappers[", 1, true) then
                        seen[read.slot] = true
                        firsts[#firsts + 1] = read.item.fullType
                    end
                end
                for _, entree in ipairs(mapper.entrees) do
                    if not result then
                        local used, all = {}, true
                        for _, full in ipairs(entree.pattern) do
                            local found
                            for index, kind in ipairs(firsts) do if not found and not used[index] and kind == full then found = index end end
                            if found then used[found] = true else all = false end
                        end
                        if all then result = entree.result end
                    end
                end
                result = result or mapper.default
                for _ = 1, result and mapper.count or 0 do
                    T.add(world.dropOutputs and world.floor or player.inventory, W.item(T, result))
                end
            end
            for id, amount in pairs(def.perks or {}) do
                if world.award then world.award(player, id, amount) else player.xpOf[id] = (player.xpOf[id] or 0) + amount end
            end
            world.crafts = world.crafts + 1
            world.made[def.name] = (world.made[def.name] or 0) + 1
            if world.after then world.after(def) end
        end)
        function action:isValid()
            -- At a station the game's ISHandcraftAction:isValid also asks that the station's using player is the survivor.
            if logic.bench and not (logic.object and logic.object:isUsingPlayer(player)) then return false end
            for _, item in ipairs(inputs) do if not item:getContainer() then return false end end
            return true
        end
        function action:setOnComplete() end
        return action
    end}
    ISInventoryPaneContextMenu = ISInventoryPaneContextMenu or {}
    ISInventoryPaneContextMenu.OnNewCraftComplete = function() end
    -- The base timed action a client action derives from, and the queue's insert-after (the game's ISTimedActionQueue.addAfter).
    if not ISBaseTimedAction then
        ISBaseTimedAction = {}
        ISBaseTimedAction.__index = ISBaseTimedAction
        function ISBaseTimedAction:derive(kind)
            local class = setmetatable({Type = kind}, {__index = self})
            class.__index = class
            return class
        end
        function ISBaseTimedAction.new(class, character) return setmetatable({character = character, Type = class.Type}, class) end
        function ISBaseTimedAction:begin() end
        function ISBaseTimedAction:stop() ISTimedActionQueue.getTimedActionQueue(self.character):resetQueue() end
        function ISBaseTimedAction:forceCancel() self.cancelled = true end
        function ISBaseTimedAction:forceStop() self:stop() end
        function ISBaseTimedAction:forceComplete() self:perform() end
        function ISBaseTimedAction:isStarted() return true end
        function ISBaseTimedAction:perform() ISTimedActionQueue.getTimedActionQueue(self.character):onCompleted(self) end
    end
    if ISTimedActionQueue and not ISTimedActionQueue.addAfter then
        function ISTimedActionQueue.addAfter(previous, action)
            local queue = ISTimedActionQueue.getTimedActionQueue(action.character)
            for index, entry in ipairs(queue.queue) do
                if entry == previous then table.insert(queue.queue, index + 1, action); return queue, action end
            end
        end
    end
    return world
end

-- ------------------------------------------------------------------ the installed scripts

local function read(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

local function files(dir)
    local list = {}
    local pipe = io.popen('ls "' .. dir .. '"/*.txt 2>/dev/null')
    for line in pipe:lines() do list[#list + 1] = line end
    pipe:close()
    table.sort(list)
    return list
end

local function words(text)
    local list = {}
    for part in (text or ""):gmatch("[^;]+") do list[#list + 1] = (part:gsub("^%s+", ""):gsub("%s+$", "")) end
    return list
end

-- The item scripts: full name -> {tags = {tag = true}, drainable, useDelta}.
local function itemScripts(dir)
    local items = {}
    for _, path in ipairs(files(dir)) do
        local current, depth
        for line in (read(path) or ""):gmatch("[^\r\n]+") do
            local t = line:gsub("^%s+", ""):gsub("%s+$", "")
            local name = t:match("^item%s+([%w_]+)$")
            if name and not current then current, depth = {name = "Base." .. name, tags = {}}, 0
            elseif current then
                if t == "{" then depth = depth + 1
                elseif t == "}" then
                    depth = depth - 1
                    if depth == 0 then items[current.name] = current; current = nil end
                elseif depth == 1 then
                    local key, value = t:match("^(%w+)%s*=%s*([^,]-),?$")
                    if key == "Tags" then for _, tag in ipairs(words(value)) do current.tags[tag] = true end end
                    if key == "ItemType" and value == "base:drainable" then current.drainable = true end
                    if key == "ReplaceOnDeplete" then current.replaceOnDeplete = value end
                    if key == "DisplayCategory" then current.category = value end
                    if key == "UseDelta" then current.useDelta = tonumber(value) end
                end
            end
        end
    end
    return items
end

-- Every craftRecipe of the installed scripts as recipe tables. Returns the list and the item scripts.
function W.scripts(media)
    local base = media .. "/scripts/generated"
    local items = itemScripts(base .. "/items")
    local byTag = {}
    for name, item in pairs(items) do
        for tag in pairs(item.tags) do
            byTag[tag] = byTag[tag] or {}
            table.insert(byTag[tag], name)
        end
    end
    for _, list in pairs(byTag) do table.sort(list) end
    local defs = {}
    -- Every script file that holds a craftRecipe: the hand recipes, and those kept with the stations (stone masonry's hand crafts are
    -- among them).
    local recipeFiles = {}
    local pipe = io.popen('grep -rl "craftRecipe " "' .. base .. '" 2>/dev/null')
    for line in pipe:lines() do recipeFiles[#recipeFiles + 1] = line end
    pipe:close()
    table.sort(recipeFiles)
    for _, path in ipairs(recipeFiles) do
        local def, depth, section
        for line in (read(path) or ""):gmatch("[^\r\n]+") do
            local t = line:gsub("^%s+", ""):gsub("%s+$", "")
            local name = t:match("^craftRecipe%s+(%S+)$")
            if name and not def then
                def, depth, section = {name = name, slots = {}, outputs = {}, perks = {}, levels = {}, learned = true, text = line .. "\n"}, 0, nil
            elseif def then
                def.text = def.text .. line .. "\n"
                if t == "{" then
                    depth = depth + 1
                    if depth == 2 then section = def.pending end
                elseif t == "}" then
                    depth = depth - 1
                    if depth == 1 then section, def.pending = nil, nil end
                    if depth == 0 then
                        if def.time == nil then def.time = 100 end
                        -- One output made by a mapper (two, or one that names no mapper, is vague as before).
                        if def.wants then
                            local mapper = def.mappers and def.mappers[def.wants.name]
                            if mapper then def.outputMapper = {count = def.wants.count, entrees = mapper.entrees, default = mapper.default}
                            else def.vague = true end
                        end
                        defs[#defs + 1] = def
                        def = nil
                    end
                elseif depth == 1 then
                    if t == "inputs" or t == "outputs" or t:match("^itemMapper") then
                        def.pending = t:match("^itemMapper") and "mapper" or t
                        def.mapperName = t:match("^itemMapper%s+(%S+)")
                    else
                        local key, value = t:match("^(%w+)%s*=%s*(.-),?$")
                        if key == "time" then def.time = tonumber(value) end
                        if key == "xpAward" then
                            for _, part in ipairs(words(value)) do
                                local perk, amount = part:match("^(%w+):(%d+)$")
                                if perk then def.perks[perk] = (def.perks[perk] or 0) + tonumber(amount) end
                            end
                        end
                        if key == "SkillRequired" then
                            for _, part in ipairs(words(value)) do
                                local perk, level = part:match("^(%w+):(%d+)$")
                                if perk then def.levels[perk] = tonumber(level) end
                            end
                        end
                        if key == "Tags" then
                            local any, plain = false, false
                            for _, tag in ipairs(words(value)) do
                                any = true
                                if tag == "InHandCraft" then def.inHand = true end
                                if tag == "AnySurfaceCraft" then def.surface = true end
                                if tag == "InHandCraft" or tag == "AnySurfaceCraft" or tag == "EntityRecipe" or tag == "Outdoors" then plain = true end
                            end
                            -- CraftRecipe.requiresSpecificWorkstation: tags, none of them a hand, surface, entity or outdoors one.
                            def.station = any and not plain
                            def.tags = words(value)
                        end
                        if key == "NeedToBeLearn" and value == "true" then def.learned = false end
                    end
                elseif depth == 2 and section == "inputs" then
                    local count, rest = t:match("^item%s+(%d+)%s+(.*)$")
                    if count then
                        local types, list, per = {}, rest:match("^%[([^%]]*)%]"), nil
                        if list then
                            types = words(list)
                            -- "2:Base.X": this kind takes 2, not the line's amount.
                            for index, part in ipairs(types) do
                                local each, kind = part:match("^(%d+):(.+)$")
                                if each then types[index] = kind; per = per or {}; per[kind] = tonumber(each) end
                            end
                        else
                            for _, tag in ipairs(words(rest:match("^tags%[([^%]]*)%]") or "")) do
                                for _, full in ipairs(byTag[tag] or {}) do types[#types + 1] = full end
                            end
                        end
                        local keep = rest:find("mode:keep", 1, true) ~= nil
                        local destroy = rest:find("mode:destroy", 1, true) ~= nil
                        local counted = rest:find("ItemCount", 1, true) ~= nil
                        -- Uses of a drainable when every item it may take is one (the game's isUsesPartialItem, asked of each item).
                        local uses = not keep and not destroy and not counted and #types > 0
                        local partial = {}
                        for _, full in ipairs(types) do
                            local script = items[full]
                            if not (script ~= nil and script.drainable == true and (script.useDelta or 1) < 1) then uses = false
                            elseif not keep and not destroy and not counted then partial[full] = true end
                        end
                        def.slots[#def.slots + 1] = {types = types, count = tonumber(count), keep = keep, uses = uses, partial = partial, line = t, per = per}
                    elseif t:sub(1, 1) == "-" or t:sub(1, 1) == "+" then
                        def.fluid = true
                    end
                elseif depth == 2 and section == "outputs" then
                    local count, rest = t:match("^item%s+(%d+)%s+(.*)$")
                    if count then
                        local full = rest:match("^(Base%.[%w_]+)")
                        local name = rest:match("^mapper:(%w+)")
                        if full then def.outputs[#def.outputs + 1] = {type = full, count = tonumber(count)}
                        elseif name and not def.wants and not def.vague then def.wants = {name = name, count = tonumber(count)}
                        else
                            -- Another output of many kinds: each is one (a recipe with two mappers has two).
                            def.vague = (type(def.vague) == "number" and def.vague or (def.vague and 1 or 0)) + 1 + (def.wants and 1 or 0)
                            def.wants = nil
                        end
                    end
                elseif depth == 2 and section == "mapper" then
                    -- "Base.Result = Base.A;Base.B," or "default = Base.Result,": one itemMapper line.
                    local key, value = t:match("^([%w_.]+)%s*=%s*([^,]-),?$")
                    if key then
                        def.mappers = def.mappers or {}
                        local mapper = def.mappers[def.mapperName] or {entrees = {}}
                        def.mappers[def.mapperName] = mapper
                        if key == "default" then mapper.default = value
                        else mapper.entrees[#mapper.entrees + 1] = {result = key, pattern = words(value)} end
                    end
                end
            end
        end
    end
    return defs, items
end

return W
