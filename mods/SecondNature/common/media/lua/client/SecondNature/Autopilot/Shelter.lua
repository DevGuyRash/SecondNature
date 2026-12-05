-- The safety ladder: what Autopilot does when zombies come, by how dangerous it is
-- (Danger.read), whether anyone is at the controls (Presence.level) and how exposed
-- the work leaves the survivor (an activity's declared exposure: still, moving, outdoor).
--
--   danger          present                  away, still               away, moving or outdoor
--   wary (in view)  pause in place, alert    keep still                log off (or hide first)
--   engaged         hands off, alert, sound  log off after 3 s engaged  log off at once
--
-- A player who may be there (input ten seconds ago or more, but not yet "away") gets a
-- countdown and a banner before anything that would log off or walk. Logging off is the
-- game's own Exit: Core.quit, which the stock pause menu calls with no dialog (MainScreen
-- "EXIT"). With a player in the world, IngameState turns it into: stop streaming, a
-- disconnect on a server (GameClient.doDisconnect "exiting"), save, and the main menu.
--
-- Never decides how to pause or walk itself: the Controller's parts do (Shelter.bind).
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Alerts = require "SecondNature/Autopilot/Alerts"
local Banner = require "SecondNature/Autopilot/ShelterBanner"
local Danger = require "SecondNature/Autopilot/Danger"
local Log = require "SecondNature/Autopilot/Log"
local Options = require "SecondNature/Autopilot/Options"
local Outdoors = require "SecondNature/Autopilot/Outdoors"
local Presence = require "SecondNature/Autopilot/Presence"
local Registry = require "SecondNature/Autopilot/Registry"

local Shelter = {}
local P -- the Controller's parts, bound once it has loaded

function Shelter.bind(parts) P = parts end

-- Away, still, engaged: this long before it leaves (a chase reads engaged on one tick and clear on the next).
Shelter.engagedMs = 3000
-- Unsure whether anyone is there: this long to press a key.
Shelter.countdownMs = 15000
-- A chase that clears for less than this is the same chase.
Shelter.gapMs = 1500
-- After danger: still work waits ten quiet seconds (Recovery.dangerQuietMs), work on the move or outdoors a minute.
Shelter.quietMs = {still = 10000, moving = 60000, outdoor = 60000}
-- No zombie this close to the first leg of a walk indoors.
-- A re-seat before leaving may take this long, no more.
Shelter.finishMs = 2500
Shelter.hideTiles = 6
-- What a logged-off survivor leaves for the next load: a client file, never the survivor's mod data.
Shelter.file = "AutoMindful/shelter.txt"

local mind = {}
local function mine(player)
    local entry = mind[player]
    if not entry then entry = {}; mind[player] = entry end
    return entry
end

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- A banner that cannot be drawn never stops the ladder.
local function banner(name, ...) pcall(Banner[name], ...) end

-- ---------------------------------------------------------------- the ladder

-- "logoff", "hide" or "still" (Options > "If zombies come while you are away").
function Shelter.setting()
    return read(function() return Options.dangerAway() end, "logoff")
end

-- The ladder as a table of cases: what to do for one reading. Pure. Fields of `i`:
--   level      "clear" | "wary" | "engaged" (Danger.read)
--   presence   "present" | "unsure" | "away" (Presence.level)
--   exposure   "still" | "moving" | "outdoor" (the running activity's declaration)
--   setting    "logoff" | "hide" | "still"
--   engagedMs  how long it has read engaged without a gap
--   canHide    a room with a door can be reached and the way is clear
--   fleeing    on the way back in from outside, chased: the way in is the way out
-- Returns {act = ...}: run, flee, pause, hands-off (present); still, hide, logoff (away);
-- countdown with `after` = hide or logoff (unsure).
function Shelter.decide(i)
    local level, presence = i.level, i.presence
    if level == "clear" then return {act = "run"} end
    if presence == "present" then
        if level == "engaged" then return {act = "hands-off", alert = "sound"} end
        return {act = "pause", alert = "once"}
    end
    if i.fleeing then return {act = "flee"} end
    local rung = Shelter.awayRung(i)
    if presence == "unsure" and (rung.act == "logoff" or rung.act == "hide") then
        return {act = "countdown", after = rung.act, why = rung.why}
    end
    return rung
end

function Shelter.awayRung(i)
    local exposed = i.exposure ~= "still" and i.exposure ~= nil
    -- Keep still only: it never leaves. (Work on the move or outdoors is not run while away: Shelter.entryHeld.)
    if i.setting == "still" then return {act = "still"} end
    if i.level == "wary" then
        if not exposed then return {act = "still"} end
        if i.setting == "hide" and i.canHide then return {act = "hide"} end
        return {act = "logoff", why = "zombies came into view while the survivor was " .. (i.exposure == "outdoor" and "outdoors" or "on the move")}
    end
    -- Engaged.
    if not exposed and (i.engagedMs or 0) < Shelter.engagedMs then return {act = "still", waiting = Shelter.engagedMs - (i.engagedMs or 0)} end
    return {act = "logoff", why = "zombies came close"}
end

-- Still work waits ten quiet seconds after danger, work on the move or outdoors a minute (plan 4.4).
function Shelter.afterDanger(state, now)
    local seen = state.dangerSeenAt
    if not seen or now < seen then return false end
    return now - seen < Shelter.quietMs[Shelter.exposure(state)]
end

-- Whether an activity may not run now, and why: with "Keep still only", work that is outdoors or on the
-- move waits while the player is away (keeping still outdoors is not a plan).
function Shelter.entryHeld(player, def, now)
    if not def or def.exposure == nil or def.exposure == "still" then return nil end
    if Shelter.setting() ~= "still" then return nil end
    if Presence.level(player, now) ~= "away" then return nil end
    return "Waits while you are away: this is " .. (def.exposure == "outdoor" and "outdoor work" or "work on the move")
        .. " and \"Keep still only\" is chosen."
end

-- How exposed what is running leaves the survivor. A plan's running activity declares it; Autopilot's own
-- care keeps today's rules (it turns back by itself) and counts as still.
function Shelter.exposure(state)
    -- Shut in a room (hiding, or followed in): keeping still, whatever the work was.
    if state.shelter then return "still", nil end
    local plan = state.plan
    local at = plan and (plan.current and plan.current.id or plan.focus)
    local def = at and read(function() return Registry.get(at) end, nil)
    return def and def.exposure or "still", def
end

-- Chased on the way back in from outside, nobody at the controls: not on fire, and the way in is the way out.
local function fleeing(player, state, level)
    if level ~= "engaged" or player:isOnFire() then return false end
    local trip = state.excursion or state.parkedTrip
    return trip ~= nil and trip.outdoor == true and (trip.stage == "homebound" or trip.stage == "resume-home")
end

-- ----------------------------------------------------------------- hiding

local function zombieNear(x, y, tiles)
    local cell = getCell and getCell()
    local list = cell and read(function() return cell:getZombieList() end, nil)
    local size = list and read(function() return tonumber(tostring(list:size())) end, 0) or 0
    for index = 0, math.min(size, 600) - 1 do
        local zombie = read(function() return list:get(index) end, nil)
        if zombie and not read(function() return zombie:isDead() end, false) then
            local zx, zy = read(function() return tonumber(tostring(zombie:getX())) end, nil), read(function() return tonumber(tostring(zombie:getY())) end, nil)
            if zx and zy and (zx - x) ^ 2 + (zy - y) ^ 2 <= tiles * tiles then return true end
        end
    end
    return false
end

-- Where the work started from: a trip's origin, or the plan's roaming origin (plan 4.9).
function Shelter.origin(state)
    local trip = state.excursion or state.parkedTrip
    local roam = state.plan and state.plan.roam
    return trip and trip.origin or roam and roam.origin or nil
end

-- A room with a door that can be reached, with no zombie within six tiles of the first leg (the survivor, the
-- middle of the walk and the door).
function Shelter.canHide(player, state)
    local plan = read(function() return Outdoors.shelterPlan(player, Shelter.origin(state)) end, nil)
    if not plan or not read(function() return Outdoors.shelterActions(player, plan) end, nil) then return false end
    local px, py = read(function() return tonumber(tostring(player:getX())) end, nil), read(function() return tonumber(tostring(player:getY())) end, nil)
    local d = plan.door
    if not px or not py or not d then return false end
    for _, at in ipairs({{px, py}, {(px + d.x) / 2, (py + d.y) / 2}, {d.x, d.y}}) do
        if zombieNear(at[1], at[2], Shelter.hideTiles) then return false end
    end
    return true
end

-- A shelter taken after something followed the survivor in, or by hiding. Present at the time: the old five
-- minutes. Away: it holds while anything is near and for the quiet spell after (a minute: the work was outdoors).
function Shelter.holdOver(shelter, player, now)
    if now < shelter.at then return true end
    if shelter.present and not shelter.hide then return now - shelter.at >= 5 * 60 * 1000 end
    -- Looked at twice a second at most (it scans the zombies the game has loaded).
    if not shelter.checkedAt or now < shelter.checkedAt or now - shelter.checkedAt >= 500 then
        shelter.checkedAt = now
        if Danger.read(player) ~= "clear" or Outdoors.followed(player) then shelter.lastDanger = now end
    end
    return now - (shelter.lastDanger or shelter.at) >= Shelter.quietMs.outdoor
end

-- ---------------------------------------------------------------- leaving

local function gameClock()
    return read(function()
        local time = getGameTime()
        return string.format("%02d:%02d", time:getHour(), time:getMinutes())
    end, nil)
end

local function survivorName(player)
    return read(function()
        local descriptor = player:getDescriptor()
        return descriptor:getForename() .. " " .. descriptor:getSurname()
    end, nil)
end

-- What it was doing, in words for the note.
local function doing(state)
    local current = state.plan and state.plan.current
    if current then return "practising " .. tostring(read(function() return Registry.skillName(current.id) end, nil) or current.id) end
    if state.excursion then return "out on a trip for supplies" end
    return "looking after the survivor"
end

-- One key=value a line. Values never hold a line break.
function Shelter.saveNote(note)
    return read(function()
        local writer = getFileWriter(Shelter.file, true, false)
        if not writer then return false end
        for _, key in ipairs({"who", "at", "why", "doing"}) do
            if note[key] and note[key] ~= "" then writer:write(key .. "=" .. tostring(note[key]):gsub("[\r\n]", " ") .. "\n") end
        end
        writer:close()
        return true
    end, false)
end

function Shelter.loadNote()
    local note, any = {}, false
    read(function()
        local reader = getFileReader(Shelter.file, false)
        if not reader then return end
        local line = reader:readLine()
        while line do
            local key, value = line:match("^(%w+)=(.*)$")
            if key then note[key], any = value, true end
            line = reader:readLine()
        end
        reader:close()
    end)
    return any and note or nil
end

function Shelter.noteText(note)
    return "Logged off" .. (note.at and (" at " .. note.at) or "") .. ": " .. (note.why or "zombies came close")
        .. " while you were away" .. (note.doing and (", " .. note.doing) or "") .. "."
end

-- The stock Exit's own calls (MainScreen "EXIT" in-game): true once the game has been asked to leave. Never with no
-- player in the world: Core.quit then closes the whole game.
function Shelter.quit()
    if not read(function() return getPlayer() end, nil) then return false end
    if type(isQuitCooldown) == "function" and read(isQuitCooldown, false) then return false end
    if type(setGameSpeed) == "function" then pcall(setGameSpeed, 1) end
    if type(pauseSoundAndMusic) == "function" then pcall(pauseSoundAndMusic) end
    if type(setShowPausedMessage) == "function" then pcall(setShowPausedMessage, true) end
    return pcall(function() getCore():quit() end)
end

-- Sound and halo, a headline, a note for the next load, the job remembered as Autopilot, the rejoin held, then the
-- game's own Exit. Returns true once it is under way (or waiting for a quick restore), so nothing else runs.
-- Another local player (split screen) who is not away: Core.quit exits for everyone, so nobody leaves.
function Shelter.othersHere(player, now)
    local count = read(function() return tonumber(tostring(getNumActivePlayers())) end, 1)
    for index = 0, count - 1 do
        local other = read(function() return getSpecificPlayer(index) end, nil)
        if other and other ~= player and not read(function() return other:isDead() end, false) then
            pcall(Presence.observe, other, now)
            if Presence.level(other, now) ~= "away" then return true end
        end
    end
    return false
end

-- Sound and halo, a headline, the plan's in-place restore if it can finish in a second or two, then the game's own
-- Exit; only once the game has taken it are the note, the remembered job and the rejoin hold written. Returns true
-- while it is leaving or waiting for the restore, so nothing else runs.
function Shelter.logOff(player, state, now, why, rung)
    local m = mine(player)
    if m.leaving then return true end
    if Shelter.othersHere(player, now) then return false end
    if not m.announced then
        m.announced = true
        Log.headline(player, "shelter.logoff", "why", why, "rung", rung, "doing", doing(state),
            "setting", Shelter.setting(), "presence", Presence.level(player, now))
        Alerts.raise(player, "logoff", "Zombies are close and nobody is here. Logging off now to keep the survivor safe.", now, true)
        banner("hide")
    end
    -- A magazine in hand that seats without racking goes back in first (Runner.reseat); a second or two at most.
    if not m.reseated then
        m.reseated = true
        if not state.pending and P.planGuard and P.planGuard(player, state, now) then m.finishBy = now + Shelter.finishMs end
    end
    if m.finishBy and now < m.finishBy and #P.queueFor(player) > 0 then return true end
    if not Shelter.quit() then
        -- The game would not take it (no player, or a quit cooldown): it keeps still and asks again next update.
        return false
    end
    m.leaving = {at = now}
    Shelter.saveNote({who = survivorName(player), at = gameClock(), why = why, doing = doing(state)})
    -- Autopilot, not the plan: after the load the survivor is looked after first; what the plan changed is owed by its receipt.
    local Recovery = require "SecondNature/Autopilot/Recovery"
    pcall(Recovery.rememberJob, player, "recovery")
    if isClient() then
        local Rejoin = require "SecondNature/Autopilot/Rejoin"
        pcall(Rejoin.holdDanger)
    end
    return true
end

-- ------------------------------------------------------------------- a tick

local function clearCountdown(m)
    if m.countdown then banner("hide") end
    m.countdown = nil
end

local function reset(player)
    local m = mine(player)
    clearCountdown(m)
    m.engagedAt, m.lastEngaged, m.heldEntry, m.announced, m.reseated, m.finishBy = nil, nil, nil, nil, nil, nil
    return m
end

-- Called every update of a running Autopilot (Recovery.observe). True when it took the update (leaving).
function Shelter.tick(player, state, now)
    if not state.active or state.mode ~= "recovery" then
        if mind[player] then reset(player) end
        return false
    end
    local m = mine(player)
    if m.leaving then return true end
    local level, reason = Danger.read(player)
    -- How long it has read engaged, across the one-tick gaps a chase has.
    if level == "engaged" then
        m.engagedAt = m.engagedAt or now
        m.lastEngaged = now
    elseif m.lastEngaged and (now < m.lastEngaged or now - m.lastEngaged > Shelter.gapMs) then
        m.engagedAt, m.lastEngaged = nil, nil
    end
    local presence = Presence.level(player, now)
    -- A countdown on show runs its 15 seconds even if the away time passes meanwhile; only an AFK click skips it.
    if m.countdown and presence == "away" and not Presence.pinned(player) then presence = "unsure" end
    local exposure, def = Shelter.exposure(state)
    local setting = Shelter.setting()
    -- A moving or outdoor activity already running pauses once when the player goes away with Keep still only.
    local held = Shelter.entryHeld(player, def, now)
    if held and state.plan and state.plan.current and m.heldEntry ~= state.plan.current then
        m.heldEntry = state.plan.current
        Log.event(player, "shelter.hold", "activity", def.id, "exposure", exposure)
        P.pause(player, state, held, "recovery-danger")
    elseif not held then m.heldEntry = nil end
    local engagedMs = m.engagedAt and now - m.engagedAt or 0
    local decision = Shelter.decide({level = level, presence = presence, exposure = exposure, setting = setting, engagedMs = engagedMs,
        fleeing = fleeing(player, state, level),
        canHide = setting == "hide" and level == "wary" and exposure ~= "still" and presence ~= "present" and Shelter.canHide(player, state)})
    local act = decision.act
    -- The player is back, or the danger is gone: whatever was counting down stops.
    if m.countdown and act ~= "countdown" then
        Log.event(player, "shelter.countdown.over", "why", act == "run" and "clear" or presence == "present" and "present" or "danger eased")
        clearCountdown(m)
    end
    if act == "run" then
        m.announced, m.reseated, m.finishBy = nil, nil, nil
        Alerts.clear(player, "zombies-view"); Alerts.clear(player, "zombies-close")
        return false
    end
    if act == "pause" then
        Alerts.raise(player, "zombies-view", "Zombies are in view. Second Nature waits where it is until they are gone.", now, false)
        return false
    end
    if act == "hands-off" then
        Alerts.raise(player, "zombies-close", "Zombies are close: " .. tostring(reason) .. ". Second Nature has its hands off.", now, true)
        return false
    end
    if act == "countdown" then
        local c = m.countdown
        if not c then
            c = {at = now, after = decision.after, why = decision.why or "zombies came close"}
            m.countdown = c
            Log.event(player, "shelter.countdown", "after", c.after, "why", c.why)
            Alerts.raise(player, "countdown", "Zombies nearby: press any key within " .. math.floor(Shelter.countdownMs / 1000)
                .. " seconds or Second Nature will log off.", now, true)
        end
        local left = Shelter.countdownMs - (now - c.at)
        if now >= c.at and left > 0 then
            banner("countdown", player, math.ceil(left / 1000), left / Shelter.countdownMs)
            return false
        end
        -- Nobody pressed anything: as if away.
        clearCountdown(m)
        act, decision = c.after, {act = c.after, why = c.why}
    end
    if act == "hide" then
        local origin = Shelter.origin(state)
        if P.hide(player, state, origin) then
            Log.headline(player, "shelter.hide", "setting", setting, "exposure", exposure)
            return true
        end
        act, decision = "logoff", {act = "logoff", why = decision.why or "zombies came into view"}
    end
    if act == "logoff" then
        return Shelter.logOff(player, state, now, decision.why or "zombies came close", level)
    end
    return false
end

function Shelter.forget(player)
    if mind[player] then reset(player) end
    mind[player] = nil
end

-- A key counts as someone being there, while the countdown is up.
function Shelter.key()
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if player and mind[player] and mind[player].countdown then Presence.key(getTimestampMs()) end
end

-- ------------------------------------------------------------- the next load

Shelter.noteDue = false
function Shelter.onStart() Shelter.noteDue = true end

-- The first update of a local survivor after a load: the note a log-off left, once, for the same survivor.
function Shelter.poll(player)
    if not Shelter.noteDue or not player:isLocalPlayer() then return end
    Shelter.noteDue = false
    local note = Shelter.loadNote()
    if not note then return end
    -- Read once, whoever it was for.
    read(function()
        local writer = getFileWriter(Shelter.file, true, false)
        if writer then writer:close() end
    end)
    local name = survivorName(player)
    if note.who and name and note.who ~= name then return end
    local text = Shelter.noteText(note)
    Log.headline(player, "shelter.note", "text", text)
    banner("note", text)
end

function Shelter.install()
    Hooks.on("autopilot", "OnKeyPressed", function() Shelter.key() end, "shelter.key", {rest = false})
    Hooks.on("autopilot", "OnGameStart", Shelter.onStart, "shelter.start")
    Hooks.on("autopilot", "OnPlayerUpdate", function(player) Shelter.poll(player) end, "shelter.poll", {rest = false})
end

return Shelter
