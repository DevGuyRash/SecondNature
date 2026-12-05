-- Is someone at the controls? Recovery helps differently while you work, while
-- you pause for a moment, and while you are away for hours. Nothing here acts;
-- it only says how long the survivor has been left alone.
local Options = require "SecondNature/Autopilot/Options"

local Presence = {}
local seen = {}

-- Milliseconds the survivor must have been left alone before each kind of help
-- may take over their body. Supplies at hand and dying needs are not listed:
-- those never wait.
Presence.policy = {
    posture = 10000,    -- sit down, read, practise for relief, wash
    topUp = 10000,      -- preventive bites and sips within reach
    pressing = 5000,    -- walk for a second moodle
    due = 15000,        -- walk for a first moodle
    early = 30000,      -- walk for a need the game does not show yet
    explore = 30000,    -- look into containers nobody has opened
    sleep = 60000,
    idle = 120000,      -- optional work when nothing needs doing: meditate ahead, study, stock up
}

local function entry(player)
    local e = seen[player]
    if not e then e = {}; seen[player] = e end
    return e
end

function Presence.touch(player, now)
    local e = entry(player)
    e.input, e.act = now, now
    e.pinned = nil
end

-- A controller held by this player (the first or a split-screen player): a stick
-- off centre or any button down. Reads only, and nothing here throws if the game
-- lacks a call.
local function joypadActive(player)
    local id = player.getJoypadBind and player:getJoypadBind()
    if type(id) ~= "number" or id < 0 then return false end
    local ok, active = pcall(function()
        local function moved(axis) return axis and math.abs(axis(id) or 0) > 0.15 end
        if moved(getJoypadMovementAxisX) or moved(getJoypadMovementAxisY)
                or moved(getJoypadAimingAxisX) or moved(getJoypadAimingAxisY) then return true end
        -- The pad, the shoulders and triggers, the stick clicks (LuaManager.GlobalObject).
        -- (By index: a call the game lacks leaves a hole that ipairs would stop at.)
        local buttons = {isJoypadUp, isJoypadDown, isJoypadLeft, isJoypadRight, isJoypadLBPressed, isJoypadRBPressed,
            isJoypadLTPressed, isJoypadRTPressed, isJoypadLeftStickButtonPressed, isJoypadRightStickButtonPressed}
        for index = 1, 10 do
            local pressed = buttons[index]
            if pressed and pressed(id) then return true end
        end
        -- Every button, face buttons included, the way the game's own pad setup polls
        -- them (JoyPadSetup: JoypadButton.isButtonDown(pad, index) up to getButtonCount).
        if JoypadButton and JoypadButton.isButtonDown then
            local count = type(getButtonCount) == "function" and getButtonCount(id) or 16
            if type(count) ~= "number" or count < 1 or count > 64 then count = 16 end
            for button = 0, count - 1 do
                if JoypadButton.isButtonDown(id, button) then return true end
            end
        end
        return false
    end)
    return ok and active == true
end

-- Reads only. The mouse and keyboard belong to the first player; everyone's
-- movement and aim come from the survivor, and a controller from its player.
function Presence.observe(player, now)
    local e = entry(player)
    if not e.input then e.input = now end
    if not e.act then e.act = e.input end
    -- Coming out of a pause is somebody at the controls (the click on Play is gone by now).
    if e.paused then e.paused, e.input, e.act = nil, now, now end
    -- Typing in the chat box: the game then withholds key events, but someone is there.
    if player:getPlayerNum() == 0 and ISChat and ISChat.focused == true then
        e.input, e.act, e.pinned = now, now, nil
        return
    end
    -- Aim that Movement's own walk forces is not the player at the controls.
    local ownAim = require("SecondNature/Autopilot/Movement").forcedAim[player] == true
    if player:pressedMovement(true) or (player:isAiming() and not ownAim) or player:isAttacking() or joypadActive(player) then
        e.input, e.act, e.pinned = now, now, nil
        return
    end
    if player:getPlayerNum() ~= 0 or not getMouseX then return end
    local x, y = getMouseX(), getMouseY()
    local clicked = isMouseButtonDown and (isMouseButtonDown(0) or isMouseButtonDown(1) or isMouseButtonDown(2))
    if x ~= e.x or y ~= e.y or clicked then
        e.x, e.y, e.input = x, y, now
    end
    if clicked then e.act = now end
end

-- Called while the game is paused: whoever unpauses it is present.
function Presence.paused(player) entry(player).paused = true end

function Presence.key(now)
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if player then Presence.touch(player, now) end
end

function Presence.aloneMs(player, now)
    local e = entry(player)
    local input = e.input or now
    if now < input then e.input, input = now, now end
    return now - input
end

-- "I am going AFK" counts from the click, whatever the mouse does afterwards.
-- A key, a step or an aim takes it back.
function Presence.pin(player, away)
    entry(player).pinned = away or nil
end

function Presence.pinned(player) return entry(player).pinned == true end

-- Time since the player last did something deliberate: a key, a click, a step, an aim,
-- a pad. After I am going AFK the pointer alone does not count (a jiggler, a nudge);
-- otherwise it does, as for away.
function Presence.quietMs(player, now)
    local e = entry(player)
    local last = e.pinned and (e.act or e.input) or e.input
    if not last then return 0 end
    -- A clock set back: counted from now, as for away.
    if now < last then e.act, e.input = math.min(e.act or now, now), math.min(e.input or now, now); return 0 end
    return now - last
end

function Presence.away(player, now)
    return Presence.pinned(player) or Presence.aloneMs(player, now) >= Options.awayMs()
end

-- "present" (input within the last ten seconds), "unsure" (from ten seconds up to the away
-- time, with no AFK click) or "away". The safety ladder counts down before it acts on unsure.
function Presence.level(player, now)
    if Presence.away(player, now) then return "away" end
    if Presence.aloneMs(player, now) < Presence.policy.posture then return "present" end
    return "unsure"
end

function Presence.forget(player) seen[player] = nil end

return Presence
