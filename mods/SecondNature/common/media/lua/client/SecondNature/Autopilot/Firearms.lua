-- Reloading's kit: what to look for, the three ways to train it, what each costs and pays,
-- the receipt of how every gun and magazine started, and the steps that put them back.
-- Nothing here queues anything by itself: the Runner asks for a step and queues it.
--
-- The game, in short (ISLoadBulletsInMagazine, ISInsertMagazine, ISReloadWeaponAction, ISRackFirearm):
--   * XP comes from loading a round into a magazine (below level 5: 4 at 1 in 2; from 5: 1 at 1 in 5),
--     inserting a magazine (below 5: 4 always; from 5: 1 at 1 in 3) and loading a loose-round gun
--     (the same as inserting). Unloading, ejecting and racking pay nothing.
--   * Loading stops when the magazine is full or the MAIN inventory holds no more rounds of the type.
--   * Ejecting and unloading make new items of the same type; the chambered round stays until a rack.
--   * Inserting racks (chambers a round, may jam) only when no round is chambered and the magazine
--     holds at least one shot: so a loaded magazine in an unchambered gun is never touched.
local Wants = require "SecondNature/Core/Items/Wants"
local Find = require "SecondNature/Core/Items/Find"
local Grid = require "SecondNature/Autopilot/Grid"
local Chores = require "SecondNature/Autopilot/Chores"
local Safe = require "SecondNature/Core/Lang/Safe"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Num = require "SecondNature/Core/Lang/Num"

local Firearms = {}
Firearms.id = "reloading"
Firearms.perk = "Reloading"

-- ------------------------------------------------------------------ reading items

-- A method's answer, or nil: never throws, whatever the item is.

local function weapon(item) return item ~= nil and instanceof(item, "HandWeapon") end

-- "Base.Bullets9mm" for a gun or magazine, the item the game loads into it.
function Firearms.ammoKey(item)
    local ammo = Safe.call(item, "getAmmoType")
    local key = ammo and Safe.call(ammo, "getItemKey")
    return type(key) == "string" and key ~= "" and key or nil
end

function Firearms.isGun(item)
    return weapon(item) and Safe.call(item, "isRanged") == true and Firearms.ammoKey(item) ~= nil
end

function Firearms.isMagazine(item)
    return item ~= nil and not weapon(item) and Num.of(Safe.call(item, "getMaxAmmo"), 0) > 0 and Firearms.ammoKey(item) ~= nil
end

function Firearms.magazineType(gun)
    local kind = Safe.call(gun, "getMagazineType")
    return type(kind) == "string" and kind ~= "" and kind or nil
end

-- Fed by a magazine, or loaded a round at a time (revolver, shotgun, bolt action).
function Firearms.fed(gun) return Firearms.magazineType(gun) ~= nil end

local function displayName(item)
    local name = Safe.call(item, "getDisplayName")
    return type(name) == "string" and name or "firearm"
end

local function typeName(fullType)
    local name = type(getItemDisplayName) == "function" and getItemDisplayName(fullType)
    return type(name) == "string" and name ~= "" and name or tostring(fullType)
end

-- The numbers the rules read off a gun, as plain data.
function Firearms.gunState(gun)
    return {id = Chores.idOf(gun), type = Safe.call(gun, "getFullType"), key = Firearms.ammoKey(gun), fed = Firearms.fed(gun),
        magType = Firearms.magazineType(gun), clip = Safe.call(gun, "isContainsClip") == true,
        count = Num.of(Safe.call(gun, "getCurrentAmmoCount"), 0), max = Num.of(Safe.call(gun, "getMaxAmmo"), 0),
        chambered = Safe.call(gun, "isRoundChambered") == true, jammed = Safe.call(gun, "isJammed") == true,
        hasChamber = Safe.call(gun, "haveChamber") == true, perShot = math.max(1, Num.of(Safe.call(gun, "getAmmoPerShoot"), 0))}
end

-- The rack-free rule: seating a magazine does not rack when a round is chambered already,
-- or the magazine holds less than one shot (ISInsertMagazine: it racks only if neither).
function Firearms.quiet(state, magazineCount)
    return state.chambered == true or magazineCount < state.perShot
end

-- ------------------------------------------------------------------ wants

local function magazineMatches(fullType)
    return function(_, item) return Firearms.isMagazine(item) and (not fullType or Safe.call(item, "getFullType") == fullType) end
end

Wants.define{id = "gun", label = "a firearm", match = function(_, item) return Firearms.isGun(item) end}
Wants.family("gun", function(fullType)
    return {label = "a " .. typeName(fullType), match = function(_, item) return Firearms.isGun(item) and Safe.call(item, "getFullType") == fullType end}
end)
-- A magazine is stock: ISInsertMagazine takes the item away and ISEjectMagazine makes a new one.
Wants.define{id = "magazine", label = "a magazine", stock = true, match = magazineMatches(nil)}
Wants.family("magazine", function(fullType)
    return {label = "a " .. typeName(fullType), stock = true, match = magazineMatches(fullType)}
end)
-- The very item a player chose from a shelf: found by its id.
Wants.family("item", function(id)
    return {label = "the item you chose", match = function(_, item) return tostring(Safe.call(item, "getID")) == tostring(id) end}
end)
Wants.family("rounds", function(key)
    return {label = "rounds of " .. typeName(key), bulk = true, match = function(_, item)
        return Safe.call(item, "getFullType") == key and not weapon(item) and not Firearms.isMagazine(item)
    end}
end)

-- ------------------------------------------------------------------ rules read from the game

-- Speed is 0.8 + 0.1 x level - 0.05 x panic (ISReloadWeaponAction.setReloadSpeed); a round takes
-- 500 ms to load at speed 1, an unload the same, an insert 1500, an eject 1200, a loose round 833.
function Firearms.speed(level, panic)
    return 0.8 + 0.1 * level - 0.05 * (panic or 0)
end

-- Chance and size of an XP award per unit, as the game's animation events roll it
-- (a round into a magazine; a magazine inserted; a round into a loose-round gun).
function Firearms.odds(method, level)
    local low = level < 5
    if method == "fill" then return low and 1 / 2 or 1 / 5, low and 4 or 1 end
    return low and 1 or 1 / 3, low and 4 or 1
end

-- Raw XP and milliseconds a unit takes at this level, from the game's timings: what to expect
-- before anything is measured. A unit is a round (fill, loose) or an insert and an eject (insert).
function Firearms.seed(method, level, panic)
    local speed = Firearms.speed(level, panic)
    local chance, xp = Firearms.odds(method, level)
    local ms = method == "fill" and 1000 / speed or method == "insert" and 2700 / speed or 1333 / speed
    return {xp = chance * xp, ms = ms}
end

-- ------------------------------------------------------------------ the survey

-- What the survivor carries that Reloading can use: guns, magazines, and the rounds of every
-- type they take, with where each lies. Hands, hotbar and bags are all read; nothing is moved.
function Firearms.survey(player)
    local inventory = player:getInventory()
    local found = {guns = {}, mags = {}, rounds = {}, bags = {}, primary = Safe.call(player, "getPrimaryHandItem"),
        secondary = Safe.call(player, "getSecondaryHandItem"), items = {}}
    local seen, budget = {}, 4096
    local function walk(container, depth)
        if not container or seen[container] or depth > 6 then return end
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
                    found.bags[#found.bags + 1] = {item = item, container = inner}
                    walk(inner, depth + 1)
                end
            end
        end
    end
    walk(inventory, 0)
    local keys = {}
    for _, entry in ipairs(found.items) do
        local item = entry.item
        if Firearms.isGun(item) then
            local state = Firearms.gunState(item)
            state.item, state.holder, state.inMain = item, entry.holder, entry.holder == inventory
            local slot = Safe.call(item, "getAttachedSlot")
            state.attached = type(slot) == "number" and slot or -1
            found.guns[#found.guns + 1] = state
            keys[state.key] = true
        elseif Firearms.isMagazine(item) then
            local key = Firearms.ammoKey(item)
            found.mags[#found.mags + 1] = {id = Chores.idOf(item), item = item, holder = entry.holder, inMain = entry.holder == inventory,
                type = Safe.call(item, "getFullType"), key = key, count = Num.of(Safe.call(item, "getCurrentAmmoCount"), 0),
                max = Num.of(Safe.call(item, "getMaxAmmo"), 0), favorite = Grid.favorite(item)}
            keys[key] = true
        end
    end
    for key in pairs(keys) do found.rounds[key] = {total = 0, main = 0, groups = {}, byHolder = {}} end
    for _, entry in ipairs(found.items) do
        local item = entry.item
        local record = found.rounds[Safe.call(item, "getFullType")]
        if record and not weapon(item) and not Firearms.isMagazine(item) and not Grid.favorite(item) then
            record.total = record.total + 1
            if entry.holder == inventory then record.main = record.main + 1 end
            local group = record.byHolder[entry.holder]
            if not group then
                group = {container = entry.holder, items = {}}
                record.byHolder[entry.holder], record.groups[#record.groups + 1] = group, group
            end
            group.items[#group.items + 1] = item
        end
    end
    return found
end

local function roundsOf(survey, key) return survey.rounds[key] or {total = 0, main = 0, groups = {}, byHolder = {}} end

-- Entries that bring `short` rounds of a key into the main inventory from the carried bags
-- that hold them (the stock loan machinery moves them and puts them back).
local function bringRounds(survey, inventory, key, short)
    local entries = {}
    for _, group in ipairs(roundsOf(survey, key).groups) do
        if short <= 0 then break end
        if group.container ~= inventory then
            local items = {}
            for _, item in ipairs(group.items) do
                if #items < short then items[#items + 1] = item end
            end
            entries[#entries + 1] = {item = items[1], items = items, count = #items, container = group.container,
                owned = true, want = "rounds:" .. key}
            short = short - #items
        end
    end
    return entries, short
end

Firearms.bringRounds = bringRounds
Firearms.roundsOf = roundsOf

-- ------------------------------------------------------------------ choosing

local function pinned(ctx) return ctx.plan and ctx.plan.pin or {} end

local function inventoryOf(ctx) return ctx.player:getInventory() end

local function survey(ctx)
    ctx.cache = ctx.cache or {}
    ctx.cache.survey = ctx.cache.survey or Firearms.survey(ctx.player)
    return ctx.cache.survey
end

-- A pin names an item by id while that item is carried; once it is not (still on a shelf, or after a
-- load, which keeps only the type) any item of its type stands for it.
local function pinHeld(s, pin)
    for _, gun in ipairs(s.guns) do if pin.gunId and gun.id == pin.gunId then return true end end
    for _, mag in ipairs(s.mags) do if pin.magazineId and mag.id == pin.magazineId then return true end end
    return false
end

local function gunAllowed(ctx, gun)
    local pin = pinned(ctx)
    if pin.gunId or pin.gunType then
        -- The item itself, carried or not: another of its type does not stand in for it until it is known to be gone.
        if pin.gunId and not pin.lost then return gun.id == pin.gunId end
        return gun.type == pin.gunType
    end
    if pin.magazineId or pin.magazineType then return false end
    return true
end

local function magazineAllowed(ctx, mag, s)
    local pin = pinned(ctx)
    if pin.magazineId or pin.magazineType then
        if pin.magazineId and not pin.lost then return mag.id == pin.magazineId end
        return mag.type == pin.magazineType
    end
    if pin.gunId or pin.gunType then
        for _, gun in ipairs(s.guns) do
            if (pin.gunId and not pin.lost and gun.id == pin.gunId) or ((not pin.gunId or pin.lost) and gun.type == pin.gunType) then
                return gun.magType == mag.type
            end
        end
        return false
    end
    return true
end

-- Up to this many rounds are loaded in one go; a magazine can hold more than the survivor has.
local function usable(rounds, held, max)
    return math.min(max, rounds + held)
end

-- What each method needs the Runner to fetch when nothing carried will do: a want id, and why.
function Firearms.need(ctx)
    local s = survey(ctx)
    local pin = pinned(ctx)
    -- What the player pinned from a shelf is fetched first: by its type.
    local pinType = pin.gunType or pin.magazineType
    if pinType then
        local held = false
        for _, gun in ipairs(s.guns) do
            if pin.gunType and ((pin.gunId and not pin.lost and gun.id == pin.gunId) or ((not pin.gunId or pin.lost) and gun.type == pin.gunType)) then held = true end
        end
        for _, mag in ipairs(s.mags) do
            if pin.magazineType and ((pin.magazineId and not pin.lost and mag.id == pin.magazineId) or ((not pin.magazineId or pin.lost) and mag.type == pin.magazineType)) then held = true end
        end
        if not held then
            -- Fetched as the very item (by its id) while that can be hoped for, else by type.
            local id = pin.gunId or pin.magazineId
            local want = (id and not pin.lost) and ("item:" .. tostring(id)) or ((pin.gunType and "gun:" or "magazine:") .. pinType)
            return want, "Needs the " .. typeName(pinType) .. " you chose"
        end
    end
    -- What one gun or magazine can take of a type: no more than that is fetched.
    local function capacity(key)
        local best = 0
        for _, gun in ipairs(s.guns) do if gun.key == key and gunAllowed(ctx, gun) then best = math.max(best, gun.max) end end
        for _, mag in ipairs(s.mags) do if mag.key == key and magazineAllowed(ctx, mag, s) then best = math.max(best, mag.max) end end
        return best > 0 and best or nil
    end
    local function missingRounds(key, what)
        return "rounds:" .. key, "Needs " .. what .. ": none carried (it looks in nearby containers when it can)", capacity(key)
    end
    for _, gun in ipairs(s.guns) do
        if gunAllowed(ctx, gun) then
            local rounds = roundsOf(s, gun.key)
            if not gun.fed then
                if rounds.total + gun.count < 1 then return missingRounds(gun.key, "rounds for the " .. typeName(gun.type)) end
            else
                local haveMag = gun.clip
                for _, mag in ipairs(s.mags) do if mag.type == gun.magType then haveMag = true end end
                if not haveMag then return "magazine:" .. gun.magType, "Needs a magazine for the " .. typeName(gun.type) end
                if rounds.total < 1 then return missingRounds(gun.key, "rounds or a loaded magazine") end
            end
        end
    end
    for _, mag in ipairs(s.mags) do
        if magazineAllowed(ctx, mag, s) and roundsOf(s, mag.key).total + mag.count < 1 then
            return missingRounds(mag.key, "rounds for the " .. typeName(mag.type))
        end
    end
    if not pin.gunId and not pin.magazineId and #s.guns == 0 and #s.mags == 0 then
        -- Nothing carried at all: a gun (revolver, shotgun) or a magazine may be what is on the shelf; ask for each in turn.
        local plan = ctx.plan or {}
        plan.flip = (plan.flip or 0) + 1
        return plan.flip % 2 == 0 and "gun" or "magazine", "Needs a firearm or magazine, and matching rounds"
    end
    return nil, "Needs a firearm or magazine with rounds"
end

local function fillLabel(mag) return "Fill and empty the " .. typeName(mag.type) end

-- fill: load a magazine until it is full or the rounds are out, then unload it. A spare
-- magazine first, so no gun is touched; a seated one only when seating it again cannot rack.
function Firearms.fillSetup(ctx)
    local s, inventory = survey(ctx), inventoryOf(ctx)
    local best
    local function consider(candidate)
        candidate.amount = usable(candidate.loose, candidate.held, candidate.max)
        if candidate.amount < 1 then return end
        local score = (candidate.seated and 0 or 1000000) + candidate.amount * 100 + (candidate.inMain and 10 or 0)
        if not best or score > best.score then candidate.score, best = score, candidate end
    end
    for _, mag in ipairs(s.mags) do
        if magazineAllowed(ctx, mag, s) and not mag.favorite then
            consider({mag = mag, key = mag.key, held = mag.count, max = mag.max, inMain = mag.inMain,
                loose = roundsOf(s, mag.key).total, label = fillLabel(mag)})
        end
    end
    for _, gun in ipairs(s.guns) do
        if gunAllowed(ctx, gun) and gun.fed and gun.clip and Firearms.quiet(gun, gun.count) then
            consider({gun = gun, seated = true, key = gun.key, held = gun.count, max = gun.max, inMain = gun.inMain,
                loose = roundsOf(s, gun.key).total, label = "Fill and empty the magazine in the " .. typeName(gun.type)})
        end
    end
    if not best then return nil, "no magazine with rounds it may take out" end
    local setup = {method = "fill", key = best.key, mag = best.mag and best.mag.item, gun = best.gun and best.gun.item,
        seated = best.seated, rounds = best.amount, amount = best.amount, label = best.label, gather = {}}
    local rounds = roundsOf(s, best.key)
    local short = best.amount - best.held - rounds.main
    setup.gather = bringRounds(s, inventory, best.key, short)
    if best.mag and not best.mag.inMain then
        setup.gather[#setup.gather + 1] = {item = best.mag.item, items = {best.mag.item}, count = 1,
            container = best.mag.holder, owned = true, want = "magazine:" .. best.mag.type}
    end
    if best.gun and not best.gun.inMain then
        setup.gather[#setup.gather + 1] = {item = best.gun.item, items = {best.gun.item}, count = 1,
            container = best.gun.holder, owned = true, want = "gun"}
    end
    setup.perUnit = best.amount
    return setup
end

-- loose: load a gun with no magazine until it is full or the rounds are out, then unload it.
function Firearms.looseSetup(ctx)
    local s, inventory = survey(ctx), inventoryOf(ctx)
    local best, refused
    for _, gun in ipairs(s.guns) do
        -- ISReloadWeaponAction racks a gun with a chamber as soon as the rounds run out, so loading one that is not
        -- chambered chambers a round: a tube that held rounds with an empty chamber cannot be put back. Refused
        -- for that gun, before anything changes.
        if gunAllowed(ctx, gun) and not gun.fed and not gun.jammed and gun.max > 0 and gun.hasChamber and not gun.chambered and gun.count > 0 then
            refused = "the " .. typeName(gun.type) .. " has rounds in the tube and none chambered: loading it would chamber one, which cannot be undone"
        elseif gunAllowed(ctx, gun) and not gun.fed and not gun.jammed and gun.max > 0 then
            local rounds = roundsOf(s, gun.key)
            local amount = usable(rounds.total, gun.count, gun.max)
            if amount >= 1 and (not best or amount > best.amount) then best = {gun = gun, amount = amount, rounds = rounds} end
        end
    end
    if not best then return nil, refused or "no gun that takes loose rounds, with rounds for it" end
    local setup = {method = "loose", key = best.gun.key, gun = best.gun.item, amount = best.amount, rounds = best.amount,
        label = "Load and unload the " .. typeName(best.gun.type), perUnit = best.amount}
    setup.gather = bringRounds(s, inventory, best.gun.key, best.amount - best.gun.count - best.rounds.main)
    if not best.gun.inMain then
        setup.gather[#setup.gather + 1] = {item = best.gun.item, items = {best.gun.item}, count = 1,
            container = best.gun.holder, owned = true, want = "gun"}
    end
    return setup
end

-- insert: eject a magazine and seat it again, over and over; no round is touched. Only where
-- seating cannot rack, which is what keeps a loaded magazine in an unchambered gun untouched.
function Firearms.insertSetup(ctx)
    local s, inventory = survey(ctx), inventoryOf(ctx)
    local why = "no magazine-fed gun with a magazine that seats without racking"
    for _, gun in ipairs(s.guns) do
        if gunAllowed(ctx, gun) and gun.fed and not gun.jammed then
            if gun.clip then
                if Firearms.quiet(gun, gun.count) then
                    local setup = {method = "insert", key = gun.key, gun = gun.item, count = gun.count, seated = true, rounds = 0,
                        label = "Insert and eject the magazine in the " .. typeName(gun.type), gather = {}, perUnit = 1}
                    if not gun.inMain then
                        setup.gather[1] = {item = gun.item, items = {gun.item}, count = 1, container = gun.holder, owned = true, want = "gun"}
                    end
                    return setup
                end
                why = "the magazine in the " .. typeName(gun.type) .. " is loaded and the gun is not chambered: seating it would rack"
            else
                for _, mag in ipairs(s.mags) do
                    if mag.type == gun.magType and not mag.favorite and magazineAllowed(ctx, mag, s)
                            and Firearms.quiet(gun, mag.count) then
                        local setup = {method = "insert", key = gun.key, gun = gun.item, mag = mag.item, count = mag.count, rounds = 0,
                            label = "Insert and eject the " .. typeName(mag.type), gather = {}, perUnit = 1}
                        if not mag.inMain then
                            setup.gather[#setup.gather + 1] = {item = mag.item, items = {mag.item}, count = 1, container = mag.holder,
                                owned = true, want = "magazine:" .. mag.type}
                        end
                        if not gun.inMain then
                            setup.gather[#setup.gather + 1] = {item = gun.item, items = {gun.item}, count = 1,
                                container = gun.holder, owned = true, want = "gun"}
                        end
                        return setup
                    end
                end
                why = "the magazines for the " .. typeName(gun.type) .. " are loaded and the gun is not chambered: seating one would rack"
            end
        end
    end
    return nil, why
end

-- ------------------------------------------------------------------ the work steps

local function perBatch(unitMs)
    if isClient() then return 1 end
    return math.max(1, math.min(40, math.ceil(15000 / math.max(1, unitMs))))
end

local function equip(player, gun)
    if Safe.call(player, "getPrimaryHandItem") ~= gun then
        ISInventoryPaneContextMenu.equipWeapon(gun, true, false, player:getPlayerNum())
    end
end

local function inMain(player, item) return item:getContainer() == player:getInventory() end

local function seedMs(method, ctx) return Firearms.seed(method, ctx.level or 0, ctx.panic or 0).ms end

-- The insert set: eject, then seat, again and again. Each seat needs the magazine the eject just
-- made, so every turn is queued when the one before it ends (the game's own
-- ISTimedActionQueue.queueActions does this for its reload key). The magazine seated is the one
-- chosen (first turn) or the one the eject just made (the new item that was not in the inventory
-- before it), never another that happens to hold the same count: a favourite is never consumed.
-- adopt(action) makes an action the plan's own, so Stop and care breaks reach it; false when
-- the batch is gone, and then the chain ends.
local function magazineIds(inventory, magType)
    local ids, list = {}, inventory:getItems()
    for index = 0, list:size() - 1 do
        local item = list:get(index)
        if Firearms.isMagazine(item) and Safe.call(item, "getFullType") == magType then ids[Chores.idOf(item)] = true end
    end
    return ids
end

local function chainNext(character, adopt, fn, ...)
    local queued = ISQueueActionsAction:new(character, fn, ...)
    if adopt and not adopt(queued) then return false end
    ISTimedActionQueue.add(queued)
    return true
end

local function insertChain(character, adopt, gun, count, remaining, tally)
    if remaining <= 0 then return end
    -- A chain whose actions the game keeps taking off the queue unperformed would never end: it is cut off.
    tally.turns = (tally.turns or 0) + 1
    if tally.turns > (tally.limit or 40) then return end
    if tally.mayContinue and not tally.mayContinue() then return end
    local magType = Firearms.magazineType(gun)
    local inventory = character:getInventory()
    if Safe.call(gun, "isContainsClip") == true then
        -- Before the eject: what magazines of the type there are, so the new one can be told apart.
        tally.known = magazineIds(inventory, magType)
        local eject = ISEjectMagazine:new(character, gun)
        if adopt and not adopt(eject) then return end
        ISTimedActionQueue.add(eject)
        chainNext(character, adopt, insertChain, adopt, gun, count, remaining, tally)
        return
    end
    local mag
    if tally.first then
        mag = tally.first
        tally.first = nil
        if mag:getContainer() ~= inventory then mag = nil end
    elseif tally.known then
        local list = inventory:getItems()
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if Firearms.isMagazine(item) and Safe.call(item, "getFullType") == magType and not tally.known[Chores.idOf(item)]
                    and Num.of(Safe.call(item, "getCurrentAmmoCount"), 0) == count then
                mag = item
                break
            end
        end
    end
    -- Seating must still not rack, or this turn is not taken.
    if not mag or not Firearms.quiet(Firearms.gunState(gun), count) then return end
    local seat = ISInsertMagazine:new(character, gun, mag)
    local perform = seat.perform
    seat.perform = function(self, ...)
        tally.n = tally.n + 1
        return perform(self, ...)
    end
    if adopt and not adopt(seat) then return end
    ISTimedActionQueue.add(seat)
    -- The next eject makes the next magazine; it is told apart from these.
    tally.known = magazineIds(inventory, magType)
    tally.known[Chores.idOf(mag)] = true
    chainNext(character, adopt, insertChain, adopt, gun, count, remaining - 1, tally)
end

-- step(ctx, setup) is what to queue next and how to read it: phase and message for the
-- Log, queue() to queue it, progress() the number that changes while it works, unitMs the
-- usual time between changes, units() what has been done so far (rounds loaded, magazines
-- seated), and settled(before) whether the world shows the step did what it set out to.
-- The magazine seated in a gun comes out first, so that it can be trained like a spare. The
-- game makes a new item of the same type with the same count; the receipt has the count.
function Firearms.ejectStep(ctx, setup)
    local player, gun = ctx.player, setup.gun
    return {phase = "reloading", message = "Taking the magazine out of the " .. typeName(Safe.call(gun, "getFullType")) .. ".",
        unitMs = 1500 / Firearms.speed(ctx.level or 0, 0),
        queue = function()
            if not inMain(player, gun) then ISInventoryPaneContextMenu.transferIfNeeded(player, gun) end
            equip(player, gun)
            ISTimedActionQueue.add(ISEjectMagazine:new(player, gun))
        end,
        progress = function() return Safe.call(gun, "isContainsClip") == true and 0 or 1 end,
        units = function() return 0 end,
        settled = function() return Safe.call(gun, "isContainsClip") ~= true, "the magazine did not come out" end}
end

function Firearms.fillStep(ctx, setup)
    if setup.seated then return Firearms.ejectStep(ctx, setup) end
    local player = ctx.player
    local mag = setup.mag
    local unitMs = seedMs("fill", ctx)
    local sets = perBatch(unitMs * setup.amount)
    local loaded, last = 0, nil
    local function count() return mag and Num.of(Safe.call(mag, "getCurrentAmmoCount"), 0) or 0 end
    local function total()
        local sum = count()
        local list = player:getInventory():getItems()
        for index = 0, list:size() - 1 do
            if list:get(index):getFullType() == setup.key and not weapon(list:get(index)) then sum = sum + 1 end
        end
        return sum
    end
    local before = total()
    return {phase = "reloading", message = setup.label .. ".", unitMs = unitMs,
        queue = function()
            if not inMain(player, mag) then ISInventoryPaneContextMenu.transferIfNeeded(player, mag) end
            if count() > 0 then ISTimedActionQueue.add(ISUnloadBulletsFromMagazine:new(player, mag)) end
            for _ = 1, sets do
                ISTimedActionQueue.add(ISLoadBulletsInMagazine:new(player, mag, setup.amount))
                ISTimedActionQueue.add(ISUnloadBulletsFromMagazine:new(player, mag))
            end
        end,
        progress = function() return count() end,
        -- Rounds loaded: every rise of the magazine's count seen while it ran.
        sample = function(value)
            if last and value > last then loaded = loaded + (value - last) end
            last = value
        end,
        units = function() return loaded end,
        settled = function()
            -- Rounds are neither made nor lost, and some were loaded.
            return total() == before and loaded > 0, loaded > 0 and "rounds were lost" or "the magazine stopped filling"
        end}
end

function Firearms.looseStep(ctx, setup)
    local player, gun = ctx.player, setup.gun
    local unitMs = seedMs("loose", ctx)
    local sets = perBatch(unitMs * setup.amount)
    -- A double barrel loads both shells on one XP roll (ISReloadWeaponAction, insert-all): a load is the unit, not a round.
    local together = Safe.call(gun, "isInsertAllBulletsReload") == true
    local loaded, last = 0, nil
    local function count() return Num.of(Safe.call(gun, "getCurrentAmmoCount"), 0) end
    local function total()
        local sum = count()
        local list = player:getInventory():getItems()
        for index = 0, list:size() - 1 do
            if list:get(index):getFullType() == setup.key and not weapon(list:get(index)) then sum = sum + 1 end
        end
        return sum
    end
    local before = total()
    return {phase = "reloading", message = setup.label .. ".", unitMs = unitMs,
        queue = function()
            if not inMain(player, gun) then ISInventoryPaneContextMenu.transferIfNeeded(player, gun) end
            equip(player, gun)
            if count() > 0 then ISTimedActionQueue.add(ISUnloadBulletsFromFirearm:new(player, gun)) end
            for _ = 1, sets do
                ISTimedActionQueue.add(ISReloadWeaponAction:new(player, gun))
                ISTimedActionQueue.add(ISUnloadBulletsFromFirearm:new(player, gun))
            end
        end,
        progress = function() return count() end,
        sample = function(value)
            if last and value > last then loaded = loaded + (together and 1 or (value - last)) end
            last = value
        end,
        units = function() return loaded end,
        settled = function()
            local state = Firearms.gunState(gun)
            if state.jammed then return false, "the " .. typeName(state.type) .. " jammed" end
            return total() == before and loaded > 0, loaded > 0 and "rounds were lost" or "the gun stopped loading"
        end}
end

function Firearms.insertStep(ctx, setup)
    local player, gun = ctx.player, setup.gun
    local unitMs = seedMs("insert", ctx)
    local tally = {n = 0}
    -- On a client a batch is five turns, not one: the 1.35 s opening after every batch is 46% of a single 1.6 s turn.
    local sets = isClient() and 5 or math.max(1, math.min(40, math.ceil(15000 / unitMs)))
    local function clip() return Safe.call(gun, "isContainsClip") == true and 1 or 0 end
    return {phase = "reloading", message = setup.label .. ".", unitMs = unitMs,
        queue = function()
            if setup.mag and not inMain(player, setup.mag) then ISInventoryPaneContextMenu.transferIfNeeded(player, setup.mag) end
            equip(player, gun)
            tally.first, tally.known, tally.turns, tally.limit = setup.mag, nil, 0, sets * 2 + 4
            tally.mayContinue = ctx.mayContinue
            chainNext(player, ctx.adopt, insertChain, ctx.adopt, gun, setup.count, sets, tally)
        end,
        progress = function() return tally.n * 2 + clip() end,
        units = function() return tally.n end,
        settled = function()
            return tally.n >= 1, tally.n < 1 and "the magazine would not seat" or nil
        end}
end

-- ------------------------------------------------------------------ the receipt

local function gunRecord(state, item)
    local record = {id = state.id, type = state.type, fed = state.fed, key = state.key, clip = state.clip, count = state.count,
        chambered = state.chambered, jammed = state.jammed, hasChamber = state.hasChamber, perShot = state.perShot,
        max = state.max, magType = state.magType}
    if state.clip then record.clipType, record.clipCount = state.magType, state.count end
    if state.attached and state.attached >= 0 and item then
        record.attached = {index = state.attached, slot = Safe.call(item, "getAttachedToModel"), type = Safe.call(item, "getAttachedSlotType")}
    end
    return record
end

local function findById(list, id)
    for _, entry in ipairs(list) do if entry.id == id then return entry end end
end

-- How everything started, before the first thing changes: hands; the gun (magazine seated,
-- count, chambered, jammed, where it hung); every magazine of the type with its count; the
-- rounds in the main inventory and elsewhere carried. Called before each work batch with
-- what is already written, and adds what is new.
function Firearms.capture(ctx, setup, previous)
    local player = ctx.player
    local s = survey(ctx)
    local record = previous or {v = 1, startedAt = ctx.now, guns = {}, mags = {}, keys = {}, rounds = {}}
    if not record.hands then
        record.hands = {primary = Chores.idOf(s.primary), secondary = Chores.idOf(s.secondary)}
    end
    for _, gun in ipairs(s.guns) do
        local relevant = setup.gun and Chores.idOf(setup.gun) == gun.id
        if relevant and not findById(record.guns, gun.id) then record.guns[#record.guns + 1] = gunRecord(gun, gun.item) end
    end
    -- A magazine that joined the plan after its calibre was captured (borrowed for "Train with this") is captured when it
    -- arrives, as it is then, so that it goes back with its rounds. One the practice itself made (an eject's) never is.
    if setup.key and record.keys[setup.key] and ctx.state then
        local known = {}
        for _, mag in ipairs(record.mags) do known[mag.id] = true end
        for _, mag in ipairs(s.mags) do
            if mag.key == setup.key and not mag.favorite and not known[mag.id] then
                -- Joined: borrowed for the plan, or the one the player picked and pinned with "Train Reloading with this".
                local joined = ctx.plan and ctx.plan.pin and ctx.plan.pin.magazineId == mag.id
                for _, loan in ipairs(ctx.state.loans or {}) do
                    for _, id in ipairs(loan.ids or {}) do
                        if id == mag.id then joined = true end
                    end
                end
                if joined then
                    record.mags[#record.mags + 1] = {id = mag.id, type = mag.type, count = mag.count, max = mag.max, key = mag.key}
                    if record.totals and record.totals[setup.key] then
                        record.totals[setup.key].sum = record.totals[setup.key].sum + mag.count
                    end
                    known[mag.id] = true
                end
            end
        end
    end
    if setup.key and not record.keys[setup.key] then
        record.keys[setup.key] = true
        local total = 0
        for _, mag in ipairs(s.mags) do
            if mag.key == setup.key then
                total = total + mag.count
                -- A favourite is never touched: it is not a target and never seated.
                if not mag.favorite then
                    record.mags[#record.mags + 1] = {id = mag.id, type = mag.type, count = mag.count, max = mag.max, key = mag.key}
                end
            end
        end
        local rounds = roundsOf(s, setup.key)
        record.rounds[setup.key] = {main = rounds.main, carried = rounds.total - rounds.main}
        -- Every round of the type there is: loose, in magazines, in the guns' tubes and chambers. A jam drops one.
        local guns = {}
        for _, gun in ipairs(s.guns) do
            if gun.key == setup.key then
                guns[#guns + 1] = gun.id
                total = total + gun.count + (gun.chambered and 1 or 0)
            end
        end
        record.totals = record.totals or {}
        record.totals[setup.key] = {sum = total + rounds.total, guns = guns}
    end
    -- The bag that surplus rounds are set in while a magazine is loaded to an exact count.
    if not record.parkBag then
        for _, bag in ipairs(s.bags) do
            if bag.container:getOutermostContainer() == player:getInventory() then
                record.parkBag = Chores.idOf(bag.item)
                break
            end
        end
    end
    record.parked, record.parks = record.parked or {}, record.parks or {}
    return record
end

-- ------------------------------------------------------------------ the restore planner

-- What is true now, as plain data, for the planner: every gun the receipt names, every magazine
-- of its types, loose rounds, hands.
function Firearms.live(player, record)
    local s = Firearms.survey(player)
    local live = {guns = {}, mags = {}, rounds = {}, allGuns = {}, truncated = s.truncated,
        hands = {primary = Chores.idOf(s.primary), secondary = Chores.idOf(s.secondary)}}
    for _, now in ipairs(s.guns) do
        live.allGuns[#live.allGuns + 1] = {id = now.id, key = now.key, count = now.count, chambered = now.chambered}
    end
    for _, gun in ipairs(record.guns or {}) do
        for _, now in ipairs(s.guns) do
            if now.id == gun.id then
                live.guns[#live.guns + 1] = {id = now.id, ref = now.item, clip = now.clip, clipCount = now.clip and now.count or 0,
                    count = now.count, chambered = now.chambered, jammed = now.jammed, perShot = now.perShot, fed = now.fed,
                    hasChamber = now.hasChamber, max = now.max, inMain = now.inMain, magType = now.magType, attached = now.attached}
            end
        end
    end
    for _, mag in ipairs(s.mags) do
        if record.keys and record.keys[mag.key] then
            live.mags[#live.mags + 1] = {id = mag.id, ref = mag.item, type = mag.type, key = mag.key, count = mag.count,
                max = mag.max, inMain = mag.inMain, favorite = mag.favorite}
        end
    end
    for key in pairs(record.keys or {}) do
        local rounds = roundsOf(s, key)
        live.rounds[key] = {main = rounds.main, total = rounds.total}
        live.rounds[key].items = {}
        for _, group in ipairs(rounds.groups) do
            for _, item in ipairs(group.items) do
                live.rounds[key].items[#live.rounds[key].items + 1] = {ref = item, inMain = group.container == player:getInventory(), holder = group.container}
            end
        end
    end
    for _, bag in ipairs(s.bags) do
        if Chores.idOf(bag.item) == record.parkBag then live.parkBag = bag.container end
    end
    -- What was set aside, found where it was put, calibre by calibre: by the ids written down, never the square's or
    -- the bag's own.
    live.parkedHere, live.floor = {}, {}
    for key, park in pairs(record.parks or {}) do
        local aside = {}
        for _, id in ipairs(park.ids or {}) do aside[id] = true end
        local here = {}
        live.parkedHere[key] = here
        if park.where == "bag" and live.parkBag then
            for _, entry in ipairs(live.rounds[key] and live.rounds[key].items or {}) do
                if entry.holder == live.parkBag and aside[Chores.idOf(entry.ref)] then here[#here + 1] = entry end
            end
        elseif park.where == "floor" then
            -- Every drop wrote down its own square: a pile each, however far apart an interruption left them. Only what
            -- lies within reach now can be picked up; reachable is false while any pile is out of it.
            live.floor[key] = {reachable = true}
            local cell = getCell()
            for _, pile in ipairs(park.piles or {}) do
                local square = cell and cell:getGridSquare(pile.x, pile.y, pile.z)
                if square and Find.reach(player, square) then
                    local objects = Safe.call(square, "getWorldObjects")
                    for index = 0, objects and objects:size() - 1 or -1 do
                        local object = objects:get(index)
                        local item = object and Safe.call(object, "getItem")
                        if item and aside[Chores.idOf(item)] then here[#here + 1] = {ref = item, world = object} end
                    end
                else
                    live.floor[key].reachable = false
                end
            end
            local weight = 0
            for _, entry in ipairs(here) do weight = weight + (tonumber(Safe.call(entry.ref, "getActualWeight")) or 0) end
            live.floor[key].fits = require("SecondNature/Core/Items/Capacity").fits(player, weight) == true
        end
    end
    return live
end

-- The magazines whose count is not what it started as. Targets are the starting counts of the magazines of
-- each type that are within reach now (the one that sat in a gun included); a magazine left in a bag
-- was never touched and is its own target; one seated and right needs nothing. What is left over, in
-- the main inventory, is what has to change: {targets = {type = {...}}, free = {...}}.
local function matchMagazines(record, live, gunLive)
    local targets, byId = {}, {}
    for _, mag in ipairs(live.mags) do byId[mag.id] = mag end
    for _, mag in ipairs(record.mags or {}) do
        local now = byId[mag.id]
        if not (now and not now.inMain) then
            targets[mag.type] = targets[mag.type] or {}
            local list = targets[mag.type]
            list[#list + 1] = {count = mag.count, max = mag.max, id = mag.id}
        end
    end
    for _, start in ipairs(record.guns) do
        if start.fed and start.clip then
            targets[start.clipType] = targets[start.clipType] or {}
            local list = targets[start.clipType]
            local now = gunLive(start.id)
            if not (now and now.clip and now.clipCount == start.clipCount) then
                list[#list + 1] = {count = start.clipCount, max = start.max, seated = start.id}
            end
        end
    end
    local free, seats = {}, {}
    for _, mag in ipairs(live.mags) do
        if mag.inMain and not mag.favorite then free[#free + 1] = mag end
    end
    local present = {}
    for _, mag in ipairs(free) do present[mag.id] = true end
    for kind, list in pairs(targets) do
        local left = {}
        for _, target in ipairs(list) do
            local matched
            for index, mag in ipairs(free) do
                if mag.type == kind and mag.count == target.count then
                    -- An item still there answers for its own count; only one that is gone (a seated magazine
                    -- comes back as a new item) is matched by count alone.
                    if mag.id == target.id then matched = index; break end
                    if not (target.id and present[target.id]) and not matched then matched = index end
                end
            end
            if matched then
                -- The one that answers for the seated magazine is the one to seat: never another that has its own target.
                if target.seated then seats[target.seated] = free[matched] end
                table.remove(free, matched)
            else left[#left + 1] = target end
        end
        targets[kind] = left
    end
    return targets, free, seats
end

-- The next thing that puts the start state back, or nil when it is back. Pure: a receipt and
-- what is true now in, a step out ({kind, ...}); the Runner turns it into actions and asks
-- again. The order is the one the design fixes: unjam, take out a wrong magazine, give every
-- magazine its count, seat the original, loose guns, set parked rounds back, hands.
-- options.quick: only the steps that finish in a second or two and make no noise.
function Firearms.plan(record, live, options)
    options = options or {}
    local quick = options.quick == true
    local done = options.done or {}
    local function gunLive(id) return findById(live.guns, id) end
    -- A gun the receipt names that cannot be found is said, not passed over as restored.
    if not quick then
        for _, start in ipairs(record.guns) do
            if not gunLive(start.id) then
                return {kind = "short", why = "the " .. typeName(start.type) .. " is not in the inventory"
                    .. (live.truncated and " (too much is carried to look through it all)" or "")}
            end
        end
    end
    -- 2. A gun that was not jammed is not. A loose-round gun gives up its tube first: the game's rack drops the
    -- jammed round and chambers another from a loaded tube.
    if not quick then
        for _, start in ipairs(record.guns) do
            local now = gunLive(start.id)
            if now and now.jammed and not start.jammed then
                if not start.fed and now.count > 0 then
                    return {kind = "unload-gun", gun = now.ref, key = "unload-gun:" .. start.id}
                end
                return {kind = "rack", gun = now.ref, why = "unjam", key = "rack:" .. start.id}
            end
        end
        -- 3. A magazine in the gun that is not the original.
        for _, start in ipairs(record.guns) do
            local now = gunLive(start.id)
            if now and start.fed and now.clip then
                local original = start.clip and now.clipCount == start.clipCount
                -- With the counts given up on, the magazine seated stays if it is the right kind: ejecting it only to seat
                -- it again would never end.
                if options.skipCounts and start.clip and now.magType == start.clipType then original = true end
                if not original then return {kind = "eject", gun = now.ref, key = "eject:" .. start.id} end
            end
        end
    end
    if quick then
        -- In place: a magazine goes back in the gun, the one that held its count if there is one, else the fullest
        -- that seats without racking (the full restore sets its count right afterwards).
        for _, start in ipairs(record.guns) do
            local now = gunLive(start.id)
            if now and start.fed and start.clip and not now.clip then
                local best
                local recorded = {}
                for _, own in ipairs(record.mags or {}) do recorded[own.id] = true end
                for _, mag in ipairs(live.mags) do
                    if mag.inMain and not mag.favorite and mag.type == start.clipType and Firearms.quiet(now, mag.count) then
                        -- One the practice made (an eject's new magazine) before one the survivor already had.
                        local fresh, exact = not recorded[mag.id], mag.count == start.clipCount
                        local score = (fresh and 2000 or 0) + (exact and 1000 or 0) + mag.count
                        if not best or score > best.score then best = {mag = mag, score = score} end
                    end
                end
                if best then return {kind = "insert", gun = now.ref, mag = best.mag.ref, key = "insert:" .. start.id} end
            end
        end
        return nil
    end
    -- 4. Every magazine has its starting count.
    local targets, free, seats = matchMagazines(record, live, gunLive)
    local skipCounts = options.skipCounts == true
    local rounds = function(key) return live.rounds[key] or {main = 0, total = 0, items = {}} end
    -- Carrying back what was set aside: it waits when the floor it lies on is out of reach, and takes only the rounds
    -- written down. nil when none of them can be found any more.
    live.parkedHere, live.floor = live.parkedHere or {}, live.floor or {}
    local function unparkOrWait(key)
        local park = record.parks and record.parks[key]
        local here = live.parkedHere[key] or {}
        local floor = live.floor[key]
        local out = park and park.where == "floor" and not (floor and floor.reachable)
        if #here == 0 then
            if out and (record.parked[key] or 0) > 0 then
                return {kind = "wait", why = "waiting to be next to the " .. (record.parked[key] or 0) .. " rounds set down", key = "wait:" .. key}
            end
            return nil
        end
        -- Picked up from the floor only when they fit (the game's pick-up refuses otherwise). Not waited for: they stay where they
        -- were placed (placed items are not cleaned up), and the card says so.
        if floor and floor.fits == false then
            return {kind = "short", why = "no room in your inventory for the " .. #here .. " rounds set down; they stay where they were placed",
                key = "short:" .. key}
        end
        return {kind = "unpark", key = key, count = #here, roundsKey = "unpark:" .. key .. ":" .. #here}
    end
    for type, list in pairs(skipCounts and {} or targets) do
        for _, target in ipairs(list) do
            for index, mag in ipairs(free) do
                if mag.type == type then
                    if mag.count > target.count then
                        return {kind = "unload-mag", mag = mag.ref, key = "unload:" .. mag.id}
                    end
                    local need = target.count - mag.count
                    local supply = rounds(mag.key)
                    if need > 0 and need ~= (target.max or 0) - mag.count then
                        -- Exactly this many in the main inventory, the rest set aside.
                        if supply.main > need then
                            return {kind = "park", key = mag.key, count = supply.main - need, roundsKey = "park:" .. mag.key .. ":" .. (supply.main - need)}
                        end
                        if supply.main < need then
                            local back = (record.parked[mag.key] or 0) > 0 and unparkOrWait(mag.key)
                            if back then return back end
                            return {kind = "short", why = "not enough rounds to give " .. typeName(mag.type) .. " back its " .. target.count}
                        end
                    elseif need > 0 and supply.main < need then
                        local back = (record.parked[mag.key] or 0) > 0 and unparkOrWait(mag.key)
                            if back then return back end
                        return {kind = "short", why = "not enough rounds to fill " .. typeName(mag.type)}
                    end
                    if need > 0 then return {kind = "load-mag", mag = mag.ref, amount = need, key = "load:" .. mag.id .. ":" .. target.count} end
                end
            end
        end
    end
    -- 5. A gun that held a magazine holds one again, with its count: the one the matching assigned to it (never a
    -- spare that has a target of its own). If the counts could not be put right, the fullest that seats quietly.
    for _, start in ipairs(record.guns) do
        local now = gunLive(start.id)
        if now and start.fed and start.clip and not now.clip then
            local pick = seats[start.id]
            if not pick and skipCounts then
                for _, mag in ipairs(live.mags) do
                    if mag.inMain and not mag.favorite and mag.type == start.clipType and Firearms.quiet(now, mag.count)
                            and (not pick or mag.count > pick.count) then pick = mag end
                end
            end
            if pick then return {kind = "insert", gun = now.ref, mag = pick.ref, key = "insert:" .. start.id} end
            return {kind = "short", why = "no " .. typeName(start.clipType) .. " with " .. start.clipCount .. " rounds to seat again"}
        end
    end
    -- 6. A loose-round gun: unload the tube, clear a chambered round that was not there, load the count.
    for _, start in ipairs(record.guns) do
        local now = gunLive(start.id)
        if now and not start.fed then
            -- (With the counts given up on, a gun holding more than it started with is left: unloading it only to load it
            -- again would never end.)
            if (now.count > start.count and not skipCounts) or (now.chambered and not start.chambered and now.count > 0) then
                return {kind = "unload-gun", gun = now.ref, key = "unload-gun:" .. start.id}
            end
            if now.chambered and not start.chambered then return {kind = "rack", gun = now.ref, why = "clear", key = "clear:" .. start.id} end
            if skipCounts then
                -- counts could not be put right: the rest of the restore goes on without them
            elseif now.count < start.count and now.hasChamber and not start.chambered then
                -- The game's load racks a gun with a chamber when the rounds run out: this start state cannot be made again.
                return {kind = "short", why = "the " .. typeName(start.type) .. " cannot be loaded to its old count without chambering a round"}
            end
            if now.count < start.count and skipCounts and not (now.hasChamber and not start.chambered)
                    and rounds(start.key).main > 0 then
                -- Counts given up on, but never leave the gun emptier than it started when its rounds are at hand: the
                -- game's load takes what there is, up to the gun's own capacity.
                return {kind = "load-gun", gun = now.ref, amount = start.count - now.count, key = "load-gun:" .. start.id .. ":" .. start.count}
            end
            if now.count < start.count and not skipCounts then
                local need = start.count - now.count
                local supply = rounds(start.key)
                if need ~= (start.max - now.count) then
                    if supply.main > need then return {kind = "park", key = start.key, count = supply.main - need, roundsKey = "park:" .. start.key .. ":" .. (supply.main - need)} end
                    if supply.main < need then
                        local back = (record.parked[start.key] or 0) > 0 and unparkOrWait(start.key)
                        if back then return back end
                        return {kind = "short", why = "not enough rounds to load the " .. typeName(start.type) .. " as it was"}
                    end
                elseif supply.main < need then
                    local back = (record.parked[start.key] or 0) > 0 and unparkOrWait(start.key)
                        if back then return back end
                    return {kind = "short", why = "not enough rounds to load the " .. typeName(start.type)}
                end
                return {kind = "load-gun", gun = now.ref, amount = need, key = "load-gun:" .. start.id .. ":" .. start.count}
            end
        end
    end
    -- 7. Rounds set aside are carried back.
    for key, count in pairs(record.parked or {}) do
        if count > 0 then
            local back = unparkOrWait(key)
            if back then return back end
        end
    end
    -- 8. Hands, then the hotbar. The game's equip puts away whatever was in the other hand, so both are read.
    local hands = record.hands
    if hands then
        local two = hands.primary ~= nil and hands.primary ~= false and hands.primary == hands.secondary
        local havePrimary, haveSecondary = live.hands.primary or false, live.hands.secondary or false
        if two then
            if havePrimary ~= hands.primary or haveSecondary ~= hands.primary then
                return {kind = "hands", hand = "primary", item = hands.primary, two = true, current = havePrimary, key = "hands:two:" .. tostring(hands.primary)}
            end
        else
            if havePrimary ~= (hands.primary or false) then
                return {kind = "hands", hand = "primary", item = hands.primary or false, current = havePrimary, key = "hands:primary:" .. tostring(hands.primary)}
            end
            if haveSecondary ~= (hands.secondary or false) then
                return {kind = "hands", hand = "secondary", item = hands.secondary or false, current = haveSecondary, key = "hands:secondary:" .. tostring(hands.secondary)}
            end
        end
        for _, start in ipairs(record.guns) do
            local now = gunLive(start.id)
            if now and start.attached and now.inMain and havePrimary ~= start.id and (now.attached or -1) < 0 then
                return {kind = "attach", gun = now.ref, attached = start.attached, key = "attach:" .. start.id}
            end
        end
    end
    return nil
end

-- ------------------------------------------------------------------ restore actions

local function transferRounds(player, entries, destination, count, from)
    local moved, sent = 0, {}
    for _, entry in ipairs(entries) do
        if moved >= count then break end
        if entry.holder == from then
            local action = Transfer.move(player, entry.ref, entry.holder, destination)
            if not action.ignoreAction then
                ISTimedActionQueue.add(action)
                sent[#sent + 1] = Chores.idOf(entry.ref)
                moved = moved + 1
            end
        end
    end
    return sent
end

-- Set down on the floor beside the survivor, one item at a time (the game's own drop, Core/Items/Transfer: a placement would need the square beside the survivor's).
local function dropRounds(player, entries, count, from)
    local square = player:getSquare()
    local moved, sent = 0, {}
    for _, entry in ipairs(entries) do
        if moved >= count then break end
        if entry.holder == from then
            local action = Transfer.drop(player, entry.ref, square, 0.5, 0.5, 0, 0)
            if not action.ignoreAction then
                ISTimedActionQueue.add(action)
                sent[#sent + 1] = Chores.idOf(entry.ref)
                moved = moved + 1
            end
        end
    end
    return sent
end

-- The ids of everything loose in the main inventory, by one pass.
local function mainIds(player)
    local ids, list = {}, player:getInventory():getItems()
    for index = 0, list:size() - 1 do ids[Chores.idOf(list:get(index))] = list:get(index) end
    return ids
end

local function itemById(player, id)
    for _, entry in ipairs(Firearms.survey(player).items) do
        if Chores.idOf(entry.item) == id then return entry.item end
    end
end

-- The step as a Runner step: phase, message, queue() and a key that names it, so one that
-- keeps coming back unchanged can be given up on.
function Firearms.restoreStep(ctx, record, options)
    local player = ctx.player
    -- What an interrupted park left in the world is counted first.
    Firearms.reconcile(player, record)
    local live = Firearms.live(player, record)
    local step = Firearms.plan(record, live, options)
    if not step then return nil end
    local result = {phase = "reloading-restore", key = step.key or step.roundsKey or step.kind, kind = step.kind, once = step.once}
    local inventory = player:getInventory()
    if step.kind == "short" then
        result.message, result.blocked = step.why, step.why
        return result
    end
    if step.kind == "wait" then
        result.message, result.wait = step.why, true
        return result
    end
    local function gunReady(gun)
        if not inMain(player, gun) then ISInventoryPaneContextMenu.transferIfNeeded(player, gun) end
        equip(player, gun)
    end
    if step.kind == "rack" then
        result.message = step.why == "unjam" and "Clearing a jam." or "Clearing the chamber."
        result.queue = function() gunReady(step.gun); ISTimedActionQueue.add(ISRackFirearm:new(player, step.gun)) end
    elseif step.kind == "eject" then
        result.message = "Taking out the magazine that was not in the gun."
        result.queue = function() gunReady(step.gun); ISTimedActionQueue.add(ISEjectMagazine:new(player, step.gun)) end
    elseif step.kind == "insert" then
        result.message = "Putting the original magazine back in the gun."
        result.queue = function() gunReady(step.gun); ISTimedActionQueue.add(ISInsertMagazine:new(player, step.gun, step.mag)) end
    elseif step.kind == "unload-mag" then
        result.message = "Emptying a magazine to load it again."
        result.queue = function() ISTimedActionQueue.add(ISUnloadBulletsFromMagazine:new(player, step.mag)) end
    elseif step.kind == "load-mag" then
        result.message = "Loading a magazine back to its starting count."
        result.queue = function() ISTimedActionQueue.add(ISLoadBulletsInMagazine:new(player, step.mag, step.amount)) end
    elseif step.kind == "unload-gun" then
        result.message = "Unloading the gun."
        result.queue = function() gunReady(step.gun); ISTimedActionQueue.add(ISUnloadBulletsFromFirearm:new(player, step.gun)) end
    elseif step.kind == "load-gun" then
        result.message = "Loading the gun back to its starting count."
        result.queue = function() gunReady(step.gun); ISTimedActionQueue.add(ISReloadWeaponAction:new(player, step.gun)) end
    elseif step.kind == "park" then
        -- A bag if one is carried, else the floor beside the survivor, written down in the receipt.
        local existing = record.parks and record.parks[step.key]
        local where = existing and existing.where or (live.parkBag and "bag" or "floor")
        result.message = "Setting the extra rounds aside to load an exact count."
        result.park = {key = step.key, count = step.count, where = where}
        result.queue = function()
            local items = {}
            for _, entry in ipairs(live.rounds[step.key].items) do
                if entry.inMain then items[#items + 1] = entry end
            end
            record.parks = record.parks or {}
            local park = record.parks[step.key]
            if not park then park = {where = where, ids = {}}; record.parks[step.key] = park end
            if park.where == "bag" then
                result.sent = transferRounds(player, items, live.parkBag, step.count, inventory)
            else
                local square = player:getSquare()
                result.sent = dropRounds(player, items, step.count, inventory)
                -- This drop's own square: an interrupted one followed by a step to the next tile leaves two piles.
                park.piles = park.piles or {}
                park.piles[#park.piles + 1] = {x = square:getX(), y = square:getY(), z = square:getZ()}
            end
            -- Written down before it happens, and saved with the receipt by the Runner: a quit in the middle
            -- finds out afterwards, from where those very rounds are, how many were set aside.
            for _, id in ipairs(result.sent) do park.ids[#park.ids + 1] = id end
            record.parked = record.parked or {}
            record.parked[step.key] = #park.ids
        end
    elseif step.kind == "unpark" then
        result.message = "Carrying the rounds set aside back."
        result.unpark = {key = step.key}
        result.queue = function()
            -- Only the rounds that were set aside, found by their ids; the game's own pick-up for what lies on the floor
            -- (a dropped item has no container to transfer from).
            local sent, moved = {}, 0
            for _, entry in ipairs((live.parkedHere or {})[step.key] or {}) do
                if moved >= (step.count or math.huge) then break end
                if entry.world then
                    ISTimedActionQueue.add(Transfer.grab(player, entry.ref, entry.world, 50))
                    sent[#sent + 1] = Chores.idOf(entry.ref)
                    moved = moved + 1
                else
                    local action = Transfer.move(player, entry.ref, entry.holder, inventory)
                    if not action.ignoreAction then
                        ISTimedActionQueue.add(action)
                        sent[#sent + 1] = Chores.idOf(entry.ref)
                        moved = moved + 1
                    end
                end
            end
            result.sent = sent
        end
    elseif step.kind == "hands" then
        result.message = "Holding what you held before."
        result.queue = function()
            if step.item then
                local item = itemById(player, step.item)
                if item then
                    ISInventoryPaneContextMenu.equipWeapon(item, step.hand == "primary", step.two == true, player:getPlayerNum())
                end
            else
                local current = step.current and itemById(player, step.current)
                if current then ISTimedActionQueue.add(ISUnequipAction:new(player, current, 50)) end
            end
        end
    elseif step.kind == "attach" then
        result.message = "Hanging the gun back where it was."
        result.queue = function()
            -- As the hotbar's own menu calls it: the slot's definition, and the model the item hangs as in that slot.
            local hotbar = type(getPlayerHotbar) == "function" and getPlayerHotbar(player:getPlayerNum())
            local slot = hotbar and hotbar.availableSlot and hotbar.availableSlot[step.attached.index]
            local def = slot and slot.def
            local model = def and def.attachments and def.attachments[Safe.call(step.gun, "getAttachmentType")]
            if hotbar and def and model then
                pcall(function() hotbar:attachItem(step.gun, model, step.attached.index, def, true) end)
            end
        end
    end
    return result
end

-- What is still set aside is the rounds written down as parked that are not back in the main inventory: counted
-- from where they are, so a quit in the middle of setting them aside or carrying them back changes nothing.
function Firearms.reconcile(player, record)
    if not record.parks then return end
    local ids = mainIds(player)
    record.parked = record.parked or {}
    for key, park in pairs(record.parks) do
        local aside = {}
        for _, id in ipairs(park.ids or {}) do
            if not ids[id] then aside[#aside + 1] = id end
        end
        park.ids = aside
        record.parked[key] = #aside
        if #aside == 0 then record.parks[key] = nil end
    end
end

function Firearms.settleRestore(ctx, record, step)
    if step.park or step.unpark then Firearms.reconcile(ctx.player, record) end
end

-- What came out, in words, for the card: how the guns and magazines ended against how they started.
function Firearms.differences(record, live)
    local notes = {}
    for _, start in ipairs(record.guns or {}) do
        local now = findById(live.guns, start.id)
        if now then
            local name = typeName(start.type)
            if start.fed then
                local clipNow = now.clip and now.clipCount or false
                local clipThen = start.clip and start.clipCount or false
                if clipNow ~= clipThen then
                    notes[#notes + 1] = "The " .. name .. " holds " .. (clipNow and (clipNow .. " rounds") or "no magazine")
                        .. " now; it held " .. (clipThen and (clipThen .. " rounds") or "no magazine") .. "."
                end
            elseif now.count ~= start.count then
                notes[#notes + 1] = "The " .. name .. " holds " .. now.count .. " rounds now; it held " .. start.count .. "."
            end
            if now.chambered ~= start.chambered then
                notes[#notes + 1] = "The " .. name .. " is " .. (now.chambered and "chambered now; it was not." or "not chambered now; it was.")
            end
            if now.jammed and not start.jammed then notes[#notes + 1] = "The " .. name .. " is jammed." end
        end
    end
    local targets, free = matchMagazines(record, live, function(id) return findById(live.guns, id) end)
    for kind, list in pairs(targets) do
        for _, target in ipairs(list) do
            if not target.seated then
                notes[#notes + 1] = "A " .. typeName(kind) .. " should hold " .. target.count .. " rounds."
            end
        end
    end
    for key, count in pairs(record.parked or {}) do
        if count > 0 then notes[#notes + 1] = count .. " rounds of " .. typeName(key) .. " set aside could not be brought back." end
    end
    -- Every round of a type is counted at the end as at the start: the game's rack drops the round it clears from a jam.
    -- Rounds set down on the floor are counted too; those in a bag are already among the carried.
    for key, start in pairs(record.totals or {}) do
        local now = 0
        for _, mag in ipairs(live.mags) do if mag.key == key then now = now + mag.count end end
        for _, gun in ipairs(live.allGuns or {}) do
            for _, id in ipairs(start.guns or {}) do
                if id == gun.id then now = now + gun.count + (gun.chambered and 1 or 0) end
            end
        end
        now = now + (live.rounds[key] and live.rounds[key].total or 0)
        local park = record.parks and record.parks[key]
        if park and park.where == "floor" then now = now + #(park.ids or {}) end
        if now < start.sum then
            notes[#notes + 1] = (start.sum - now) .. " round" .. (start.sum - now == 1 and "" or "s") .. " of " .. typeName(key)
                .. " " .. (start.sum - now == 1 and "is" or "are") .. " missing (clearing a jam drops the round)."
        end
    end
    return notes
end

-- ------------------------------------------------------------------ the item menu

-- "Train Reloading with this" on a gun or magazine: what the menu offers for an item, or nil.
function Firearms.menu(player, item)
    if Firearms.isGun(item) then
        return {title = "Train Reloading with this", pin = {gunId = Chores.idOf(item), gunType = Safe.call(item, "getFullType")}, item = item}
    end
    if Firearms.isMagazine(item) then
        return {title = "Train Reloading with this", pin = {magazineId = Chores.idOf(item), magazineType = Safe.call(item, "getFullType")}, item = item}
    end
end

Firearms.typeName = typeName
Firearms.displayName = displayName

return Firearms
