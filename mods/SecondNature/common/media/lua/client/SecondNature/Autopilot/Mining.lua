-- Mining (plan 5.2, Masonry row 0): the mineral deposits the game marks as minable inside the roaming circle, broken with the game's
-- own pickaxe action, only while the player is at the controls (it makes noise heard 20 tiles away and changes the world for good).
--
-- The game, in short (zombie.iso.ISWorldObjectContextMenuLogic, ISWorldObjectContextMenu.onRemoveGroundCoverItemHammerOrPickAxe,
-- shared/TimedActions/ISPickAxeGroundCoverItem.lua):
--   * The menu offers Remove ore on a square whose getOre() is an object named ironOre..., copperOre..., FlintBoulder or
--     LimestoneBoulder, with a pickaxe, sledgehammer, club hammer or stone maul (not broken) carried. It walks beside the square,
--     equips the tool in the primary hand and queues ISPickAxeGroundCoverItem.
--   * The action takes 300 - 10 x Strength ticks, makes a sound heard 20 tiles away, removes the deposit and drops what it held on its
--     square: iron or copper ore (5 Masonry XP, 10 for a medium deposit, 15 for a large one), or flint or limestone (5 XP and 5 more for
--     each of 1 to 4 extra pieces). Nothing in it lowers the tool's condition.
--
-- What this module does: the nearest deposit in the circle, the tool to use (one already in the primary hand first, never a favourite
-- or a broken one), the walk and the game's action, and the hands put back as they were when the plan ends or stops (a receipt).
-- What a deposit drops stays on its square.
local Chores = require "SecondNature/Autopilot/Chores"
local Find = require "SecondNature/Core/Items/Find"
local Roam = require "SecondNature/Autopilot/Roam"
local Storage = require "SecondNature/Autopilot/Storage"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Mining = {}
Mining.lookMs = 3000

-- The deposit on a square the game would offer to mine, and its name, or nil.
function Mining.deposit(square)
    local ore = Safe.call(square, "getOre")
    if not ore then return nil end
    local name = tostring(Safe.call(ore, "getProperty", "CustomName") or "")
    if name:find("ironOre", 1, true) or name:find("copperOre", 1, true) or name == "FlintBoulder" or name == "LimestoneBoulder" then
        return ore, name
    end
    return nil
end

-- What the game mines with (its predicateMaulOrPickAxe), not broken.
function Mining.isTool(item)
    if Safe.call(item, "isBroken") == true then return false end
    return Chores.tag(item, "STONE_MAUL") or Chores.tag(item, "SLEDGEHAMMER") or Chores.tag(item, "CLUB_HAMMER") or Chores.tag(item, "PICK_AXE")
end

-- The tool to mine with: the one in the primary hand if it is one, else a carried one that is not a favourite, worn, or nearly broken.
function Mining.tool(player)
    local primary = player:getPrimaryHandItem()
    if primary and Mining.isTool(primary) and not Chores.toolWorn(primary) and Chores.inUse(primary) ~= "favourite" then return primary end
    for _, entry in ipairs(Chores.carried(player).items) do
        local item = entry.item
        if Mining.isTool(item) and not Chores.toolWorn(item) and not Chores.inUse(item) then return item end
    end
    return nil
end

local function away(player)
    return require("SecondNature/Core/Body/Presence").level(require("SecondNature/Core/Body/Body").of(player)) == "away"
end

local function key(x, y, z) return "mine:" .. x .. ":" .. y .. ":" .. z end

-- Deposits inside the circle that the survivor may work (not in another's safehouse), nearest the survivor first: rows of
-- {object, name, square, x, y, z}.
function Mining.deposits(player, state)
    local origin = Roam.origin(player, state)
    if not origin then return {} end
    local list = Roam.cached("deposits", player, origin, Mining.lookMs, function()
        local found = {}
        Roam.squares(origin, function(square, x, y, z, inside)
            if not inside then return end
            local ore, name = Mining.deposit(square)
            if ore and Find.permitted(player, square, "interact") then
                found[#found + 1] = {object = ore, name = name, square = square, x = x, y = y, z = z}
            end
        end)
        return found
    end)
    local plan, out = state and state.plan, {}
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    for _, row in ipairs(list) do
        if Safe.call(row.object, "getObjectIndex") ~= -1 and not Roam.failed(plan, key(row.x, row.y, row.z)) then
            row.away = Geom.dist2(px, py, row.x, row.y)
            out[#out + 1] = row
        end
    end
    Sort.sort(out, function(a, b) return a.away < b.away end)
    return out
end

local function label(name)
    if name:find("ironOre", 1, true) then return "iron ore" end
    if name:find("copperOre", 1, true) then return "copper ore" end
    if name == "FlintBoulder" then return "flint boulder" end
    return "limestone boulder"
end

function Mining.nothing(player, state)
    if away(player) then return "Mining runs only while you are at the controls: it is heard 20 tiles away" end
    if not Mining.tool(player) then return "No pickaxe, sledgehammer, club hammer or stone maul carried to mine with (favourites are left alone)" end
    return "No ore or stone deposit inside the roaming area (" .. Roam.distance() .. " tiles)"
end

function Mining.count(ctx)
    if away(ctx.player) or not Mining.tool(ctx.player) then return 0 end
    return #Mining.deposits(ctx.player, ctx.state)
end

function Mining.choose(ctx)
    local player = ctx.player
    if away(player) then return nil, Mining.nothing(player, ctx.state) end
    local tool = Mining.tool(player)
    local row = tool and Mining.deposits(player, ctx.state)[1]
    if not row then return nil, Mining.nothing(player, ctx.state) end
    local setup = {deposit = row.object, square = row.square, x = row.x, y = row.y, z = row.z, tool = tool}
    setup.label = "Mine the " .. label(row.name) .. " at " .. row.x .. ", " .. row.y
    return setup
end

function Mining.step(ctx, setup)
    local player = ctx.player
    local function gone() return Safe.call(setup.deposit, "getObjectIndex") == -1 and 1 or 0 end
    local step = {unitMs = 15000}
    step.phase = "mining"
    step.message = setup.label .. "."
    step.queue = function()
        if not luautils.walkAdj(player, setup.square, true) then return end
        local tool = setup.tool
        if player:getPrimaryHandItem() ~= tool then
            ISInventoryPaneContextMenu.transferIfNeeded(player, tool)
            ISTimedActionQueue.add(ISEquipWeaponAction:new(player, tool, 50, true, Safe.call(tool, "isTwoHandWeapon") == true))
        end
        -- Mining waits for the player: the action queued now starts after the walk, and not if the player has gone away meanwhile.
        local action = ISPickAxeGroundCoverItem:new(player, setup.deposit)
        local valid = action.isValid
        action.isValid = function(self)
            if away(player) then return false end
            return valid(self)
        end
        ISTimedActionQueue.add(action)
    end
    step.progress = function() return Roam.motion(player) + gone() * 1e11 end
    step.units = gone
    step.done = function(cut)
        Roam.forget("deposits")
        if gone() < 1 then Roam.miss(ctx.plan, key(setup.x, setup.y, setup.z), cut) end
    end
    step.settled = function()
        if gone() < 1 then return false, "the deposit was not mined" end
        return true
    end
    return step
end

-- ------------------------------------------------------------------ the hands, put back

-- What the hands held before the first deposit (an older receipt still owed is kept: that is how they were).
function Mining.capture(ctx, setup, previous)
    if previous then return previous end
    local player = ctx.player
    local record = {v = 1, startedAt = ctx.now or 0}
    record.primary = Chores.idOf(player:getPrimaryHandItem()) or nil
    record.secondary = Chores.idOf(player:getSecondaryHandItem()) or nil
    return record
end

-- The next step back to the hands of the receipt, or nil when they hold what they held.
function Mining.restore(ctx, record, options)
    if options and options.quick then return nil end
    local player = ctx.player
    local primary, secondary = player:getPrimaryHandItem(), player:getSecondaryHandItem()
    local nowPrimary, nowSecondary = Chores.idOf(primary) or nil, Chores.idOf(secondary) or nil
    local function equip(id, isPrimary, two)
        local item = Chores.find(player, id)
        local step = {kind = "hands"}
        if not item then step.blocked = "what was in the hands is no longer carried"; return step end
        step.phase = "mining-restore"
        step.key = (isPrimary and "primary:" or "secondary:") .. id
        step.message = "Putting back what was in the hands."
        step.queue = function()
            ISInventoryPaneContextMenu.transferIfNeeded(player, item)
            ISTimedActionQueue.add(ISEquipWeaponAction:new(player, item, 50, isPrimary, two))
        end
        return step
    end
    local function unequip(item, which)
        local step = {kind = "hands"}
        step.phase = "mining-restore"
        step.key = "empty:" .. which
        step.message = "Putting the tool away."
        step.queue = function() ISTimedActionQueue.add(ISUnequipAction:new(player, item, 50)) end
        return step
    end
    local two = record.primary ~= nil and record.primary == record.secondary
    if nowPrimary ~= record.primary then
        if record.primary then return equip(record.primary, true, two) end
        return unequip(primary, "primary")
    end
    if not two and nowSecondary ~= record.secondary then
        if record.secondary then return equip(record.secondary, false, false) end
        return unequip(secondary, "secondary")
    end
    return nil
end

function Mining.differences() return {} end

return Mining
