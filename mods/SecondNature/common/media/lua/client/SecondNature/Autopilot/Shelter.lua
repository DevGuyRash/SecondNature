-- Autopilot's rungs of the safety ladder (Core/Safety/Ladder owns the machinery: the danger reading, who is at the
-- controls, the countdown, one rung at a time). What Autopilot does, by how dangerous it is, whether anyone is at the
-- controls and how exposed the work leaves the survivor (an activity's declared exposure: still, moving, outdoor):
--
--   danger          present                  away, still               away, moving or outdoor
--   wary (in view)  pause in place, alert    keep still                log off (or hide first)
--   engaged         hands off, alert, sound  log off after 3 s engaged  log off at once
--
-- Its rungs: "autopilot.pause" (order 100: a present player is warned and the work pauses; away, it keeps still),
-- "autopilot.hide" (300: a room with a door) and "autopilot.logoff" (400). The ladder counts down before hiding or logging
-- off when a player may be there. Logging off is the game's own Exit: Core.quit, which the stock pause menu calls with
-- no dialog (MainScreen "EXIT"). With a player in the world, IngameState turns it into: stop streaming, a disconnect on a
-- server (GameClient.doDisconnect "exiting"), save, and the main menu.
--
-- Never decides how to pause or walk itself: the Controller's parts do (Shelter.bind).
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Store = require "SecondNature/Core/Data/Store"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Body = require "SecondNature/Core/Body/Body"
local Danger = require "SecondNature/Core/Safety/Danger"
local Ladder = require "SecondNature/Core/Safety/Ladder"
local Alerts = require "SecondNature/Autopilot/Alerts"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Outdoors = require "SecondNature/Autopilot/Outdoors"
local Presence = require "SecondNature/Core/Body/Presence"
local Registry = require "SecondNature/Autopilot/Registry"

local Shelter = {}
local P -- the Controller's parts, bound once it has loaded

function Shelter.bind(parts) P = parts end

-- Away, still, engaged: this long before it leaves.
Shelter.engagedMs = 3000
-- After danger: still work waits ten quiet seconds (Recovery.dangerQuietMs), work on the move or outdoors a minute.
Shelter.quietMs = {still = 10000, moving = 60000, outdoor = 60000}
-- A re-seat before leaving may take this long, no more.
Shelter.finishMs = 2500
-- No zombie this close to the first leg of a walk indoors.
Shelter.hideTiles = 6
-- What a logged-off survivor leaves for the next load: a client file, never the survivor's mod data.
Shelter.file = "autopilot/shelter"

local mind = {}
local function mine(player)
    local entry = mind[player]
    if not entry then entry = {}; mind[player] = entry end
    return entry
end

local read = Safe.read

-- The banner is UI: loaded when there is something to show.
local function banner(name, ...)
    local Banner = require "SecondNature/Core/UI/Banner"
    return pcall(Banner[name], ...)
end

-- ---------------------------------------------------------------- the rules

-- "fight", "logoff", "hide" or "still" (Options > "If zombies come while you are away"). "fight" is "logoff" with the ladder's
-- fight-or-flee rung allowed to act first (Shelter.tick passes it on); nothing here names the module that registers one.
function Shelter.setting()
    return read(function() return Options.dangerAway() end, "logoff")
end

-- What Autopilot wants for one reading. Pure. Fields of `i`:
--   level      "clear" | "wary" | "engaged" (Danger.read)
--   presence   "present" | "unsure" | "away" (an unsure player is asked first by the ladder's countdown)
--   exposure   "still" | "moving" | "outdoor" (the running activity's declaration)
--   setting    "fight" | "logoff" | "hide" | "still" ("fight" decides as "logoff": the rung before it is the ladder's)
--   engagedMs  how long it has read engaged without a gap
--   canHide    a room with a door can be reached and the way is clear
--   fleeing    on the way back in from outside, chased: the way in is the way out
-- Returns {act = ...}: run, flee, pause, hands-off (present); still, hide, logoff (away or unsure).
function Shelter.decide(i)
    local level, presence = i.level, i.presence
    if level == "clear" then return {act = "run"} end
    if presence == "present" then
        if level == "engaged" then return {act = "hands-off", alert = "sound"} end
        return {act = "pause", alert = "once"}
    end
    if i.fleeing then return {act = "flee"} end
    return Shelter.awayRung(i)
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
    if Presence.level(Body.of(player)) ~= "away" then return nil end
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
    local px, py = Num.of(Safe.call(player, "getX")), Num.of(Safe.call(player, "getY"))
    local d = plan.door
    if not px or not py or not d then return false end
    -- One walk over the loaded zombies for the three points, stopped at the first close one (Core/Safety/Danger).
    return not Danger.within(Body.of(player), Shelter.hideTiles, px, py, (px + d.x) / 2, (py + d.y) / 2, d.x, d.y)
end

-- A shelter taken after something followed the survivor in, or by hiding. Present at the time: the old five
-- minutes. Away: it holds while anything is near and for the quiet spell after (a minute: the work was outdoors).
function Shelter.holdOver(shelter, player, now)
    if now < shelter.at then return true end
    if shelter.present and not shelter.hide then return now - shelter.at >= 5 * 60 * 1000 end
    -- Looked at twice a second at most (it scans the zombies the game has loaded).
    if not shelter.checkedAt or now < shelter.checkedAt or now - shelter.checkedAt >= 500 then
        shelter.checkedAt = now
        if Danger.read(Body.of(player)) ~= "clear" or Outdoors.followed(player) then shelter.lastDanger = now end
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

-- Core/Data/Store: key to text. Values never hold a line break.
function Shelter.saveNote(note)
    local out = {}
    for _, key in ipairs({"who", "at", "why", "doing"}) do
        if note[key] and note[key] ~= "" then out[key] = (tostring(note[key]):gsub("[\r\n]", " ")) end
    end
    return read(function() return Store.save(Shelter.file, out) == true end, false)
end

function Shelter.loadNote()
    local note, any = {}, false
    read(function()
        local value = Store.load(Shelter.file)
        for key, text in pairs(type(value) == "table" and value or {}) do
            if type(key) == "string" and key:match("^%w+$") then note[key], any = tostring(text), true end
        end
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

-- Another local player (split screen) who is not away: Core.quit exits for everyone, so nobody leaves.
function Shelter.othersHere(player, now)
    local count = Num.of(Safe.try(getNumActivePlayers), 1)
    for index = 0, count - 1 do
        local other = read(function() return getSpecificPlayer(index) end, nil)
        if other and other ~= player and not read(function() return other:isDead() end, false) then
            pcall(Presence.sample, Body.of(other))
            if Presence.level(Body.of(other)) ~= "away" then return true end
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
        log:headline("shelter.logoff", {"why", why, "rung", rung, "doing", doing(state), "setting", Shelter.setting(), "presence", Presence.level(Body.of(player))}, player)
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

-- ------------------------------------------------------------------ the rungs

-- What Autopilot wants for this reading, worked out once per reading (and again if the countdown ran out).
local function wants(r)
    if r.autopilot and r.autopilotFor == r.presence then return r.autopilot end
    local player = r.body.character
    local m = mine(player)
    local state = m.state or {}
    local exposure = Shelter.exposure(state)
    local setting = Shelter.setting()
    local d = Shelter.decide({level = r.level, presence = r.presence, exposure = exposure, setting = setting,
        engagedMs = r.engagedMs, fleeing = fleeing(player, state, r.level),
        canHide = setting == "hide" and r.level == "wary" and exposure ~= "still" and r.presence ~= "present"
            and Shelter.canHide(player, state)})
    d.exposure, d.setting = exposure, setting
    r.autopilot, r.autopilotFor = d, r.presence
    return d
end

local held = {pause = true, ["hands-off"] = true, still = true, flee = true}

Shelter.rungs = {
    {id = "autopilot.pause", owner = "autopilot", order = 100,
        applies = function(r) return held[wants(r).act] == true end,
        act = function(r)
            local d, player = wants(r), r.body.character
            if d.act == "pause" then
                Alerts.raise(player, "zombies-view", "Zombies are in view. Second Nature waits where it is until they are gone.", r.now, false)
            elseif d.act == "hands-off" then
                Alerts.raise(player, "zombies-close", "Zombies are close: " .. tostring(r.reason) .. ". Second Nature has its hands off.", r.now, true)
            end
            return "keep"
        end,
        release = function(r, why)
            if why ~= "clear" then return end
            Alerts.clear(r.body.character, "zombies-view"); Alerts.clear(r.body.character, "zombies-close")
        end},
    {id = "autopilot.hide", owner = "autopilot", order = 300, ask = true, words = "log off",
        warn = function(r, seconds) Shelter.warn(r, seconds) end,
        applies = function(r) return wants(r).act == "hide" end,
        act = function(r)
            local player = r.body.character
            local state = mine(player).state or {}
            if not P.hide(player, state, Shelter.origin(state)) then return false end
            local d = wants(r)
            log:headline("shelter.hide", {"setting", d.setting, "exposure", d.exposure}, player)
            return true
        end},
    {id = "autopilot.logoff", owner = "autopilot", order = 400, ask = true, words = "log off",
        warn = function(r, seconds) Shelter.warn(r, seconds) end,
        -- Hiding that cannot be done logs off.
        applies = function(r) local act = wants(r).act return act == "logoff" or act == "hide" end,
        act = function(r)
            local player, d = r.body.character, wants(r)
            local why = d.why or (d.act == "hide" and "zombies came into view") or "zombies came close"
            return Shelter.logOff(player, mine(player).state or {}, r.now, why, r.level)
        end,
        holding = function(r) return mind[r.body.character] ~= nil and mind[r.body.character].leaving ~= nil end,
        release = function(r, why)
            local m = mind[r.body.character]
            if m and why ~= "changed" then m.announced, m.reseated, m.finishBy = nil, nil, nil end
        end},
}

function Shelter.warn(r, seconds)
    Alerts.raise(r.body.character, "countdown", "Zombies nearby: press any key within " .. seconds
        .. " seconds or Second Nature will log off.", r.now, true)
end

-- ------------------------------------------------------------------- a tick

-- Called every update of a running Autopilot (Recovery.observe). True when the ladder took the update (leaving, hiding).
function Shelter.tick(player, state, now)
    local body = Body.of(player)
    if not state.active or state.mode ~= "recovery" then
        if mind[player] then Shelter.forget(player) end
        return false
    end
    local m = mine(player)
    if m.leaving then return true end
    m.state = state
    -- A moving or outdoor activity already running pauses once when the player goes away with Keep still only.
    local exposure, def = Shelter.exposure(state)
    local hold = Shelter.entryHeld(player, def, now)
    if hold and state.plan and state.plan.current and m.heldEntry ~= state.plan.current then
        m.heldEntry = state.plan.current
        log:event("shelter.hold", {"activity", def.id, "exposure", exposure}, player)
        P.pause(player, state, hold, "recovery-danger")
    elseif not hold then m.heldEntry = nil end
    -- (The fight-or-flee rung, when a module has registered one, acts only for the "fight" choice.)
    local took = Ladder.tick(body, now, {defend = Shelter.setting() == "fight"})
    return took == true
end

function Shelter.forget(player)
    Ladder.forget(Body.of(player), "autopilot")
    mind[player] = nil
end

-- A key counts as someone being there, while the countdown is up.
function Shelter.key()
    local body = Body.fromInput()
    if body and Ladder.counting(body) then Ladder.here(body) end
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
    read(function() Store.save(Shelter.file, {}) end)
    local name = survivorName(player)
    if note.who and name and note.who ~= name then return end
    local text = Shelter.noteText(note)
    log:headline("shelter.note", {"text", text}, player)
    banner("show", {kind = "note", title = "Second Nature logged off", text = text, tone = "warn", button = "Close",
        onButton = function() banner("hide") end, id = "autopilot.banner"})
end

function Shelter.install()
    for _, rung in ipairs(Shelter.rungs) do Ladder.rung(rung) end
    Hooks.on("autopilot", "OnKeyPressed", function() Shelter.key() end, "shelter.key", {rest = false})
    Hooks.on("autopilot", "OnGameStart", Shelter.onStart, "shelter.start")
    Hooks.on("autopilot", "OnPlayerUpdate", function(player) Shelter.poll(player) end, "shelter.poll", {rest = false})
end

return Shelter
