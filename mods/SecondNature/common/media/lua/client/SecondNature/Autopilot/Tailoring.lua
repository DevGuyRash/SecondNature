-- Tailoring's kit: the patch loop that trains it and the mend chore share what they read of the game.
--
-- The game, in short (ISRepairClothing, ISRemovePatch, Clothing.addPatch and removePatch in the jar):
--   * Patching a part with a strip costs the strip and one use of thread and pays 2 XP (ISRepairClothing:complete).
--   * Unpicking a patch pays 2 XP and gives the strip back with a chance of 10 + 5 x level percent
--     (ISRemovePatch.chanceToGetPatchBack); the strip is a new item.
--   * A patch on a part with no hole is padding: unpicking it leaves the part as it was. A patch on a hole mends it, and
--     unpicking that brings the hole back; above level 7 a strip of the garment's own fabric on a hole mends it for good with
--     no patch left (Clothing.canFullyRestore). So the training loop only patches parts with no hole, which it can always undo.
--   * The garment, the strip, the thread and the needle must be in the main inventory (ISRepairClothing:isValid).
--
-- The patch ledger: before a batch the receipt lists every patch the batch may sew ({garment id, part}); a restore unpicks
-- those still on the garment and nothing else, after a stop, a quit or a load. The parts it picks had no patch when the batch
-- began, so a patch on one of them now is its own.
local Wants = require "SecondNature/Core/Items/Wants"
local Chores = require "SecondNature/Autopilot/Chores"
local Grid = require "SecondNature/Autopilot/Grid"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"

local Tailoring = {}

-- Patches sewn in one batch: each pays 2 XP and wants its strip and thread use, so a few at a time.
Tailoring.perBatch = 6
-- Strips of a kind it never uses up: only what is more than this is spare.
Tailoring.keep = 5

local fabrics = {"Cotton", "Denim", "Leather"}
local defaults = {Cotton = "Base.RippedSheets", Denim = "Base.DenimStrips", Leather = "Base.LeatherStrips"}

-- The strip a fabric is patched with, as the game's definitions name it.
function Tailoring.material(fabric)
    local definitions = ClothingRecipesDefinitions and ClothingRecipesDefinitions["FabricType"]
    local def = definitions and definitions[fabric]
    return def and def.material or defaults[fabric]
end

local function fabricOfStrip(item)
    local kind = Safe.call(item, "getFullType")
    for _, fabric in ipairs(fabrics) do if kind == Tailoring.material(fabric) then return fabric end end
end

local function isNeedle(item) return Chores.tag(item, "SEWING_NEEDLE") or Safe.call(item, "getType") == "Needle" end
local function isThread(item) return Chores.tag(item, "THREAD") or Safe.call(item, "getType") == "Thread" end

local function parts(garment)
    local list = Safe.call(garment, "getCoveredParts")
    local result = {}
    for index = 0, list and list:size() - 1 or -1 do result[#result + 1] = list:get(index) end
    return result
end

local function holeOf(garment, part)
    local visual = Safe.call(garment, "getVisual")
    return visual and Num.of(Safe.call(visual, "getHole", part), 0) or 0
end

local function partIndex(part) return Num.of(Safe.call(part, "index"), 0) end

function Tailoring.isGarment(item)
    return instanceof(item, "Clothing") and Safe.call(item, "getFabricType") ~= nil and #parts(item) > 0
end

-- ------------------------------------------------------------------ what is carried

-- Garments, strips, thread and needles in the main inventory and its bags.
function Tailoring.survey(player)
    local found = Chores.carried(player)
    local s = {needles = {}, threads = {}, threadUses = 0, strips = {Cotton = {}, Denim = {}, Leather = {}}, garments = {}, holes = 0}
    for _, entry in ipairs(found.items) do
        local item = entry.item
        local fabric = fabricOfStrip(item)
        -- A favourite strip or spool is the player's own: never sewn into a patch.
        if (fabric or isThread(item)) and Grid.favorite(item) then
            -- skipped
        elseif fabric then
            local list = s.strips[fabric]
            list[#list + 1] = entry
        elseif isNeedle(item) then
            s.needles[#s.needles + 1] = entry
        elseif isThread(item) then
            entry.uses = Num.of(Safe.call(item, "getCurrentUses"), 0)
            if entry.uses > 0 then
                s.threads[#s.threads + 1] = entry
                s.threadUses = s.threadUses + entry.uses
            end
        elseif Tailoring.isGarment(item) then
            local garment = {item = item, holder = entry.holder, fabric = Safe.call(item, "getFabricType"), holes = {}, free = {},
                worn = Safe.call(item, "isWorn") == true, use = Chores.inUse(item)}
            for _, part in ipairs(parts(item)) do
                if not Safe.call(item, "getPatchType", part) then
                    if holeOf(item, part) > 0 then garment.holes[#garment.holes + 1] = part
                    else garment.free[#garment.free + 1] = part end
                end
            end
            s.holes = s.holes + #garment.holes
            s.garments[#s.garments + 1] = garment
        end
    end
    Sort.sort(s.threads, function(a, b) return a.uses > b.uses end)
    return s
end

-- Strips to patch a garment with, its own fabric first (above level 7 it then mends for good), else the cheapest.
local function fabricOrder(garment)
    local list = {}
    if garment and garment.fabric then list[1] = garment.fabric end
    for _, fabric in ipairs(fabrics) do if fabric ~= (garment and garment.fabric) then list[#list + 1] = fabric end end
    return list
end

-- The thread items, and for each patch the one it uses (a patch takes one use).
local function threadFor(s, count)
    local out, left = {}, {}
    for _, entry in ipairs(s.threads) do left[#left + 1] = {entry = entry, uses = entry.uses} end
    local at = 1
    for index = 1, count do
        while left[at] and left[at].uses < 1 do at = at + 1 end
        local row = left[at]
        if not row then return out end
        row.uses = row.uses - 1
        out[index] = row.entry
    end
    return out
end

-- Entries (item, holder) the next patches sew with: `count` strips (the kinds in order, spare ones only when limit is set) and
-- the thread for them. Returns the strips, the thread and the fabric used per patch, or nil and what is missing.
local function supplies(s, garment, count, spare)
    local strips = {}
    for _, fabric in ipairs(fabricOrder(garment)) do
        local list = s.strips[fabric]
        local usable = #list - (spare and Tailoring.keep or 0)
        for index = 1, math.max(0, usable) do
            if #strips < count then strips[#strips + 1] = {entry = list[index], fabric = fabric} end
        end
    end
    local thread = threadFor(s, #strips)
    local n = math.min(#strips, #thread)
    if n < 1 then
        if #s.needles == 0 then return nil, "needle" end
        if s.threadUses < 1 then return nil, "thread" end
        return nil, "fabric"
    end
    if #s.needles == 0 then return nil, "needle" end
    local out = {strips = {}, thread = {}}
    for index = 1, n do out.strips[index], out.thread[index] = strips[index], thread[index] end
    return out
end

local missing = {
    needle = {"needle", "Needs a sewing needle: none carried (it looks in nearby containers when it can)"},
    thread = {"thread", "Needs thread: none carried (it looks in nearby containers when it can)"},
    fabric = {"fabric", "Needs cloth strips (ripped sheets, denim or leather strips): none to spare"},
}

-- Every item a batch moves into the main inventory (the ones already there need nothing).
local function gatherAll(player, garment, supply, s)
    local items = {{item = garment.item, holder = garment.holder}}
    local gather = Chores.gather(player, items, "garment")
    local strips = {}
    for _, row in ipairs(supply.strips) do strips[#strips + 1] = row.entry end
    for _, entry in ipairs(Chores.gather(player, strips, "fabric")) do gather[#gather + 1] = entry end
    local seen, threads = {}, {}
    for _, entry in ipairs(supply.thread) do
        if not seen[entry.item] then seen[entry.item] = true; threads[#threads + 1] = entry end
    end
    for _, entry in ipairs(Chores.gather(player, threads, "thread")) do gather[#gather + 1] = entry end
    for _, entry in ipairs(Chores.gather(player, {s.needles[1]}, "needle")) do gather[#gather + 1] = entry end
    return gather
end

-- ------------------------------------------------------------------ the patch loop (Tailoring)

local function nameOf(garment) return Chores.name(garment.item) end

-- A spare garment with parts it may pad, the most parts first, and what is spare to sew it with.
function Tailoring.trainChoose(ctx)
    local player, s = ctx.player, Tailoring.survey(ctx.player)
    local best
    for _, garment in ipairs(s.garments) do
        if not garment.use and #garment.free > 0 and (not best or #garment.free > #best.free) then best = garment end
    end
    if not best then return nil, "Needs a spare garment to patch (not worn, not a favourite)", "garment", "Needs a spare garment to practise on", 1 end
    local supply, lack = supplies(s, best, math.min(#best.free, Tailoring.perBatch), true)
    if not supply then
        local want = missing[lack]
        return nil, want[2], want[1], want[2], lack == "fabric" and 10 or nil
    end
    local indexes = {}
    for index = 1, #supply.strips do indexes[index] = partIndex(best.free[index]) end
    local setup = {label = "Patch and unpick " .. nameOf(best), garment = best.item, indexes = indexes, supply = supply,
        gather = gatherAll(player, best, supply, s), needle = s.needles[1].item}
    return setup
end

-- The patch loop's step: sew every part, then unpick every patch. Progress is a counter that moves with each change on
-- the garment, so a step never looks stalled while it works.
function Tailoring.trainStep(ctx, setup)
    local player, garment = ctx.player, setup.garment
    local level = ctx.level or 0
    local function present(index)
        local part = BloodBodyPartType.FromIndex(index)
        return part and Safe.call(garment, "getPatchType", part) ~= nil
    end
    local function live()
        local count = 0
        for _, index in ipairs(setup.indexes) do if present(index) then count = count + 1 end end
        return count
    end
    -- A patch uses up its strip, so the strips of this batch that are gone say how many were sewn; unpicking gives new ones.
    local ids = {}
    for index, row in ipairs(setup.supply.strips) do ids[index] = Chores.idOf(row.entry.item) end
    local function sewn()
        local count = 0
        for _, id in ipairs(ids) do if not Chores.find(player, id) then count = count + 1 end end
        return count
    end
    local ticks, signature = 0, nil
    local function progress()
        local sig = sewn() .. "|" .. live()
        if sig ~= signature then signature = sig; ticks = ticks + 1 end
        return ticks
    end
    return {phase = "tailoring", message = setup.label .. ".", unitMs = (150 - level * 6) * 33,
        queue = function()
            local needle = setup.needle
            for index, partIndexValue in ipairs(setup.indexes) do
                local part = BloodBodyPartType.FromIndex(partIndexValue)
                ISTimedActionQueue.add(ISRepairClothing:new(player, garment, part, setup.supply.strips[index].entry.item,
                    setup.supply.thread[index].item, needle))
            end
            for _, partIndexValue in ipairs(setup.indexes) do
                ISTimedActionQueue.add(ISRemovePatch:new(player, garment, BloodBodyPartType.FromIndex(partIndexValue), needle))
            end
        end,
        progress = progress,
        units = function() return sewn() end,
        settled = function()
            if sewn() < 1 then return false, "nothing was sewn" end
            return live() == 0, "a patch was left on the garment"
        end,
        -- The batch is over: a patch of it that is gone is no longer on the ledger, so a patch the player sews on that part
        -- afterwards is never taken for the plan's.
        done = function() Tailoring.pruneLedger(player) end}
end

-- ------------------------------------------------------------------ the ledger (restore)

-- What the next batch may sew goes on the receipt first, with any still-live patch of an earlier, cut batch.
function Tailoring.capture(ctx, setup, previous)
    local patches = {}
    local garment = setup and setup.garment
    local id = garment and Chores.idOf(garment)
    if previous and previous.patches then
        for _, entry in ipairs(previous.patches) do
            local item = Chores.find(ctx.player, entry.garment)
            local part = BloodBodyPartType and BloodBodyPartType.FromIndex(entry.part)
            if item and part and Safe.call(item, "getPatchType", part) then patches[#patches + 1] = entry end
        end
    end
    for _, index in ipairs(setup and setup.indexes or {}) do patches[#patches + 1] = {garment = id, part = index} end
    return {v = 1, startedAt = ctx.now or 0, patches = patches}
end

-- Drops the ledger entries whose patch is no longer there.
function Tailoring.pruneLedger(player)
    local Receipt = require "SecondNature/Autopilot/Receipt"
    local record = Receipt.get(player, "tailoring")
    if not record or not record.patches then return end
    local kept = {}
    for _, entry in ipairs(record.patches) do
        local item = Chores.find(player, entry.garment)
        local part = BloodBodyPartType.FromIndex(entry.part)
        if item and part and Safe.call(item, "getPatchType", part) then kept[#kept + 1] = entry end
    end
    record.patches = kept
    Receipt.save(player, "tailoring", record)
end

-- One unpick at a time, for a patch still on a garment the batch was to patch. Nothing else is touched.
function Tailoring.restore(ctx, record, options)
    -- Unpicking is not what a zombie in view asks for (only the gun's quick reseat is): it waits for the plan's own restore.
    if options and options.quick then return nil end
    local player = ctx.player
    for _, entry in ipairs(record.patches or {}) do
        local garment = Chores.find(player, entry.garment)
        local part = BloodBodyPartType.FromIndex(entry.part)
        if garment and part and Safe.call(garment, "getPatchType", part) then
            local s = Tailoring.survey(player)
            local needle = s.needles[1] and s.needles[1].item
            local key = "unpick:" .. tostring(entry.garment) .. ":" .. tostring(entry.part)
            if not needle then return {phase = "tailoring-restore", key = key, kind = "unpick", blocked = "there is no needle to unpick it with"} end
            return {phase = "tailoring-restore", key = key, kind = "unpick", message = "Unpicking the patch it sewed.",
                queue = function() ISInventoryPaneContextMenu.removePatch(player, garment, part, needle) end}
        end
    end
    return nil
end

-- Patches still on garments (or a garment that is gone), for the card.
function Tailoring.live(player, record)
    local live, gone = 0, 0
    for _, entry in ipairs(record.patches or {}) do
        local garment = Chores.find(player, entry.garment)
        local part = BloodBodyPartType.FromIndex(entry.part)
        if not garment then gone = gone + 1
        elseif part and Safe.call(garment, "getPatchType", part) then live = live + 1 end
    end
    return {live = live, gone = gone}
end

function Tailoring.differences(record, live)
    local notes = {}
    if live and live.live > 0 then notes[#notes + 1] = live.live .. " patch(es) it sewed could not be unpicked." end
    return notes
end

-- ------------------------------------------------------------------ mend

-- Holes it can mend now: the parts of carried garments with a hole and no patch.
function Tailoring.countHoles(ctx)
    ctx.cache = ctx.cache or {}
    ctx.cache.sewing = ctx.cache.sewing or Tailoring.survey(ctx.player)
    return ctx.cache.sewing.holes
end

-- The next garment to mend: one off the body first (a worn one takes a few seconds more to take off and put on).
function Tailoring.mendChoose(ctx)
    local player = ctx.player
    ctx.cache = ctx.cache or {}
    local s = ctx.cache.sewing or Tailoring.survey(player)
    ctx.cache.sewing = s
    local best
    for _, garment in ipairs(s.garments) do
        if #garment.holes > 0 and (not best or (best.worn and not garment.worn)) then best = garment end
    end
    if not best then return nil, "Nothing to mend" end
    -- Held in the hands or on the belt: not a garment to take off (the hands are the player's).
    if best.use == "held" or best.use == "attached" then return nil, "Nothing to mend" end
    local supply, lack = supplies(s, best, math.min(#best.holes, Tailoring.perBatch), true)
    if not supply then
        local want = missing[lack]
        return nil, want[2], want[1], want[2], lack == "fabric" and 10 or nil
    end
    local indexes = {}
    for index = 1, #supply.strips do indexes[index] = partIndex(best.holes[index]) end
    local worn = best.worn
    local label = "Mend " .. nameOf(best)
    return {label = label .. (worn and " (taking it off and putting it back on)" or ""), garment = best.item, indexes = indexes,
        supply = supply, worn = worn, gather = gatherAll(player, best, supply, s), needle = s.needles[1].item}
end

function Tailoring.mendStep(ctx, setup)
    local player, garment = ctx.player, setup.garment
    -- A patch (or, from level 8 with the garment's own fabric, a mend for good) uses up its strip: the strips of this batch
    -- that are gone say how many holes were done, whether or not a patch is left to see.
    local ids = {}
    for index, row in ipairs(setup.supply.strips) do ids[index] = Chores.idOf(row.entry.item) end
    local function used()
        local count = 0
        for _, id in ipairs(ids) do if not Chores.find(player, id) then count = count + 1 end end
        return count
    end
    local ticks, signature = 0, nil
    local function progress()
        local sig = used() .. "|" .. tostring(Safe.call(garment, "isWorn") == true)
        if sig ~= signature then signature = sig; ticks = ticks + 1 end
        return ticks
    end
    return {phase = "mend", message = setup.label .. ".", unitMs = (150 - (ctx.level or 0) * 6) * 33,
        queue = function()
            if setup.worn then ISTimedActionQueue.add(ISUnequipAction:new(player, garment, 50)) end
            for index, partIndexValue in ipairs(setup.indexes) do
                local part = BloodBodyPartType.FromIndex(partIndexValue)
                ISTimedActionQueue.add(ISRepairClothing:new(player, garment, part, setup.supply.strips[index].entry.item,
                    setup.supply.thread[index].item, setup.needle))
            end
            if setup.worn then ISTimedActionQueue.add(ISWearClothing:new(player, garment, 50)) end
        end,
        progress = progress,
        units = function() return used() end,
        settled = function()
            if used() < 1 then return false, "nothing was sewn" end
            if setup.worn and Safe.call(garment, "isWorn") ~= true then return false, "the garment is not back on" end
            return true
        end}
end

-- The garments a mend took off are on the receipt before they come off.
function Tailoring.mendCapture(ctx, setup, previous)
    local worn = {}
    local seen = {}
    local function add(id) if id and not seen[id] then seen[id] = true; worn[#worn + 1] = id end end
    for _, id in ipairs(previous and previous.worn or {}) do
        local item = Chores.find(ctx.player, id)
        if item and Safe.call(item, "isWorn") ~= true then add(id) end
    end
    if setup and setup.worn then add(Chores.idOf(setup.garment)) end
    if #worn == 0 then return nil end
    return {v = 1, startedAt = ctx.now or 0, worn = worn}
end

function Tailoring.mendRestore(ctx, record, options)
    if options and options.quick then return nil end
    local player = ctx.player
    for _, id in ipairs(record.worn or {}) do
        local garment = Chores.find(player, id)
        if garment and Safe.call(garment, "isWorn") ~= true then
            return {phase = "mend-restore", key = "wear:" .. tostring(id), kind = "wear", message = "Putting the garment back on.",
                queue = function()
                    if garment:getContainer() ~= player:getInventory() then ISInventoryPaneContextMenu.transferIfNeeded(player, garment) end
                    ISTimedActionQueue.add(ISWearClothing:new(player, garment, 50))
                end}
        end
    end
    return nil
end

function Tailoring.mendLive(player, record)
    local off = 0
    for _, id in ipairs(record.worn or {}) do
        local garment = Chores.find(player, id)
        if garment and Safe.call(garment, "isWorn") ~= true then off = off + 1 end
    end
    return {off = off}
end

function Tailoring.mendDifferences(_, live)
    if live and live.off > 0 then return {live.off .. " garment(s) it took off are not back on."} end
    return {}
end

-- ------------------------------------------------------------------ wants

Wants.define{id = "garment", label = "a spare garment", match = function(_, item) return Tailoring.isGarment(item) and not Chores.inUse(item) end}
Wants.define{id = "needle", label = "a sewing needle", match = function(_, item) return isNeedle(item) end}
Wants.define{id = "thread", label = "thread", match = function(_, item) return isThread(item) and Num.of(Safe.call(item, "getCurrentUses"), 0) > 0 end}
Wants.define{id = "fabric", label = "cloth strips", stock = true, match = function(_, item) return fabricOfStrip(item) ~= nil end}

return Tailoring
