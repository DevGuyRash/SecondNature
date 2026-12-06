-- Is the player at the controls? See docs/core/index.md, "Body".
--   Presence.input(kind)         the runtime wiring calls this from a key or mouse event: resolves the player with
--                                Body.fromInput() and observes. Nothing here subscribes to anything.
--   Presence.observe(body, kind) input was seen. kind: "key", "step", "aim", "attack", "pad", "chat" are deliberate
--                                (they also end an AFK pin); "click" counts as activity but never ends the pin
--                                (Autopilot's rule: "I am going AFK" counts from the click); "pointer" (the mouse
--                                only moved) is only input
--   Presence.sample(body)        once a frame: reads what the game shows of the player's own input (movement, aim,
--                                attack, a controller, the chat box, the mouse) and observes it
--   Presence.lastInput(body)     wall-clock ms of the last input
--   Presence.aloneMs(body)       ms since the last input (0 before any)
--   Presence.quietMs(body)       ms since the last deliberate input: after an AFK pin the pointer alone does not count
--   Presence.level(body)         "present", "unsure" or "away"
--   Presence.pin(body, on)       "I am going AFK": the pointer alone no longer counts, a key, click or step does
--   Presence.attending(body)     input within 15 s: a map or menu left open by somebody who walked off is no reason
--                                to wait. Ordinary windows never count (the user: "having open windows should NOT be
--                                cause for pause")
--   Presence.acting(body)        the first reason the player is doing something themselves, or nil
--   Presence.away(body)          the one reading of "nobody is at the controls": the level is "away", or the activity is
--                                asleep or afk (no key, click, step or aim for the afk time, a moving pointer alone does not count)
--   Presence.awayActivity(act)   whether an activity name is asleep or afk
--   Presence.activity(body)      asleep / afk / driving / seated / fighting / moving / sitting / busy / idle
--   Presence.mapOpen(body), Presence.menuOpen(body), Presence.inspecting(body)   a map or dialog, a right-click menu,
--                                either of them while attending. mapOpen keeps its scan of the windows for 250 ms
--   Presence.refresh(body)       the next mapOpen scans the windows again at once (Escape, a new queue head: a map
--                                opened a moment ago must count for the key that closes it)
--   Presence.mine(body, ms)      aiming and attacking for the next `ms` are the survivor's own, not the player's
--   Presence.paused(body)        called while the game is paused: whoever unpauses it is present
--   Presence.config              the two thresholds with a settings source, both functions the Settings service
--                                replaces: awayMs (default 15 s, Autopilot's) and afkMs (default 60 s, Defense's
--                                afkSeconds). Present (10 s) and attending (15 s) are fixed
-- Time is wall-clock milliseconds (Clock.wallMs): input at the controls does not stop for a pause.
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Control = require "SecondNature/Core/Body/Control"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Body = require "SecondNature/Core/Body/Body"

local Presence = {}

Presence.config = {
    awayMs = function() return 15000 end, -- Autopilot's default ("counts you as away after": 15 seconds)
    afkMs = function() return 60000 end,  -- Defense's "afk": no movement or aim for this long (its afkSeconds option)
}

local PRESENT_MS = 10000 -- quieter than this and the player is "unsure" rather than "present"
local ATTEND_MS = 15000  -- a map or menu counts while input is this recent

-- Deliberate input ends an AFK pin; a click is activity (it counts for attending) but leaves the pin.
local UNPINS = { key = true, step = true, aim = true, attack = true, pad = true, chat = true }
local ACTIVE = { key = true, click = true, step = true, aim = true, attack = true, pad = true, chat = true }

local function now() return Clock.wallMs() end

local function entry(body)
    local e = body.presence
    if not e then
        e = { seen = now() }
        body.presence = e
    end
    return e
end

function Presence.observe(body, kind)
    if not body then return end
    local e, at = entry(body), now()
    e.input = at
    if ACTIVE[kind] then e.act = at end
    if UNPINS[kind] then e.pinned = nil end
    -- (The afk clock: a key, a click, a step, an aim, an attack, the pad or the chat box. The pointer moving alone does not reset it.)
    if ACTIVE[kind] then e.moveAt = at end
    if kind == "attack" then e.attackAt = at end
end

function Presence.input(kind)
    Presence.observe(Body.fromInput(), kind)
end

function Presence.paused(body)
    if body then entry(body).paused = true end
end

function Presence.pin(body, on)
    if body then entry(body).pinned = on and true or nil end
end

function Presence.pinned(body) return body ~= nil and entry(body).pinned == true end

function Presence.forget(body)
    if body then body.presence = nil end
end

function Presence.mine(body, ms)
    if body then entry(body).mineUntil = now() + (Num.of(ms, 0)) end
end

local function ours(body)
    local drive = body.drive
    return (drive and drive.aim == true) or now() < (entry(body).mineUntil or 0)
end

-- A controller held by this player: a stick off centre or any button down. Reads only; a call the game lacks is
-- skipped (a function list indexed by number, because ipairs would stop at the first missing call).
local function padActive(body)
    local id = Num.of(Safe.call(body.character, "getJoypadBind"), -1)
    if id < 0 then return false end
    return Safe.read(function()
        local function moved(axis) return axis ~= nil and math.abs(Num.of(axis(id), 0)) > 0.15 end
        if moved(getJoypadMovementAxisX) or moved(getJoypadMovementAxisY)
                or moved(getJoypadAimingAxisX) or moved(getJoypadAimingAxisY) then return true end
        local buttons = { isJoypadUp, isJoypadDown, isJoypadLeft, isJoypadRight, isJoypadLBPressed, isJoypadRBPressed,
            isJoypadLTPressed, isJoypadRTPressed, isJoypadLeftStickButtonPressed, isJoypadRightStickButtonPressed }
        for index = 1, 10 do
            local pressed = buttons[index]
            if pressed and pressed(id) then return true end
        end
        if JoypadButton and JoypadButton.isButtonDown then
            local count = type(getButtonCount) == "function" and Num.of(getButtonCount(id), 16) or 16
            if count < 1 or count > 64 then count = 16 end
            for button = 0, count - 1 do
                if JoypadButton.isButtonDown(id, button) then return true end
            end
        end
        return false
    end, false) == true
end

function Presence.sample(body)
    if not body then return end
    local e, at, c = entry(body), now(), body.character
    if not e.input then e.input = at end
    if not e.act then e.act = e.input end
    -- Coming out of a pause is somebody at the controls (the click on Play is gone by now).
    if e.paused then
        e.paused, e.input, e.act = nil, at, at
    end
    local mine = ours(body)
    local atKeyboard = Body.fromInput() == body
    -- Typing in the chat box: the game then withholds key events, but someone is there.
    if atKeyboard and ISChat and ISChat.focused == true then
        Presence.observe(body, "chat")
        return
    end
    if Safe.call(c, "pressedMovement", true) == true then Presence.observe(body, "step") return end
    -- The physical aim press is the player's even while Control forces the survivor's aim.
    if Safe.call(c, "pressedAim") == true then Presence.observe(body, "aim") return end
    if not mine then
        if Safe.call(c, "isAiming") == true then Presence.observe(body, "aim") return end
        if Safe.call(c, "isAttacking") == true then Presence.observe(body, "attack") return end
    end
    if padActive(body) then Presence.observe(body, "pad") return end
    if not atKeyboard or type(getMouseX) ~= "function" then return end
    local x, y = getMouseX(), getMouseY and getMouseY()
    local clicked = type(isMouseButtonDown) == "function"
        and (isMouseButtonDown(0) or isMouseButtonDown(1) or isMouseButtonDown(2))
    if x ~= e.x or y ~= e.y or clicked then
        e.x, e.y = x, y
        Presence.observe(body, clicked and "click" or "pointer")
    end
end

function Presence.lastInput(body)
    if not body then return nil end
    local e = entry(body)
    local at = now()
    -- A clock that went back (a new session): counted from now.
    if e.input and e.input > at then e.input = at end
    if e.act and e.act > at then e.act = at end
    return e.input
end

local function aloneMs(body)
    local last = Presence.lastInput(body)
    return last and now() - last or 0
end

-- Time since something deliberate: after an AFK pin the pointer alone does not count.
local function quietMs(body)
    local e = entry(body)
    Presence.lastInput(body)
    local last = e.pinned and (e.act or e.input) or e.input
    return last and now() - last or 0
end

function Presence.aloneMs(body) return body and aloneMs(body) or 0 end

function Presence.quietMs(body) return body and quietMs(body) or 0 end

function Presence.level(body)
    if not body then return "away" end
    local alone = aloneMs(body)
    if Presence.pinned(body) or alone >= Num.of(Presence.config.awayMs(), 15000) then return "away" end
    if alone < PRESENT_MS then return "present" end
    return "unsure"
end

function Presence.attending(body)
    if not body then return false end
    local idle = Presence.pinned(body) and quietMs(body) or aloneMs(body)
    return idle < ATTEND_MS
end

-- A right-click menu is shown: its options listed and itself visible.
local function visibleOptions(menu)
    if not menu or not menu.options or menu.options[1] == nil then return false end
    if Safe.call(menu, "isVisible") ~= true then return false end
    return not menu.isReallyVisible or Safe.call(menu, "isReallyVisible") == true
end

function Presence.menuOpen(body)
    if not body or body.num == nil or type(getPlayerContextMenu) ~= "function" then return false end
    local menu = Safe.try(getPlayerContextMenu, body.num)
    if visibleOptions(menu) then return true end
    -- In single-menu mode the root can be hidden while a submenu is open.
    if menu and menu.instanceMap and #menu.instanceMap > 0 and Safe.call(menu, "isOptionSingleMenu") == true then
        for _, child in ipairs(menu.instanceMap) do
            if visibleOptions(child) then return true end
        end
    end
    return false
end

-- A mouse button is down (left or right) for the player who has the mouse: a click is under way, and what it presses (a
-- button of a window, a menu row) must still be there when it is let go. Never true for a player on a controller.
function Presence.clicking(body)
    if not body or Body.fromInput() ~= body or type(isMouseButtonDown) ~= "function" then return false end
    return isMouseButtonDown(0) == true or isMouseButtonDown(1) == true
end

-- A stock confirmation (ISModalDialog or a class derived from it) is often added to the UI without being the game's
-- registered modal (the Sleep? question, for one): the class chain tells.
local function modalDialog(panel)
    local class = panel and getmetatable(panel)
    for _ = 1, 12 do
        if type(class) ~= "table" then return false end
        if rawget(class, "Type") == "ISModalDialog" then return true end
        class = getmetatable(class)
    end
    return false
end

function Presence.refresh(body)
    local e = body and body.presence
    if e then e.windowChecked = nil end
end

-- A map or a dialog of this player's is open, whoever is at the controls.
function Presence.mapOpen(body)
    if not body or body.num == nil then return false end
    local index, at = body.num, now()
    local world = ISWorldMap_instance
    if world and world.playerNum == index and Safe.call(world, "isVisible") == true then return true end
    local modal = UIManager and UIManager.getModal and Safe.try(UIManager.getModal)
    if modal and Safe.call(modal, "isVisible") == true then
        local panel = modal.getTable and Safe.call(modal, "getTable")
        if not panel or panel.playerNum == nil or panel.playerNum == index then return true end
    end
    if not (UIManager and UIManager.getUI) then return false end
    local e = entry(body)
    if e.windowChecked and at >= e.windowChecked and at - e.windowChecked < 250 then return e.paperMapOpen == true end
    e.windowChecked, e.paperMapOpen = at, false
    local elements = Safe.try(UIManager.getUI)
    for i = 0, (elements and Num.of(Safe.call(elements, "size"), 0) or 0) - 1 do
        local element = Safe.call(elements, "get", i)
        local panel = element and element.getTable and Safe.call(element, "getTable")
        local owner = panel and ((panel.Type == "ISMapWrapper" and panel.mapUI and panel.mapUI.playerNum)
            or (modalDialog(panel) and (panel.player or panel.playerNum or index)))
        if owner == index and not panel.isCollapsed and Safe.call(panel, "isReallyVisible") == true then
            e.paperMapOpen = true
            break
        end
    end
    return e.paperMapOpen
end

function Presence.inspecting(body)
    return Presence.attending(body) and (Presence.mapOpen(body) or Presence.menuOpen(body))
end

local function flag(character, method, ...) return Safe.call(character, method, ...) == true end

-- A module holds the body (below the player's own input): what the survivor does under that claim is not the player's.
local function claimed(body)
    local held = body.control and body.control.owner
    return held ~= nil and held.priority < Control.PRIORITY.input
end

-- Whether the inventory drag belongs to this player: the game keeps the pane being dragged from in
-- ISMouseDrag.draggingFocus, a pane that knows its player; with no pane named it is the keyboard's player's.
local function draggingHere(body)
    if not (ISMouseDrag and ISMouseDrag.dragging ~= nil) then return false end
    local focus = ISMouseDrag.draggingFocus
    local owner = type(focus) == "table" and Num.of(focus.player, nil) or nil
    if owner ~= nil then return owner == body.num end
    return Body.fromInput() == body
end

-- What the player is doing themselves, first reason wins; nil when they are doing nothing that should hold work off.
-- Aim and attacks the survivor makes on its own (Presence.mine, Control's aim gait) are not counted, but the physical
-- aim press always is; neither are its own sitting, sleeping and vehicle under a module's claim. A text box and a drag
-- count only for the player they belong to and only while that player is at the controls (attending): a stale focus
-- or drag left behind is not acting for ever.
function Presence.acting(body)
    if not body then return "absent" end
    local c = body.character
    if flag(c, "isDead") then return "dead" end
    local own = claimed(body)
    if flag(c, "isAsleep") and not own then return "asleep" end
    if not body:square() then return "absent" end
    local mine = ours(body)
    if flag(c, "pressedAim") then return "aiming" end
    if not mine then
        if flag(c, "isAiming") then return "aiming" end
        if flag(c, "isAttacking") then return "attacking" end
        if flag(c, "isShoving") or flag(c, "isPerformingShoveAnimation") then return "shoving" end
    end
    local moving = flag(c, "pressedMovement", false)
    if moving and (flag(c, "isRunning") or flag(c, "isSprinting")) then return "running" end
    if flag(c, "isClimbing") then return "climbing" end
    if flag(c, "isbFalling") then return "falling" end
    if flag(c, "isKnockedDown") then return "knocked down" end
    if flag(c, "isPerformingGrappleAnimation") then return "grappled" end
    if not own then
        if Safe.call(c, "getVehicle") ~= nil then return "in a vehicle" end
        if flag(c, "isSitOnGround") or flag(c, "isSittingOnFurniture") then return "sitting" end
    end
    if moving then return "moving" end
    if flag(c, "isDraggingCorpse") then return "dragging a corpse" end
    local attending = Presence.attending(body)
    if attending and Body.fromInput() == body and type(getCore) == "function" then
        local core = Safe.try(getCore)
        if core and Safe.call(core, "isDoingTextEntry") == true then return "typing" end
    end
    if attending and draggingHere(body) then return "dragging" end
    local cell = type(getCell) == "function" and Safe.try(getCell)
    if attending and cell and body.num ~= nil and Safe.call(cell, "getDrag", body.num) ~= nil then return "dragging" end
    local search = ISSearchManager and ISSearchManager.players and ISSearchManager.players[c]
    if type(search) == "table" and search.isSearchMode == true then return "searching" end
    local trade = ISTradingUI and ISTradingUI.GetUIForPlayer and Safe.try(ISTradingUI.GetUIForPlayer, c)
    if trade and Safe.call(trade, "isVisible") == true then return "trading" end
    return nil
end

local WALKING = { ISWalkToTimedAction = true, ISPathFindAction = true }

-- Defense's classifier, generic: no mod or action names are involved except the walking actions, which are movement.
function Presence.activity(body)
    if not body then return "idle" end
    local c = body.character
    local car = Safe.call(c, "getVehicle")
    if car and Safe.call(car, "isStopped") ~= true then return "driving" end
    if flag(c, "isAsleep") then return "asleep" end
    local e = entry(body)
    local quiet = now() - (e.moveAt or e.seen or now())
    local afk = Num.of(Presence.config.afkMs(), 60000)
    if car then
        if quiet >= afk then return "afk" end
        if Safe.call(car, "isDriver", c) == true and Safe.call(car, "isEngineRunning") == true then return "driving" end
        return "seated"
    end
    local recentAttack = (entry(body).attackAt or -1e12) > now() - 3000
    if flag(c, "isAiming") and not ours(body) or recentAttack then return "fighting" end
    if flag(c, "pressedMovement", false) then return "moving" end
    if quiet >= afk then return "afk" end
    if flag(c, "isSitting") or flag(c, "isResting") or flag(c, "isSitOnGround") or flag(c, "isSittingOnFurniture") then
        return "sitting"
    end
    local queue = body:queue()
    local head = queue and queue.queue and queue.queue[1]
    if head and not head.secondNatureOwner and not WALKING[head.Type] then return "busy" end
    if flag(c, "isPlayerMoving") then return "moving" end
    return "idle"
end

-- Asleep or afk: the activities that read as nobody at the controls, however the pointer moves.
function Presence.awayActivity(activity) return activity == "asleep" or activity == "afk" end

-- The one question "is this player away?": every gate that decides between a present player and an absent one asks this
-- (Defense's trigger and whose a takeover is, its rung, the safety ladder and so Autopilot's rungs).
function Presence.away(body)
    if not body then return true end
    return Presence.level(body) == "away" or Presence.awayActivity(Presence.activity(body))
end

return Presence
