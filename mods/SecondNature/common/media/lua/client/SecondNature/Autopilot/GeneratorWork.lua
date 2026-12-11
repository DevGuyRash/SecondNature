-- Generator repair, for Electrical: Electronics Scrap into a damaged generator, 5 XP a piece (ISFixGenerator.complete), through
-- the game's own menu functions. The game repairs only a generator that is off, so a running one is switched off first and
-- back on after (the receipt keeps which, across a stop or a load). Only spare scrap is used: the last five stay with the
-- survivor (Chores.keep), so a generator is repaired only when the spare scrap covers all it needs. The game's repair would go on by
-- itself while scrap is carried (and take whichever piece it finds first), so every piece is queued here, one action each, and each
-- asks again before it runs: the last five are still there and the piece it takes is in the main inventory. Stop cancels them all.
local Chores = require "SecondNature/Autopilot/Chores"
local VehicleWork = require "SecondNature/Autopilot/VehicleWork"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local GeneratorWork = {}
-- How far from the survivor a generator counts (tiles), and how long a look at the surroundings is kept (ms).
GeneratorWork.reach, GeneratorWork.lookMs = 12, 3000
GeneratorWork.scrap = "Base.ElectronicsScrap"

local now = require("SecondNature/Core/Runtime/Clock").wallMs

-- The survivor's Electrical level (a chore has no perk of its own for the plan to read).
local function electrical(player)
    return Perks and Perks.Electricity and Num.of(Safe.call(player, "getPerkLevel", Perks.Electricity), 0) or 0
end

Wants.define{id = "scrap", label = "Electronics Scrap", stock = true, bulk = true, match = function(_, item) return Safe.call(item, "getFullType") == GeneratorWork.scrap end}

-- Condition a piece of scrap gives: 4 plus half the Electrical level, as the game's integer.
function GeneratorWork.gain(level) return math.floor(4 + level / 2) end

-- Pieces of scrap a generator at this condition takes to reach 100.
function GeneratorWork.uses(condition, level) return math.ceil((100 - condition) / GeneratorWork.gain(level)) end

-- The generators within reach on the survivor's floor, damaged ones only, nearest first: {generator, square, x, y, z, condition, on}.
function GeneratorWork.scan(player)
    local at = now()
    local seen = GeneratorWork.seen
    if seen and seen.player == player and at >= seen.at and at - seen.at < GeneratorWork.lookMs then return seen.list end
    local list = {}
    local cell = getCell and getCell()
    local px, py, pz = math.floor(Num.of(Safe.call(player, "getX"), 0)), math.floor(Num.of(Safe.call(player, "getY"), 0)), math.floor(Num.of(Safe.call(player, "getZ"), 0))
    local reach = GeneratorWork.reach
    for x = px - reach, px + reach do
        for y = py - reach, py + reach do
            local square = cell and Safe.call(cell, "getGridSquare", x, y, pz)
            local generator = square and Safe.call(square, "getGenerator")
            if generator and Num.of(Safe.call(generator, "getCondition"), 0) < 100 and not VehicleWork.near(player, x + 0.5, y + 0.5) then
                list[#list + 1] = {generator = generator, square = square, x = x, y = y, z = pz, condition = Num.of(Safe.call(generator, "getCondition"), 0),
                    on = Safe.call(generator, "isActivated") == true, away = Geom.dist2(px, py, x, y)}
            end
        end
    end
    Sort.sort(list, function(a, b) return a.away < b.away end)
    GeneratorWork.seen = {player = player, at = at, list = list}
    return list
end

-- How many damaged generators are in reach (what is left to do).
function GeneratorWork.count(ctx) return #GeneratorWork.scan(ctx.player) end

-- The scrap carried, as {item, holder} rows (a favourite or a piece in the hands is left out).
local function carriedScrap(player)
    local rows = {}
    for _, entry in ipairs(Chores.carried(player).items) do
        if Safe.call(entry.item, "getFullType") == GeneratorWork.scrap and not Chores.inUse(entry.item) then rows[#rows + 1] = entry end
    end
    return rows
end

-- The first generator, nearest first, the spare scrap covers all of; else why not, and a want for more scrap for the nearest. The
-- game's repair takes the scrap in the main inventory first, so what is kept is kept by count: the main inventory is brought up to the
-- pieces the repair takes, from the bags.
function GeneratorWork.choose(ctx)
    local player = ctx.player
    local level = electrical(player)
    local list = GeneratorWork.scan(player)
    if #list == 0 then return nil, "No damaged generator within " .. GeneratorWork.reach .. " tiles" end
    for _, entry in ipairs(Chores.carried(player).items) do
        if Safe.call(entry.item, "getFullType") == GeneratorWork.scrap and Chores.inUse(entry.item) then
            return nil, "A favourite piece of Electronics Scrap is carried, and the game might use it: unfavourite it or put it down"
        end
    end
    local rows = carriedScrap(player)
    local spare = #rows - Chores.keep
    local target, needs
    for _, candidate in ipairs(list) do
        local uses = GeneratorWork.uses(candidate.condition, level)
        if uses <= spare then target, needs = candidate, uses; break end
    end
    if not target then
        needs = GeneratorWork.uses(list[1].condition, level)
        local why = "Needs " .. (needs - math.max(0, spare)) .. " more Electronics Scrap (the last " .. Chores.keep .. " are kept)"
        return nil, why, "scrap", why, needs + Chores.keep
    end
    local inventory, inMain, loose = player:getInventory(), 0, {}
    for _, entry in ipairs(rows) do if entry.holder == inventory then inMain = inMain + 1 end end
    for _, entry in ipairs(rows) do
        if entry.holder ~= inventory and #loose < needs - inMain then loose[#loose + 1] = entry end
    end
    return {label = "Repair the generator with " .. needs .. " Electronics Scrap" .. (target.on and " (switched off for it, and back on)" or ""),
        generator = target.generator, square = target.square, x = target.x, y = target.y, z = target.z, on = target.on, uses = needs,
        gather = Chores.gather(player, loose, "scrap")}
end

local function scrapCarried(player)
    local count = 0
    for _, entry in ipairs(Chores.carried(player).items) do
        if Safe.call(entry.item, "getFullType") == GeneratorWork.scrap then count = count + 1 end
    end
    return count
end

-- One piece into the generator: the game's action, which does not queue another after itself, and which is valid only while more
-- than the last five pieces are carried and the piece it would take is in the main inventory (it removes from there only).
local function fix(player, generator)
    local action = ISFixGenerator:new(player, generator)
    local valid = action.isValid
    action.continueFixing = function() end
    action.isValid = function(self)
        local first = player:getInventory():getFirstTypeRecurse("ElectronicsScrap")
        return valid(self) and first ~= nil and first:getContainer() == player:getInventory() and scrapCarried(player) > Chores.keep
    end
    return action
end

function GeneratorWork.step(ctx, setup)
    local player, generator = ctx.player, setup.generator
    local before = scrapCarried(player)
    local function used() return math.max(0, before - scrapCarried(player)) end
    return {phase = "generator", message = setup.label .. ".", unitMs = 30000 + setup.uses * (150 - 3 * electrical(player)) * 33,
        queue = function()
            -- The game's own actions, beside the generator, keeping what is queued (the menu's walk clears the queue).
            if not luautils.walkAdj(player, generator:getSquare(), true) then return end
            if Safe.call(generator, "isActivated") == true then ISTimedActionQueue.add(ISActivateGenerator:new(player, generator, false)) end
            for _ = 1, GeneratorWork.uses(Num.of(Safe.call(generator, "getCondition"), 0), electrical(player)) do
                ISTimedActionQueue.add(fix(player, generator))
            end
        end,
        progress = function() return Num.of(Safe.call(generator, "getCondition"), 0) + (Safe.call(generator, "isActivated") == true and 1000 or 0) end,
        units = used,
        done = function() GeneratorWork.seen = nil end,
        settled = function()
            if used() < 1 then return false, "no scrap went into the generator" end
            return true
        end}
end

-- A generator that was running is on the receipt before it is switched off (after any still owed).
function GeneratorWork.capture(ctx, setup, previous)
    local rows = {}
    local known = false
    for _, row in ipairs(previous and previous.generators or {}) do
        rows[#rows + 1] = row
        if row.x == setup.x and row.y == setup.y and row.z == setup.z then known = true end
    end
    if not known then rows[#rows + 1] = {x = setup.x, y = setup.y, z = setup.z, on = setup.on == true} end
    GeneratorWork.seen = nil
    return {v = 1, startedAt = ctx.now or 0, generators = rows}
end

-- The generator on a receipt row, and whether its square is loaded (a square that is not says nothing about the generator).
local function generatorAt(row)
    local cell = getCell and getCell()
    local square = cell and Safe.call(cell, "getGridSquare", row.x, row.y, row.z)
    return square and Safe.call(square, "getGenerator") or nil, square ~= nil
end

-- A generator that was on and is off now: {row, generator}; or {unloaded = true} while one such is out of the loaded world.
local function owed(record)
    local unloaded
    for _, row in ipairs(record.generators or {}) do
        local generator, loaded = generatorAt(row)
        if row.on and generator and Safe.call(generator, "isActivated") ~= true then return {row = row, generator = generator} end
        if row.on and not loaded then unloaded = true end
    end
    return unloaded and {unloaded = true} or nil
end

function GeneratorWork.restore(ctx, record, options)
    if options and options.quick then return nil end
    local found = owed(record)
    if not found then return nil end
    if found.unloaded then return {wait = true, message = "The generator is out of the loaded world: it is switched back on when it is in reach"} end
    local generator, row = found.generator, found.row
    local at = "the generator at " .. row.x .. ", " .. row.y
    -- The game's own conditions for switching it on (ISActivateGenerator.isValid).
    if Num.of(Safe.call(generator, "getFuel"), 0) <= 0 then return {phase = "generator-restore", key = "on:" .. row.x .. ":" .. row.y, kind = "activate", blocked = at .. " has no fuel"} end
    if Safe.call(generator, "isConnected") ~= true then return {phase = "generator-restore", key = "on:" .. row.x .. ":" .. row.y, kind = "activate", blocked = at .. " is not connected"} end
    if Num.of(Safe.call(generator, "getCondition"), 0) <= 0 then return {phase = "generator-restore", key = "on:" .. row.x .. ":" .. row.y, kind = "activate", blocked = at .. " is broken"} end
    local player = ctx.player
    return {phase = "generator-restore", key = "on:" .. row.x .. ":" .. row.y, kind = "activate", message = "Switching the generator back on.",
        queue = function()
            if luautils.walkAdj(player, generator:getSquare(), true) then ISTimedActionQueue.add(ISActivateGenerator:new(player, generator, true)) end
        end}
end

function GeneratorWork.liveState(_, record)
    local off = 0
    for _, row in ipairs(record.generators or {}) do
        local generator = generatorAt(row)
        if row.on and generator and Safe.call(generator, "isActivated") ~= true then off = off + 1 end
    end
    return {off = off}
end

function GeneratorWork.differences(_, live)
    if live and live.off > 0 then return {live.off .. (live.off == 1 and " generator" or " generators") .. " it switched off could not be switched back on."} end
    return {}
end

return GeneratorWork
