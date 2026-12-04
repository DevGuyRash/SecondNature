-- The glass loop (plan 5.2, First Aid): the user's idea, opt-in and attended only. In the user's words: "take socks and shoes off
-- first; stand on the broken glass and only keep removing glass (tweezers; no disinfecting, stitching or bandaging between removals,
-- so materials are not wasted) until the health threshold or the next skill book is due; then step off, put socks and shoes back on,
-- and patch the wounds once (so the book read never waits on an open wound)".
--
-- The game, in short (zombie.characters.IsoPlayer.updateFootInjuries, zombie.characters.BodyDamage.BodyPart.generateDeepShardWound
-- and DamageUpdate, shared/TimedActions/ISRemoveGlass.lua, ISStitch.lua, ISDisinfect.lua):
--   * Every update, a survivor whose shoes slot holds nothing with condition above 0 and who stands on a square with broken glass
--     (IsoGridSquare.getBrokenGlass) gets a deep shard wound on a random foot, unless that foot already has a deep wound with glass
--     in it: deep wound time 15 to 20 (11 to 15 with Fast Healer, 20 to 32 with Slow Healer; x0.5 or x1.5 by injury severity),
--     glass, and bleeding. Socks do not protect, and standing still does not either. It runs in single player and on the server,
--     never on a client. Glass lies only where the game put it (a broken window's square); nothing here breaks any.
--   * Taking the glass out pays 15 First Aid XP every time, with no latch (ISRemoveGlass:complete), and adds 30 - level pain (30
--     more by hand, so tweezers are required). Standing on the glass, the next update cuts that foot again: that is the loop.
--   * Disinfecting pays nothing. Stitching pays 15 once a part until it heals (isGetStitchXp) and infects the wound 1 time in
--     5 + 2.5 x level. A dressing pays 5 once a healthy part (see BandagePractice.lua), and a deep wound under it pays nothing.
--   * An open wound that is not infected rolls for infection every update: 1 in 40000, less 10000 when undressed, 30000 for a deep
--     wound, 24000 with glass in it (and more for scratches, cuts, burns, dirty or bloody clothes), never under 5000, scaled to the
--     frame rate: a glass wound is at the floor, about 0.6% a real second. Only an alcoholic dressing with life left stops the roll;
--     disinfecting does not (BodyPart.DamageUpdate). Hence the stop on any infection and the patch-up straight after.
--
-- What it does: a round takes the socks and shoes off, walks onto the glass the player chose (right-click it) or the nearest the
-- game left within the search radius, and takes glass out with tweezers, one foot at a time, nothing else between, until a stop:
-- health at the threshold (Options.glassHealth), danger, any infected wound, another wound bleeding, the next First Aid book due,
-- the player away, the setting off or the round broken off. Then it steps off to a clear square beside the glass, puts the socks
-- and shoes back on (same items, same slots) and asks the existing first aid (Controller.treat, all wounds) to patch everything up
-- once. While a round is on, Autopilot's own first aid and the bleeding guard leave the feet to it (GlassLoop.holds), and no book
-- is read in the middle of it (busy).
local Chores = require "AutoMindful/Chores"
local Danger = require "AutoMindful/Danger"
-- Read when first used: the Registry loads this with every activity, and FirstAid brings the game's doctor actions with it.
local FirstAid = setmetatable({}, {__index = function(_, key) return require("AutoMindful/FirstAid")[key] end})
local Grid = require "AutoMindful/Grid"
local Log = require "AutoMindful/Log"
local Options = require "AutoMindful/Options"
local Presence = require "AutoMindful/Presence"
local Receipt = require "AutoMindful/Receipt"
local Roam = require "AutoMindful/Roam"
local Saved = require "AutoMindful/Saved"
local Storage = require "AutoMindful/Storage"

local GlassLoop = {}
GlassLoop.id = "firstaid"
GlassLoop.key = "AutoMindfulGlass"
-- How long after its last step the round still holds the feet away from other care when the survivor is off the glass (ms).
GlassLoop.holdMs = 30000
-- A round starts only this far above the stop (capped at 100), so its dressings are not spent on a pull or two.
GlassLoop.startMargin = 10
-- Tries of one finishing step before it is passed over (a shoe that will not go on).
GlassLoop.tries = 2

local number, try = Chores.number, Chores.try
local live = setmetatable({}, {__mode = "k"})
local function now() return getTimestampMs() end

local function typeName(part) return tostring(try(part, "getType") or "") end
local function isFoot(part) local name = typeName(part); return name == "Foot_L" or name == "Foot_R" end
GlassLoop.isFoot = isFoot

local function bodyParts(player)
    local list = {}
    local all = try(try(player, "getBodyDamage"), "getBodyParts")
    for index = 0, all and number(try(all, "size")) - 1 or -1 do list[#list + 1] = all:get(index) end
    return list
end

function GlassLoop.feet(player)
    local list = {}
    for _, part in ipairs(bodyParts(player)) do if isFoot(part) then list[#list + 1] = part end end
    return list
end

-- The round under way, and the receipt it lives in.
function GlassLoop.round(player)
    local record = Receipt.get(player, GlassLoop.id)
    return record and record.glass, record
end

-- ------------------------------------------------------------------ the glass

function GlassLoop.hasGlass(square) return square ~= nil and try(square, "getBrokenGlass") ~= nil end
function GlassLoop.onGlass(player) return GlassLoop.hasGlass(player:getSquare()) end

local function squareAt(spot)
    local cell = getCell and getCell()
    return spot and cell and cell:getGridSquare(spot.x, spot.y, spot.z) or nil
end
local function spotOf(square) return {x = square:getX(), y = square:getY(), z = square:getZ()} end

-- The square the player chose with the world menu, or nil.
function GlassLoop.chosen(player)
    local spot = player:getModData()[GlassLoop.key]
    if type(spot) ~= "table" or type(spot.x) ~= "number" then return nil end
    return spot
end

function GlassLoop.pick(player, square)
    Saved.set(player, GlassLoop.key, spotOf(square))
    GlassLoop.seen = nil
    Log.event(player, "glass.chosen", "x", square:getX(), "y", square:getY(), "z", square:getZ())
end

function GlassLoop.forget(player)
    Saved.set(player, GlassLoop.key, nil)
    GlassLoop.seen = nil
    Log.event(player, "glass.forgotten")
end

-- Within the search radius on the survivor's floor, where the safehouse rules let it stand.
local function near(player, square)
    local here = player:getSquare()
    if not (here and square) or here:getZ() ~= square:getZ() then return false end
    local reach = Options.searchRadius()
    return math.abs(square:getX() - here:getX()) <= reach and math.abs(square:getY() - here:getY()) <= reach
        and Storage.permitted(player, square, true)
end

-- A square beside the glass to step off to: one a survivor can stand on, with no glass, reachable from the glass; a side before a
-- corner.
function GlassLoop.offSquare(glass)
    local cell = getCell and getCell()
    if not (cell and glass) then return nil end
    local best, straight
    for dx = -1, 1 do
        for dy = -1, 1 do
            if dx ~= 0 or dy ~= 0 then
                local square = cell:getGridSquare(glass:getX() + dx, glass:getY() + dy, glass:getZ())
                local side = dx == 0 or dy == 0
                if square and not GlassLoop.hasGlass(square) and Roam.standable(square) == square
                        and (not glass.canReachTo or glass:canReachTo(square)) and (not best or (side and not straight)) then
                    best, straight = square, side
                end
            end
        end
    end
    return best
end

-- The glass a round uses: the chosen square when it still has glass and is in reach, else the nearest the game left within the search
-- radius. Nil and why not. Looked for again at most every two seconds.
function GlassLoop.spot(player)
    local at, here = now(), player:getSquare()
    local seen = GlassLoop.seen
    if seen and seen.player == player and seen.here == here and at >= seen.at and at - seen.at < 2000 then return seen.square, seen.why end
    local square, why
    local chosen = GlassLoop.chosen(player)
    local reach = Options.searchRadius()
    if chosen then
        square = squareAt(chosen)
        if not (square and near(player, square)) then square, why = nil, "The broken glass you chose is out of reach (within " .. reach .. " tiles, on this floor)"
        elseif not GlassLoop.hasGlass(square) then square, why = nil, "The broken glass you chose is gone"
        elseif not GlassLoop.offSquare(square) then square, why = nil, "There is no clear square beside the broken glass you chose to step off to" end
    else
        local away
        Grid.around(player, reach, function(candidate, dx, dy)
            if GlassLoop.hasGlass(candidate) and (not away or dx * dx + dy * dy < away) and Storage.permitted(player, candidate, true)
                    and GlassLoop.offSquare(candidate) then
                square, away = candidate, dx * dx + dy * dy
            end
        end, true)
        if not square then why = "No broken glass within " .. reach .. " tiles on this floor (right-click broken glass to choose it)" end
    end
    GlassLoop.seen = {player = player, here = here, at = at, square = square, why = why}
    return square, why
end

-- ------------------------------------------------------------------ the survivor

function GlassLoop.health(player) return number(try(try(player, "getBodyDamage"), "getOverallBodyHealth")) end
function GlassLoop.startHealth() return math.min(100, Options.glassHealth() + GlassLoop.startMargin) end

-- An infected wound anywhere, by the game's own flag (even one the survivor's First Aid level would not show yet): its part's name.
function GlassLoop.infection(player)
    for _, part in ipairs(bodyParts(player)) do
        if try(part, "isInfectedWound") == true then return FirstAid.partName(part) end
    end
end

local function bleedingElsewhere(player)
    for _, part in ipairs(bodyParts(player)) do
        if not isFoot(part) and try(part, "bleeding") == true then return true end
    end
    return false
end

function GlassLoop.tweezers(player)
    for _, entry in ipairs(Chores.carried(player).items) do
        if FirstAid.roles.tweezers.match(entry.item) then return entry.item end
    end
end

-- What the patch-up afterwards would lack, in words: Treat's own picker over what is carried and within its reach.
function GlassLoop.missing(player)
    local Treat = require "AutoMindful/Treat"
    local pick = FirstAid.picker(player, Treat.radius(player))
    local missing = {}
    if not (pick("suture") or (pick("needle") and pick("thread"))) then missing[#missing + 1] = "a suture needle, or a needle and thread" end
    if not (pick("clean") and pick("clean")) then missing[#missing + 1] = "two clean bandages or rags" end
    if not pick("alcohol") then missing[#missing + 1] = "disinfectant or strong alcohol" end
    return missing
end

-- The First Aid volume the next level is in: a new one with pages to read is a book due.
local function volume(player)
    local Books = require "AutoMindful/Books"
    return Perks and Perks.Doctor and Books.volumeFor(player, Perks.Doctor) or nil
end
function GlassLoop.bookDue(player, round)
    local found = volume(player)
    return found ~= nil and found.info ~= nil and found.volume ~= round.volume
end

local slots = {"SOCKS", "SHOES"}
-- What is worn in the socks and shoes slots now: {item, slot}, socks first.
function GlassLoop.worn(player)
    local list = {}
    local worn = try(player, "getWornItems")
    for _, slot in ipairs(slots) do
        local location = ItemBodyLocation and ItemBodyLocation[slot]
        local item = location and worn and try(worn, "getItem", location)
        if item then list[#list + 1] = {item = item, slot = slot} end
    end
    return list
end

-- The round holds the survivor's feet away from other care while it stands on the glass, and shortly after each of its steps.
function GlassLoop.held(player, at)
    local mark = live[player]
    at = at or now()
    return mark ~= nil and at >= mark and at - mark < GlassLoop.holdMs
end

function GlassLoop.holds(player, part)
    if not isFoot(part) then return false end
    return GlassLoop.round(player) ~= nil and (GlassLoop.onGlass(player) or GlassLoop.held(player))
end

-- The only bleeding is the round's own, on the feet it holds: no reason for the bleeding guard to pause it.
function GlassLoop.ownBleeding(player)
    if not GlassLoop.round(player) or not (GlassLoop.onGlass(player) or GlassLoop.held(player)) then return false end
    local any = false
    for _, part in ipairs(bodyParts(player)) do
        if try(part, "bleeding") == true then
            if not isFoot(part) then return false end
            any = true
        end
    end
    return any
end

-- A round is under way: nothing breaks it off for a book.
function GlassLoop.busy(player) return GlassLoop.round(player) ~= nil end

-- ------------------------------------------------------------------ a round

-- Why a round under way must stop now, or nil.
function GlassLoop.stopReason(player, round, at)
    if not Options.glassLoop() then return "the glass loop was turned off" end
    if Presence.away(player, at) then return "you are away from the controls" end
    local level, why = Danger.read(player)
    if level ~= "clear" then return why end
    local health = GlassLoop.health(player)
    if health <= Options.glassHealth() then return "health is down to " .. math.floor(health) end
    local infected = GlassLoop.infection(player)
    if infected then return "a wound is infected (" .. infected .. ")" end
    if bleedingElsewhere(player) then return "another wound is bleeding" end
    if GlassLoop.bookDue(player, round) then return "the next First Aid book is due" end
    if not GlassLoop.tweezers(player) then return "no tweezers carried" end
    if round.arrived and not GlassLoop.onGlass(player) and not GlassLoop.held(player, at) then return "the round was broken off" end
    return nil
end

-- Whether a new round may start, and why not: the start of its setup, or nil and the reason.
function GlassLoop.ready(player, at)
    -- Turned off: no reason of its own, so the card tells what the other practice waits for.
    if not Options.glassLoop() then return nil end
    if Presence.away(player, at) then return nil, "The glass loop runs only while you are at the controls" end
    local level, why = Danger.read(player)
    if level ~= "clear" then return nil, "Waits: " .. why end
    if CharacterTrait and CharacterTrait.HEMOPHOBIC and player:hasTrait(CharacterTrait.HEMOPHOBIC) then
        return nil, "Not for a survivor who is afraid of blood (Hemophobic)"
    end
    if GlassLoop.health(player) < GlassLoop.startHealth() then return nil, "Waits for health to be back at " .. GlassLoop.startHealth() end
    if GlassLoop.infection(player) then return nil, "Waits until the infected wound has healed" end
    for _, part in ipairs(bodyParts(player)) do
        if try(part, "bleeding") == true then return nil, "Waits until the bleeding is seen to" end
    end
    for _, foot in ipairs(GlassLoop.feet(player)) do
        if not FirstAid.healthy(foot) then return nil, "Waits until both feet have healed" end
    end
    if not GlassLoop.tweezers(player) then return nil, "Needs tweezers carried" end
    local missing = GlassLoop.missing(player)
    if #missing > 0 then return nil, "Needs for the patch-up afterwards: " .. table.concat(missing, "; ") end
    local glass, where = GlassLoop.spot(player)
    if not glass then return nil, where end
    local found = volume(player)
    return {glass = glass, volume = found and found.volume or 0}
end

local function wornNow(player, slot)
    local location = ItemBodyLocation and ItemBodyLocation[slot]
    local worn = try(player, "getWornItems")
    return location and worn and try(worn, "getItem", location) or nil
end

-- The next step of the way back: off the glass, then the socks and shoes back on, socks first. Nil when nothing is left.
-- A step: {key, message, queue} or {key, message, blocked}.
function GlassLoop.finishStep(player, round)
    local here = player:getSquare()
    if GlassLoop.hasGlass(here) then
        local off = GlassLoop.offSquare(here) or squareAt(round.from)
        if not off or GlassLoop.hasGlass(off) then return {key = "off", message = "Stepping off the glass", blocked = "there is no clear square beside the glass"} end
        return {key = "off", message = "Stepping off the glass",
            queue = function() ISTimedActionQueue.add(ISWalkToTimedAction:new(player, off)) end}
    end
    round.tries = round.tries or {}
    for _, worn in ipairs(round.worn or {}) do
        local key = "wear:" .. tostring(worn.id)
        if not wornNow(player, worn.slot) and (round.tries[key] or 0) < GlassLoop.tries then
            local item = Chores.find(player, worn.id)
            if item then
                return {key = key, message = "Putting " .. Chores.name(item) .. " back on",
                    queue = function()
                        if item:getContainer() ~= player:getInventory() then ISInventoryPaneContextMenu.transferIfNeeded(player, item) end
                        ISTimedActionQueue.add(ISWearClothing:new(player, item))
                    end}
            end
        end
    end
    return nil
end

-- The round is over: off the receipt (cleared when nothing else is on it, unless the Runner's restore clears it), the feet let go,
-- and the existing first aid asked to see to every wound once.
function GlassLoop.complete(player, why, record, restoring)
    record = record or Receipt.get(player, GlassLoop.id)
    local round = record and record.glass
    if record then
        record.glass = nil
        if not restoring then
            local left = false
            for _ in pairs(record.bandage or {}) do left = true end
            if left then Receipt.save(player, GlassLoop.id, record) else Receipt.clear(player, GlassLoop.id) end
        end
    end
    live[player] = nil
    local ok, started, message = pcall(function() return require("AutoMindful/Controller").treat(player, nil) end)
    Log.headline(player, "glass.done", "why", why, "pulls", round and round.pulls or 0, "treat", ok and started or false,
        "message", ok and message or tostring(started))
end

-- ------------------------------------------------------------------ the method

local function xpOf(player) return number(try(try(player, "getXp"), "getXP", Perks.Doctor)) end
local function position(player) return math.floor(number(player:getX()) * 2) * 100000 + math.floor(number(player:getY()) * 2) end

-- The next setup of a round under way, or of a new one; nil and why not. A setup: {kind = start, strip, walk, pull or finish, label}.
function GlassLoop.choose(ctx, record)
    local player, at = ctx.player, ctx.now or now()
    local round = record and record.glass
    if not round then
        if record and record.bandage then
            for name in pairs(record.bandage) do
                local part = require("AutoMindful/BandagePractice").part(player, name)
                if part and try(part, "bandaged") == true then return nil, "Waits for the practice dressing to come off" end
            end
        end
        local start, why = GlassLoop.ready(player, at)
        if not start then return nil, why end
        local worn = GlassLoop.worn(player)
        return {kind = "start", glass = start.glass, volume = start.volume, worn = worn,
            label = #worn > 0 and "Taking off socks and shoes for the glass loop" or "Stepping onto the broken glass", gather = {}}
    end
    if not round.stop then
        local why = GlassLoop.stopReason(player, round, at)
        if why then
            round.stop = why
            Receipt.save(player, GlassLoop.id, record)
            Log.event(player, "glass.stop", "why", why, "pulls", round.pulls or 0, "health", GlassLoop.health(player))
        end
    end
    if round.stop then
        local step = GlassLoop.finishStep(player, round)
        if step and not step.blocked then return {kind = "finish", step = step, label = step.message, gather = {}} end
        local why = round.stop
        GlassLoop.complete(player, step and step.blocked or why, record)
        return nil, "The glass loop round is over (" .. why .. "); the wounds are seen to now"
    end
    local worn = GlassLoop.worn(player)
    if #worn > 0 then return {kind = "strip", worn = worn, label = "Taking off socks and shoes for the glass loop", gather = {}} end
    local glass = squareAt(round.spot)
    if not GlassLoop.hasGlass(glass) then
        round.stop = "the broken glass is gone"
        Receipt.save(player, GlassLoop.id, record)
        return GlassLoop.choose(ctx, record)
    end
    if player:getSquare() ~= glass then return {kind = "walk", glass = glass, label = "Stepping onto the broken glass", gather = {}} end
    for _, foot in ipairs(GlassLoop.feet(player)) do
        if try(foot, "haveGlass") == true then
            return {kind = "pull", part = foot, label = "Taking the glass out: " .. FirstAid.partName(foot), gather = {}}
        end
    end
    return nil, "Waiting for the glass to cut"
end

-- The receipt for a new round, written before the socks come off: the glass, where the survivor stood, what was worn.
function GlassLoop.capture(ctx, record, setup)
    if setup.kind ~= "start" then return record end
    record = record or {v = 1}
    local worn = {}
    for _, entry in ipairs(setup.worn) do
        worn[#worn + 1] = {id = Chores.idOf(entry.item), slot = entry.slot, name = Chores.name(entry.item)}
    end
    local here = ctx.player:getSquare()
    record.glass = {spot = spotOf(setup.glass), from = here and spotOf(here) or nil, worn = worn, volume = setup.volume,
        startedAt = ctx.now or now(), pulls = 0}
    Log.headline(ctx.player, "glass.start", "x", setup.glass:getX(), "y", setup.glass:getY(), "worn", #worn,
        "health", GlassLoop.health(ctx.player), "level", ctx.level)
    return record
end

function GlassLoop.step(ctx, setup)
    local player = ctx.player
    local function arm() live[player] = now() end
    if setup.kind == "start" or setup.kind == "strip" then
        local items = {}
        for _, entry in ipairs(setup.worn) do items[#items + 1] = entry.item end
        if #items == 0 then
            -- Barefoot already: the round starts with the walk.
            return GlassLoop.step(ctx, {kind = "walk", glass = setup.glass, label = setup.label})
        end
        local function off()
            local n = 0
            for _, entry in ipairs(GlassLoop.worn(player)) do for _, item in ipairs(items) do if entry.item == item then n = n + 1 end end end
            return #items - n
        end
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 3000,
            queue = function()
                arm()
                -- Shoes first, then socks.
                for index = #items, 1, -1 do ISTimedActionQueue.add(ISUnequipAction:new(player, items[index], 50)) end
            end,
            progress = function() return off() end, units = function() return 0 end,
            settled = function() return off() == #items, "the socks and shoes did not come off" end}
    end
    if setup.kind == "walk" then
        local glass = setup.glass
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 3000,
            queue = function() arm(); ISTimedActionQueue.add(ISWalkToTimedAction:new(player, glass)) end,
            progress = function() return position(player) end, units = function() return 0 end,
            done = function()
                local round, record = GlassLoop.round(player)
                if round and player:getSquare() == glass and not round.arrived then
                    round.arrived = true
                    Receipt.save(player, GlassLoop.id, record)
                end
            end,
            settled = function() return player:getSquare() == glass, "it could not get onto the broken glass" end}
    end
    if setup.kind == "pull" then
        local part, before = setup.part, xpOf(player)
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 5000,
            queue = function()
                arm()
                if try(part, "haveGlass") == true then ISTimedActionQueue.add(ISRemoveGlass:new(player, player, part, false)) end
            end,
            progress = function() return xpOf(player) end,
            -- A pull that paid (on a client the XP comes from the server a moment later, so it is not counted there).
            units = function() return xpOf(player) > before and 1 or 0 end,
            done = function()
                local round, record = GlassLoop.round(player)
                if round and xpOf(player) > before then
                    round.pulls = (round.pulls or 0) + 1
                    Receipt.save(player, GlassLoop.id, record)
                end
                arm()
            end}
    end
    -- finish: one step of the way back.
    local step = setup.step
    return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 3000,
        queue = function()
            arm()
            local round, record = GlassLoop.round(player)
            if round then
                round.tries = round.tries or {}
                round.tries[step.key] = (round.tries[step.key] or 0) + 1
                Receipt.save(player, GlassLoop.id, record)
            end
            step.queue()
        end,
        progress = function() return position(player) + #GlassLoop.worn(player) * 1e11 end, units = function() return 0 end}
end

-- The Runner's restore after a stop, a load, or another entry: the same way back, then the patch-up. quick (a zombie come into view):
-- only the step off the glass, in place.
function GlassLoop.restore(ctx, record, opts)
    local round = record and record.glass
    if not round then return nil end
    local player = ctx.player
    local step = GlassLoop.finishStep(player, round)
    if opts and opts.quick then
        if not (step and step.key == "off") then return nil end
        -- Danger came: the round is over, whatever happens next.
        if not round.stop then
            round.stop = "zombies came into view"
            Receipt.save(player, GlassLoop.id, record)
        end
    end
    if step then
        local queue
        if step.queue then
            queue = function()
                live[player] = now()
                round.tries = round.tries or {}
                round.tries[step.key] = (round.tries[step.key] or 0) + 1
                step.queue()
            end
        end
        return {phase = "firstaid-restore", key = "glass:" .. step.key, kind = "glass", message = step.message .. ".",
            blocked = step.blocked, queue = queue}
    end
    GlassLoop.complete(player, round.stop or "stopped", record, true)
    return nil
end

return GlassLoop
