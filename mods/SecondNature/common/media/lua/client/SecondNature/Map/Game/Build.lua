-- The index of the world, built from what the game knows (items, recipes, vehicle models, definitions, buildings,
-- basements, loot tables, regions, roads), one partition at a time in steps, and kept honest against the options and the
-- mods in force (the fingerprints). A part of the game adapter (Map/Game.lua): `install(Game)` puts its functions on it.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Tables = require "SecondNature/Core/Lang/Tables"
local Num = require "SecondNature/Core/Lang/Num"
local Items = require "SecondNature/Map/Items"
local Recipes = require "SecondNature/Map/Recipes"
local Models = require "SecondNature/Map/Models"
local Defs = require "SecondNature/Map/Defs"
local Loot = require "SecondNature/Map/Loot"
local World = require "SecondNature/Map/World"
local Roads = require "SecondNature/Map/Roads"
local Index = require "SecondNature/Map/Index"
local Memory = require "SecondNature/Core/World/Memory"
local Route = require "SecondNature/Map/Route"
local Streets = require "SecondNature/Map/Game/Streets"

local function sandbox(name, fallback)
    local o = getSandboxOptions():getOptionByName(name)
    local v = o and o:getValue()
    if v == nil then return fallback end
    return v
end

return function(Game)
Game.STREET_POINTS, Game.STREET_TAGS, Game.STREET_PROBE = Streets.POINTS, Streets.TAGS, Streets.PROBE
Game.STREET_FIRST_LINE, Game.STREET_LINE, Game.STREET_FILE = Streets.FIRST_LINE, Streets.LINE, Streets.FILE

-- The sandbox options the loot index is read under (every loot option 42.22.2's SandboxOptions has
-- that ItemPickerJava.InitSandboxLootSettings or the loot multiplier reads, found with javap). The
-- multiplier itself is apart (Game.lootScale): diminishing loot lowers it as whole days pass, with no
-- option changed. An option this build lacks reads "?": unknown, not zero. Whether the engine
-- itself takes up a changed option mid-session was not established (InitSandboxLootSettings is
-- called by IsoWorld when the world starts, and nothing else was found calling it), so a rebuild
-- may find the same modifiers; it never finds fewer than the options say. RuralLooted is not read
-- by the tables but by the factor applied building by building (Search.lootAt), so it is a
-- fingerprint of its own (`lootRule`, Game.lootRuleFingerprint): a change of it builds no table
-- again but stops and asks again what is on show (Index.PARTS, the partition `lootRule`).
local LOOT_OPTIONS = { "FoodLootNew", "LiteratureLootNew", "SkillBookLoot", "RecipeResourceLoot", "MedicalLootNew", "SurvivalGearsLootNew", "CannedFoodLootNew",
    "WeaponLootNew", "RangedWeaponLootNew", "AmmoLootNew", "MechanicsLootNew", "OtherLootNew", "ClothingLootNew", "ContainerLootNew", "KeyLootNew", "MediaLootNew",
    "MementoLootNew", "CookwareLootNew", "MaterialLootNew", "FarmingLootNew", "ToolLootNew", "RollsMultiplier", "LootItemRemovalList", "ZombiePopLootEffect",
    "InsaneLootFactor", "ExtremeLootFactor", "RareLootFactor", "NormalLootFactor", "CommonLootFactor", "AbundantLootFactor",
    "MaximumDiminishedLoot", "DaysUntilMaximumDiminishedLoot" }
local LOOT_RULE_OPTIONS = { "RuralLooted" }
local function optionsText(names)
    local options = getSandboxOptions()
    local parts = {}
    for _, name in ipairs(names) do
        local o = options:getOptionByName(name)
        local v = o and o:getValue()
        parts[#parts + 1] = name .. "=" .. (v == nil and "?" or tostring(v))
    end
    return table.concat(parts, ";")
end
function Game.lootFingerprint() return optionsText(LOOT_OPTIONS) end
function Game.lootRuleFingerprint() return optionsText(LOOT_RULE_OPTIONS) end

-- The loot multiplier now (42.22.2 SandboxOptions.getCurrentLootMultiplier, javap -c: the float
-- 1 - pct / 100f, pct the int getCurrentDiminishedLootPercentage(), MaximumDiminishedLoot * days /
-- DaysUntil... in ints, the days whole, at least 1 and at most DaysUntil..., kept to 0..100), as
-- the text the loot tables are read at (Game.lootScaleOf). Nil where it cannot be read.
--
-- The rule: diminishing loot moves the multiplier a whole percent at a time, some days, and the
-- tables are read again only when it moves by about a twentieth of itself: to the nearest 0.05
-- from 0.5 up, to the nearest 0.02 from 0.2 up, and below 0.2 as it is (each whole percent there
-- is a twentieth or more). So the tables are at most 0.025 off the game's multiplier and at most
-- 5% of it; a run from no diminishing to 99% reads them again 44 times. A multiplier above 0 is
-- never taken as 0 (at 98% diminished the game still spawns at 0.02); one of exactly 0 is
-- loot off (every roll's chance is multiplied by it, ItemPickerJava.getActualSpawnChance), and
-- the tables then hold nothing, which is said as that (Search.lootOff), not as nothing found.
-- The game asks for it per square (with the container's square), and the per-square percentage
-- differs only under a Region zone with no name, where RuralLooted multiplies it
-- (Loot.namelessPercent); a square with no Region zone has the region "General", not null, and
-- gets the same value as with no square. So the tables are at this value, and a building under
-- such a zone is scaled where its chance is worked out (Search.lootAt, Game.readLootRule).
-- The same text for the same value (format %.3g: 0.2 whether it came as 0.20 or 0.19999999), so
-- the fingerprint does not change when the value does not.
function Game.lootScaleOf(m)
    if m == nil then return nil end
    if m <= 0 then return "0" end
    if m < 0.2 then return string.format("%.3g", m) end
    local step = m >= 0.5 and 5 or 2
    return string.format("%.3g", math.floor(m * 100 / step + 0.5) * step / 100)
end
function Game.lootScale()
    return Game.lootScaleOf(getSandboxOptions():getCurrentLootMultiplier())
end
-- The multiplier the loot tables are read at: the fingerprint's, so they are as far from the
-- game's as the rule above says until they are read again.
function Game.tablesMultiplier()
    local m = getSandboxOptions():getCurrentLootMultiplier()
    return tonumber(Game.lootScaleOf(m)) or m
end

-- What the game's diminishing loot is now, with no square and under a Region zone with no name,
-- for Search.lootAt: Loot.rule = { pct, nameless, rural } (Loot.namelessPercent). Read on load and
-- with every check of the index; the percentage moves as whole days pass.
-- A build without the method leaves the percentage not known (pct nil): not the same everywhere.
function Game.readLootRule()
    local options = getSandboxOptions()
    local read = options.getCurrentDiminishedLootPercentage
    local pct = read and read(options) or nil
    local max, untilDays, rural = sandbox("MaximumDiminishedLoot", nil), sandbox("DaysUntilMaximumDiminishedLoot", nil), sandbox("RuralLooted", nil)
    Loot.rule = { pct = pct, nameless = Loot.namelessPercent(max, untilDays, pct, rural), rural = rural }
    return Loot.rule
end

-- What each partition of the index is built from (Index.PARTS says which reads which). The loot
-- options are a few dozen reads; the rest (the version, the active mods and the map) cannot change
-- without a restart as far as is known, so they are read on load and now and then, not every check.
-- (Game.manifest is defined further down; this runs long after the file is loaded.)
function Game.fingerprints(full)
    local f = { loot = Game.lootFingerprint(), lootScale = Game.lootScale(), lootRule = Game.lootRuleFingerprint() }
    if full then
        local m = Game.manifest()
        f.game, f.mods, f.map = m.game, m.mods .. "|" .. m.layout, tostring(getWorld():getMap())
    end
    return f
end

-- Set up one step at a time: even finding what there is to read takes a moment.
local function lazily(make)
    local step = nil
    return function()
        if not step then step = make() return false end
        return step()
    end
end

-- How each partition is built, for Index.rebuild: queue its jobs, and say when the last is done
-- (or failed). A job builds aside and puts its result in place in its last step.
local function registerPartitions()
    local S = Index.starters
    S.items = function(done, failed)
        Work.add("items", lazily(function() return Items.builder(getScriptManager():getAllItems()) end), done, failed)
    end
    -- After the items: a recipe lists the items it makes and needs by name.
    S.recipes = function(done, failed)
        Work.add("recipes", lazily(function() return Recipes.builder(getScriptManager():getAllCraftRecipes(), getScriptManager():getAllBuildableRecipes()) end), done, failed)
    end
    -- The vehicle models (the game's vehicle scripts), a few scripts a step.
    S.models = function(done, failed)
        Work.add("models", lazily(function() return Models.builder(getScriptManager():getAllVehicleScripts()) end), done, failed)
    end
    -- Fluids, traits, professions and skills: the lists the game's own screens read (Defs says which), a few a step. A
    -- registry that cannot be read is a kind not read, said in a search, and does not fail the partition.
    S.definitions = function(done, failed)
        Work.add("definitions", lazily(function()
            local function read(what, fn)
                local ok, got = pcall(fn)
                if not ok or not got then log:warn("defs", { what = "could not get the list", kind = what, why = ok and "none given" or tostring(got) }) return nil end
                return got
            end
            return Defs.builder({
                fluid = read("fluid", function() return Fluid.getAllFluids() end),
                trait = read("trait", function() return CharacterTraitDefinition.getTraits() end),
                profession = read("profession", function() return CharacterProfessionDefinition.getProfessions() end),
                skill = read("skill", function() return PerkFactory.PerkList end) })
        end), done, failed)
    end
    S.buildings = function(done, failed)
        Work.add("buildings", lazily(function() return World.builder(getWorld():getMetaGrid():getBuildings()) end), function()
            -- New buildings have no basements linked: until the linking is done (or if it fails) a
            -- building's totals are not complete (Memory.underKnown).
            Memory.underKnown, Memory.under = false, {}
            Memory.version = Memory.version + 1
            done()
        end, failed)
    end
    -- Which building each basement lies under, so a building's totals can say a basement was not counted.
    S.basements = function(done, failed)
        Memory.underKnown = false
        Work.add("basements", lazily(function() return World.linker(function(x, y) return getWorld():getMetaGrid():getBuildingAt(x, y, 0) end) end), function()
            Memory.under = World.under
            Memory.underKnown = true
            Memory.version = Memory.version + 1
            local linked = 0
            for _, list in pairs(World.under) do linked = linked + #list end
            log:event("basements", { found = World.basements, linked = linked })
            done()
        end, failed)
    end
    S.loot = function(done, failed)
        -- The game's modifiers are asked again for each build: they follow the options.
        local modifiers = {}
        Work.add("loot", lazily(function()
            return Loot.builder({ suburbs = SuburbsDistributions, procedural = ProceduralDistributions and ProceduralDistributions.list, vehicles = VehicleDistributions,
                modifier = function(item)
                    local m = modifiers[item]
                    if not m then m = ItemPickerJava.getLootModifier(item) modifiers[item] = m end
                    return m
                end,
                -- The multiplier the fingerprint holds (Game.lootScaleOf says how far off it can be).
                multiplier = Game.tablesMultiplier(), rollsMultiplier = sandbox("RollsMultiplier", 1) })
        end), done, failed)
    end
    -- RuralLooted changed: no table reads it, so nothing is built; the rule is read again and what
    -- reads it was stopped by Index.rebuild and asks again when this is done. One step, so the
    -- index is not ready for a frame at least, as for any other partition (the search field
    -- notices that, or the changed epoch, and searches again).
    S.lootRule = function(done, failed)
        Work.add("lootRule", function() Game.readLootRule() return true end, done, failed)
    end
    -- The zones of type Region, for where the game's diminishing loot differs (World.lootZoneOf).
    S.regions = function(done, failed)
        Work.add("regions", lazily(function() return World.regionsBuilder(getWorld():getMetaGrid():getZones()) end), function()
            local R = World.regions
            -- partial: the game's list kept changing while it was read (World.REGION_RESTARTS).
            log:event("regions", { known = R ~= nil, zones = R and R.n or 0, nameless = R and #R.nameless or 0, partial = R and R.partial or nil, restarts = R and R.restarts or nil })
            done()
        end, failed)
    end
    S.roads = function(done, failed)
        local raw = {}
        local step, stop = Streets.reader(raw)
        Work.add("streets", step, nil, failed, stop)
        Work.add("roads", lazily(function() return Roads.builder(raw) end), function()
            raw = nil
            done()
        end, failed)
    end
end

-- For tests: the starters as the game has them.
Game.registerPartitions = registerPartitions

-- What the index being ready means for the rest of the mod. A search, the selection, a route and
-- a menu being filled are cancelled by Index.rebuild before the data under them is replaced; the
-- ones that can ask again do so when it is ready.
Index.stale[#Index.stale + 1] = function(names, epoch, interrupted)
    Game.ready = false
    -- What the player asked for and was stopped is said, not dropped: a before and after being
    -- worked out, and picking all that match. A route being worked out is asked again when ready.
    for _, key in ipairs(interrupted or {}) do
        if key == "route" then Game.routeInterrupted = true
        elseif key == "routePreview" then Game.tell("previewStopped")
        elseif key == "pickAll" then Game.tell("pickAllStopped") end
    end
    if Game.onIndexStale then Game.onIndexStale(names) end
end
-- A partition that failed is said in searches (Index.failedNames) and tried again by itself
-- (Game.checkIndex); without roads searches wait and say so (Game.ready false), and routes go on
-- with the roads read before, kept whole (on a first load there are none: each leg says the
-- roads are not ready); otherwise what was built is used.
Index.fresh[#Index.fresh + 1] = function(names, epoch, failed)
    local roadsFailed = false
    for _, n in ipairs(failed or {}) do if n == "roads" then roadsFailed = true end end
    Game.ready = not roadsFailed
    if failed and #failed > 0 then log:warn("index", { what = "ready without", failed = failed, ready = Game.ready }) end
    local roads = false
    for _, n in ipairs(names) do if n == "roads" or n == "buildings" then roads = true end end
    log:event("index", { what = "ready", rebuilt = names, items = #Items.groups, recipes = #Recipes.list, models = #Models.list, fluids = #Defs.list.fluid, traits = #Defs.list.trait, professions = #Defs.list.profession, skills = #Defs.list.skill, buildings = World.count, streets = #Roads.streets, junctions = #Roads.nodes,
        roadParts = #(Roads.parts or {}), lootLists = #Loot.order, lootItems = Tables.count(Loot.byItem) })
    -- A route being worked out that the rebuild cancelled is asked again as it was asked (only
    -- the way in, say); one the rebuild left running (the loot is not read by it) goes on. Not on
    -- roads that failed to read.
    local interrupted = Game.routeInterrupted
    Game.routeInterrupted = nil
    if not roadsFailed and (roads or interrupted) and Route.exists() then
        Route.calculate("index ready", interrupted and Route.runningScope or nil)
    end
    if Game.onIndexFresh then Game.onIndexFresh(names) end
end

function Game.buildIndex()
    Game.ready = false
    -- The metagrid zones at a point, for the map's regions (World.regionAt).
    World.zonesAt = function(x, y) return getWorld():getMetaGrid():getZonesAt(math.floor(x), math.floor(y), 0) end
    Game.readLootRule()
    registerPartitions()
    Index.clock = Clock.wallMs
    Memory.underKnown = false
    Index.seen = {}
    Index.remember(Game.fingerprints(true))
    Index.rebuild(Index.names(), "load")
end

-- The fingerprints against those the index was built under; what a changed one affects is built
-- again, in steps, and the player is told. `full` also reads the version, mods and map.
function Game.checkIndex(why, full)
    Game.readLootRule()
    local changed, names = Index.check(Game.fingerprints(full), why)
    if #changed > 0 then
        log:warn("index", { what = "fingerprint changed", changed = changed, partitions = names, why = why })
        -- Only the multiplier moved: the days passed, nothing was changed.
        if #changed == 1 and changed[1] == "lootScale" then Game.tell("lootThinning") else Game.tell("indexRebuilding") end
    elseif Index.retryDue(Clock.wallMs()) then
        log:warn("index", { what = "trying again", partitions = Index.failedNames(), retries = Index.retries })
    end
    return changed
end

-- Zombie population baked into the map (0..1), not live zombies. The map stores a
-- byte per chunk; IsoMetaChunk turns it into 0.06 + 11.94 * (byte * 0.5 * population
-- factor / 255). Undone here, real bytes are 0 in the wild and 1 to 10 in towns, and
-- noisy from chunk to chunk, so a few chunks around the point are averaged. nil where
-- none of them can be read: unknown is not the same as empty.
local POPULATION = { 4, 3, 2, 1, 0.35 }
local AROUND = { 0, 0, 24, 0, -24, 0, 0, 24, 0, -24 }
function Game.risk(x, y)
    local factor = POPULATION[sandbox("Zombies", 4)]
    if not factor then return 0 end
    local world, sum, read = getWorld(), 0, 0
    for i = 1, #AROUND, 2 do
        local chunk = world:getMetaChunk(math.floor((x + AROUND[i]) / 8), math.floor((y + AROUND[i + 1]) / 8))
        if chunk then
            sum = sum + (chunk:getZombieIntensity(false) - 0.06) / 11.94 * 255 / (0.5 * factor)
            read = read + 1
        end
    end
    if read == 0 then return nil end
    return Num.clamp(sum / read / 4, 0, 1)
end

end
