-- What Tailoring, Mend, Rip, Open, Repack and Sterilise assume of the installed game, read from its own files and run on its own
-- actions. The recipes are the installed craftRecipe scripts, parsed here and compared with the numbers tests/autopilot/chores_game.lua
-- holds (which tests/autopilot/chores.lua runs end to end); ISRepairClothing.lua and ISRemovePatch.lua are loaded unchanged and run, over
-- clothing doubles that follow Clothing.addPatch and removePatch (their bytecode), on the batches the mod itself queues.
-- Pass the game's media directory.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
local G = assert(loadfile("tests/autopilot/chores_game.lua"))()
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local function readFile(path)
    local file = assert(io.open(path, "rb"), path)
    local text = file:read("*a")
    file:close()
    return text
end
local function lua(path) return readFile(media .. "/lua/" .. path) end

-- The installed recipe scripts ------------------------------------------------------------------------------------------------

local scripts = {}
for _, name in ipairs({"recipes", "recipes_packing", "recipes_ammunition", "recipes_medical"}) do
    scripts[#scripts + 1] = readFile(media .. "/scripts/generated/recipes/" .. name .. ".txt")
end

-- The text between a "{" at `from` and its closing "}".
local function braced(text, from)
    local open = text:find("{", from, true)
    local depth, at = 0, open
    repeat
        local c = text:sub(at, at)
        if c == "{" then depth = depth + 1 elseif c == "}" then depth = depth - 1 end
        at = at + 1
    until depth == 0
    return text:sub(open + 1, at - 2)
end

local function list(text)
    local out = {}
    for item in (text or ""):gmatch("[^;]+") do out[#out + 1] = item end
    return out
end

-- {inputs = {{count, types, counts, tags, flags, keep, fluid, litres}}, outputs = {{count, item, mapper}}, mappers = {name = {out = in}}, text}
local function recipe(name)
    for _, text in ipairs(scripts) do
        local s, e = text:find("craftRecipe " .. name .. "%s*\n")
        if s then
            local body = braced(text, e)
            local out = {inputs = {}, outputs = {}, mappers = {}, text = body}
            local inputs = braced(body, body:find("inputs", 1, true))
            for line in inputs:gmatch("[^\n]+") do
                local fluid, litres = line:match("%-fluid ([%d%.]+) %[(.-)%]")
                if line:find("-fluid", 1, true) then
                    out.fluid = {litres = tonumber(line:match("%-fluid ([%d%.]+)")), types = list(line:match("%-fluid [%d%.]+ %[(.-)%]"))}
                else
                    local count = line:match("item (%d+) ")
                    if count then
                        local row = {count = tonumber(count), types = {}, counts = {}, tags = list(line:match("tags%[(.-)%]")),
                            flags = list(line:match("flags%[(.-)%]")), keep = line:find("mode:keep", 1, true) ~= nil}
                        -- The first bracket that is not tags[ or flags[ or mappers[ is the item list.
                        local items = line:match("item %d+ %[(.-)%]")
                        for _, entry in ipairs(list(items)) do
                            local n, full = entry:match("^(%d+):(.+)$")
                            full = full or entry
                            row.types[#row.types + 1] = full
                            row.counts[full] = tonumber(n)
                        end
                        out.inputs[#out.inputs + 1] = row
                    end
                end
            end
            local outputs = braced(body, body:find("outputs", 1, true))
            for line in outputs:gmatch("[^\n]+") do
                local count, rest = line:match("item (%d+) ([^,]+)")
                if count then out.outputs[#out.outputs + 1] = {count = tonumber(count), item = rest:match("^Base%.[%w_]+$"), mapper = rest:match("^mapper:(%w+)$")} end
            end
            for mapper, rows in body:gmatch("itemMapper (%w+)%s*(%b{})") do
                local map = {}
                for to, from in rows:gmatch("([%w%._]+) = ([%w%._]+)") do map[to] = from end
                out.mappers[mapper] = map
            end
            return out
        end
    end
    error("no recipe " .. name)
end

local function has(listing, wanted)
    for _, item in ipairs(listing) do if item == wanted then return true end end
    return false
end
local function same(a, b)
    if #a ~= #b then return false end
    local seen = {}
    for _, item in ipairs(a) do seen[item] = true end
    for _, item in ipairs(b) do if not seen[item] then return false end end
    return true
end

-- A map out -> in as the script has it, turned round to in -> out as the chores use it.
local function reversed(map)
    local out = {}
    for to, from in pairs(map) do out[from] = to end
    return out
end
local function equalMaps(a, b)
    for key, value in pairs(a) do if b[key] ~= value then return false end end
    for key, value in pairs(b) do if a[key] ~= value then return false end end
    return true
end

test("the rip recipes take what the chores say, only what is not worn, and make what the doubles make", function()
    local plain = recipe("RipClothing")
    assert(same(plain.inputs[1].tags, {"base:ripclothingcotton"}) and has(plain.inputs[1].flags, "IsNotWorn"), "RipClothing takes cotton clothing that is not worn")
    assert(plain.outputs[1].item == "Base.RippedSheets" and plain.outputs[1].count == 1)
    local denim = recipe("RipDenimClothing")
    assert(same(denim.inputs[1].tags, {"base:scissors", "base:sharpknife"}) and denim.inputs[1].keep and has(denim.inputs[1].flags, "IsNotDull"),
        "a pair of scissors or a sharp knife is the tool: kept, and not dull")
    assert(same(denim.inputs[2].tags, {"base:ripclothingdenim", "base:ripclothingleather"}) and has(denim.inputs[2].flags, "IsNotWorn"))
    local map = denim.mappers.fabricType
    assert(map["Base.DenimStrips"] == nil and denim.text:find("default = Base.DenimStrips", 1, true), "denim strips unless the garment is on the leather list")
    for full in pairs(G.leatherGarments) do assert(map["Base.LeatherStrips"] and denim.text:find(full, 1, true), full .. " makes leather strips") end
    -- The doubles' view of both recipes.
    assert(same(G.recipes.RipClothing.tags, {"RIP_CLOTHING_COTTON"}) and same(G.recipes.RipDenimClothing.tags, {"RIP_CLOTHING_DENIM", "RIP_CLOTHING_LEATHER"}))
end)

test("the open recipes take the boxes and cartons the Open chore lists, and make the counts and types the doubles make", function()
    for _, name in ipairs({"OpenBoxOfBullets50", "OpenBoxOfBullets20", "OpenBoxOfShotgunShells", "OpenCarton12"}) do
        local script, mine = recipe(name), G.recipes[name]
        assert(same(script.inputs[1].types, mine.types), name .. " takes: " .. table.concat(script.inputs[1].types, ","))
        assert(script.outputs[1].count == mine.count, name .. " makes " .. script.outputs[1].count)
        if script.outputs[1].mapper then
            assert(equalMaps(reversed(script.mappers[script.outputs[1].mapper]), mine.map), name .. " maps the same types")
        else
            assert(script.outputs[1].item == mine.map[mine.types[1]], name .. " makes " .. tostring(script.outputs[1].item))
        end
    end
    -- The convention the Open chore uses to tell an ammo carton from a carton of nails: Carton to Box, and the box is an ammo box.
    local boxes = {}
    for _, name in ipairs({"OpenBoxOfBullets50", "OpenBoxOfBullets20", "OpenBoxOfShotgunShells"}) do
        for _, full in ipairs(recipe(name).inputs[1].types) do boxes[full] = true end
    end
    local carton = recipe("OpenCarton12")
    local ammo = 0
    for to, from in pairs(carton.mappers.boxType) do
        assert(from:gsub("Carton$", "Box") == to, "a carton's box is named by the same stem: " .. from)
        if boxes[to] then ammo = ammo + 1 end
    end
    assert(ammo == 9 and not boxes["Base.NailsBox"] and not boxes["Base.ScrewsBox"], "nine ammo cartons; nails and screws are not ammunition: " .. ammo)
end)

test("place_ammo_in_box takes 20, 25 or 50 rounds of one kind and makes one box of that kind", function()
    local script = recipe("place_ammo_in_box")
    local row = script.inputs[1]
    assert(row.count == 20, "the default is 20: " .. tostring(row.count))
    assert(same(row.types, G.recipes.place_ammo_in_box.types), "the same kinds of round")
    for full, need in pairs(G.recipes.place_ammo_in_box.need) do
        assert((row.counts[full] or row.count) == need, full .. " needs " .. (row.counts[full] or row.count) .. ", not " .. need)
    end
    assert(has(row.flags, "IsExclusive"), "its rounds are counted for this recipe alone")
    assert(script.outputs[1].count == 1 and equalMaps(reversed(script.mappers.ammoType), G.recipes.place_ammo_in_box.map))
end)

test("the disinfect recipes take a clean rag or bandage, 0.1 of a litre of alcohol or 0.5 of hot water, and make the sterile one", function()
    local rag = recipe("DisinfectRag")
    assert(same(rag.inputs[1].types, {"Base.RippedSheets", "Base.Bandage"}) and rag.fluid.litres == 0.1 and same(rag.fluid.types, {"RubbingAlcohol", "Vodka", "Whiskey"}))
    local boil = recipe("DisinfectBandage")
    assert(same(boil.inputs[1].types, {"Base.RippedSheets", "Base.Bandage"}) and boil.fluid.litres == 0.5 and same(boil.fluid.types, {"Water"}))
    assert(boil.text:find("OnTest = RecipeCodeOnTest.hotFluidContainer", 1, true), "the water must be hot")
    for _, script in ipairs({rag, boil}) do
        local map = reversed(script.mappers.ragType)
        assert(map["Base.RippedSheets"] == "Base.AlcoholRippedSheets" and map["Base.Bandage"] == "Base.AlcoholBandage")
    end
    assert(G.recipes.DisinfectRag.liters == 0.1 and G.recipes.DisinfectBandage.liters == 0.5)
end)

-- The installed actions, run on the mod's own batches --------------------------------------------------------------------------

local queued = {}
local world = {roll = 0}
ISTimedActionQueue = {add = function(action) queued[#queued + 1] = action end}
ISBaseTimedAction = {}
function ISBaseTimedAction:derive(name)
    local class = {Type = name}
    class.__index = class
    return setmetatable(class, {__index = self})
end
function ISBaseTimedAction.new(self, character) return setmetatable({character = character}, self) end
function ISBaseTimedAction:stop() end
function ISBaseTimedAction:perform() end
package.loaded["TimedActions/ISBaseTimedAction"] = true
ISGarmentUI = {setBodyPartActionForPlayer = function() end, setBodyPartForLastAction = function() end}
Perks = {Tailoring = "Tailoring"}
function getText(key) return key end
function isClient() return false end
function ZombRand() return world.roll end
function instanceof(item, kind) return item.kind == kind end
function syncItemFields() end
function sendRemoveItemFromContainer() end
function sendAddItemToContainer() end
function addXp(character, perk, amount) character.xp[perk] = (character.xp[perk] or 0) + amount end
local nextId = 0
local function container()
    local c = {items = {}}
    function c:getItems() return {size = function() return #c.items end, get = function(_, i) return c.items[i + 1] end} end
    function c:contains(item) for _, other in ipairs(c.items) do if other == item then return true end end return false end
    function c:containsID(id) for _, other in ipairs(c.items) do if other:getID() == id then return true end end return false end
    function c:Remove(item) for i, other in ipairs(c.items) do if other == item then table.remove(c.items, i); item.container = nil; return end end end
    function c:addItem(item) c.items[#c.items + 1] = item; item.container = c end
    function c:getOutermostContainer() return c end
    return c
end
local T = {item = function(kind, props)
    nextId = nextId + 1
    local item = props or {}
    item.kind, item.id, item.tags = kind, nextId, item.tags or {}
    function item:getID() return self.id end
    function item:getContainer() return self.container end
    function item:getFullType() return self.fullType or ("Base." .. self.kind) end
    function item:getType() return self:getFullType():match("%.(.+)$") end
    function item:getFabricType() return self.fabricType end
    function item:getDisplayName() return self.name or self.kind end
    function item:isFavorite() return false end
    function item:isEquipped() return false end
    function item:getAttachedSlot() return -1 end
    function item:isWorn() return self.worn or false end
    function item:hasTag(tag) return self.tags[tag] == true end
    function item:UseAndSync() self.uses = self.uses - 1; if self.uses <= 0 then self.container:Remove(self) end end
    function item:getCurrentUses() return self.uses end
    return item
end, add = function(c, item) c:addItem(item); return item end, remove = function(c, item) c:Remove(item) end}
ItemTag = {THREAD = "THREAD", SEWING_NEEDLE = "SEWING_NEEDLE"}
function instanceItem(fullType)
    local fabric
    for name, strip in pairs(G.strips) do if strip == fullType then fabric = name end end
    return T.item("InventoryItem", {fullType = fullType, fabricType = fabric})
end
local function character(level)
    local c = {inventory = container(), xp = {}, level = level or 0}
    function c:getInventory() return self.inventory end
    function c:getPerkLevel() return self.level end
    function c:isTimedActionInstant() return false end
    function c:isEquippedClothing() return false end
    function c:playSound() return 1 end
    function c:getEmitter() return {isPlaying = function() return false end} end
    function c:resetModel() end
    function c:getPlayerNum() return 0 end
    return c
end
assert(loadfile(media .. "/lua/shared/TimedActions/ISRepairClothing.lua"))()
assert(loadfile(media .. "/lua/shared/TimedActions/ISRemovePatch.lua"))()

local function strip(ch, fullType, fabric)
    return T.add(ch.inventory, T.item("InventoryItem", {fullType = fullType, fabricType = fabric}))
end
local function sewing(ch, uses)
    local needle = T.add(ch.inventory, T.item("InventoryItem", {fullType = "Base.Needle", tags = {SEWING_NEEDLE = true}}))
    local thread = T.add(ch.inventory, T.item("InventoryItem", {fullType = "Base.Thread", tags = {THREAD = true}, uses = uses}))
    return needle, thread
end

test("the installed actions take 150 - 6 x level and pay and return what the doubles say", function()
    local text = lua("shared/TimedActions/ISRepairClothing.lua") .. lua("shared/TimedActions/ISRemovePatch.lua")
    assert(text:find("150 - (self.character:getPerkLevel(Perks.Tailoring) * 6)", 1, true), "both actions last 150 - 6 x level")
    assert(lua("shared/TimedActions/ISRemovePatch.lua"):find("baseChance = baseChance + (character:getPerkLevel(Perks.Tailoring) * 5)", 1, true))
    for _, level in ipairs({0, 4, 10}) do
        local ch = character(level)
        local shirt = G.clothing(T, {})
        local needle, thread = sewing(ch, 5)
        local fabric = strip(ch, "Base.RippedSheets", "Cotton")
        local part = BloodBodyPartType.FromIndex(0)
        local repair = ISRepairClothing:new(ch, shirt, part, fabric, thread, needle)
        assert(repair.maxTime == G.duration(level), "a patch takes " .. repair.maxTime .. " at level " .. level)
        assert(ISRemovePatch.chanceToGetPatchBack(ch) == G.chanceBack(level), "the strip comes back " .. ISRemovePatch.chanceToGetPatchBack(ch) .. " percent of the time")
        assert(ISRemovePatch:new(ch, shirt, part, needle).maxTime == G.duration(level))
    end
end)

local function run()
    local count = 0
    for _, action in ipairs(queued) do
        assert(action:isValid(), "the installed action accepts its place in the batch: " .. action.Type)
        assert(action:complete() ~= false)
        count = count + 1
    end
    queued = {}
    return count
end

test("a patch costs a strip and a use of thread and pays 2; an unpick pays 2 and gives the strip back only when the roll says so", function()
    local ch = character(0)
    local shirt = T.add(ch.inventory, G.clothing(T, {covered = {0, 1}}))
    local needle, thread = sewing(ch, 5)
    local fabric = strip(ch, "Base.RippedSheets", "Cotton")
    local part = BloodBodyPartType.FromIndex(1)
    ISTimedActionQueue.add(ISRepairClothing:new(ch, shirt, part, fabric, thread, needle))
    run()
    assert(shirt:getPatchType(part) ~= nil and thread.uses == 4 and fabric.container == nil and ch.xp.Tailoring == G.patchXp, "patched: one strip, one use, 2 XP")
    -- Level 0: the strip comes back below a roll of 10.
    world.roll = 10
    ISTimedActionQueue.add(ISRemovePatch:new(ch, shirt, part, needle))
    run()
    assert(shirt:getPatchType(part) == nil and #ch.inventory.items == 3 and ch.xp.Tailoring == G.patchXp, "a roll of 10 at level 0: no strip, no XP, and the patch is gone")
    ISTimedActionQueue.add(ISRepairClothing:new(ch, shirt, part, strip(ch, "Base.RippedSheets", "Cotton"), thread, needle))
    run()
    world.roll = 9
    ISTimedActionQueue.add(ISRemovePatch:new(ch, shirt, part, needle))
    run()
    assert(ch.xp.Tailoring == 2 * G.patchXp + G.unpickXp, "a roll of 9: the strip is back and 2 more XP: " .. ch.xp.Tailoring)
    local back = 0
    for _, item in ipairs(ch.inventory.items) do if item:getFullType() == "Base.RippedSheets" then back = back + 1 end end
    assert(back == 1, "one strip came back")
    world.roll = 0
end)

test("the mod's own Tailoring batch, run on the installed actions, patches each free part and unpicks it again", function()
    local Tailoring = require "SecondNature/Autopilot/Tailoring"
    local ch = character(0)
    local shirt = T.add(ch.inventory, G.clothing(T, {covered = {0, 1, 2, 3}, name = "Shirt"}))
    sewing(ch, 10)
    for _ = 1, 9 do strip(ch, "Base.RippedSheets", "Cotton") end
    local ctx = {player = ch, level = 0, cache = {}}
    local setup = Tailoring.trainChoose(ctx)
    assert(setup and #setup.indexes == 4, "four parts, four spare strips (9 less the 5 kept)")
    local step = Tailoring.trainStep(ctx, setup)
    step.queue()
    assert(#queued == 8 and queued[1].Type == "ISRepairClothing" and queued[5].Type == "ISRemovePatch", "four stitches, then four unpicks")
    assert(run() == 8)
    assert(next == nil)
    local patchesLeft = 0
    for _ in pairs(shirt.patches) do patchesLeft = patchesLeft + 1 end
    assert(patchesLeft == 0, "every patch is unpicked")
    assert(ch.xp.Tailoring == 4 * G.patchXp + 4 * G.unpickXp, "2 XP a patch and 2 a strip back: " .. ch.xp.Tailoring)
    assert(step.units() == 4 and step.settled() == true, "the step sees four patches come and go")
end)

test("the mod's own Mend batch, run on the installed actions, patches the holes; from Tailoring 8 the garment's own fabric leaves no patch", function()
    local Tailoring = require "SecondNature/Autopilot/Tailoring"
    for _, level in ipairs({0, 8}) do
        local ch = character(level)
        local shirt = T.add(ch.inventory, G.clothing(T, {covered = {0, 1, 2}, holes = {0, 2}, name = "Shirt"}))
        sewing(ch, 4)
        for _ = 1, 7 do strip(ch, "Base.RippedSheets", "Cotton") end
        local ctx = {player = ch, level = level, cache = {}}
        local setup = Tailoring.mendChoose(ctx)
        assert(setup and #setup.indexes == 2, "two holes")
        local step = Tailoring.mendStep(ctx, setup)
        step.queue()
        assert(run() == 2)
        local holesLeft, patches = 0, 0
        for _ in pairs(shirt.holes) do holesLeft = holesLeft + 1 end
        for _ in pairs(shirt.patches) do patches = patches + 1 end
        assert(holesLeft == 0, "no hole is left")
        assert(patches == (level == 8 and 0 or 2), "at level " .. level .. " the patches left: " .. patches)
        assert(ch.xp.Tailoring == 2 * G.patchXp and step.units() == 2, "2 XP a hole, and two strips used up, mended for good or not: " .. ch.xp.Tailoring)
    end
end)

print("PASS " .. passes .. " stock chore cases")
