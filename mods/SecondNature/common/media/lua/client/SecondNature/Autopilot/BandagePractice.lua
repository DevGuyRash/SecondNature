-- Bandage practice (plan 5.2, First Aid): one clean dressing on each healthy body part the game still pays for, taken off again
-- straight after. Off until the player turns it on (Options.bandagePractice).
--
-- The game, in short (shared/TimedActions/ISApplyBandage.lua, zombie.characters.BodyDamage.BodyPart):
--   * Putting a dressing on pays 5 First Aid XP when the part's getBandageXp latch is set and the dressing is not dirty
--     (ISApplyBandage:complete). Every part starts with the latch set; a dressing clears it (BodyPart.setBandaged), taking it off
--     does not, and only a wound on that part healing sets it again (BodyPart.DamageUpdate). So a healthy part pays once.
--   * Taking a dressing off gives back a new item of its type (instanceItem of the part's bandage type), used up only when its
--     life ran out (getBandageLife <= 0) and it is not reusable. A dressing's life falls only while a wound bleeds, is scratched,
--     cut, bitten, burnt or deep under it, so on a healthy part it comes back clean and unused.
--   * On a server the action completes there and the body part is synced back; the item comes back into the main inventory.
--
-- What it uses: only spare clean dressings carried (bandages, sterile bandages and rags; not tailoring strips), under the chores'
-- rule: never a favourite or anything in use, never the last five of a kind. One is borrowed by kind and count (the game makes a
-- new one when it comes off), so it goes back to the bag it came from.
local Chores = require "SecondNature/Autopilot/Chores"
-- Read when first used: the Registry loads this with every activity, and FirstAid brings the game's doctor actions with it.
local FirstAid = setmetatable({}, {__index = function(_, key) return require("SecondNature/Autopilot/FirstAid")[key] end})
local Options = require "SecondNature/Autopilot/Options"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"

local BandagePractice = {}
BandagePractice.id = "firstaid"

-- A clean dressing the health panel would put on: it can bandage, is not dirty or infected, and is first-aid or household cloth
-- (denim and leather strips are tailoring material).
function BandagePractice.dressing(item)
    if Num.of(Safe.call(item, "getBandagePower"), 0) <= 0 then return false end
    if string.find(tostring(Safe.call(item, "getType") or ""), "Dirty", 1, true) then return false end
    if Safe.call(item, "isInfected") == true then return false end
    return Safe.call(item, "getDisplayCategory") ~= "Material"
end

Wants.define{id = "practice-dressing", label = "a spare bandage or rag", stock = true,
    match = function(_, item) return BandagePractice.dressing(item) end}

local function partName(part) return tostring(Safe.call(part, "getType") or "") end
BandagePractice.partName = partName

local function parts(player)
    local list = {}
    local all = Safe.call(Safe.call(player, "getBodyDamage"), "getBodyParts")
    for index = 0, all and Num.of(Safe.call(all, "size"), 0) - 1 or -1 do list[#list + 1] = all:get(index) end
    return list
end
BandagePractice.parts = parts

function BandagePractice.part(player, name)
    for _, part in ipairs(parts(player)) do if partName(part) == name then return part end end
end

-- Healthy parts whose latch is set: each pays the 5 XP once.
function BandagePractice.paying(player)
    local list = {}
    for _, part in ipairs(parts(player)) do
        if Safe.call(part, "isGetBandageXp") == true and FirstAid.healthy(part) then list[#list + 1] = part end
    end
    return list
end

-- The plainest first: rags before bandages, a sterile one last.
local function grade(item) return (Safe.call(item, "isAlcoholic") == true and 10 or 0) + Num.of(Safe.call(item, "getBandagePower"), 0) end

-- Spare dressings carried, as carried rows: one already in the main inventory first (the one brought out for the last part), then
-- the plainest.
function BandagePractice.spares(player)
    local rows, items, byItem = {}, {}, {}
    local inventory = player:getInventory()
    -- The main inventory's first, so that the spare beyond the last five is the one already out of its bag.
    for _, main in ipairs({true, false}) do
        for _, entry in ipairs(Chores.carried(player).items) do
            if (entry.holder == inventory) == main and BandagePractice.dressing(entry.item) and not Chores.inUse(entry.item) then
                items[#items + 1] = entry.item
                byItem[entry.item] = entry
            end
        end
    end
    for _, item in ipairs(Chores.surplus(player, items)) do rows[#rows + 1] = byItem[item] end
    Sort.sort(rows, function(a, b)
        local mainA, mainB = a.holder == inventory, b.holder == inventory
        if mainA ~= mainB then return mainA end
        return grade(a.item) < grade(b.item)
    end)
    return rows
end

-- The practice dressings still on (parts this practice bandaged that are bandaged now).
function BandagePractice.left(player, record)
    local list = {}
    for name in pairs(record and record.bandage or {}) do
        local part = BandagePractice.part(player, name)
        if part and Safe.call(part, "bandaged") == true then list[#list + 1] = part end
    end
    table.sort(list, function(a, b) return partName(a) < partName(b) end)
    return list
end

local function label(part) return FirstAid.partName(part) end

function BandagePractice.choose(ctx)
    local player = ctx.player
    local record = Receipt.get(player, BandagePractice.id)
    if record and record.glass then return nil, "The glass loop round comes first" end
    -- A dressing it put on comes off again even after the setting was turned off.
    local on = BandagePractice.left(player, record)[1]
    if on then
        return {kind = "unbandage", part = on, name = partName(on), label = "Taking the practice dressing off: " .. label(on), gather = {}}
    end
    if not Options.bandagePractice() then return nil end
    -- A dressing left on a part whose wound has healed (the game has set its latch again) comes off first, so the part can pay.
    for _, part in ipairs(parts(player)) do
        if FirstAid.healedUnder(part) and Num.of(Safe.call(part, "getStitchTime"), 0) <= 0 and Safe.call(part, "isGetBandageXp") == true
                and not (require("SecondNature/Autopilot/GlassLoop").round(player) and require("SecondNature/Autopilot/GlassLoop").isFoot(part)) then
            return {kind = "unbandage", part = part, name = partName(part), label = "Taking the dressing off the healed part: " .. label(part), gather = {}}
        end
    end
    local part = BandagePractice.paying(player)[1]
    if not part then return nil, "No healthy body part pays bandage XP now (the game pays once a part, again after a wound there heals)" end
    local spare = BandagePractice.spares(player)[1]
    if not spare then return nil, "No spare bandage or rag carried (favourites and the last five of a kind are kept)" end
    return {kind = "bandage", part = part, name = partName(part), fullType = Safe.call(spare.item, "getFullType"),
        label = "Bandaging for practice: " .. label(part),
        gather = Chores.gather(player, {spare}, "practice-dressing")}
end

-- The dressing of that kind in the main inventory that may be used (gathered there just before).
local function dressingIn(player, fullType)
    local items = player:getInventory():getItems()
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        if Safe.call(item, "getFullType") == fullType and BandagePractice.dressing(item) and not Chores.inUse(item) then return item end
    end
end

function BandagePractice.step(ctx, setup)
    local player, part = ctx.player, setup.part
    if setup.kind == "unbandage" then
        local function off() return Safe.call(part, "bandaged") ~= true end
        return {phase = "firstaid-bandage", message = setup.label .. ".", unitMs = 6000,
            queue = function() ISTimedActionQueue.add(ISApplyBandage:new(player, player, nil, part, false)) end,
            progress = function() return off() and 1 or 0 end,
            -- The XP is the dressing going on; taking it off is no unit of its own.
            units = function() return 0 end,
            done = function()
                local record = Receipt.get(player, BandagePractice.id)
                if off() and record and record.bandage then
                    record.bandage[setup.name] = nil
                    Receipt.save(player, BandagePractice.id, record)
                end
            end,
            settled = function() return off(), "the dressing did not come off" end}
    end
    local function on() return Safe.call(part, "bandaged") == true end
    return {phase = "firstaid-bandage", message = setup.label .. ".", unitMs = 6000,
        queue = function()
            local item = dressingIn(player, setup.fullType)
            if item and not on() then ISTimedActionQueue.add(ISApplyBandage:new(player, player, item, part, true)) end
        end,
        progress = function() return on() and 1 or 0 end,
        units = function() return on() and 1 or 0 end,
        settled = function() return on(), "the dressing did not go on" end}
end

-- The receipt: which parts carry a practice dressing, written before it goes on.
function BandagePractice.capture(record, setup)
    if setup.kind ~= "bandage" then return record end
    record = record or {v = 1}
    record.bandage = record.bandage or {}
    record.bandage[setup.name] = true
    return record
end

-- One practice dressing off at a time, the Runner's way.
function BandagePractice.restore(ctx, record)
    local player = ctx.player
    local part = BandagePractice.left(player, record)[1]
    if not part then return nil end
    return {phase = "firstaid-restore", key = "bandage:" .. partName(part), kind = "bandage",
        message = "Taking the practice dressing off: " .. label(part) .. ".",
        queue = function() ISTimedActionQueue.add(ISApplyBandage:new(player, player, nil, part, false)) end}
end

return BandagePractice
