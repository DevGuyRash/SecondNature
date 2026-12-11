-- What the chores assume of the installed game, as numbers and shapes read from its files and bytecode, plus doubles that behave
-- as the game does where the chores touch it. tests/autopilot/stock_chores.lua checks every table here against the installed scripts and
-- runs the installed timed actions over these doubles; tests/autopilot/chores.lua uses them for the end-to-end runs. Nothing here is read
-- back from Second Nature's own code.
local G = {}

-- ISRepairClothing:complete: 2 XP. ISRemovePatch:complete: the patch comes back with a chance of 10 + 5 x level percent, and only
-- then 2 XP. Both take 150 - 6 x level.
G.patchXp, G.unpickXp = 2, 2
function G.chanceBack(level) return 10 + 5 * level end
function G.duration(level) return 150 - 6 * level end

-- ClothingRecipesDefinitions.lua: the strip each fabric is patched with.
G.strips = {Cotton = "Base.RippedSheets", Denim = "Base.DenimStrips", Leather = "Base.LeatherStrips"}

-- The recipes the chores use, copied from media/scripts/generated/recipes (tests/autopilot/stock_chores.lua compares each to the file).
-- types: what the first item input takes; count: what it makes; map: input type -> output type.
G.recipes = {
    RipClothing = {tags = {"RIP_CLOTHING_COTTON"}, notWorn = true, makes = {{"Base.RippedSheets", 1}}},
    RipDenimClothing = {tags = {"RIP_CLOTHING_DENIM", "RIP_CLOTHING_LEATHER"}, notWorn = true, tool = {"SCISSORS", "SHARP_KNIFE"},
        makes = {{"Base.DenimStrips", 1}}, leather = "Base.LeatherStrips"},
    OpenBoxOfBullets50 = {types = {"Base.Bullets9mmBox", "Base.Bullets45Box", "Base.Bullets38Box", "Base.Bullets357Box"},
        map = {["Base.Bullets9mmBox"] = "Base.Bullets9mm", ["Base.Bullets45Box"] = "Base.Bullets45", ["Base.Bullets38Box"] = "Base.Bullets38",
            ["Base.Bullets357Box"] = "Base.Bullets357"}, count = 50},
    OpenBoxOfBullets20 = {types = {"Base.Bullets44Box", "Base.308Box", "Base.556Box", "Base.3030Box"},
        map = {["Base.Bullets44Box"] = "Base.Bullets44", ["Base.308Box"] = "Base.308Bullets", ["Base.556Box"] = "Base.556Bullets",
            ["Base.3030Box"] = "Base.3030Bullets"}, count = 20},
    OpenBoxOfShotgunShells = {types = {"Base.ShotgunShellsBox"}, map = {["Base.ShotgunShellsBox"] = "Base.ShotgunShells"}, count = 25},
    OpenCarton12 = {types = {"Base.NailsCarton", "Base.ScrewsCarton", "Base.Bullets9mmCarton", "Base.Bullets45Carton", "Base.Bullets38Carton",
        "Base.Bullets357Carton", "Base.Bullets44Carton", "Base.308Carton", "Base.ShotgunShellsCarton", "Base.556Carton", "Base.3030Carton"},
        map = {["Base.NailsCarton"] = "Base.NailsBox", ["Base.ScrewsCarton"] = "Base.ScrewsBox", ["Base.Bullets9mmCarton"] = "Base.Bullets9mmBox",
            ["Base.Bullets45Carton"] = "Base.Bullets45Box", ["Base.Bullets38Carton"] = "Base.Bullets38Box",
            ["Base.Bullets357Carton"] = "Base.Bullets357Box", ["Base.Bullets44Carton"] = "Base.Bullets44Box", ["Base.308Carton"] = "Base.308Box",
            ["Base.ShotgunShellsCarton"] = "Base.ShotgunShellsBox", ["Base.556Carton"] = "Base.556Box", ["Base.3030Carton"] = "Base.3030Box"}, count = 12},
    -- 20 rounds make a box, 25 for shotgun shells, 50 for the handgun calibres (the recipe's "50:Base.Bullets9mm" lines).
    place_ammo_in_box = {types = {"Base.Bullets44", "Base.308Bullets", "Base.ShotgunShells", "Base.556Bullets", "Base.Bullets9mm",
        "Base.Bullets45", "Base.Bullets38", "Base.Bullets357", "Base.3030Bullets"},
        need = {["Base.Bullets44"] = 20, ["Base.308Bullets"] = 20, ["Base.ShotgunShells"] = 25, ["Base.556Bullets"] = 20, ["Base.Bullets9mm"] = 50,
            ["Base.Bullets45"] = 50, ["Base.Bullets38"] = 50, ["Base.Bullets357"] = 50, ["Base.3030Bullets"] = 20},
        map = {["Base.Bullets9mm"] = "Base.Bullets9mmBox", ["Base.Bullets45"] = "Base.Bullets45Box", ["Base.Bullets38"] = "Base.Bullets38Box",
            ["Base.Bullets357"] = "Base.Bullets357Box", ["Base.Bullets44"] = "Base.Bullets44Box", ["Base.308Bullets"] = "Base.308Box",
            ["Base.556Bullets"] = "Base.556Box", ["Base.3030Bullets"] = "Base.3030Box", ["Base.ShotgunShells"] = "Base.ShotgunShellsBox"}},
    DisinfectRag = {types = {"Base.RippedSheets", "Base.Bandage"}, map = {["Base.RippedSheets"] = "Base.AlcoholRippedSheets",
        ["Base.Bandage"] = "Base.AlcoholBandage"}, fluid = {"RubbingAlcohol", "Vodka", "Whiskey"}, liters = 0.1},
    DisinfectBandage = {types = {"Base.RippedSheets", "Base.Bandage"}, map = {["Base.RippedSheets"] = "Base.AlcoholRippedSheets",
        ["Base.Bandage"] = "Base.AlcoholBandage"}, fluid = {"Water"}, liters = 0.5, hot = true},
}

-- The leather garments RipDenimClothing makes leather strips of (its itemMapper; every other denim garment makes denim strips).
G.leatherGarments = {["Base.Jacket_Leather"] = true, ["Base.Jacket_LeatherBlack"] = true, ["Base.Trousers_LeatherBlack"] = true}

-- ------------------------------------------------------------------ clothing, as Clothing.addPatch and removePatch have it

-- The body parts a garment covers: each has an index (BloodBodyPartType.index).
local parts = {}
for index, name in ipairs({"Torso_Upper", "Torso_Lower", "UpperArm_L", "UpperArm_R", "ForeArm_L", "ForeArm_R"}) do
    parts[index - 1] = {name = name, index = function() return index - 1 end, toString = function() return name end}
end
BloodBodyPartType = {FromIndex = function(index) return parts[index] end}

-- A garment: fabric, covered parts, holes by part index, worn or not. Clothing.addPatch (bytecode in the jar): a strip of the
-- garment's own fabric from Tailoring 8 on a hole mends it for good, with no patch left; otherwise a patch is recorded
-- (hasHole when there was a hole), the hole is removed and its condition gained; Clothing.removePatch puts the hole back and
-- takes the condition away.
function G.clothing(T, spec)
    local c = T.item("Clothing", {fullType = spec.fullType or "Base.Shirt_Plain", name = spec.name or "Shirt", fabric = spec.fabric or "Cotton",
        covered = spec.covered or {0, 1, 2, 3}, holes = {}, patches = {}, condition = spec.condition or 10, worn = spec.worn or false,
        favorite = spec.favorite or false, tags = spec.tags or {RIP_CLOTHING_COTTON = true}, condLoss = 3})
    for _, index in ipairs(spec.holes or {}) do c.holes[index] = 1 end
    function c:getFabricType() return self.fabric end
    function c:getCoveredParts()
        local list = {}
        for _, index in ipairs(self.covered) do list[#list + 1] = parts[index] end
        return {size = function() return #list end, get = function(_, i) return list[i + 1] end}
    end
    function c:getVisual()
        local item = self
        return {getHole = function(_, part) return item.holes[part:index()] or 0 end,
            removeHole = function(_, index) item.holes[index] = nil end}
    end
    function c:getPatchType(part)
        local patch = self.patches[part:index()]
        if not patch then return nil end
        return {getFabricType = function() return patch.fabricIndex end}
    end
    function c:getCondition() return self.condition end
    function c:isWorn() return self.worn end
    function c:isEquipped() return self.worn or self.held or false end
    function c:isFavorite() return self.favorite end
    function c:getAttachedSlot() return -1 end
    function c:hasTag(tag) return self.tags[tag] == true end
    function c:getType() return self.fullType:match("%.(.+)$") end
    function c:getFullType() return self.fullType end
    function c:getDisplayName() return self.name end
    function c:canFullyRestore(player, part, fabric)
        return player:getPerkLevel(Perks.Tailoring) > 7 and fabric:getFabricType() == self.fabric and (self.holes[part:index()] or 0) > 0
    end
    function c:addPatch(player, part, fabric)
        local index = part:index()
        if self:canFullyRestore(player, part, fabric) then
            self.holes[index] = nil
            self.condition = self.condition + self.condLoss
            return
        end
        local had = (self.holes[index] or 0) > 0
        local gain = had and math.max(1, self.condLoss - (player:getPerkLevel(Perks.Tailoring) < 3 and 2 or player:getPerkLevel(Perks.Tailoring) < 6 and 1 or 0)) or 0
        self.patches[index] = {fabricIndex = G.fabricIndex[fabric:getFabricType()], hasHole = had, gain = gain}
        self.holes[index] = nil
        self.condition = self.condition + gain
    end
    function c:removePatch(part)
        local index = part:index()
        local patch = self.patches[index]
        if patch and patch.hasHole then self.holes[index] = 1; self.condition = self.condition - patch.gain end
        self.patches[index] = nil
    end
    return c
end
G.fabricIndex = {Cotton = 0, Denim = 1, Leather = 2}
ClothingPatchFabricType = {fromIndex = function(index)
    for name, i in pairs(G.fabricIndex) do if i == index then return {toString = function() return name end} end end
end}
ClothingRecipesDefinitions = {FabricType = {Cotton = {material = "Base.RippedSheets"}, Denim = {material = "Base.DenimStrips"},
    Leather = {material = "Base.LeatherStrips"}}}

-- ------------------------------------------------------------------ the world, over the contract harness

-- An item of a full type: the calls the chores and Dressings make of items.
function G.item(T, fullType, extra)
    local item = T.item("InventoryItem", extra or {})
    item.fullType = fullType
    function item:getType() return self.fullType:match("%.(.+)$") end
    -- A strip knows its fabric (InventoryItem.getFabricType), whichever way it was made.
    for fabric, strip in pairs(G.strips) do
        if fullType == strip then item.fabricType = fabric end
    end
    if item.fabricType then function item:getFabricType() return self.fabricType end end
    return item
end

-- A bottle of rubbing alcohol (or a spirit, or water) holding some litres.
function G.bottle(T, fluidType, litres, extra)
    -- A real fluid container of the harness, which the care and supply scans read as they read any drink, with the fluid's
    -- name the recipes ask for.
    local item = T.water({alcohol = fluidType ~= "Water", capacity = 1})
    item.fullType = "Base." .. ((extra and extra.itemType) or fluidType)
    function item:getType() return self.fullType:match("%.(.+)$") end
    local fluid = item.fluid
    fluid.amount = litres
    function fluid:getPrimaryFluid() return {getFluidTypeString = function() return fluidType end} end
    for key, value in pairs(extra or {}) do item[key] = value end
    return item
end

-- A bag with its own inventory.
function G.bag(T, p, name)
    local inner = T.container(0, 0)
    inner.root = p.inventory
    local bag = T.item("InventoryContainer", {fullType = "Base.Bag_Schoolbag", name = name or "Schoolbag", inventory = inner})
    inner.containingItem = bag
    T.add(p.inventory, bag)
    function bag:getType() return "Bag_Schoolbag" end
    function bag:getInventory() return inner end
    return bag, inner
end

local function scriptItem(full) return {getFullName = function() return full end} end
local function listOf(items) return {size = function() return #items end, get = function(_, i) return items[i + 1] end, isEmpty = function() return #items == 0 end} end

-- The game's crafting logic for the recipes of G.recipes: HandcraftLogic picks the inputs from the survivor's containers,
-- starting from the item it was clicked on; the craft takes them and makes the outputs in the main inventory.
function G.crafting(T)
    ArrayList = {new = function()
        local list = {items = {}}
        function list:add(item) self.items[#self.items + 1] = item end
        return list
    end}
    ResourceType = {Item = "Item", Fluid = "Fluid"}
    local objects = {}
    for name, def in pairs(G.recipes) do
        local types = def.types
        if not types then
            -- Recipes that take clothing by tag list no item types.
            types = {}
        end
        local script = {}
        for _, full in ipairs(types) do script[#script + 1] = scriptItem(full) end
        local input = {getResourceType = function() return "Item" end, getPossibleInputItems = function() return listOf(script) end,
            isKeep = function() return false end}
        objects[name] = {def = def, name = name, getName = function() return name end, getInputs = function() return listOf({input}) end}
    end
    function getScriptManager() return {getCraftRecipe = function(_, name) return objects[name] end} end
    local function carriedItems(containers)
        local list = {}
        for _, container in ipairs(containers.items) do
            for _, item in ipairs(container.items) do list[#list + 1] = item end
        end
        return list
    end
    local function tagged(item, tags)
        for _, tag in ipairs(tags) do if item.tags and item.tags[tag] or item.hasTag and item:hasTag(tag) then return true end end
        return false
    end
    -- The inputs the game would use for this recipe started from `anchor`, or nil when it cannot be made.
    local function resolve(def, containers, anchor)
        if def.tags then
            if not anchor or not tagged(anchor, def.tags) or def.notWorn and anchor:isWorn() then return nil end
            local inputs = {anchor}
            if def.tool then
                local tool
                for _, item in ipairs(carriedItems(containers)) do
                    if not tool and tagged(item, def.tool) and not item.dull then tool = item end
                end
                if not tool then return nil end
                inputs[#inputs + 1] = tool
            end
            return inputs, {tool = def.tool and inputs[2]}
        end
        local full = anchor and anchor:getFullType()
        local known = false
        for _, t in ipairs(def.types) do if t == full then known = true end end
        if not known then return nil end
        if def.need then
            local inputs, need = {anchor}, def.need[full]
            for _, item in ipairs(carriedItems(containers)) do
                if #inputs < need and item ~= anchor and item:getFullType() == full then inputs[#inputs + 1] = item end
            end
            if #inputs < need then return nil end
            return inputs
        end
        if def.fluid then
            for _, item in ipairs(carriedItems(containers)) do
                local fluid = item.fluid
                if fluid and fluid.getPrimaryFluid then
                    local kind = fluid:getPrimaryFluid():getFluidTypeString()
                    local right = false
                    for _, f in ipairs(def.fluid) do if f == kind then right = true end end
                    if right and fluid:getAmount() >= def.liters - 1e-9 and (not def.hot or item.hot) then return {anchor, item}, {fluid = item} end
                end
            end
            return nil
        end
        return {anchor}
    end
    HandcraftLogic = {new = function(player)
        local logic = {player = player}
        function logic:setContainers(list) self.containers = list end
        function logic:setRecipe(recipe) self.recipe = recipe end
        function logic:isRecipeAvailableForCharacter() return not (T.player and T.player.unknownRecipes) end
        function logic:setRecipeFromContextClick(recipe, anchor) self.recipe, self.anchor = recipe, anchor end
        function logic:resolve() return resolve(self.recipe.def, self.containers, self.anchor) end
        function logic:canPerformCurrentRecipe() return self:resolve() ~= nil end
        function logic:getRecipeData()
            local inputs = self:resolve() or {}
            return {getAllInputItems = function() return listOf(inputs) end}
        end
        function logic:startCraftAction(action) ISTimedActionQueue.add(action) end
        return logic
    end}
    ISEntityUI = {HandcraftStart = function(player, logic)
        local def, inputs, extra = logic.recipe.def, logic:resolve()
        local anchor = logic.anchor
        local _, more = logic:resolve()
        local action = T.action(player, "ISHandcraftAction", function()
            -- What a craft does: uses up the inputs (the tool stays), takes the fluid, makes the outputs.
            if more and more.fluid then more.fluid.fluid.amount = more.fluid.fluid.amount - def.liters end
            local used = {}
            for _, item in ipairs(inputs) do
                if not (more and more.tool == item) and not (more and more.fluid == item) then used[#used + 1] = item end
            end
            for _, item in ipairs(used) do T.remove(item:getContainer(), item) end
            local made, count = nil, 1
            if def.tags then
                made = anchor.fullType and (G.leatherGarments[anchor.fullType] or anchor.tags.RIP_CLOTHING_LEATHER) and def.leather
                    or def.makes[1][1]
            else
                made, count = def.map[anchor:getFullType()], def.count or 1
            end
            for _ = 1, count do T.add(player.inventory, G.item(T, made)) end
            T.crafts = (T.crafts or 0) + 1
        end)
        function action:isValid()
            for _, item in ipairs(inputs) do if not item:getContainer() then return false end end
            return true
        end
        function action:setOnComplete() end
        return action
    end}
    ISInventoryPaneContextMenu = ISInventoryPaneContextMenu or {}
    ISInventoryPaneContextMenu.OnNewCraftComplete = function() end
end

return G
