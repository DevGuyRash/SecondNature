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
-- What it does. A round walks, shoes on, to a clear square beside the glass the player chose (right-click it) or the nearest the game
-- left within the search radius; only there it takes the socks and shoes off (broken footwear stays on: it protects nothing and the
-- game will not put it back on), steps onto the glass and takes glass out with tweezers, one foot at a time, nothing else between.
-- The round is its own record (GlassRound), not the plan's receipt, and it alone ends it: GlassLoop.tick runs at the top
-- of every Controller update, before any guard or care break, and on any stop (Stop, a load, health at the threshold, danger of any
-- level, the player away, an infected wound, another wound bleeding, a critical thirst or hunger, the next First Aid book due, the
-- glass out of reach, the setting off, the round broken off) it owns the survivor until its one way out is done: the shoes and socks
-- back on where it stands (shoes on, no new cut), off the glass, and the existing first aid asked to see to every wound once
-- (Controller.treat). Refused steps are tried again; the shoes and the ask are never given up. While a round exists Autopilot's first
-- aid and the bleeding guard leave the feet to it, and its care breaks wait for anything short of critical.
local Chores = require "SecondNature/Autopilot/Chores"
local Find = require "SecondNature/Core/Items/Find"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Danger = require "SecondNature/Core/Safety/Danger"
local Body = require "SecondNature/Core/Body/Body"
-- Read when first used: the Registry loads the activity with every other, and FirstAid brings the game's doctor actions with it.
local FirstAid = setmetatable({}, {__index = function(_, key) return require("SecondNature/Autopilot/FirstAid")[key] end})
local Grid = require "SecondNature/Autopilot/Grid"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Presence = require "SecondNature/Core/Body/Presence"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Roam = require "SecondNature/Autopilot/Roam"
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local Storage = require "SecondNature/Autopilot/Storage"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local GlassLoop = {}
GlassLoop.id = "firstaid"
-- The chosen glass, and the round under way (both kept with the survivor by State, never sent).
GlassLoop.key, GlassLoop.roundKey = Keys.Glass, Keys.GlassRound
-- A round starts only this far above the stop (capped at 100), so its dressings are not spent on a pull or two.
GlassLoop.startMargin = 10
-- How long the approach may take, how long the first cut may take to arrive (a server sends it), and the wait before a refused
-- step of the way out is tried again (ms); walks tried before the glass counts as out of reach.
GlassLoop.approachMs, GlassLoop.cutMs, GlassLoop.retryMs, GlassLoop.walkTries = 60000, 10000, 2000, 2

local retryAt = setmetatable({}, {__mode = "k"})
-- Glass it could not get to, by square, until when (ms): passed over for ten minutes.
local unreachable = {}
GlassLoop.unreachableMs = 600000
local function now() return getTimestampMs() end

local function typeName(part) return tostring(Safe.call(part, "getType") or "") end
local function isFoot(part) local name = typeName(part); return name == "Foot_L" or name == "Foot_R" end
GlassLoop.isFoot = isFoot

local function bodyParts(player)
    local list = {}
    local all = Safe.call(Safe.call(player, "getBodyDamage"), "getBodyParts")
    for index = 0, all and Num.of(Safe.call(all, "size"), 0) - 1 or -1 do list[#list + 1] = all:get(index) end
    return list
end

function GlassLoop.feet(player)
    local list = {}
    for _, part in ipairs(bodyParts(player)) do if isFoot(part) then list[#list + 1] = part end end
    return list
end

-- ------------------------------------------------------------------ the round's record

function GlassLoop.round(player)
    local round = player:getModData()[GlassLoop.roundKey]
    return type(round) == "table" and round or nil
end
local function save(player, round) State.set(player, "GlassRound", round) end

-- The feet are the round's while it exists: Autopilot's first aid leaves them to it (Recovery.firstAid).
function GlassLoop.holds(player, part) return isFoot(part) and GlassLoop.round(player) ~= nil end

-- ------------------------------------------------------------------ the glass

function GlassLoop.hasGlass(square) return square ~= nil and Safe.call(square, "getBrokenGlass") ~= nil end
function GlassLoop.onGlass(player) return GlassLoop.hasGlass(player:getSquare()) end

local function squareAt(spot)
    local cell = getCell and getCell()
    return spot and cell and cell:getGridSquare(spot.x, spot.y, spot.z) or nil
end
local function spotOf(square) return {x = square:getX(), y = square:getY(), z = square:getZ()} end
local function blocked(square)
    local until_ = square and unreachable[square:getX() .. ":" .. square:getY() .. ":" .. square:getZ()]
    return until_ ~= nil and now() < until_
end
local function at(player, spot)
    local here = player:getSquare()
    return here ~= nil and spot ~= nil and here:getX() == spot.x and here:getY() == spot.y and here:getZ() == spot.z
end

-- The square the player chose with the world menu, or nil.
function GlassLoop.chosen(player)
    local spot = player:getModData()[GlassLoop.key]
    if type(spot) ~= "table" or type(spot.x) ~= "number" then return nil end
    return spot
end

function GlassLoop.pick(player, square)
    State.set(player, "Glass", spotOf(square))
    GlassLoop.seen = nil
    log:event("glass.chosen", {"x", square:getX(), "y", square:getY(), "z", square:getZ()}, player)
end

function GlassLoop.forget(player)
    State.set(player, "Glass", nil)
    GlassLoop.seen = nil
    log:event("glass.forgotten", nil, player)
end

-- Within the search radius on the survivor's floor, where the safehouse rules let it stand.
local function near(player, square)
    local here = player:getSquare()
    if not (here and square) or here:getZ() ~= square:getZ() then return false end
    local reach = Options.searchRadius()
    return math.abs(square:getX() - here:getX()) <= reach and math.abs(square:getY() - here:getY()) <= reach
        and Find.permitted(player, square, "interact")
end

-- A square beside the glass to stand on with shoes off and to step off to: one a survivor can stand on, with no glass, reachable
-- from the glass; a side before a corner.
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
-- radius; and the clear square beside it. Nil and why not. Looked for again at most every two seconds.
function GlassLoop.spot(player)
    local stamp, here = now(), player:getSquare()
    local seen = GlassLoop.seen
    if seen and seen.player == player and seen.here == here and stamp >= seen.at and stamp - seen.at < 2000 then return seen.square, seen.why end
    local square, why
    local chosen = GlassLoop.chosen(player)
    local reach = Options.searchRadius()
    if chosen then
        square = squareAt(chosen)
        if not (square and near(player, square)) then square, why = nil, "The broken glass you chose is out of reach (within " .. reach .. " tiles, on this floor)"
        elseif not GlassLoop.hasGlass(square) then square, why = nil, "The broken glass you chose is gone"
        elseif blocked(square) then square, why = nil, "The broken glass you chose cannot be reached"
        elseif not GlassLoop.offSquare(square) then square, why = nil, "There is no clear square beside the broken glass you chose" end
    else
        local away
        Grid.around(player, reach, function(candidate, dx, dy)
            if GlassLoop.hasGlass(candidate) and not blocked(candidate) and (not away or dx * dx + dy * dy < away) and Find.permitted(player, candidate, "interact")
                    and GlassLoop.offSquare(candidate) then
                square, away = candidate, dx * dx + dy * dy
            end
        end, true)
        if not square then why = "No broken glass it can get to within " .. reach .. " tiles on this floor (right-click broken glass to choose it)" end
    end
    GlassLoop.seen = {player = player, here = here, at = stamp, square = square, why = why}
    return square, why
end

-- ------------------------------------------------------------------ the survivor

function GlassLoop.health(player) return Num.of(Safe.call(Safe.call(player, "getBodyDamage"), "getOverallBodyHealth"), 0) end
function GlassLoop.startHealth() return math.min(100, Options.glassHealth() + GlassLoop.startMargin) end

-- An infected wound anywhere, by the game's own flag (even one the survivor's First Aid level would not show yet): its part's name.
function GlassLoop.infection(player)
    for _, part in ipairs(bodyParts(player)) do
        if Safe.call(part, "isInfectedWound") == true then return FirstAid.partName(part) end
    end
end

local function bleeding(player, feetToo)
    for _, part in ipairs(bodyParts(player)) do
        if (feetToo or not isFoot(part)) and Safe.call(part, "bleeding") == true then return true end
    end
    return false
end

function GlassLoop.tweezers(player)
    for _, entry in ipairs(Chores.carried(player).items) do
        if FirstAid.roles.tweezers.match(entry.item) then return entry.item end
    end
end

-- Stitches the survivor carries: a suture needle is one, a needle with thread is one for each use of thread.
local function stitches(player)
    local sutures, needle, thread = 0, false, 0
    for _, entry in ipairs(Chores.carried(player).items) do
        local item = entry.item
        -- First aid passes favourites over, so they do not count.
        if not Grid.favorite(item) then
            if FirstAid.roles.suture.match(item) then sutures = sutures + 1
            elseif FirstAid.roles.needle.match(item) then needle = true
            elseif FirstAid.roles.thread.match(item) then thread = thread + math.max(1, Num.of(Safe.call(item, "getCurrentUses"), 0)) end
        end
    end
    return sutures + (needle and thread or 0)
end

-- What the patch-up of two deep foot wounds would lack, in words: two spare clean dressings carried (beyond the last five, not
-- favourites), two stitches, and disinfectant within first aid's reach.
function GlassLoop.missing(player)
    local missing = {}
    if #require("SecondNature/Autopilot/BandagePractice").spares(player) < 2 then
        missing[#missing + 1] = "two spare clean bandages or rags (beyond the last five of a kind, not favourites)"
    end
    if stitches(player) < 2 then missing[#missing + 1] = "two suture needles, or a needle and thread for two stitches" end
    local Treat = require "SecondNature/Autopilot/Treat"
    if not FirstAid.picker(player, Treat.radius(player))("alcohol") then missing[#missing + 1] = "disinfectant or strong alcohol" end
    return missing
end

-- The First Aid volume the next level is in: a new one with pages to read is a book due.
local function volume(player)
    local Books = require "SecondNature/Autopilot/Books"
    return Perks and Perks.Doctor and Books.volumeFor(player, Perks.Doctor) or nil
end
function GlassLoop.bookDue(player, round)
    local found = volume(player)
    return found ~= nil and found.info ~= nil and found.volume ~= round.volume
end

local slots = {"SHOES", "SOCKS"}
local function wornIn(player, slot)
    local location = ItemBodyLocation and ItemBodyLocation[slot]
    local worn = Safe.call(player, "getWornItems")
    return location and worn and Safe.call(worn, "getItem", location) or nil
end
-- What comes off for a round: the shoes and socks worn, shoes first, but not broken ones.
function GlassLoop.worn(player)
    local list = {}
    for _, slot in ipairs(slots) do
        local item = wornIn(player, slot)
        if item and Safe.call(item, "isBroken") ~= true then list[#list + 1] = {item = item, slot = slot} end
    end
    return list
end

local function footGlass(player)
    for _, foot in ipairs(GlassLoop.feet(player)) do if Safe.call(foot, "haveGlass") == true then return foot end end
end

-- Any wound first aid would see to now.
local function wounded(player)
    for _, part in ipairs(bodyParts(player)) do
        if FirstAid.danger(player, part) > 0 then return true end
    end
    return false
end

-- Whether the plan running now is the one this round belongs to.
local function running(state)
    local plan = state and state.active and state.plan
    if not plan or plan.ending then return false end
    for _, entry in ipairs(plan.entries or {}) do
        if entry.id == GlassLoop.id and entry.status ~= "done" then return true end
    end
    return false
end

-- Why a round under way must stop now, or nil.
function GlassLoop.stopReason(player, round, state, at)
    if not running(state) then return "First Aid is not running any more" end
    if not Options.glassLoop() then return "the glass loop was turned off" end
    if Presence.level(Body.of(player)) == "away" then return "you are away from the controls" end
    local level, why = Danger.read(Body.of(player))
    if level ~= "clear" then return why end
    local health = GlassLoop.health(player)
    if health <= Options.glassHealth() then return "health is down to " .. math.floor(health) end
    local infected = GlassLoop.infection(player)
    if infected then return "a wound is infected (" .. infected .. ")" end
    if bleeding(player, false) then return "another wound is bleeding" end
    local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
    if Needs.critical(player, "water") or Needs.critical(player, "food") then return "thirst or hunger is critical" end
    if GlassLoop.bookDue(player, round) then return "the next First Aid book is due" end
    if not GlassLoop.tweezers(player) then return "no tweezers carried" end
    if not round.arrived and ((round.walkFails or 0) >= GlassLoop.walkTries
            or (round.startedAt and at >= round.startedAt and at - round.startedAt >= GlassLoop.approachMs)) then
        return "the broken glass cannot be reached"
    end
    if round.arrived and not GlassLoop.onGlass(player) then return "the round was broken off" end
    return nil
end

local function latch(player, round, why)
    round.stop = why
    if why == "the broken glass cannot be reached" and round.spot then
        unreachable[round.spot.x .. ":" .. round.spot.y .. ":" .. round.spot.z] = now() + GlassLoop.unreachableMs
        GlassLoop.seen = nil
    end
    save(player, round)
    log:headline("glass.stop", {"why", why, "pulls", round.pulls or 0, "health", GlassLoop.health(player), "stage", round.stage}, player)
end

local function exiting(action) action.glassExit = true; return action end

-- A step of the way out is tried again only after a pause when the last try was the same step (the game refused it, or it did not
-- take); a new step goes at once.
local function attempt(player, at, key)
    local last = retryAt[player]
    if last and last.key == key and at >= last.at and at - last.at < GlassLoop.retryMs then return false end
    retryAt[player] = {key = key, at = at}
    return true
end

-- The one way out of a round, a step at a time, whatever ended it: shoes and socks back on where the survivor stands, off the glass,
-- then first aid asked for every wound. True while it has the survivor; false once the round is gone.
local function exitStep(player, state, queue, at, round)
    for _, action in ipairs(queue) do if action.glassExit then return true end end
    local head = queue[1]
    if head then
        -- Its own work (a pull, a walk) stops at once; something the player started is waited for.
        if state and require("SecondNature/Core/Body/Actions").mine(head, "autopilot") then ISTimedActionQueue.clear(player) else return true end
    end
    local inventory = player:getInventory()
    for _, worn in ipairs(round.worn or {}) do
        if not wornIn(player, worn.slot) then
            local item = Chores.find(player, worn.id)
            if item then
                if not attempt(player, at, "wear:" .. worn.slot) then return true end
                if item:getContainer() ~= inventory then
                    ISTimedActionQueue.add(exiting(Transfer.move(player, item, item:getContainer(), inventory)))
                end
                ISTimedActionQueue.add(exiting(ISWearClothing:new(player, item)))
                log:event("glass.exit", {"step", "wear", "slot", worn.slot}, player)
                return true
            end
        end
    end
    if GlassLoop.onGlass(player) and (round.offTries or 0) < 3 then
        local off = squareAt(round.beside)
        if not off or GlassLoop.hasGlass(off) then off = GlassLoop.offSquare(player:getSquare()) end
        if off then
            if not attempt(player, at, "off") then return true end
            round.offTries = (round.offTries or 0) + 1
            save(player, round)
            ISTimedActionQueue.add(exiting(ISWalkToTimedAction:new(player, off)))
            log:event("glass.exit", {"step", "off", "try", round.offTries}, player)
            return true
        end
    end
    if wounded(player) then
        if not attempt(player, at, "treat") then return true end
        local ok, started, message = pcall(function() return require("SecondNature/Autopilot/Controller").treat(player, nil) end)
        if not (ok and started) then
            log:event("glass.exit", {"step", "treat", "refused", ok and message or tostring(started)}, player)
            return true
        end
    end
    save(player, nil)
    retryAt[player] = nil
    log:headline("glass.done", {"why", round.stop, "pulls", round.pulls or 0, "health", GlassLoop.health(player)}, player)
    return false
end

-- Every Controller update, before any guard, care break or pause: a round that must stop owns the survivor until its way out is
-- done, and so does one waiting on the glass for its first cut (a server sends it a moment later). True while it has the survivor.
function GlassLoop.tick(player, state, queue, at)
    local round = GlassLoop.round(player)
    if not round then return false end
    if not round.stop then
        local why = GlassLoop.stopReason(player, round, state, at)
        if why then latch(player, round, why) end
    end
    if round.stop then return exitStep(player, state, queue, at, round) end
    if round.stage == "on" and GlassLoop.onGlass(player) then
        if not round.arrived then round.arrived = true; save(player, round) end
        if #queue == 0 and not footGlass(player) then
            round.cutWait = round.cutWait or at
            if at - round.cutWait < GlassLoop.cutMs then return true end
            latch(player, round, "the glass did not cut")
            return exitStep(player, state, queue, at, round)
        end
    end
    round.cutWait = nil
    return false
end

-- ------------------------------------------------------------------ starting a round

-- What the feet need before a round, as a setup (good stitches out, a dressing off a healed foot), or nil and why they must wait.
local function feetReady(player)
    for _, foot in ipairs(GlassLoop.feet(player)) do
        if not FirstAid.healthy(foot) then
            local stitchTime = Num.of(Safe.call(foot, "getStitchTime"), 0)
            if stitchTime > 0 and stitchTime > FirstAid.policy.goodStitch then
                return {kind = "unstitch", part = foot, label = "Taking the healed stitches out: " .. FirstAid.partName(foot), gather = {}}
            elseif stitchTime > 0 then
                return nil, "Waits for the stitches in the feet to heal"
            elseif FirstAid.healedUnder(foot) then
                return {kind = "unbandage", part = foot, label = "Taking the dressing off the healed foot: " .. FirstAid.partName(foot), gather = {}}
            end
            return nil, "Waits until both feet have healed"
        end
    end
    return true
end

-- Whether a new round may start: its start, a setup for the feet first, or nil and why not.
function GlassLoop.ready(player, at)
    -- Turned off: no reason of its own, so the card tells what the other practice waits for.
    if not Options.glassLoop() then return nil end
    if Presence.level(Body.of(player)) == "away" then return nil, "The glass loop runs only while you are at the controls" end
    local level, why = Danger.read(Body.of(player))
    if level ~= "clear" then return nil, "Waits: " .. why end
    if CharacterTrait and CharacterTrait.HEMOPHOBIC and player:hasTrait(CharacterTrait.HEMOPHOBIC) then
        return nil, "Not for a survivor who is afraid of blood (Hemophobic)"
    end
    if GlassLoop.infection(player) then return nil, "Waits until the infected wound has healed" end
    if bleeding(player, true) then return nil, "Waits until the bleeding is seen to" end
    local feet, wait = feetReady(player)
    if feet ~= true then return feet, wait end
    if GlassLoop.health(player) < GlassLoop.startHealth() then return nil, "Waits for health to be back at " .. GlassLoop.startHealth() end
    if not GlassLoop.tweezers(player) then return nil, "Needs tweezers carried" end
    local missing = GlassLoop.missing(player)
    if #missing > 0 then return nil, "Needs for the patch-up afterwards: " .. table.concat(missing, "; ") end
    local glass, where = GlassLoop.spot(player)
    if not glass then return nil, where end
    local found = volume(player)
    return {kind = "start", glass = glass, beside = GlassLoop.offSquare(glass), volume = found and found.volume or 0}
end

-- ------------------------------------------------------------------ the method

local function xpOf(player) return Num.of(Safe.call(Safe.call(player, "getXp"), "getXP", Perks.Doctor), 0) end
local function position(player) return math.floor(Num.of(player:getX(), 0) * 2) * 100000 + math.floor(Num.of(player:getY(), 0) * 2) end

-- Where the round goes next from here: walk to the square beside the glass, take the shoes off there, or step on.
local function route(player, round, beside)
    if not at(player, beside) and round.stage == "approach" then return "approach" end
    if #GlassLoop.worn(player) > 0 and round.stage ~= "on" then return "strip" end
    return "on"
end

-- The next setup of a round under way, or of a new one; nil and why not. Setups of a round read no book first (noBook).
function GlassLoop.choose(ctx)
    local player, stamp = ctx.player, ctx.now or now()
    local round = GlassLoop.round(player)
    if not round then
        local record = Receipt.get(player, GlassLoop.id)
        for name in pairs(record and record.bandage or {}) do
            local part = require("SecondNature/Autopilot/BandagePractice").part(player, name)
            if part and Safe.call(part, "bandaged") == true then return nil, "Waits for the practice dressing to come off" end
        end
        local start, why = GlassLoop.ready(player, stamp)
        if not start or start.kind ~= "start" then return start, why end
        local first = route(player, {stage = "approach"}, spotOf(start.beside))
        return {kind = "start", first = first, glass = start.glass, beside = start.beside, volume = start.volume, noBook = true, gather = {},
            label = first == "approach" and "Walking to the broken glass" or first == "strip" and "Taking off shoes and socks beside the broken glass"
                or "Stepping onto the broken glass"}
    end
    -- (GlassLoop.tick asks this at the top of every update; asked again here, nothing more is queued in the pass that ends the round.)
    if not round.stop then
        local why = GlassLoop.stopReason(player, round, ctx.state, stamp)
        if why then latch(player, round, why) end
    end
    if round.stop then return nil, "The glass loop round is ending (" .. round.stop .. ")" end
    local glass, beside = squareAt(round.spot), squareAt(round.beside)
    if not (glass and beside) then return nil, "The glass loop round's ground is not loaded" end
    if round.stage ~= "on" or not GlassLoop.onGlass(player) then
        local kind = route(player, round, round.beside)
        local labels = {approach = "Walking to the broken glass", strip = "Taking off shoes and socks beside the broken glass",
            on = "Stepping onto the broken glass"}
        return {kind = kind, glass = glass, beside = beside, noBook = true, gather = {}, label = labels[kind]}
    end
    local foot = footGlass(player)
    if foot then
        return {kind = "pull", part = foot, noBook = true, gather = {}, label = "Taking the glass out: " .. FirstAid.partName(foot)}
    end
    return nil, "Waiting for the glass to cut"
end

function GlassLoop.step(ctx, setup)
    local player = ctx.player
    local kind = setup.kind
    if kind == "unstitch" or kind == "unbandage" then
        local part = setup.part
        local function done() return kind == "unstitch" and Num.of(Safe.call(part, "getStitchTime"), 0) <= 0 or kind == "unbandage" and Safe.call(part, "bandaged") ~= true end
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 6000,
            queue = function()
                local action = FirstAid.action(player, {kind = kind, part = part})
                if action then ISTimedActionQueue.add(action) end
            end,
            progress = function() return done() and 1 or 0 end, units = function() return 0 end,
            settled = function() return done(), "the feet could not be readied" end}
    end
    if kind == "start" then
        -- The round is written down before anything moves: from here on it alone ends it (GlassLoop.tick).
        local here = player:getSquare()
        local round = {stage = "approach", spot = spotOf(setup.glass), beside = spotOf(setup.beside), from = here and spotOf(here) or nil,
            worn = {}, volume = setup.volume, startedAt = now(), pulls = 0}
        save(player, round)
        log:headline("glass.start", {"x", setup.glass:getX(), "y", setup.glass:getY(), "health", GlassLoop.health(player), "level", ctx.level}, player)
        kind = setup.first
    end
    local round = GlassLoop.round(player)
    if kind == "approach" then
        local beside = setup.beside
        local function there() return at(player, spotOf(beside)) end
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 3000,
            queue = function() ISTimedActionQueue.add(ISWalkToTimedAction:new(player, beside)) end,
            progress = function() return position(player) end, units = function() return 0 end,
            done = function()
                local now = GlassLoop.round(player)
                if now and not there() then now.walkFails = (now.walkFails or 0) + 1; save(player, now) end
            end,
            settled = function() return there(), "it could not get to the broken glass" end}
    end
    if kind == "strip" then
        local items = {}
        for _, entry in ipairs(GlassLoop.worn(player)) do
            items[#items + 1] = entry.item
            -- What comes off is written down first, by item and slot, so the way out puts the same back on.
            local known = false
            for _, worn in ipairs(round.worn) do if worn.id == Chores.idOf(entry.item) then known = true end end
            if not known then round.worn[#round.worn + 1] = {id = Chores.idOf(entry.item), slot = entry.slot, name = Chores.name(entry.item)} end
        end
        round.stage = "strip"
        save(player, round)
        local function off()
            local n = 0
            for _, item in ipairs(items) do if Safe.call(item, "isWorn") ~= true then n = n + 1 end end
            return n
        end
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 3000,
            queue = function() for _, item in ipairs(items) do ISTimedActionQueue.add(ISUnequipAction:new(player, item, 50)) end end,
            progress = function() return off() end, units = function() return 0 end,
            settled = function() return off() == #items, "the shoes and socks did not come off" end}
    end
    if kind == "on" then
        local glass = setup.glass
        round.stage = "on"
        save(player, round)
        return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 3000,
            queue = function() ISTimedActionQueue.add(ISWalkToTimedAction:new(player, glass)) end,
            progress = function() return position(player) end, units = function() return 0 end,
            settled = function() return GlassLoop.onGlass(player), "it could not step onto the broken glass" end}
    end
    -- pull
    local part, before = setup.part, xpOf(player)
    return {phase = "firstaid-glass", message = setup.label .. ".", unitMs = 5000,
        queue = function()
            if Safe.call(part, "haveGlass") == true then ISTimedActionQueue.add(ISRemoveGlass:new(player, player, part, false)) end
        end,
        progress = function() return xpOf(player) end,
        -- A pull that paid (on a client the XP comes from the server a moment later, so it is not counted there).
        units = function() return xpOf(player) > before and 1 or 0 end,
        done = function()
            local now = GlassLoop.round(player)
            if now and xpOf(player) > before then now.pulls = (now.pulls or 0) + 1; save(player, now) end
        end}
end

return GlassLoop
