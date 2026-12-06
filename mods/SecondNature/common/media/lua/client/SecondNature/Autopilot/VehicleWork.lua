-- Mechanics: trained by taking parts off a car the player designated and putting every one back. Only parts whose chance of
-- success is at least the lowest the player allows (Options.minChance: 100% by default) are touched, from the game's own
-- VehicleUtils.calculateInstallationSuccess (the number the mechanics window shows), and only while they would still pay XP:
-- the game awards a part's XP once for each part item, vehicle and operation in 24 game hours (IsoPlayer.addMechanicsItem).
--
-- Below 100% a roll can fail (ISUninstallVehiclePart:complete, ISInstallVehiclePart:complete): a failed removal leaves the part
-- on and takes 5 to 9 condition off it, a failed refit leaves the part in the inventory and, as often as the chance to fail,
-- takes 5 to 9 off it; each pays 1 XP and files nothing for the 24 hours. A removal that failed so is not counted against the
-- part, and a refit is tried until the part is back on (its restore step allows enough tries for one in a thousand to fail).
--
-- A part at 0% that the game repairs only while it is fitted (the hood, trunk lid and trunk: repairMechanic in their templates,
-- with a fix for their item) is left on (Options.keepBroken): off the car at 0% the inventory's repair menu refuses it as broken.
-- With Options.repairFirst it is repaired once first, with the game's own fix (ISFixVehiclePartAction, from the mechanics window's
-- menu, ISInventoryPaneContextMenu.onFix), when the fixer's skills are met and its items are spare beyond the last five.
--
-- A part that would not fit on the survivor (room, or past getMaxWeight) has bags set down beside the survivor first (Carry),
-- picked up again once every part is back.
--
-- The work is the stock menu's: ISVehiclePartMenu.onUninstallPart and onInstallPart queue the game's own walk, tools, hood and
-- timed actions, so a server rebuilds them as it does for the mechanics window. A unit of work takes a part off (with the part it
-- needs off first: a brake needs its tyre off); the receipt names what came off, and the plan's restore puts it back after each
-- unit, after a stop, after danger and after a load.
--
--   The game's record of those 24 hours is the player's `mechanicsItem` map. addMechanicsItem fills it only where the game
--   itself awards the XP (single player and a server), so a client's own map stays empty: the survivor keeps a mirror of
--   what it did (State), and a part counts as worked when either says so.
local Carry = require "SecondNature/Autopilot/Carry"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Find = require "SecondNature/Core/Items/Find"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Chores = require "SecondNature/Autopilot/Chores"
local Grid = require "SecondNature/Autopilot/Grid"
local Exercise = require "SecondNature/Autopilot/Exercise"
local Outdoors = require "SecondNature/Autopilot/Outdoors"
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"
-- The settings, read when asked (a lighter module that only lists the activities never loads Options with them).
local Options = setmetatable({}, {__index = function(_, key) return require("SecondNature/Autopilot/Options")[key] end})

local VehicleWork = {}
VehicleWork.key = Keys.Mechanics
VehicleWork.dayMs = 86400000
-- Another player this close to the car (tiles) keeps the survivor from working on it.
VehicleWork.nearTiles = 12
-- The survey reads every part of a car through the game's own tests; it is kept this long (ms).
VehicleWork.surveyMs = 4000
-- A tick of a timed action in ms, and the walk and the hood a unit adds (only for ranking and the stall budget).
VehicleWork.tickMs, VehicleWork.walkMs = 33, 4000

local function now() return getTimestampMs() end

-- ------------------------------------------------------------------ what the survivor keeps

local function data(player)
    local saved = player:getModData()[VehicleWork.key]
    if type(saved) ~= "table" then saved = {} end
    if type(saved.keys) ~= "table" then saved.keys = {} end
    return saved
end
local function write(player, saved) State.set(player, "Mechanics", saved) end

-- The game's clock, as the game keeps its 24 hours by (the calendar's milliseconds).
local function gameMs()
    return Num.of(Safe.read(function() return getGameTime():getCalender():getTimeInMillis() end)) or now()
end

-- The key the game files an operation under: the part item's id, the car's mechanical id, then 0 (off) or 1 (on).
function VehicleWork.keyOf(item, vehicle, suffix)
    return tostring(Num.of(Safe.call(item, "getID"), 0)) .. tostring(Num.of(Safe.call(vehicle, "getMechanicalID"), 0)) .. suffix
end

-- How long (game milliseconds) the game will still call this operation worked, or nil when it would pay now.
local function lockedMs(player, key, at)
    local game = Safe.call(player, "getMechanicsItem", key)
    local latest = game and Num.of(game, 0) or 0
    local mine = data(player).keys[key]
    if type(mine) == "number" and mine > latest then latest = mine end
    if latest <= 0 then return nil end
    local left = latest + VehicleWork.dayMs - (at or gameMs())
    -- The game frees an operation once the clock is past its record by a day (updateMechanicsItems: after, not at, 86400000 ms).
    return left >= 0 and left or nil
end
VehicleWork.lockedMs = lockedMs

-- Written down once an operation is done, whether or not it paid: the game files it either way.
function VehicleWork.remember(player, item, vehicle, suffix)
    local saved, at = data(player), gameMs()
    for key, when in pairs(saved.keys) do
        if type(when) ~= "number" or at > when + VehicleWork.dayMs then saved.keys[key] = nil end
    end
    saved.keys[VehicleWork.keyOf(item, vehicle, suffix)] = at
    write(player, saved)
    VehicleWork.seen = nil
end

-- ------------------------------------------------------------------ the designated car

function VehicleWork.designated(player)
    local car = data(player).car
    return type(car) == "table" and car.id and car or nil
end

local function nameOf(vehicle)
    local script = Safe.call(vehicle, "getScript")
    local model = script and (Safe.call(script, "getCarModelName") or Safe.call(script, "getName"))
    local text = model and type(getTextOrNull) == "function" and getTextOrNull("IGUI_VehicleName" .. tostring(model))
    return text or (model and tostring(model)) or "car"
end
VehicleWork.nameOf = nameOf

local function wreck(vehicle)
    local name = tostring(Safe.call(Safe.call(vehicle, "getScript"), "getName") or "")
    return name:find("Burnt", 1, true) ~= nil or name:find("Smashed", 1, true) ~= nil
end

function VehicleWork.designate(player, vehicle)
    local saved = data(player)
    -- The mechanical id is one of 100,000: the key id and the script say it is this car.
    saved.car = {id = Num.of(Safe.call(vehicle, "getMechanicalID"), 0), key = Num.of(Safe.call(vehicle, "getKeyId"), 0), script = tostring(Safe.call(Safe.call(vehicle, "getScript"), "getName") or ""),
        name = nameOf(vehicle)}
    write(player, saved)
    VehicleWork.seen = nil
end

function VehicleWork.forget(player)
    local saved = data(player)
    saved.car = nil
    write(player, saved)
    VehicleWork.seen = nil
end

-- The car a record names (id, key id and script) if it is loaded (the game's own list of loaded cars); nil and why when it is
-- not, or when two loaded cars both fit.
local function byCar(car)
    if type(car) ~= "table" then return nil end
    local found = Outdoors.vehicles(nil, function(vehicle)
        return Num.of(Safe.call(vehicle, "getMechanicalID"), 0) == Num.of(car.id, 0) and Num.of(Safe.call(vehicle, "getKeyId"), 0) == Num.of(car.key, 0)
            and tostring(Safe.call(Safe.call(vehicle, "getScript"), "getName") or "") == tostring(car.script)
    end)
    if #found > 1 then return nil, "More than one loaded car fits the one chosen: choose it again from a spot where only it is loaded." end
    return found[1] and found[1].vehicle or nil
end
VehicleWork.byCar = byCar

function VehicleWork.find(player) return byCar(VehicleWork.designated(player)) end

-- ------------------------------------------------------------------ refusals

local function hasKey(player, vehicle)
    local id = Safe.call(vehicle, "getKeyId")
    local inventory = Safe.call(player, "getInventory")
    return id ~= nil and inventory ~= nil and Safe.call(inventory, "haveThisKeyId", id) ~= nil
end

local function othersNear(player, vehicle) return VehicleWork.near(player, Num.of(Safe.call(vehicle, "getX"), 0), Num.of(Safe.call(vehicle, "getY"), 0)) end

-- Another player within the near distance of a point (the game lists those loaded on a client).
function VehicleWork.near(player, x, y)
    local ok, list = pcall(function() return getOnlinePlayers and getOnlinePlayers() or nil end)
    if not ok or not list then return false end
    for index = 0, Num.of(Safe.call(list, "size"), 0) - 1 do
        local other = Safe.call(list, "get", index)
        if other and other ~= player and Safe.call(other, "isDead") ~= true then
            if Geom.dist2(x, y, Num.of(Safe.call(other, "getX"), 0), Num.of(Safe.call(other, "getY"), 0)) <= VehicleWork.nearTiles * VehicleWork.nearTiles then return true end
        end
    end
    return false
end

-- Why the survivor may not work on this car now, or nil.
function VehicleWork.refusal(player, vehicle)
    if wreck(vehicle) then return "That car is a wreck." end
    if othersNear(player, vehicle) then return "Another player is near the car." end
    local key = hasKey(player, vehicle)
    if Safe.call(vehicle, "isAlarmed") == true and not key then return "The car is alarmed and the survivor has no key to it." end
    -- Locked as the game means it: some part of it wants a key the survivor has not got (VehicleUtils.RequiredKeyNotFound, which
    -- lets anyone in by a door or window that is open, unlocked, broken or missing).
    if not key and VehicleUtils and VehicleUtils.RequiredKeyNotFound then
        for index = 0, Num.of(Safe.call(vehicle, "getPartCount"), 0) - 1 do
            local part = Safe.call(vehicle, "getPartByIndex", index)
            local ok, wanted = pcall(VehicleUtils.RequiredKeyNotFound, part, player)
            if part and ok and wanted then return "The car is locked and the survivor has no key to it." end
        end
    end
    if Safe.call(player, "getVehicle") then return "Get out of the car first." end
    return nil
end

-- ------------------------------------------------------------------ parts

local function chanceOf(player, part, which)
    local tbl = Safe.call(part, "getTable", which)
    if not tbl or not (VehicleUtils and VehicleUtils.calculateInstallationSuccess) then return 0 end
    local ok, success = pcall(VehicleUtils.calculateInstallationSuccess, tbl.skills, player)
    return ok and Num.of(success, 0) or 0
end

-- A part's chance of success: the lower of its two tables (the timed actions roll the install table's for both operations, the
-- mechanics window shows each its own).
function VehicleWork.chance(player, part) return math.min(chanceOf(player, part, "install"), chanceOf(player, part, "uninstall")) end

local function sure(player, part) return VehicleWork.chance(player, part) >= Options.minChance() end

-- A part at 0% that the game repairs only while it is fitted: its script part says repairMechanic and the game has a fix for
-- its item.
local function fixesOf(item)
    if not (item and FixingManager and FixingManager.getFixes) then return nil end
    local ok, list = pcall(FixingManager.getFixes, item)
    return ok and list or nil
end
function VehicleWork.brokenRepairable(part)
    if Num.of(Safe.call(part, "getCondition"), 0) > 0 then return false end
    if Safe.call(Safe.call(part, "getScriptPart"), "isRepairMechanic") ~= true then return false end
    local fixes = fixesOf(Safe.call(part, "getInventoryItem"))
    return fixes ~= nil and Safe.call(fixes, "isEmpty") == false
end

local function installed(vehicle, id)
    local part = type(id) == "string" and Safe.call(vehicle, "getPartById", id) or nil
    return part and Safe.call(part, "getInventoryItem") and part or nil
end

-- The game's own tests of a table's profession, recipes and traits.
local function met(player, tbl)
    if not VehicleUtils then return false end
    for _, row in ipairs({{"testProfession", "professions"}, {"testRecipes", "recipes"}, {"testTraits", "traits"}}) do
        local ok, pass = pcall(VehicleUtils[row[1]], player, tbl[row[2]])
        if not (ok and pass) then return false end
    end
    return true
end

local function partId(part) return tostring(Safe.call(part, "getId") or "") end

-- Mean raw XP of one operation: IsoPlayer.addMechanicsItem rolls from the part's uninstall skill (6 and up 6-13, 4 and up 6-9,
-- 2 and up 4-7, otherwise 4 once in three and 2), whatever the operation.
function VehicleWork.xpOf(part)
    local tbl = Safe.call(part, "getTable", "uninstall")
    local level
    for token in tostring(tbl and tbl.skills or ""):gmatch("[^;]+") do
        if token:find("Mechanics", 1, true) then level = tonumber(token:match(":(%d+)")) or level end
    end
    if not level then return 2 end
    if level >= 6 then return 9.5 end
    if level >= 4 then return 7.5 end
    if level >= 2 then return 5.5 end
    return 8 / 3
end

-- The time of one operation in ms at this level: the game's own (install.time less a fifteenth per level).
local function operationMs(part, level)
    local tbl = Safe.call(part, "getTable", "install")
    local time = tbl and tonumber(tbl.time) or 50
    return (time - level * (time / 15)) * VehicleWork.tickMs
end

-- What a tool row of a part table asks for: {type = full type} or {tags = {tag, ...}}.
local function rowsOf(tbl)
    local rows = {}
    local items = tbl and tbl.items
    if type(items) ~= "table" then return rows end
    for _, key in ipairs(Tables.sortedKeys(items)) do
        local row = items[key]
        if type(row) == "table" then
            local tags = {}
            for tag in tostring(row.tags or ""):gmatch("[^;]+") do tags[#tags + 1] = tag end
            if row.type or #tags > 0 then rows[#rows + 1] = {type = row.type, tags = tags} end
        end
    end
    return rows
end

local function hasTag(item, tag)
    local ok, found = pcall(function() return item:hasTag(ItemTag.get(ResourceLocation.of(tag))) end)
    return ok and found == true
end

local function matches(item, row)
    if row.type and Safe.call(item, "getFullType") == row.type then return true end
    for _, tag in ipairs(row.tags) do if hasTag(item, tag) then return true end end
    return false
end

local function wantOf(row) return "vtool:" .. tostring(row.type or row.tags[1]) end

-- The item a row is met by in what the survivor carries (the main inventory first), and the holder it is in.
local function carriedFor(carried, row)
    local best
    for _, entry in ipairs(carried.items) do
        if Num.of(Safe.call(entry.item, "getCondition"), 0) > 0 and matches(entry.item, row) then
            if entry.holder == carried.inventory then return entry end
            best = best or entry
        end
    end
    return best
end

Wants.family("vtool", function(param)
    local tag = param:find(":", 1, true) ~= nil
    local label = tag and param:gsub("^.-:", "") or (type(getItemNameFromFullType) == "function" and getItemNameFromFullType(param)) or param
    return {label = label, match = function(_, item)
        return Num.of(Safe.call(item, "getCondition"), 0) > 0 and (tag and hasTag(item, param) or Safe.call(item, "getFullType") == param)
    end}
end)

-- The first tool a part's tables ask for that is not carried, as the want that names it.
local function lackOf(carried, part)
    for _, which in ipairs({"uninstall", "install"}) do
        for _, row in ipairs(rowsOf(Safe.call(part, "getTable", which))) do
            if not carriedFor(carried, row) then return wantOf(row) end
        end
    end
end

-- Whether the game lets the part come off: its own test, or, when that says no while a tool is not carried, a tool still to fetch.
local function canUninstall(player, vehicle, part, carried)
    return Safe.call(vehicle, "canUninstallPart", player, part) == true or lackOf(carried, part) ~= nil
end

-- The parts to take off, in order, to work on this one (a brake needs its tyre off); nil when it cannot be done.
local function chainFor(player, vehicle, part, carried)
    local item = Safe.call(part, "getInventoryItem")
    local uninstall, install = Safe.call(part, "getTable", "uninstall"), Safe.call(part, "getTable", "install")
    if not (item and uninstall and install) or not sure(player, part) then return nil end
    -- The game unlocks a door when it is fitted again (Vehicles.InstallComplete.Door): a locked one, hood and trunk too, is left alone.
    local door = Safe.call(part, "getDoor")
    if door and Safe.call(door, "isLocked") == true then return nil end
    local dep = installed(vehicle, uninstall.requireUninstalled)
    local chain = {part}
    if dep then
        -- One level only: the part under it must itself come off at once.
        local under = Safe.call(dep, "getTable", "uninstall")
        if not under or installed(vehicle, under.requireUninstalled) then return nil end
        if not (sure(player, dep) and met(player, uninstall)
                and canUninstall(player, vehicle, dep, carried)) then return nil end
        chain = {dep, part}
    elseif not canUninstall(player, vehicle, part, carried) then
        return nil
    end
    -- And every part can go back, the last taken off first: what it needs in place is in place, and is not a part taken off before it.
    for index, link in ipairs(chain) do
        local tbl = Safe.call(link, "getTable", "install")
        if not tbl or not met(player, tbl) then return nil end
        for id in tostring(tbl.requireInstalled or ""):gmatch("[^;]+") do
            if not installed(vehicle, id) then return nil end
            for before = 1, index - 1 do if partId(chain[before]) == id then return nil end end
        end
    end
    return chain
end

-- ------------------------------------------------------------------ choosing

-- Every part of the car that can be worked now, with what it would pay and how long it takes (its tools are looked for when
-- one is chosen): {chain, xp, ms, name, soonest, items, roomy}, best rate first.
local function surveyNow(player, level, vehicle)
    local units = {}
    local at = gameMs()
    local seen = {}
    local carried = Chores.carried(player)
    for index = 0, Num.of(Safe.call(vehicle, "getPartCount"), 0) - 1 do
        local part = Safe.call(vehicle, "getPartByIndex", index)
        local chain = part and chainFor(player, vehicle, part, carried)
        local signature = chain and (partId(chain[1]) .. ">" .. partId(chain[#chain]))
        if chain and not seen[signature] then
            seen[signature] = true
            local xp, ms, soonest, weight, items, names, chance, broken = 0, VehicleWork.walkMs, nil, 0, {}, {}, 100, nil
            for _, link in ipairs(chain) do
                chance = math.min(chance, VehicleWork.chance(player, link))
                if VehicleWork.brokenRepairable(link) then broken = link end
                local item = Safe.call(link, "getInventoryItem")
                items[#items + 1] = item
                weight = weight + Num.of(Safe.call(item, "getActualWeight"), 0)
                names[#names + 1] = (type(getText) == "function" and getText("IGUI_VehiclePart" .. partId(link))) or partId(link)
                ms = ms + 2 * operationMs(link, level)
                for _, suffix in ipairs({"0", "1"}) do
                    local left = lockedMs(player, VehicleWork.keyOf(item, vehicle, suffix), at)
                    if left then soonest = math.min(soonest or left, left) else xp = xp + VehicleWork.xpOf(link) end
                end
            end
            -- Where a part goes when it is off: the main inventory (the game puts it on the ground when that is full), carried by a
            -- survivor who stays within what they can carry: the game hurts the hands and arms of one well past it (heavy load).
            local roomy = Capacity.fits(player, weight, true)
            units[#units + 1] = {sig = signature, chain = chain, xp = xp, ms = ms, name = table.concat(names, " and "), soonest = soonest, items = items,
                roomy = roomy, weight = weight, chance = chance, broken = broken}
        end
    end
    -- By the XP a unit is expected to pay for its time (below 100% a failure pays next to nothing).
    Sort.sort(units, function(a, b) return a.xp * a.chance / a.ms > b.xp * b.chance / b.ms end)
    return units
end

-- The survey, read once in a few seconds (the game's tests are not free), for a survivor at a level.
function VehicleWork.survey(player, level, vehicle)
    local at = now()
    local seen = VehicleWork.seen
    if seen and seen.player == player and seen.level == level and seen.vehicle == vehicle and at >= seen.at and at - seen.at < VehicleWork.surveyMs then
        return seen.units
    end
    local units = surveyNow(player, level, vehicle)
    VehicleWork.seen = {player = player, level = level, vehicle = vehicle, at = at, units = units}
    return units
end

-- The tools of every table of a unit: those carried in a bag (to bring to the main inventory), and the first one that is not
-- carried at all.
local function toolsFor(player, unit)
    local carried = Chores.carried(player)
    local gather, lack, taken = {}, nil, {}
    for _, link in ipairs(unit.chain) do
        for _, which in ipairs({"uninstall", "install"}) do
            for _, row in ipairs(rowsOf(Safe.call(link, "getTable", which))) do
                local entry = carriedFor(carried, row)
                if not entry then
                    lack = lack or {want = wantOf(row)}
                elseif entry.holder ~= carried.inventory and not taken[Chores.idOf(entry.item)] then
                    taken[Chores.idOf(entry.item)] = true
                    for _, made in ipairs(Chores.gather(player, {entry}, wantOf(row))) do gather[#gather + 1] = made end
                end
            end
        end
    end
    return gather, lack
end

-- ------------------------------------------------------------------ one repair first

-- The full type a fixing row names (the game puts the fixing's module before a bare name, as its repair menu does).
local function fixerType(fixing, row)
    local name = tostring(Safe.call(row, "getFixerName") or "")
    if name:find(".", 1, true) then return name end
    return tostring(Safe.call(Safe.call(fixing, "getModule"), "getName") or "Base") .. "." .. name
end

-- Whether the survivor has every skill a fixer asks for (the repair menu greys it out otherwise).
local function skilled(player, fixer)
    local skills = Safe.call(fixer, "getFixerSkills")
    for index = 0, skills and Num.of(Safe.call(skills, "size"), 0) - 1 or -1 do
        local skill = Safe.call(skills, "get", index)
        local perk = Perks and Perks.FromString and Perks.FromString(tostring(Safe.call(skill, "getSkillName")))
        if Num.of(Safe.call(player, "getPerkLevel", perk), 0) < Num.of(Safe.call(skill, "getSkillLevel"), 0) then return false end
    end
    return true
end

-- Spare uses of a fixing row beyond what the repair takes and the last five (Chores.keep): every carried item of its type, bags
-- included (a drainable by its uses), less what it uses. (Fixing.countUses stops counting at what the repair needs.) Short:
-- {type, count} to fetch, else nil.
-- A favourite of the kind carried, bags included, is returned as `favourite`: the game's repair (FixingManager.useFixer) takes the
-- first item of the kind it finds, which may be the favourite, so no repair is done then.
local function shortOf(player, fixing, row)
    local need, full, have = Num.of(Safe.call(row, "getNumberOfUse"), 0), fixerType(fixing, row), 0
    for _, entry in ipairs(Chores.carried(player).items) do
        if Safe.call(entry.item, "getFullType") == full then
            if Grid.favorite(entry.item) then return {favourite = Safe.call(entry.item, "getDisplayName") or full} end
            have = have + (instanceof(entry.item, "DrainableComboItem") and Num.of(Safe.call(entry.item, "getCurrentUses"), 0) or 1)
        end
    end
    if have - need >= Chores.keep then return nil end
    return {type = full, count = need + Chores.keep - have}
end

-- The game's own repair of this part the survivor's levels allow, with spare supplies carried: {fixing, fixer} (their indices, as
-- ISInventoryPaneContextMenu.onFix takes them). Else nil and, when a skilled repair lacks supplies, what to fetch for it (or
-- {favourite = name} when a favourite of a kind it uses is carried).
function VehicleWork.repairFor(player, part)
    local item = Safe.call(part, "getInventoryItem")
    local fixes = fixesOf(item)
    local lacking, favourite
    for i = 0, fixes and Num.of(Safe.call(fixes, "size"), 0) - 1 or -1 do
        local fixing = Safe.call(fixes, "get", i)
        local fixers = Safe.call(fixing, "getFixers")
        for j = 0, fixers and Num.of(Safe.call(fixers, "size"), 0) - 1 or -1 do
            local fixer = Safe.call(fixers, "get", j)
            if skilled(player, fixer) then
                local short = shortOf(player, fixing, fixer)
                local global = Safe.call(fixing, "getGlobalItem")
                short = short or (global and shortOf(player, fixing, global))
                if not short then return {fixing = i, fixer = j} end
                if short.favourite then favourite = favourite or short else lacking = lacking or short end
            end
        end
    end
    return nil, favourite or lacking
end

local function drainable(full)
    local script = type(getItem) == "function" and getItem(full) or nil
    local ok, yes = pcall(function() return script:isItemType(ItemType.DRAINABLE) end)
    return ok and yes == true
end

-- "vfix:<full type>": an item a repair uses up, not a favourite or something in use; many of a kind are borrowed by count, a
-- drainable (a blowtorch) as the item itself.
Wants.family("vfix", function(param)
    local label = type(getItemNameFromFullType) == "function" and getItemNameFromFullType(param) or param
    local whole = not drainable(param)
    return {label = label, bulk = whole, stock = whole,
        match = function(_, item) return Safe.call(item, "getFullType") == param and not Chores.inUse(item) end}
end)

-- ------------------------------------------------------------------ choosing a unit

local function partName(part) return (type(getText) == "function" and getText("IGUI_VehiclePart" .. partId(part))) or partId(part) end

-- The unit to do next: the one that pays most XP for its time, with what is carried. Else nil and why, a want that would let one
-- run (a tool, or what a repair uses up) and, for a repair, how many to fetch.
function VehicleWork.choose(ctx)
    local player = ctx.player
    local vehicle, why = VehicleWork.find(player)
    if not vehicle then return nil, why or "The designated car is not loaded here: go near it." end
    local refused = VehicleWork.refusal(player, vehicle)
    if refused then return nil, refused end
    local lacking, stale, blocked, broken, fetch
    -- A part that came off no better twice this plan (a tyre beside a wall) is left out, so the rest of the car is still worked.
    local fails = ctx.plan and ctx.plan.mechanicsFails or {}
    local repaired = ctx.plan and ctx.plan.mechanicsRepaired or {}
    for _, unit in ipairs(VehicleWork.survey(player, ctx.level or 0, vehicle)) do
        if (fails[unit.sig] or 0) >= 2 then
            -- skipped
        elseif unit.xp <= 0 then
            if unit.soonest and (not stale or unit.soonest < stale) then stale = unit.soonest end
        elseif unit.broken and Options.keepBroken() then
            local name = partName(unit.broken)
            local fix, short
            if Options.repairFirst() and not repaired[unit.sig] then fix, short = VehicleWork.repairFor(player, unit.broken) end
            if fix then
                return {label = "Repair the " .. name .. " once (it is at 0%), then work it", repair = fix, part = unit.broken, sig = unit.sig,
                    vehicle = vehicle, xp = 4, ms = 60 * VehicleWork.tickMs + VehicleWork.walkMs}
            end
            if short and short.favourite then
                broken = broken or ("The " .. name .. " is fully broken: left on, and not repaired while a favourite " .. short.favourite
                    .. " is carried (the game's repair could use it).")
            elseif short then
                fetch = fetch or {want = "vfix:" .. short.type, count = short.count, name = name}
            else
                broken = broken or ("The " .. name .. " is fully broken: left on, as the game repairs it only while it is on the car"
                    .. (repaired[unit.sig] and " (one repair was tried)." or "."))
            end
        else
            local park, strain
            if not unit.roomy then park, strain = Carry.plan(player, unit.weight, true) end
            if not unit.roomy and not park then
                blocked = strain == "strain" and ("Setting a bag down for the " .. unit.name .. " would strain the survivor: off the back a bag "
                    .. "weighs its full weight for a moment.")
                    or "The survivor cannot carry the part: no room for it, or it would overload them, even with a bag set down."
            else
                local gather, lack = toolsFor(player, unit)
                if not lack then
                    local label = "Take the " .. unit.name .. " off and put it back"
                    if unit.chance < 100 then label = label .. " (" .. unit.chance .. "% chance)" end
                    -- Bags set down first, in a batch of their own; the unit is chosen again once they are down (and then fits).
                    local prepare
                    if park and #park.bags > 0 then
                        label = label .. ", setting a bag down first"
                        prepare = {phase = "mechanics", message = "Setting a bag down to make room for the " .. unit.name .. ".",
                            queue = function()
                                local again = Carry.plan(player, unit.weight, true)
                                if again and #again.bags > 0 then Carry.park(player, ctx.state, again) end
                            end}
                    end
                    return {label = label, chain = unit.chain, vehicle = vehicle, xp = unit.xp, ms = unit.ms, chance = unit.chance,
                        items = unit.items, gather = gather, prepare = prepare}
                end
                lacking = lacking or {unit = unit, want = lack.want}
            end
        end
    end
    if lacking then
        local want = Wants.get(lacking.want)
        local why = "Needs " .. (want and want.label or "a tool") .. " for the " .. lacking.unit.name
        return nil, why, lacking.want, why
    end
    if fetch then
        local want = Wants.get(fetch.want)
        local why = "Needs " .. fetch.count .. " more " .. (want and want.label or "supplies") .. " to repair the " .. fetch.name .. " once"
        return nil, why, fetch.want, why, fetch.count
    end
    if blocked then return nil, blocked end
    if broken then return nil, broken end
    if stale then
        local hours = math.max(1, math.ceil(stale / 3600000))
        return nil, "Every part was worked in the last 24 game hours; one is free again in about " .. hours .. (hours == 1 and " hour." or " hours.")
    end
    return nil, "No part of this car can be worked with at least a " .. Options.minChance() .. "% chance of success at this level."
end

function VehicleWork.need(ctx)
    local _, why, want, _, count = VehicleWork.choose(ctx)
    return want, why, count
end

-- A rank for the plan's choice: XP and time of the unit.
function VehicleWork.rate(_, setup) return {xp = setup.xp, ms = setup.ms} end

-- ------------------------------------------------------------------ one unit

local function removedCount(chain)
    local count = 0
    for _, part in ipairs(chain) do if not Safe.call(part, "getInventoryItem") then count = count + 1 end end
    return count
end

-- Borrowed stock a repair used up is no longer owed; what is left of it is (as a craft settles its loans).
local function settleLoans(ctx)
    local inventory = Safe.call(ctx.player, "getInventory")
    for _, held in ipairs(ctx.state and ctx.state.loans or {}) do
        if held.plan and held.fungible and held.activity == (ctx.entry and ctx.entry.id) and inventory then
            local loose, items = 0, inventory:getItems()
            for index = 0, items:size() - 1 do
                if items:get(index):getFullType() == held.fullType then loose = loose + 1 end
            end
            held.count = math.max(0, math.min(held.count or 0, loose - (held.keep or 0)))
        end
    end
end

-- One repair of a part at 0%, with the game's own fix as the mechanics window queues it (beside the car first). Tried once a plan.
local function repairStep(ctx, setup)
    local player, part, vehicle = ctx.player, setup.part, setup.vehicle
    local function fixed() return Num.of(Safe.call(part, "getCondition"), 0) > 0 and 1 or 0 end
    return {phase = "mechanics", message = setup.label .. ".", unitMs = setup.ms,
        queue = function()
            local item = Safe.call(part, "getInventoryItem")
            if VehicleWork.refusal(player, vehicle) or not item then return end
            ISTimedActionQueue.add(ISPathFindAction:pathToVehicleArea(player, vehicle, Safe.call(part, "getArea")))
            ISInventoryPaneContextMenu.onFix(item, player:getPlayerNum(), setup.repair.fixing, setup.repair.fixer, part)
        end,
        progress = fixed, units = fixed,
        done = function()
            if ctx.plan then
                ctx.plan.mechanicsRepaired = ctx.plan.mechanicsRepaired or {}
                ctx.plan.mechanicsRepaired[setup.sig] = true
            end
            VehicleWork.seen = nil
            settleLoans(ctx)
        end,
        settled = function()
            if fixed() > 0 then return true end
            return false, "the repair did not take"
        end}
end

function VehicleWork.step(ctx, setup)
    if setup.repair then return repairStep(ctx, setup) end
    local player, chain, vehicle = ctx.player, setup.chain, setup.vehicle
    -- A part still fitted after its removal ran to its end, or that lost condition (a failed roll takes 5 to 9 off it): the game's
    -- roll failed (ISUninstallVehiclePart:complete). A part already at 0% cannot lose any, so the action's end counts too.
    local performed, conditions = {}, {}
    local function rolled()
        for index, part in ipairs(chain) do
            if Safe.call(part, "getInventoryItem") and not performed[part]
                    and not (conditions[index] and Num.of(Safe.call(part, "getCondition"), 0) < conditions[index]) then return false end
        end
        return true
    end
    return {phase = "mechanics", message = setup.label .. ".", unitMs = setup.ms,
        queue = function()
            -- Nobody came near the car since it was chosen; and nobody does before the part comes off (the stock action asks nothing).
            if VehicleWork.refusal(player, vehicle) then return end
            for index, part in ipairs(chain) do conditions[index] = Num.of(Safe.call(part, "getCondition"), 0) end
            local queue = ISTimedActionQueue.getTimedActionQueue(player).queue
            local before = #queue
            for _, part in ipairs(chain) do ISVehiclePartMenu.onUninstallPart(player, part) end
            for index = before + 1, #queue do
                local action = queue[index]
                if action.Type == "ISUninstallVehiclePart" then
                    local valid, perform = action.isValid, action.perform
                    action.isValid = function(self) return not VehicleWork.refusal(player, vehicle) and valid(self) end
                    action.perform = function(self, ...)
                        performed[self.part] = true
                        return perform(self, ...)
                    end
                end
            end
        end,
        progress = function() return removedCount(chain) end,
        units = function() return removedCount(chain) end,
        -- What came off is written down as worked, whether or not it paid. What stayed on because the game's roll failed is not
        -- held against the part.
        done = function()
            if removedCount(chain) < #chain and ctx.plan and not rolled() then
                ctx.plan.mechanicsFails = ctx.plan.mechanicsFails or {}
                local sig = partId(chain[1]) .. ">" .. partId(chain[#chain])
                ctx.plan.mechanicsFails[sig] = (ctx.plan.mechanicsFails[sig] or 0) + 1
            end
            for index, part in ipairs(chain) do
                if not Safe.call(part, "getInventoryItem") then VehicleWork.remember(player, setup.items[index], vehicle, "0") end
            end
        end,
        settled = function()
            if removedCount(chain) < #chain and not rolled() then return false, "the part did not come off" end
            return true
        end}
end

-- The parts about to come off are on the receipt before the first of them does (after any still owed from before).
function VehicleWork.capture(ctx, setup, previous)
    local parts = {}
    for _, row in ipairs(previous and previous.parts or {}) do parts[#parts + 1] = row end
    for _, part in ipairs(setup.chain or {}) do
        local item = Safe.call(part, "getInventoryItem")
        if item then parts[#parts + 1] = {part = partId(part), item = Num.of(Safe.call(item, "getID"), 0), kind = tostring(Safe.call(item, "getFullType") or "")} end
    end
    VehicleWork.seen = nil
    -- The tools the game takes in hand change the hands: what was there is written down too (Exercise's receipt of the hands).
    local hands = previous and previous.hands or {primary = Chores.idOf(Safe.call(ctx.player, "getPrimaryHandItem")), secondary = Chores.idOf(Safe.call(ctx.player, "getSecondaryHandItem"))}
    return {v = 1, startedAt = ctx.now or 0, car = Num.of(Safe.call(setup.vehicle, "getMechanicalID"), 0), key = Num.of(Safe.call(setup.vehicle, "getKeyId"), 0),
        script = tostring(Safe.call(Safe.call(setup.vehicle, "getScript"), "getName") or ""), parts = parts, hands = hands}
end

-- ------------------------------------------------------------------ putting back

local function carOf(record) return {id = record.car, key = record.key, script = record.script} end

-- The original part item a receipt row names: carried, else lying on the survivor's square or one beside it (where the game
-- drops it when the pack is full). Never another item of its kind. Also the world object to pick it up by, when it lies down.
local function itemFor(player, row)
    for _, entry in ipairs(Chores.carried(player).items) do
        if Chores.idOf(entry.item) == row.item then return entry.item end
    end
    -- On the squares round the survivor, lying on the floor itself.
    local square = Safe.call(player, "getSquare")
    local x, y, z = Num.of(Safe.call(square, "getX"), 0), Num.of(Safe.call(square, "getY"), 0), Num.of(Safe.call(square, "getZ"), 0)
    local found, lying
    Find.sweep(player, {tiles = Find.rect(x - 1, y - 1, x + 2, y + 2, z), visit = function(near)
        if found then return end
        -- (Only what lies on the floor itself is read: not the pockets of a body or the bags there.)
        Find.square(player, near, {loot = true, objects = false, vehicles = function() return nil end, floor = function(item, world)
            if not found and item and Chores.idOf(item) == row.item then found, lying = item, world end
        end})
    end})
    if found then return found, lying end
end

-- The last part taken off that is still off, {row, part}, and the car (nil while it is not loaded).
local function owed(player, record)
    local vehicle = byCar(carOf(record))
    if not vehicle then return nil, nil end
    for index = #(record.parts or {}), 1, -1 do
        local row = record.parts[index]
        local part = Safe.call(vehicle, "getPartById", row.part)
        if part and not Safe.call(part, "getInventoryItem") then return {row = row, part = part}, vehicle end
    end
    return false, vehicle
end

function VehicleWork.restore(ctx, record, options)
    if options and options.quick then return nil end
    local player = ctx.player
    local next, vehicle = owed(player, record)
    if next == nil then return {wait = true, message = "The car is not loaded here: Mechanics waits to put its parts back"} end
    -- Every part is back: the bags set down for room are picked up, then the hands.
    if not next then return Carry.restore(ctx, "mechanics-restore") or Exercise.restore(ctx, record) end
    local row, part = next.row, next.part
    local item, lying = itemFor(player, row)
    local name = (type(getText) == "function" and getText("IGUI_VehiclePart" .. row.part)) or row.part
    if not item then return {phase = "mechanics-restore", key = "lost:" .. row.part, kind = "install", blocked = "the " .. name .. " is no longer carried or beside the survivor"} end
    -- Below 100% a refit can fail and is tried again: enough tries that all failing is one in a thousand.
    local chance = VehicleWork.chance(player, part) / 100
    local limit = chance < 1 and chance > 0 and math.max(3, math.ceil(math.log(0.001) / math.log(1 - chance))) or nil
    return {phase = "mechanics-restore", key = "install:" .. row.part, kind = "install", message = "Putting the " .. name .. " back on the car.",
        row = row, part = part, vehicle = vehicle, limit = limit,
        queue = function()
            if lying then ISTimedActionQueue.add(Transfer.grab(player, item, lying, 50)) end
            ISVehiclePartMenu.onInstallPart(player, part, item)
        end}
end

-- A part is back: worked, for the game's 24 hours.
function VehicleWork.settleRestore(ctx, record, step)
    local part, row = step and step.part, step and step.row
    if not part or not Safe.call(part, "getInventoryItem") then return end
    local item = Safe.call(part, "getInventoryItem")
    VehicleWork.remember(ctx.player, item, step.vehicle, "1")
    if row then VehicleWork.remember(ctx.player, item, step.vehicle, "0") end
end

function VehicleWork.liveState(ctx, record)
    local vehicle, off = byCar(carOf(record)), 0
    for _, row in ipairs(record.parts or {}) do
        local part = vehicle and Safe.call(vehicle, "getPartById", row.part)
        if part and not Safe.call(part, "getInventoryItem") then off = off + 1 end
    end
    return {off = off, lost = vehicle == nil}
end

function VehicleWork.differences(_, live)
    if live and live.off > 0 then return {live.off .. (live.off == 1 and " part it took off the car is" or " parts it took off the car are") .. " not back on."} end
    return {}
end

-- ------------------------------------------------------------------ the right-click menu

local function pick(player, playerIndex)
    local ok, vehicle = pcall(function()
        if JoypadState and JoypadState.players and JoypadState.players[playerIndex + 1] then return player:getNearVehicle() end
        return IsoObjectPicker.Instance:PickVehicle(getMouseXScaled(), getMouseYScaled())
    end)
    return ok and vehicle or nil
end

function VehicleWork.fill(playerIndex, context, worldobjects, test)
    if test then return end
    local player = getSpecificPlayer(playerIndex)
    if not player or Safe.call(player, "isDead") == true or Safe.call(player, "getVehicle") then return end
    local vehicle = pick(player, playerIndex)
    if not vehicle or wreck(vehicle) then return end
    local Menu, Theme, Look = require "SecondNature/Core/UI/Menu", require "SecondNature/Core/UI/Theme", require "SecondNature/Autopilot/Look"
    local car = VehicleWork.designated(player)
    local mine = car ~= nil and car.id == Num.of(Safe.call(vehicle, "getMechanicalID"), 0)
    local label = Theme.brand .. (mine and ": stop using this car for Mechanics" or ": use this car for Mechanics")
    local option = context:addOption(label, player, mine and VehicleWork.forget or VehicleWork.designate, vehicle)
    if not option then return end
    Menu.give(context, option, mine and "stop" or Look.menuIcon("car"))
    local tooltip = ISToolTip:new()
    tooltip:initialise()
    tooltip:setName("Mechanics")
    tooltip.description = mine and "Second Nature will no longer train Mechanics on this car."
        or "Mechanics practice takes parts off this car and puts every one back, only parts whose chance of success is at least "
            .. Options.minChance() .. "% at your level (Settings). "
            .. "It leaves alarmed cars, locked cars it has no key to, and cars another player is near."
    option.toolTip = tooltip
end

return VehicleWork
