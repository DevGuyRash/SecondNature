-- 0.31.0's station crafts and mining as plan entries, end to end: Smithing, Glassmaking and Mine deposits through the real
-- Controller, Recovery, Runner, Registry entries, CraftKit, Stations, Mining, Receipt, Saved and Roam over the contract doubles. The
-- ground and walks are tests/autopilot/roam_game.lua's; the recipes, the game's can-craft test and the craft action are tests/autopilot/craft_world.lua's,
-- with the station check the game makes (BaseCraftingLogic.hasRequiredWorkstation: the bench lists the recipe and the survivor stands
-- within 3 tiles; ISHandcraftAction:isValid: the station's using player is the survivor). The recipes are the installed ones (numbers
-- copied beside each from media/scripts/generated; tests/autopilot/stock_craft.lua reads the files). The pickaxe action is transcribed from
-- shared/TimedActions/ISPickAxeGroundCoverItem.lua, or with the game's media directory given (tests/autopilot/stock_stations_craft.lua) the
-- installed file runs. Every expectation is worked out by hand from those numbers, never read back from the code under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local G = loadTest and loadTest("autopilot/roam_game.lua") or assert(loadfile("tests/autopilot/roam_game.lua"))()
local CW = loadTest and loadTest("autopilot/craft_world.lua") or assert(loadfile("tests/autopilot/craft_world.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local CraftKit = require "SecondNature/Autopilot/CraftKit"
local Work = require "SecondNature/Core/Runtime/Work"
-- The game's frames: the search for loops is a job of the work service, which the game ticks once a frame, and a plan waits for it
-- (CraftKit.LOOKING). Frames pass before the plan is started or asks: the search ends in the first tick (the clock stands still here).
local function frames()
    CraftKit.loops()
    for _ = 1, 1000 do
        if not CraftKit.loopsPending() then return end
        Work.tick(10, 4)
    end
    error("the search for loops never ended")
end
do
    local choose, need = CraftKit.choose, CraftKit.need
    function CraftKit.choose(...) frames(); return choose(...) end
    function CraftKit.need(...) frames(); return need(...) end
end
local Stations = require "SecondNature/Autopilot/Stations"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Options.chainedTraining = function() return false end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local W = {}
G.install(T, W, SecondNatureStockMedia)
Options.roamDistance = function() return W.distance or 30 end
local fuelChoice = 1
-- The fuel allowance as Options.lua lists it: keep 5 (the default), 10, 20, or burn none.
local fuelKeeps = {5, 10, 20}
Options.fuelKeep = function() return fuelKeeps[fuelChoice] end
for _, id in ipairs({"Blacksmith", "Glassmaking", "Pottery", "Masonry", "MetalWelding"}) do
    Perks[id] = {id = id, name = id, getId = function() return id end, getName = function() return id end,
        getXpForLevel = function() return 100 end, getTotalXpForLevel = function(_, level) return level * 100 end}
end
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local files = {}
function getFileReader(name)
    if not files[name] then return nil end
    local lines = {}
    for line in files[name]:gmatch("[^\n]+") do lines[#lines + 1] = line end
    local at = 0
    return {readLine = function() at = at + 1; return lines[at] end, close = function() end}
end
function getFileWriter(name)
    files[name] = ""
    return {write = function(_, text) files[name] = files[name] .. text end, close = function() end}
end

-- The recipes ------------------------------------------------------------------------------------------------------------
local CHARCOAL, CHUNK, NAILS = "Base.Charcoal", "Base.IronChunk", "Base.Nails"
-- entities/blacksmith/craftRecipes: Forge_Nails, Tags = PrimitiveForge, time = 300, SkillRequired = Blacksmith:1, xpAward = Blacksmith:20,
-- item 2 tags[base:charcoal], item 1 [Base.IronChunk;...], hammer, tongs and heading tool kept; item 10 Base.Nails.
local forgeNails = {name = "Forge_Nails", time = 300, perks = {Blacksmith = 20}, levels = {Blacksmith = 1}, station = true,
    slots = {{types = {CHARCOAL}, count = 2, line = "item 2 tags[base:charcoal],"}, {types = {CHUNK}},
        {types = {"Base.SmithingHammer"}, keep = true}, {types = {"Base.Tongs"}, keep = true}, {types = {"Base.HeadingTool"}, keep = true}},
    outputs = {{type = NAILS, count = 10}}}
-- entities/blacksmith/craftRecipes/recipes_blacksmith_furnace_ii.txt: MeltGlass, Tags = Furnace, time = 20, no XP: an empty small crucible
-- (mode:destroy), tongs kept, 6 broken glass, a fire starter, 1 charcoal; item 1 Base.CeramicCrucibleWithGlass.
local meltGlass = {name = "MeltGlass", time = 20, perks = {}, station = true,
    slots = {{types = {"Base.CeramicCrucibleSmall"}, line = "item 1 [Base.CeramicCrucibleSmall] mode:destroy flags[ItemCount;IsEmpty],"},
        {types = {"Base.Tongs"}, keep = true}, {types = {"Base.BrokenGlass"}, count = 6},
        {types = {"Base.Lighter"}, partial = {["Base.Lighter"] = true}, line = "item 1 tags[base:startfire],"},
        {types = {CHARCOAL}, line = "item 1 tags[base:charcoal],"}},
    outputs = {{type = "Base.CeramicCrucibleWithGlass"}}}
-- recipes/recipes_glassmaking.txt: MakeGlassPanel, AnySurfaceCraft, time = 120, NeedToBeLearn = true, xpAward = Glassmaking:25, the sheet
-- mold kept, item 1 [Base.CeramicCrucibleWithGlass] (a drainable of 4 uses, UseDelta = 0.25, ReplaceOnDeplete = CeramicCrucibleSmall).
local glassPanel = {name = "MakeGlassPanel", time = 120, perks = {Glassmaking = 25}, surface = true, learned = false,
    slots = {{types = {"Base.ClaySheetMold"}, keep = true}, {types = {"Base.CeramicCrucibleWithGlass"}, uses = true}},
    outputs = {{type = "Base.GlassPanel"}}}
local itemScripts = {}
itemScripts["Base.CeramicCrucibleWithGlass"] = {replaceOnDeplete = "CeramicCrucibleSmall", useDelta = 0.25}

local world
local function install(defs)
    world = CW.install(T, defs, itemScripts)
    world.known = {MakeGlassPanel = true}
    world.surface = {}
    world.inReach = function(object)
        local p = T.player
        return math.sqrt((object.square.x + 0.5 - p:getX()) ^ 2 + (object.square.y + 0.5 - p:getY()) ^ 2) < 3
    end
    CraftKit.reset()
end

-- A station: an object on a square whose entity has a CraftBench listing these recipes.
ComponentType = {CraftBench = "CraftBench"}
local function station(x, y, title, names)
    local square = W.square(x, y, 0)
    function square:DistToProper(p) return math.sqrt((self.x + 0.5 - p:getX()) ^ 2 + (self.y + 0.5 - p:getY()) ^ 2) end
    local recipes, makes = {}, {}
    for _, name in ipairs(names) do recipes[#recipes + 1] = world.objects[name]; makes[name] = true end
    local bench = {makes = makes, getRecipes = function() return G.list(recipes) end}
    local object = {square = square, title = title}
    function object:getComponent(kind) if kind == ComponentType.CraftBench then return bench end end
    function object:getUsingPlayer() return self.user end
    function object:setUsingPlayer(p) self.user = p; self.sets = (self.sets or 0) + 1 end
    function object:isUsingPlayer(p) return p ~= nil and self.user == p end
    function object:getEntityDisplayName() return self.title end
    function object:getSquare() return self.square end
    square.objects[#square.objects + 1] = object
    return object
end

-- The world ----------------------------------------------------------------------------------------------------------------
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p, ms)
    T.now = T.now + (ms or 1000)
    if W.present then Presence.touch(p, T.now) end
    C.update(p)
end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    if a.complete then a:complete() end
    a:perform()
end

-- A survivor standing at (100, 100), the roaming origin, with these levels.
local function survivor(levels)
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.levels, p.xpOf = levels or {}, {}
    p.square = W.square(100, 100, 0)
    function p:getPerkLevel(which) return which and self.levels[which.id or which.name] or 0 end
    function p:getXp() return {getXP = function(_, which) return which and p.xpOf[which.id or which.name] or p.xp end, getMultiplier = function() return 0.25 end} end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getCurrentSquare() return self:getSquare() end
    function p:isTimedActionInstant() return false end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    function p:getMaxWeight() return 50 end
    function p:getInventoryWeight() return 0 end
    function p:hasFullInventory() return false end
    for _, name in ipairs({"SetVariable", "faceThisObject", "setMetabolicTarget", "playSound"}) do p[name] = function() end end
    function p:shouldBeTurning() return false end
    return p
end
local function add(container, fullType, n, props)
    local list = {}
    for index = 1, n or 1 do list[index] = T.add(container, CW.item(T, fullType, props and {favorite = props.favorite, uses = props.uses})) end
    return list
end
local function count(container, fullType)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == fullType then n = n + 1 end end
    return n
end
local function start(p, spec)
    frames()
    local ok, why = C.start(p, "plan", false, spec)
    assert(ok, why)
end
local function until_(p, done, limit)
    for _ = 1, limit or 400 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        if done() then return true end
    end
    return false
end
-- Runs the plan until done holds, looked at before the head action runs.
local function before(p, done, limit)
    for _ = 1, limit or 400 do
        step(p)
        if done() then return true end
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    return false
end
local function stopAll(p)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400)
end
local function reason(p)
    local plan = C.status(p).plan
    return tostring(C.status(p).message) .. " | " .. tostring(plan and plan.entries[1].status) .. " " .. tostring(plan and plan.entries[1].reason)
end
local function reset()
    files = {}
    IdleTraining.reload()
    fuelChoice = 1
    W.distance, W.present, W.unreachable = nil, nil, nil
    W.squares, W.walked, G.loaded = {}, 0, 48
    require("SecondNature/Autopilot/Roam").forget("stations")
    require("SecondNature/Autopilot/Roam").forget("deposits")
end
local function distance(p, object) return math.sqrt((object.square.x + 0.5 - p:getX()) ^ 2 + (object.square.y + 0.5 - p:getY()) ^ 2) end
local function context(p, level) return {player = p, level = level, cache = {}, plan = {made = {}}, state = {loans = {}}} end

-- Smithing at a forge ------------------------------------------------------------------------------------------------------

local function smith()
    local p = survivor({Blacksmith = 1})
    world.known.Forge_Nails = true
    for _, kind in ipairs({"Base.SmithingHammer", "Base.Tongs", "Base.HeadingTool"}) do add(p.inventory, kind) end
    return p
end

test("Smithing walks to the forge inside the circle, holds it for the craft, burns charcoal only beyond the last five, and gives the forge back", function()
    reset()
    install({forgeNails})
    local forge = station(108, 100, "Primitive Forge", {"Forge_Nails"})
    local p = smith()
    -- 9 charcoal and 8 chunks: 4 charcoal are spare (the last five stay), so two crafts of 2; 3 chunks are spare, so charcoal ends it.
    add(p.inventory, CHARCOAL, 9)
    add(p.inventory, CHUNK, 8)
    start(p, "smithing")
    local heldDuring = false
    assert(until_(p, function()
        if forge.user == p then heldDuring = true end
        return (world.made.Forge_Nails or 0) >= 2
    end, 300), "two nail crafts: " .. reason(p) .. " made " .. tostring(world.made.Forge_Nails))
    assert(W.walked >= 1 and distance(p, forge) < 3, "it walked to the forge, 8 tiles off: " .. distance(p, forge))
    assert(heldDuring, "the forge was held for the survivor while it crafted")
    until_(p, function() return false end, 60)
    stopAll(p)
    -- 20 XP a craft (xpAward = Blacksmith:20), 10 nails a craft; 2 charcoal a craft.
    assert(world.made.Forge_Nails == 2, "only two: the charcoal allowance ends it, made " .. world.made.Forge_Nails)
    assert(p.xpOf.Blacksmith == 40, "XP " .. tostring(p.xpOf.Blacksmith))
    assert(count(p.inventory, CHARCOAL) == 5 and count(p.inventory, CHUNK) == 6 and count(p.inventory, NAILS) == 20,
        "charcoal " .. count(p.inventory, CHARCOAL) .. " chunks " .. count(p.inventory, CHUNK) .. " nails " .. count(p.inventory, NAILS))
    assert(forge.user == nil and not Stations.holding(p), "the forge is given back")
end)

-- #264 / the user's sustained freeze: nothing heavy may rerun every tick while a plan waits with nothing to craft.
test("a Smithing plan with nothing to craft reads the recipes and searches the loops once, and scans the circle only on its own clock", function()
    reset()
    install({forgeNails})
    station(104, 100, "Primitive Forge", {"Forge_Nails"})
    local p = smith()
    local Recipes = require "SecondNature/Core/Items/Recipes"
    local Roam = require "SecondNature/Autopilot/Roam"
    local counts = {read = 0, cycles = 0, squares = 0, choose = 0}
    local read, cycles, squares, choose = Recipes.read, CraftKit.cycles, Roam.squares, CraftKit.pick
    Recipes.read = function(...) counts.read = counts.read + 1; return read(...) end
    CraftKit.cycles = function(...) counts.cycles = counts.cycles + 1; return cycles(...) end
    Roam.squares = function(...) counts.squares = counts.squares + 1; return squares(...) end
    CraftKit.pick = function(...) counts.choose = counts.choose + 1; return choose(...) end
    local Chores = require "SecondNature/Autopilot/Chores"
    local carried = Chores.carried
    Chores.carried = function(...) counts.carried = (counts.carried or 0) + 1; return carried(...) end
    CraftKit.reset()
    start(p, "smithing")
    local ticks = 160
    for _ = 1, ticks do
        T.now = T.now + 250
        C.update(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    Recipes.read, CraftKit.cycles, Roam.squares, CraftKit.pick = read, cycles, squares, choose
    Chores.carried = carried
    stopAll(p)
    local recipes = 1 -- the one recipe the world holds, read once per catalog
    assert(counts.read <= recipes * 2, "recipes read " .. counts.read .. " times in " .. ticks .. " ticks")
    assert(counts.cycles <= 1, "loop search run " .. counts.cycles .. " times")
    assert(counts.squares <= 40 / 5 + 2, "circle scanned " .. counts.squares .. " times in 40 s (once per 5 s look)")
    -- The survey of what is carried is the heavy part: done for a look, not for every tick the plan asks.
    assert(counts.carried <= 40 / 1.5 + 4, "the inventory was surveyed " .. counts.carried .. " times in " .. ticks .. " ticks")
    -- A standing answer lasts 1.5 s (six ticks): 160 ticks of 250 ms are 40 s, at most 27 looks.
    assert(counts.choose <= 40 / 1.5 + 2, "the candidates were weighed " .. counts.choose .. " times in " .. ticks .. " ticks")
end)

test("the fuel allowance: keeping ten leaves eleven charcoal nearly alone, and burning none makes no fuel craft and says why", function()
    reset()
    install({forgeNails})
    station(104, 100, "Primitive Forge", {"Forge_Nails"})
    local p = smith()
    add(p.inventory, CHARCOAL, 11)
    add(p.inventory, CHUNK, 8)
    -- Keep 10 of 11: one spare, and a craft burns two.
    fuelChoice = 2
    local setup, why = CraftKit.choose(context(p, 1), "Blacksmith")
    assert(setup == nil and why:find("last five", 1, true), tostring(why))
    fuelChoice = 3
    CraftKit.forgetChoice()
    setup = CraftKit.choose(context(p, 1), "Blacksmith")
    assert(setup == nil, "keep 20 of 11: nothing")
    fuelChoice = 4
    CraftKit.forgetChoice()
    setup, why = CraftKit.choose(context(p, 1), "Blacksmith")
    assert(setup == nil and why:find("fuel allowance", 1, true), tostring(why))
    fuelChoice = 1
    CraftKit.forgetChoice()
    setup = CraftKit.choose(context(p, 1), "Blacksmith")
    assert(setup and setup.walk and setup.label:find("Primitive Forge", 1, true), "the last five kept, 6 spare: walk to the forge")
end)

test("no forge in the circle: Smithing cannot start and says so; a forge beyond the wander distance does not count, nor one another player holds", function()
    reset()
    install({forgeNails})
    W.distance = 10
    local far = station(115, 100, "Primitive Forge", {"Forge_Nails"})
    local p = smith()
    add(p.inventory, CHARCOAL, 9)
    add(p.inventory, CHUNK, 8)
    local entry = require("SecondNature/Autopilot/Registry").get("smithing")
    local ok, why = entry.admit(p)
    assert(ok == false and why:find("none within 10 tiles", 1, true), tostring(why))
    W.distance = 30
    require("SecondNature/Autopilot/Roam").forget("stations")
    T.now = T.now + 6000
    assert(entry.admit(p) == true, "15 tiles is inside 30 (asked again after the five seconds an answer stands)")
    local other = {}
    far.user = other
    local setup = CraftKit.choose(context(p, 1), "Blacksmith")
    assert(setup == nil and far.user == other, "another player's forge is left alone")
end)

test("a stop on the way to the forge or in the middle of the craft loses nothing and gives the forge back", function()
    reset()
    install({forgeNails})
    local forge = station(108, 100, "Primitive Forge", {"Forge_Nails"})
    local p = smith()
    add(p.inventory, CHARCOAL, 9)
    add(p.inventory, CHUNK, 8)
    start(p, "smithing")
    assert(before(p, function() local a = head(p); return a and a.Type == "ISWalkToTimedAction" end, 60), "a walk: " .. reason(p))
    stopAll(p)
    assert(count(p.inventory, CHARCOAL) == 9 and count(p.inventory, CHUNK) == 8 and forge.user == nil, "stopped on the way")
    start(p, "smithing")
    assert(before(p, function() local a = head(p); return a and a.Type == "ISHandcraftAction" end, 120), "a craft: " .. reason(p))
    assert(forge.user == p, "held for the craft")
    stopAll(p)
    assert(count(p.inventory, CHARCOAL) == 9 and count(p.inventory, CHUNK) == 8 and count(p.inventory, NAILS) == 0, "stopped mid-craft: nothing used")
    assert(forge.user == nil and not Stations.holding(p), "the forge is given back")
end)

-- Glassmaking: the melt, attended, and the panes ---------------------------------------------------------------------------

local function glazier()
    local p = survivor({Glassmaking = 0})
    add(p.inventory, "Base.Tongs")
    add(p.inventory, "Base.ClaySheetMold")
    add(p.inventory, "Base.Lighter", 1, {uses = 10})
    add(p.inventory, "Base.CeramicCrucibleSmall")
    add(p.inventory, "Base.BrokenGlass", 12)
    add(p.inventory, CHARCOAL, 7)
    return p
end

test("Glassmaking at the controls: glass is melted at the furnace into the crucible, four panes are poured from it, and the crucible comes back empty", function()
    reset()
    install({meltGlass, glassPanel})
    local furnace = station(106, 100, "Primitive Furnace", {"MeltGlass"})
    -- The only table is beside the origin, at (100, 101): the panes are poured there, so after the melt the survivor walks back to it.
    local tableSquare = W.square(100, 101, 0)
    world.surface = {getSquare = function() return tableSquare end}
    world.surfaceNear = function(who) return math.abs(who:getX() - 100.5) <= 2.5 and math.abs(who:getY() - 101.5) <= 2.5 end
    local p = glazier()
    W.present = true
    Presence.touch(p, T.now)
    start(p, "glassmaking")
    local atFurnace = false
    assert(until_(p, function()
        if distance(p, furnace) < 3 then atFurnace = true end
        return (world.made.MakeGlassPanel or 0) >= 4
    end, 300), "four panes: " .. reason(p) .. " melts " .. tostring(world.made.MeltGlass))
    assert(atFurnace and world.surfaceNear(p), "melted at the furnace, poured back at the table")
    world.surfaceNear = nil
    -- The crucible holds 4 uses (UseDelta = 0.25): one melt, four panes at 25 XP each.
    assert(world.made.MeltGlass == 1, "one melt for four panes: " .. tostring(world.made.MeltGlass))
    assert(p.xpOf.Glassmaking == 100, "XP " .. tostring(p.xpOf.Glassmaking))
    -- A second melt needs 6 broken glass beyond the last five: 12 - 6 = 6 are left, only 1 spare. The crucible is back, empty.
    until_(p, function() return false end, 40)
    stopAll(p)
    assert(world.made.MeltGlass == 1 and count(p.inventory, "Base.CeramicCrucibleSmall") == 1 and count(p.inventory, "Base.GlassPanel") == 4,
        "melts " .. tostring(world.made.MeltGlass) .. " crucibles " .. count(p.inventory, "Base.CeramicCrucibleSmall"))
    -- 1 charcoal burnt of 7 (the last five stay); 6 broken glass melted.
    assert(count(p.inventory, CHARCOAL) == 6 and count(p.inventory, "Base.BrokenGlass") == 6, "charcoal " .. count(p.inventory, CHARCOAL))
    assert(furnace.user == nil, "the furnace is given back")
end)

test("away from the controls the melt waits (it lights a fire) and says why, while a crucible already full is poured", function()
    reset()
    install({meltGlass, glassPanel})
    station(106, 100, "Primitive Furnace", {"MeltGlass"})
    local p = glazier()
    local ctx = context(p, 0)
    local setup, why = CraftKit.choose(ctx, "Glassmaking")
    -- Nothing to fetch either: the crucible it lacks is made by the melt, which waits for the player, and that is the reason shown.
    assert(CraftKit.need(ctx, "Glassmaking") == nil, "no fetch for a charge the melt makes")
    assert(setup == nil and why:find("at the controls", 1, true), "away: " .. tostring(why))
    add(p.inventory, "Base.CeramicCrucibleWithGlass", 1, {uses = 4})
    CraftKit.forgetChoice()
    setup = CraftKit.choose(context(p, 0), "Glassmaking")
    assert(setup and setup.rec.name == "MakeGlassPanel", "a full crucible is poured unattended")
end)

-- Mining ---------------------------------------------------------------------------------------------------------------------

ItemTag = ItemTag or {}
for _, name in ipairs({"PICK_AXE", "STONE_MAUL", "SLEDGEHAMMER", "CLUB_HAMMER", "HAMMER", "REMOVE_STUMP"}) do ItemTag[name] = ItemTag[name] or ("tag:" .. name) end
local function tool(container, full, tags, props)
    local item = CW.item(T, full, props)
    item.tags = {}
    for _, name in ipairs(tags) do item.tags[ItemTag[name]] = true end
    function item:hasTag(tag) return self.tags[tag] == true end
    function item:isBroken() return false end
    function item:isTwoHandWeapon() return self.twoHanded == true end
    function item:getSwingSound() return "swing" end
    function item:getDoorHitSound() return "hit" end
    function item:damageCheck() end
    return T.add(container, item)
end
-- A deposit the game would offer to mine: square:getOre() is the object, its CustomName says which.
local function deposit(x, y, name)
    local square = W.square(x, y, 0)
    local object = {square = square, name = name}
    function object:getProperty(key) if key == "CustomName" then return self.name end end
    function object:getSquare() return self.square end
    function object:getObjectIndex()
        for index, other in ipairs(self.square.objects) do if other == self then return index - 1 end end
        return -1
    end
    function object:isStump() return false end
    function object:getSprite() return nil end
    square.objects[#square.objects + 1] = object
    function square:getOre()
        for _, other in ipairs(self.objects) do if other.getProperty and other:getProperty("CustomName") then return other end end
    end
    function square:SpawnWorldInventoryItem(full) return G.lay(W, G.item(T, full, {}), self) end
    return object
end
ISInventoryPaneContextMenu = ISInventoryPaneContextMenu or {}
ISInventoryPaneContextMenu.transferIfNeeded = function(p, item)
    if item.container ~= p.inventory then
        ISTimedActionQueue.add(T.action(p, "ISInventoryTransferAction", function() T.remove(item.container, item); T.add(p.inventory, item) end))
    end
end
ISEquipWeaponAction = {new = function(_, p, item, _, primary, two)
    return T.action(p, "ISEquipWeaponAction", function()
        if primary then
            p.primary = item
            if two then p.secondary = item elseif p.secondary == item then p.secondary = nil end
        else
            p.secondary = item
        end
        item.held = true
    end)
end}
ISUnequipAction = {new = function(_, p, item)
    return T.action(p, "ISUnequipAction", function()
        if p.primary == item then p.primary = nil end
        if p.secondary == item then p.secondary = nil end
        item.held = false
    end)
end}
Metabolics = Metabolics or {}
Metabolics.HeavyWork = Metabolics.HeavyWork or 5
Perks.Strength = Perks.Strength or {id = "Strength", name = "Strength"}
if SecondNatureStockMedia then
    local file = assert(io.open(SecondNatureStockMedia .. "/lua/shared/TimedActions/ISPickAxeGroundCoverItem.lua", "rb"))
    local text = file:read("*a")
    file:close()
    assert(loadstring(text, "@ISPickAxeGroundCoverItem.lua"))()
    W.rules = "installed"
else
    -- shared/TimedActions/ISPickAxeGroundCoverItem.lua, transcribed: valid with a mining tool in the primary hand within 1.6 tiles; on
    -- completion iron or copper ore pays 5 Masonry XP, 10 for a medium deposit and 15 for a large one (one, two or three pieces of ore
    -- left on its square), flint and limestone 5 and 5 more for each of 1 to 4 extra pieces; the deposit is removed.
    ISPickAxeGroundCoverItem = ISBaseTimedAction:derive("ISPickAxeGroundCoverItem")
    function ISPickAxeGroundCoverItem:new(character, item)
        local o = ISBaseTimedAction.new(self, character)
        o.item, o.objectType = item, item:getProperty("CustomName")
        return o
    end
    function ISPickAxeGroundCoverItem:isValid()
        local held = self.character:getPrimaryHandItem()
        if not held or not (held:hasTag(ItemTag.PICK_AXE) or held:hasTag(ItemTag.SLEDGEHAMMER) or held:hasTag(ItemTag.CLUB_HAMMER) or held:hasTag(ItemTag.STONE_MAUL)) then return false end
        local dx = math.abs(self.item:getSquare():getX() + 0.5 - self.character:getX())
        local dy = math.abs(self.item:getSquare():getY() + 0.5 - self.character:getY())
        return self.item:getObjectIndex() ~= -1 and dx <= 1.6 and dy <= 1.6
    end
    function ISPickAxeGroundCoverItem:complete()
        local square, kind = self.item:getSquare(), self.objectType
        if kind:find("ironOre", 1, true) or kind:find("copperOre", 1, true) then
            local ore = kind:find("ironOre", 1, true) and "Base.IronOre" or "Base.CopperOre"
            if kind:find("Medium", 1, true) then
                square:SpawnWorldInventoryItem(ore)
                addXp(self.character, Perks.Masonry, 5)
            elseif kind:find("Large", 1, true) then
                square:SpawnWorldInventoryItem(ore)
                square:SpawnWorldInventoryItem(ore)
                addXp(self.character, Perks.Masonry, 10)
            end
            square:SpawnWorldInventoryItem(ore)
        end
        square:transmitRemoveItemFromSquare(self.item)
        addXp(self.character, Perks.Masonry, 5)
        return true
    end
    W.rules = "transcribed"
end

test("Mine deposits at the controls: the nearest deposit in the circle is mined with the pickaxe from the bag, its ore stays there, and the knife goes back in the hand", function()
    reset()
    install({})
    W.distance = 20
    local near = deposit(104, 100, "ironOreMedium")
    local far = deposit(130, 100, "ironOreLarge")
    local p = survivor({})
    function p:isBuildCheat() return false end
    function p:isSecondaryHandItem(item) return self.secondary == item end
    local pack = T.container(0, 0)
    local packItem = T.add(p.inventory, CW.item(T, "Base.Bag_Schoolbag"))
    packItem.kind, packItem.inventory = "InventoryContainer", pack
    function packItem:getInventory() return self.inventory end
    pack.containingItem, pack.root = packItem, p.inventory
    local pick = tool(pack, "Base.PickAxe", {"PICK_AXE"}, {})
    pick.twoHanded = true
    local knife = T.add(p.inventory, CW.item(T, "Base.HuntingKnife"))
    p.primary, knife.held = knife, true
    W.present = true
    Presence.touch(p, T.now)
    start(p, "mining")
    assert(until_(p, function() return near:getObjectIndex() == -1 end, 200), "the near deposit was mined: " .. reason(p))
    -- A medium iron deposit: 5 + 5 Masonry XP, two pieces of ore left on its square.
    assert(p.xpOf.Masonry == 10, "XP " .. tostring(p.xpOf.Masonry))
    local ore = 0
    for _, w in ipairs(W.square(104, 100, 0).worldObjects) do if w.item.fullType == "Base.IronOre" then ore = ore + 1 end end
    assert(ore == 2, "ore on the square: " .. ore)
    assert(until_(p, function() return not C.status(p).plan end, 200), "it ends: nothing else inside 20 tiles: " .. reason(p))
    until_(p, function() return not Receipt.owed(p) end, 100)
    assert(far:getObjectIndex() ~= -1, "the deposit 30 tiles off is left")
    assert(p.primary == knife and p.secondary == nil, "the knife is back in the hand: " .. tostring(p.primary and p.primary.fullType))
end)

test("away from the controls nothing is mined, and the row says why; a favourite pickaxe is never used", function()
    reset()
    install({})
    deposit(104, 100, "FlintBoulder")
    local p = survivor({})
    tool(p.inventory, "Base.PickAxe", {"PICK_AXE"}, {favorite = true})
    local entry = require("SecondNature/Autopilot/Registry").get("mining")
    local ok, why = entry.admit(p, true)
    assert(ok == false and why:find("at the controls", 1, true), tostring(why))
    Presence.touch(p, T.now)
    ok, why = entry.admit(p, true)
    assert(ok == false and why:find("favourites", 1, true), "a favourite pickaxe: " .. tostring(why))
    tool(p.inventory, "Base.Sledgehammer", {"SLEDGEHAMMER"}, {})
    ok = entry.admit(p, true)
    assert(ok == true, "a sledgehammer that is not a favourite will do")
end)

-- The review round's cases --------------------------------------------------------------------------------------------------

-- entities/blacksmith/craftRecipes/recipes_blacksmith_furnaces_i.txt: ExtractIronFromSmallerItems, Tags = PrimitiveFurnace, no XP: a ceramic
-- crucible kept (IsEmpty), tongs kept, item 1 tags[base:charcoal], item 10 [...Base.Nails...] mode:destroy; item 1 Base.IronChunk.
local extractIron = {name = "ExtractIronFromSmallerItems", time = 200, perks = {}, station = true,
    slots = {{types = {"Base.CeramicCrucible"}, keep = true}, {types = {"Base.Tongs"}, keep = true},
        {types = {CHARCOAL}, line = "item 1 tags[base:charcoal],"}, {types = {NAILS}, count = 10, line = "item 10 [Base.Nails] mode:destroy flags[ItemCount],"}},
    outputs = {{type = CHUNK}}}
-- recipes_blacksmith_furnace_ii.txt: MeltSand, Tags = Furnace: an empty small crucible, tongs kept, item 1 [Base.Sandbag] (a drainable of 4
-- uses, UseDelta = 0.25), a fire starter, item 2 tags[base:charcoal]; item 1 Base.CeramicCrucibleWithGlass.
local meltSand = {name = "MeltSand", time = 20, perks = {}, station = true,
    slots = {{types = {"Base.CeramicCrucibleSmall"}, line = "item 1 [Base.CeramicCrucibleSmall] mode:destroy flags[ItemCount;IsEmpty],"},
        {types = {"Base.Tongs"}, keep = true}, {types = {"Base.Sandbag"}, uses = true},
        {types = {"Base.Lighter"}, partial = {["Base.Lighter"] = true}, line = "item 1 tags[base:startfire],"},
        {types = {CHARCOAL}, count = 2, line = "item 2 tags[base:charcoal],"}},
    outputs = {{type = "Base.CeramicCrucibleWithGlass"}}}
itemScripts["Base.Sandbag"] = {replaceOnDeplete = "EmptySandbag", useDelta = 0.25}

local function nailer(charcoal)
    local p = smith()
    add(p.inventory, "Base.CeramicCrucible")
    add(p.inventory, NAILS, 15)
    add(p.inventory, CHARCOAL, charcoal)
    return p
end

test("a loop cycle begins only when the spare fuel covers the whole of it: with the last five kept, 6 charcoal leave the nails alone", function()
    reset()
    install({forgeNails, extractIron})
    station(102, 100, "Primitive Forge", {"Forge_Nails"})
    station(100, 102, "Primitive Furnace", {"ExtractIronFromSmallerItems"})
    -- The nails loop burns 2 at the forge and 1 at the furnace: 3 a cycle, and 6 charcoal leave 1 beyond the last five.
    local p = nailer(6)
    start(p, "smithing")
    until_(p, function() return false end, 80)
    stopAll(p)
    assert((world.crafts or 0) == 0 and count(p.inventory, NAILS) == 15 and count(p.inventory, CHARCOAL) == 6,
        "nothing begun: crafts " .. tostring(world.crafts) .. " nails " .. count(p.inventory, NAILS))
end)

test("a loop does not walk to a station without one craft's inputs: 9 nails are not the 10 the furnace takes", function()
    reset()
    install({forgeNails, extractIron})
    -- Both stations are 6 or more tiles away: a walk would be needed.
    station(108, 100, "Primitive Forge", {"Forge_Nails"})
    station(106, 102, "Primitive Furnace", {"ExtractIronFromSmallerItems"})
    local p = smith()
    add(p.inventory, "Base.CeramicCrucible")
    add(p.inventory, NAILS, 9)
    add(p.inventory, CHARCOAL, 12)
    start(p, "smithing")
    until_(p, function() return false end, 60)
    stopAll(p)
    assert(W.walked == 0 and (world.crafts or 0) == 0, "no walk for nothing: walked " .. W.walked .. " crafts " .. tostring(world.crafts))
end)

test("a loop under way stops burning fuel when the allowance is set to burn none", function()
    reset()
    install({forgeNails, extractIron})
    station(102, 100, "Primitive Forge", {"Forge_Nails"})
    station(100, 102, "Primitive Furnace", {"ExtractIronFromSmallerItems"})
    -- 8 charcoal: 3 spare, one whole cycle. The first craft is the melt back of 10 nails (1 charcoal); then no more fuel is burnt.
    local p = nailer(8)
    start(p, "smithing")
    assert(until_(p, function() return (world.crafts or 0) >= 1 end, 120), "the loop began: " .. reason(p))
    fuelChoice = 4
    local after = count(p.inventory, CHARCOAL)
    until_(p, function() return false end, 80)
    stopAll(p)
    assert(world.crafts == 1 and count(p.inventory, CHARCOAL) == after, "no fuel after the switch: crafts " .. world.crafts .. " charcoal " .. count(p.inventory, CHARCOAL))
end)

test("the circle stays where the plan began: a furnace 16 tiles off is out of a 10-tile area even once the survivor stands at the forge 8 tiles out", function()
    reset()
    install({forgeNails, extractIron})
    W.distance = 10
    station(108, 100, "Primitive Forge", {"Forge_Nails"})
    local furnace = station(116, 100, "Primitive Furnace", {"ExtractIronFromSmallerItems"})
    -- 6 chunks (one spare) and 11 charcoal: one straight forge, after which 9 charcoal would cover a nails cycle (3) beyond the last five,
    -- if the furnace counted; at the forge it lies 8 tiles off, but 16 from where the plan began.
    local p = nailer(11)
    add(p.inventory, CHUNK, 6)
    start(p, "smithing")
    assert(until_(p, function() return (world.made.Forge_Nails or 0) >= 1 end, 200), "forged at the forge: " .. reason(p))
    until_(p, function() return false end, 80)
    stopAll(p)
    assert(not furnace.sets and not world.made.ExtractIronFromSmallerItems, "the furnace outside the area was never used")
end)

test("sand melts from full sandbags, the last five bags kept, and no melt is made where nothing could be poured", function()
    reset()
    install({meltSand, glassPanel})
    station(102, 100, "Simple Furnace", {"MeltSand"})
    local p = survivor({Glassmaking = 0})
    for _, kind in ipairs({"Base.Tongs", "Base.ClaySheetMold", "Base.CeramicCrucibleSmall"}) do add(p.inventory, kind) end
    add(p.inventory, "Base.Lighter", 1, {uses = 10})
    add(p.inventory, "Base.Sandbag", 6, {uses = 4})
    add(p.inventory, CHARCOAL, 7)
    Presence.touch(p, T.now)
    -- No table anywhere: nothing to pour on, so no melt.
    world.surfaceNear = function() return false end
    local setup = CraftKit.choose(context(p, 0), "Glassmaking")
    assert(setup == nil, "no melt without a table: " .. tostring(setup and setup.label))
    world.surfaceNear = nil
    CraftKit.forgetChoice()
    setup = CraftKit.choose(context(p, 0), "Glassmaking")
    assert(setup and setup.rec.name == "MeltSand", "6 full sandbags of 4 uses: one is spare")
end)

test("mining waits for the player: an AFK click during the walk stops the queued pickaxe action, and a favourite pickaxe in the hand is not used", function()
    reset()
    install({})
    local near = deposit(104, 100, "ironOreMedium")
    local p = survivor({})
    function p:isBuildCheat() return false end
    function p:isSecondaryHandItem(item) return self.secondary == item end
    local favourite = tool(p.inventory, "Base.PickAxe", {"PICK_AXE"}, {favorite = true})
    p.primary, favourite.held = favourite, true
    Presence.touch(p, T.now)
    local ok, why = require("SecondNature/Autopilot/Registry").get("mining").admit(p, true)
    assert(ok == false and why:find("favourites", 1, true), "the favourite in the hand is left alone: " .. tostring(why))
    tool(p.inventory, "Base.Sledgehammer", {"SLEDGEHAMMER"}, {})
    W.present = true
    Presence.touch(p, T.now)
    start(p, "mining")
    assert(before(p, function() local a = head(p); return a and a.Type == "ISPickAxeGroundCoverItem" end, 60), "the pickaxe action is up: " .. reason(p))
    W.present = false
    Presence.pin(p, true)
    local a = head(p)
    act(a)
    assert(near:getObjectIndex() ~= -1 and not p.xpOf.Masonry, "away: the deposit is left")
    stopAll(p)
end)

test("in the dark a craft the game would stop (no CanBeDoneInDark tag) is not begun, and the row says why", function()
    reset()
    install({forgeNails})
    station(104, 100, "Primitive Forge", {"Forge_Nails"})
    local p = smith()
    add(p.inventory, CHARCOAL, 9)
    add(p.inventory, CHUNK, 8)
    function p:tooDarkToRead() return true end
    local setup, why = CraftKit.choose(context(p, 1), "Blacksmith")
    assert(setup == nil and why:find("Too dark", 1, true), tostring(why))
end)

-- Loops with a lead-in, over the installed recipes (run with the game's media directory: tests/autopilot/stock_stations_craft.lua) ------------------------

if SecondNatureStockMedia then
    local stockDefs, stockItems = CW.scripts(SecondNatureStockMedia)
    local wanted = {Forge_Coins = true, Forge_Gold_Sheet = true, Forge_Silver_Sheet = true, Scrap_Gold_Jewellery = true,
        Scrap_Gold_Object = true, Forge_Cup = true}
    local function installStock()
        local defs = {}
        for _, def in ipairs(stockDefs) do if wanted[def.name] then defs[#defs + 1] = def end end
        assert(#defs == 6, "the six installed recipes")
        world = CW.install(T, defs, stockItems)
        world.known = {}
        world.surface = {}
        world.inReach = function(object)
            local p = T.player
            return math.sqrt((object.square.x + 0.5 - p:getX()) ^ 2 + (object.square.y + 0.5 - p:getY()) ^ 2) < 3
        end
        CraftKit.reset()
    end
    local GOLD = {scrap = "Base.GoldScrap", sheet = "Base.GoldSheet", coin = "Base.GoldCoin"}
    local function smithy()
        reset()
        installStock()
        station(104, 100, "Primitive Forge", {"Forge_Coins", "Forge_Gold_Sheet", "Forge_Silver_Sheet", "Forge_Cup"})
        local p = survivor({Blacksmith = 1})
        for _, kind in ipairs({"Base.SmithingHammer", "Base.Tongs"}) do add(p.inventory, kind) end
        return p
    end
    local COIN_LOOP = "Forge_Coins@Base.GoldCoin+Forge_Gold_Sheet"

    test("installed recipes, Smithing: 17 gold scrap are made into a sheet first, then the coin loop runs on the sheet and gives it back", function()
        local p = smithy()
        -- 8 charcoal (the last five stay): 3 spare, which cover the lead-in's 1; the 2 left cover one cycle's 2 (a coin forge and a sheet forge),
        -- and the 5 left after it are the last five, so nothing more burns.
        add(p.inventory, CHARCOAL, 8)
        add(p.inventory, GOLD.scrap, 17)
        start(p, "smithing")
        assert(until_(p, function() return (world.made.Forge_Gold_Sheet or 0) >= 2 end, 600), "lead-in, loop: " .. reason(p) .. " made " .. tostring(world.made.Forge_Gold_Sheet))
        until_(p, function() return false end, 80)
        stopAll(p)
        -- Forge_Gold_Sheet from 10 scrap (the lead-in: no XP), Forge_Coins (25 XP, ten coins from the sheet), Forge_Gold_Sheet from the ten coins.
        assert(world.made.Forge_Coins == 1 and world.made.Forge_Gold_Sheet == 2 and (world.crafts or 0) == 3, "crafts " .. tostring(world.crafts) .. " coins " .. tostring(world.made.Forge_Coins) .. " sheets " .. tostring(world.made.Forge_Gold_Sheet) .. " scrap " .. count(p.inventory, GOLD.scrap) .. " sheet " .. count(p.inventory, GOLD.sheet) .. " coin " .. count(p.inventory, GOLD.coin) .. " charcoal " .. count(p.inventory, CHARCOAL))
        assert(p.xpOf.Blacksmith == 25, "25 XP, one coin forge: " .. tostring(p.xpOf.Blacksmith))
        assert(count(p.inventory, GOLD.sheet) == 1 and count(p.inventory, GOLD.coin) == 0, "the metal came back as the sheet")
        assert(count(p.inventory, GOLD.scrap) == 7 and count(p.inventory, CHARCOAL) == 5, "scrap " .. count(p.inventory, GOLD.scrap) .. " charcoal " .. count(p.inventory, CHARCOAL))
        assert(CraftKit.blocked(p, COIN_LOOP) == nil, "the loop was not set aside: " .. tostring(CraftKit.blocked(p, COIN_LOOP)))
    end)

    local allowKeepsakes = false
    Options.craftKeepsakes = function() return allowKeepsakes end

    test("installed recipes, Smithing: jewellery to scrap to sheet, then the coin loop, with the last five rings kept", function()
        local p = smithy()
        add(p.inventory, "Base.Pliers")
        add(p.inventory, CHARCOAL, 8)
        add(p.inventory, "Base.BellyButton_RingGold", 15)
        -- Jewellery is a keepsake: by default no loop or lead-in uses it up.
        start(p, "smithing")
        until_(p, function() return false end, 120)
        stopAll(p)
        assert((world.crafts or 0) == 0 and count(p.inventory, "Base.BellyButton_RingGold") == 15, "rings left alone: " .. tostring(world.crafts))
        allowKeepsakes = true
        start(p, "smithing")
        assert(until_(p, function() return (world.made.Forge_Gold_Sheet or 0) >= 2 end, 900), "chain: " .. reason(p) .. " made " .. tostring(world.made.Scrap_Gold_Jewellery))
        until_(p, function() return false end, 80)
        stopAll(p)
        -- Ten rings scrapped (15 less the last five) make the ten scrap one sheet takes; then one coin cycle: 25 XP.
        assert(world.made.Scrap_Gold_Jewellery == 10 and world.made.Forge_Gold_Sheet == 2 and world.made.Forge_Coins == 1, "crafts " .. tostring(world.crafts))
        assert(count(p.inventory, "Base.BellyButton_RingGold") == 5 and count(p.inventory, GOLD.scrap) == 0, "five rings kept, no scrap left")
        assert(count(p.inventory, GOLD.sheet) == 1 and count(p.inventory, CHARCOAL) == 5 and p.xpOf.Blacksmith == 25)
        allowKeepsakes = false
    end)

    test("installed recipes, Smithing: a gold cup is a keepsake the loops leave alone, and spare tongs are never material", function()
        local p = smithy()
        p.levels.Blacksmith = 3 -- Forge_Cup: SkillRequired = Blacksmith:3, NeedToBeLearn = true (AutoLearnAll = Blacksmith:5)
        world.known.Forge_Cup = true
        add(p.inventory, "Base.GoldCup")
        add(p.inventory, "Base.Tongs")
        add(p.inventory, "Base.Saw")
        add(p.inventory, CHARCOAL, 12)
        start(p, "smithing")
        until_(p, function() return false end, 150)
        stopAll(p)
        assert((world.crafts or 0) == 0 and count(p.inventory, "Base.GoldCup") == 1 and count(p.inventory, "Base.Tongs") == 2 and count(p.inventory, CHARCOAL) == 12,
            "nothing made: " .. tostring(world.crafts))
        -- Allowed, the cup loop scraps the cup, forges the sheet, and forges the cup again: the cup comes back.
        allowKeepsakes = true
        local order = {}
        world.after = function(def) order[#order + 1] = def.name end
        start(p, "smithing")
        assert(until_(p, function() return (world.made.Forge_Cup or 0) >= 2 end, 900), "the cup loop: " .. reason(p))
        stopAll(p)
        allowKeepsakes = false
        assert(count(p.inventory, "Base.Tongs") == 2, "tongs kept")
        -- Two whole cycles of the cup loop (the cup scrapped, the sheet forged, the cup forged again): the coin loop, which could have minted
        -- from the sheet between the steps, never began.
        assert(world.made.Scrap_Gold_Object == 2 and world.made.Forge_Gold_Sheet == 2 and world.made.Forge_Cup == 2 and not world.made.Forge_Coins,
            "the cycles finished before anything else: " .. table.concat(order, ","))
        assert(count(p.inventory, "Base.GoldCup") == 1 and count(p.inventory, GOLD.scrap) == 0 and count(p.inventory, GOLD.sheet) == 0, "the cup is back")
    end)

    test("installed recipes, Smithing: a loop that begins from a sheet with scrap beside it uses the coins, not the scrap, and is not set aside", function()
        local p = smithy()
        add(p.inventory, GOLD.scrap, 17)
        add(p.inventory, GOLD.sheet)
        add(p.inventory, CHARCOAL, 9)
        start(p, "smithing")
        -- 9 charcoal: 4 spare, two cycles of 2. The sheet step must not eat the scrap lying beside the coins.
        assert(until_(p, function() return (world.made.Forge_Gold_Sheet or 0) >= 2 end, 600), "two cycles: " .. reason(p))
        until_(p, function() return false end, 80)
        stopAll(p)
        assert(world.made.Forge_Coins == 2 and world.made.Forge_Gold_Sheet == 2 and p.xpOf.Blacksmith == 50, "crafts " .. tostring(world.crafts) .. " XP " .. tostring(p.xpOf.Blacksmith))
        assert(count(p.inventory, GOLD.scrap) == 17 and count(p.inventory, GOLD.sheet) == 1 and count(p.inventory, GOLD.coin) == 0, "the scrap is untouched")
        assert(CraftKit.blocked(p, COIN_LOOP) == nil, "not set aside: " .. tostring(CraftKit.blocked(p, COIN_LOOP)))
    end)

    test("installed recipes, Smithing: protected scrap, a favourite or held piece, is never feedstock, and the last five stay", function()
        local p = smithy()
        add(p.inventory, CHARCOAL, 9)
        local scrap = add(p.inventory, GOLD.scrap, 15)
        for index = 1, 3 do scrap[index].favorite = true end
        for index = 4, 6 do scrap[index].held = true end
        start(p, "smithing")
        until_(p, function() return false end, 120)
        stopAll(p)
        assert((world.crafts or 0) == 0 and count(p.inventory, GOLD.scrap) == 15 and count(p.inventory, CHARCOAL) == 9, "nothing was made of protected scrap: " .. tostring(world.crafts))
        -- The same fifteen with nothing protected: ten go into the sheet, the last five stay.
        for _, item in ipairs(scrap) do item.favorite, item.held = nil, nil end
        start(p, "smithing")
        assert(until_(p, function() return (world.made.Forge_Gold_Sheet or 0) >= 1 end, 300), "unprotected scrap is feedstock: " .. reason(p))
        stopAll(p)
        assert(count(p.inventory, GOLD.scrap) == 5 and count(p.inventory, GOLD.sheet) >= 1, "ten used, five kept: " .. count(p.inventory, GOLD.scrap))
    end)
end

print("PASS " .. passes .. " station craft and mining cases (" .. tostring(W.rules) .. " pickaxe action)")
