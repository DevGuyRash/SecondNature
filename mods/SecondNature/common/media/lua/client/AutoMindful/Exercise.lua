-- Fitness and Strength: the game's own exercise action (ISFitnessAction), queued without the Fitness panel.
-- Everything here is read from the installed game; nothing is tuned.
--   * A rep is one ActiveAnimLooped event (ISFitnessAction:exeLooped -> Fitness.exerciseRepeat). Each rep gives XP by the
--     body parts the exercise works (FitnessExercises stiffness list): arms 4 and chest 2 Strength, legs 4 and abs 2
--     Fitness, times the exercise's xpMod. The level bonus 1 + (level - 5) / 10 is integer division, so it is x1 below level 15.
--   * A rep costs 0.015 endurance, x1.3 for the FitnessHeavy exercises (weights, burpees) (Fitness.reduceEndurance).
--   * Endurance moodle levels: above 0.75 none, above 0.5 one, above 0.25 two, above 0.1 three (MoodleStat.ENDURANCE).
--     The game starts an exercise at moodle 2 or less and ends it above 2 (ISFitnessUI.enduranceLevelThreshold); a plan starts
--     at 1 or less so that a set is long, and lets the game end it.
--   * XP is not added once the skill's XP is at level 10's total (XP.AddXP returns), so a survivor at level 10 gains none:
--     decay is won back from the level it takes (Idle training to 10 trains the level back).
--   * Rep periods are the ones ISFitnessAction:serverStart emulates; Fitness:init() fills the game's exercise table, which the
--     panel does on opening, so it is called here before the action is made.
local Endurance = require "AutoMindful/Endurance"
local Wants = require "AutoMindful/Wants"

local Exercise = {}

Exercise.period = {squats = 3000, pushups = 1300, situp = 1300, burpees = 2400, barbellcurl = 2200, dumbbellpress = 1500, bicepscurl = 1900}
Exercise.bodyXp = {arms = {"Strength", 4}, chest = {"Strength", 2}, legs = {"Fitness", 4}, abs = {"Fitness", 2}}
Exercise.repEndurance, Exercise.heavyFactor = 0.015, 1.3
-- A plan starts a set at this Endurance moodle level or less; the game's own limit is 2.
Exercise.startMoodle = 1
-- In-game minutes a set may last (the panel's top choice): the set ends when the game says tired.
Exercise.setMinutes = 60
-- Every exercise is priced by the endurance it costs, because recovering from a set, not the set, takes the time: the
-- push-up's time per unit of endurance stands for all of them, which ranks them by XP per endurance as the plan does.
local msPerEndurance = Exercise.period.pushups / Exercise.repEndurance

Wants.define{id = "dumbbell", label = "a dumbbell", match = function(_, item) return item:getFullType() == "Base.DumbBell" end}
Wants.define{id = "barbell", label = "a barbell", match = function(_, item) return item:getFullType() == "Base.BarBell" end}

local function definition(kind)
    local all = FitnessExercises and FitnessExercises.exercisesType
    return all and all[kind]
end

function Exercise.heavy(def)
    return def ~= nil and Metabolics ~= nil and def.metabolics == Metabolics.FitnessHeavy
end

-- XP one rep gives the perk ("Fitness", "Strength").
function Exercise.xpPerRep(def, perk)
    local sum = 0
    for part in tostring(def.stiffness or ""):gmatch("[^,]+") do
        local row = Exercise.bodyXp[part]
        if row and row[1] == perk then sum = sum + row[2] end
    end
    return sum * (def.xpMod or 1)
end

function Exercise.costPerRep(def)
    return Exercise.repEndurance * (Exercise.heavy(def) and Exercise.heavyFactor or 1)
end

local function moodle(player, kind)
    local ok, value = pcall(function() return player:getMoodles():getMoodleLevel(kind) end)
    return ok and tonumber(tostring(value)) or 0
end

local function number(value) return tonumber(tostring(value)) or 0 end
local function idOf(item) return item and number(item:getID()) or false end

-- Why it cannot start or go on right now, or nil. perk is the entry's: only Fitness has the weight rule.
function Exercise.blocked(player, perk)
    if not (ISFitnessAction and FitnessExercises and ISFitnessUI and MoodleType and MoodleType.ENDURANCE) then
        return "Exercise is not in this version of the game."
    end
    if player:getVehicle() then return "Not while in a vehicle." end
    if player:getModData().IsSittingOnSeat then return "Waiting for your seat activity to end." end
    if moodle(player, MoodleType.ENDURANCE) > Exercise.startMoodle then
        return "Resting until Endurance has recovered (it starts again at moodle level " .. Exercise.startMoodle .. " or less)."
    end
    if moodle(player, MoodleType.HEAVY_LOAD) > 2 then return "Carrying too much to exercise." end
    if moodle(player, MoodleType.PAIN) > 3 then return "In too much pain to exercise." end
    return Exercise.weightBlock(player, perk)
end

-- Fitness XP does not change while weight is in trouble (Nutrition.canAddFitnessXp, checked by XP.AddXP).
function Exercise.weightBlock(player, perk)
    if perk ~= "Fitness" then return nil end
    local ok, can = pcall(function() return player:getNutrition():canAddFitnessXp() end)
    if ok and can == false then return "Your weight is holding Fitness XP where it is." end
end

-- The first item of this type, the main inventory's before a carried bag's: {item, holder}.
local function carried(player, fullType)
    local inventory, seen, found = player:getInventory(), {}, nil
    local function walk(container, depth)
        if not container or seen[container] or depth > 6 then return end
        seen[container] = true
        local list = container:getItems()
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item then
                if item:getFullType() == fullType and (not found or container == inventory) then found = {item = item, holder = container} end
                if instanceof(item, "InventoryContainer") then walk(item:getInventory(), depth + 1) end
            end
        end
    end
    walk(inventory, 0)
    return found
end

-- A method of an entry: spec = {entry, perk, kind, label, weight}.
function Exercise.method(spec)
    local function seed(ctx)
        local def = definition(spec.kind)
        return {xp = def and Exercise.xpPerRep(def, spec.perk) or 0, ms = def and Exercise.costPerRep(def) * msPerEndurance or 1}
    end
    return {
        id = spec.kind, label = spec.label, noXp = "this exercise",
        choose = function(ctx)
            local def = definition(spec.kind)
            if not def then return nil, spec.label .. " is not in this version of the game." end
            local setup = {label = spec.label, kind = spec.kind, def = def, gather = {}}
            if def.item then
                local found = carried(ctx.player, def.item)
                if not found then return nil, "Needs " .. (Wants.get(spec.weight).label) .. ": none carried" end
                setup.item = found.item
                if found.holder ~= ctx.player:getInventory() then
                    setup.gather[1] = {item = found.item, items = {found.item}, count = 1, container = found.holder, owned = true, want = spec.weight}
                end
            end
            return setup
        end,
        rate = seed,
        odds = function() return 1 end,
        step = function(ctx, setup)
            local player, def = ctx.player, setup.def
            local start, peak = Endurance.read(player) or 1, 0
            local cost = Exercise.costPerRep(def)
            -- Endurance spent so far, at most (it recovers once the set is over); what it recovered before the set began is not counted.
            local function used()
                local now = Endurance.read(player)
                if now then
                    start = math.max(start, now)
                    peak = math.max(peak, start - now)
                end
                return peak
            end
            return {phase = spec.entry, message = setup.label .. ".", unitMs = Exercise.period[spec.kind] or 1500,
                queue = function()
                    pcall(function() player:getFitness():init() end)
                    local primary, secondary = player:getPrimaryHandItem(), player:getSecondaryHandItem()
                    if setup.item then
                        -- As ISFitnessUI:equipItems: the weight in hand, the other hand free for a switching exercise.
                        if primary ~= setup.item then
                            ISInventoryPaneContextMenu.equipWeapon(setup.item, true, def.prop == "twohands", player:getPlayerNum())
                        end
                        if def.prop == "switch" and secondary and secondary ~= setup.item then
                            ISTimedActionQueue.add(ISUnequipAction:new(player, secondary, 50))
                        end
                    else
                        if primary then ISTimedActionQueue.add(ISUnequipAction:new(player, primary, 50)) end
                        if secondary and secondary ~= primary then ISTimedActionQueue.add(ISUnequipAction:new(player, secondary, 50)) end
                    end
                    if player:isSitting() or player:isSittingOnFurniture() then ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player)) end
                    ISTimedActionQueue.add(ISFitnessAction:new(player, spec.kind, Exercise.setMinutes, def, spec.kind))
                end,
                -- Endurance spent, in thousandths: it moves with every rep, on a client too (XP comes later from the server).
                progress = function() return math.floor(used() * 1000 + 0.5) end,
                units = function() return math.floor(used() / cost + 0.5) end,
                settled = function() return used() >= cost * 0.5, "the exercise did not start" end}
        end,
    }
end

-- ------------------------------------------------------------------ the receipt: what was in hand

-- Nil when nothing is in hand and no weight will be: there is then nothing to put back.
function Exercise.capture(ctx, setup, previous)
    if previous and previous.hands then return previous end
    local p = ctx.player
    local primary, secondary = p:getPrimaryHandItem(), p:getSecondaryHandItem()
    if not primary and not secondary and not (setup and setup.item) then return nil end
    return {v = 1, startedAt = ctx.now or 0, hands = {primary = idOf(primary), secondary = idOf(secondary)}}
end

local function find(player, id)
    local found
    local function walk(container, depth)
        if found or depth > 6 then return end
        local list = container:getItems()
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item and idOf(item) == id then found = item; return end
        end
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item and instanceof(item, "InventoryContainer") then walk(item:getInventory(), depth + 1) end
        end
    end
    walk(player:getInventory(), 0)
    return found
end

-- One step at a time, the Runner's way: the hands as they were. An item that is gone is not waited for.
function Exercise.restore(ctx, record)
    local hands, player = record.hands, ctx.player
    if not hands then return nil end
    local primary, secondary = player:getPrimaryHandItem(), player:getSecondaryHandItem()
    local livePrimary, liveSecondary = idOf(primary), idOf(secondary)
    local two = hands.primary and hands.primary == hands.secondary
    local function step(hand, id, live, item)
        local wanted = id and find(player, id)
        if id and not wanted then return nil end
        return {phase = ctx.entry.id .. "-restore", key = "hands:" .. hand .. ":" .. tostring(id), kind = "hands",
            message = "Holding what you held before.",
            queue = function()
                if wanted then
                    if wanted:getContainer() ~= player:getInventory() then ISInventoryPaneContextMenu.transferIfNeeded(player, wanted) end
                    ISInventoryPaneContextMenu.equipWeapon(wanted, hand == "primary", two, player:getPlayerNum())
                elseif item then
                    ISTimedActionQueue.add(ISUnequipAction:new(player, item, 50))
                end
            end}
    end
    if livePrimary ~= hands.primary or (two and liveSecondary ~= hands.primary) then
        local result = step("primary", hands.primary, livePrimary, primary)
        if result then return result end
    end
    if not two and liveSecondary ~= hands.secondary then
        local result = step("secondary", hands.secondary, liveSecondary, secondary)
        if result then return result end
    end
    return nil
end

return Exercise
