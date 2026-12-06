-- Body/Presence against player doubles. Thresholds are the contract's: present under 10 s, away at Autopilot's default
-- 15 s, attending within 15 s; the reasons and activities are the ones the former code named. Times are worked by hand.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

local clock = S.clock(1000000)
local Body = S.fresh "SecondNature/Core/Body/Body"
local Presence = S.fresh "SecondNature/Core/Body/Presence"
D.stockQueue()

local function newBody(opts)
    local p = D.player(opts)
    return Body.of(p), p
end

-- observe, lastInput, level -------------------------------------------------------------------------------------------
local body = newBody()
Presence.observe(body, "key")
eq(Presence.lastInput(body), 1000000, "the last input is the clock at the key")
eq(Presence.level(body), "present", "just now is present")
clock.ms = 1009999
eq(Presence.level(body), "present", "9.999 s is still present")
clock.ms = 1010000
eq(Presence.level(body), "unsure", "10 s is unsure")
clock.ms = 1014999
eq(Presence.level(body), "unsure", "14.999 s is unsure")
clock.ms = 1015000
eq(Presence.level(body), "away", "15 s is away, Autopilot's default")
Presence.config.awayMs = function() return 60000 end
eq(Presence.level(body), "unsure", "the away threshold is injected: 60 s now")
clock.ms = 1060000
eq(Presence.level(body), "away", "and reached at 60 s")
Presence.config.awayMs = function() return 15000 end
clock.ms = 1100000
Presence.observe(body, "key")
eq(Presence.level(body), "present", "a key brings the player back")
clock.ms = 1000
eq(Presence.level(body), "present", "a clock that went back counts from now, not for ever")
eq(Presence.lastInput(body), 1000, "and the stamp is corrected")
eq(Presence.level(nil), "away", "no body is away")

-- the AFK pin and the pointer --------------------------------------------------------------------------------------
clock.ms = 2000000
Presence.observe(body, "key")
Presence.pin(body, true)
eq(Presence.level(body), "away", "pinned is away at once")
clock.ms = 2005000
Presence.observe(body, "pointer")
eq(Presence.level(body), "away", "the pointer alone does not end the pin")
eq(Presence.attending(body), true, "five seconds after the deliberate input, still attending")
clock.ms = 2016000
Presence.observe(body, "pointer")
eq(Presence.attending(body), false, "a jiggled pointer over the last 15 s deliberate input is not attending")
Presence.observe(body, "step")
eq(Presence.level(body), "present", "a step ends the pin")
Presence.pin(body, true)
clock.ms = clock.ms + 20000
Presence.observe(body, "click")
eq(Presence.pinned(body), true, "a click does not end the pin (Autopilot's rule: it counts from the click)")
eq(Presence.level(body), "away", "and the player is still away")
eq(Presence.attending(body), true, "but the click is activity: a map just used is attended")
Presence.observe(body, "key")
eq(Presence.pinned(body), false, "a key does")

-- attending ---------------------------------------------------------------------------------------------------------
clock.ms = 3000000
Presence.observe(body, "pointer")
clock.ms = 3014999
eq(Presence.attending(body), true, "14.999 s after input: attending")
clock.ms = 3015000
eq(Presence.attending(body), false, "15 s: not attending")
eq(Presence.attending(nil), false, "no body is not attending")

-- input(kind) belongs to the keyboard's player --------------------------------------------------------------------
local players = { [0] = D.player({ num = 0, pad = 0 }), [1] = D.player({ num = 1 }) }
getNumActivePlayers = function() return D.int(2) end
getSpecificPlayer = function(index) return players[index] end
local pad, keyboard = Body.of(players[0]), Body.of(players[1])
clock.ms = 4000000
Presence.input("key")
eq(Presence.lastInput(keyboard), 4000000, "a key event reaches the player the keyboard belongs to")
eq(Presence.lastInput(pad), nil, "and not the one on a controller")
getNumActivePlayers, getSpecificPlayer = nil, nil
Presence.input("key")

-- sample reads the player's own input ---------------------------------------------------------------------------------
local b, p = newBody({ num = 0 })
local mouse = { x = 10, y = 10, down = false }
getNumActivePlayers = function() return D.int(1) end
getSpecificPlayer = function() return p end
getMouseX, getMouseY = function() return mouse.x end, function() return mouse.y end
isMouseButtonDown = function() return mouse.down end
clock.ms = 5000000
Presence.sample(b)
eq(Presence.lastInput(b), 5000000, "the first sample starts the clock")
clock.ms = 5003000
Presence.sample(b)
eq(Presence.lastInput(b), 5000000, "nothing moved, nothing seen")
mouse.x = 11
Presence.sample(b)
eq(Presence.lastInput(b), 5003000, "the pointer moved: input")
Presence.pin(b, true)
clock.ms = 5004000
mouse.x = 12
Presence.sample(b)
eq(Presence.pinned(b), true, "a pointer move leaves the AFK pin")
mouse.down = true
clock.ms = 5004500
Presence.sample(b)
eq(Presence.pinned(b), true, "a click leaves the AFK pin")
eq(Presence.lastInput(b), 5004500, "but is input")
mouse.down = false
p.s.moving = true
clock.ms = 5010000
Presence.sample(b)
eq(Presence.lastInput(b), 5010000, "a step is input")
p.s.moving = false
clock.ms = 5020000
p.s.isAiming = true
Presence.sample(b)
eq(Presence.lastInput(b), 5020000, "aiming is input")
p.s.isAiming = false
-- Aim that Control's own walk forces is not the player at the controls.
b.drive = { aim = true }
clock.ms = 5030000
p.s.isAiming = true
Presence.sample(b)
eq(Presence.lastInput(b), 5020000, "forced aim is the survivor's, not the player's")
b.drive = nil
p.s.isAiming = false
-- Defense's own attack window.
Presence.mine(b, 1500)
p.s.isAttacking = true
Presence.sample(b)
eq(Presence.lastInput(b), 5020000, "an attack in the survivor's own window is not input")
clock.ms = 5031500
Presence.sample(b)
eq(Presence.lastInput(b), 5031500, "the window ends and the attack is the player's")
p.s.isAttacking = false
-- The chat box: key events are withheld, but someone is there.
ISChat = { focused = true }
clock.ms = 5040000
Presence.sample(b)
eq(Presence.lastInput(b), 5040000, "typing in chat is presence")
ISChat = nil
-- A pause: whoever unpauses is present.
clock.ms = 5100000
Presence.paused(b)
clock.ms = 5200000
Presence.sample(b)
eq(Presence.lastInput(b), 5200000, "the first sample after a pause is input")
-- A controller: stick off centre or a button down, read with the calls the game has (the rest missing).
local padBody, padPlayer = newBody({ num = 1, pad = 3 })
getNumActivePlayers = function() return D.int(2) end
getSpecificPlayer = function(index) if index == 0 then return p end return padPlayer end
local stick, pressed = 0.1, false
getJoypadMovementAxisX = function(id) check(id == 3, "asked for this player's pad") return stick end
isJoypadLBPressed = function(id) return pressed end
clock.ms = 5300000
Presence.sample(padBody)
clock.ms = 5310000
Presence.sample(padBody)
eq(Presence.lastInput(padBody), 5300000, "a stick inside the dead zone is nothing")
stick = 0.5
Presence.sample(padBody)
eq(Presence.lastInput(padBody), 5310000, "a stick off centre is input")
stick, pressed = 0, true
clock.ms = 5320000
Presence.sample(padBody)
eq(Presence.lastInput(padBody), 5320000, "a shoulder button is input, with the other calls missing")
getJoypadMovementAxisX, isJoypadLBPressed = nil, nil
-- The mouse belongs to the keyboard's player only.
local other, otherPlayer = newBody({ num = 1 })
getSpecificPlayer = function(index) if index == 0 then return p end return otherPlayer end
clock.ms = 5400000
Presence.sample(other)
mouse.x = 99
clock.ms = 5401000
Presence.sample(other)
eq(Presence.lastInput(other), 5400000, "the pointer is player 0's, not the second player's")
getNumActivePlayers, getSpecificPlayer, getMouseX, getMouseY, isMouseButtonDown = nil, nil, nil, nil, nil

-- acting: the first reason --------------------------------------------------------------------------------------------
local function acting(flags, opts)
    local ab, ap = newBody(opts)
    for k, v in pairs(flags or {}) do ap.s[k] = v end
    -- The game's player list, so the keyboard's player can be found.
    local num = opts and opts.num or 0
    getNumActivePlayers = function() return D.int(num + 1) end
    getSpecificPlayer = function(index) if index == num then return ap end end
    local reason = Presence.acting(ab)
    getNumActivePlayers, getSpecificPlayer = nil, nil
    return reason, ab, ap
end
eq(acting({}), nil, "doing nothing")
eq(acting({ isDead = true, isAiming = true }), "dead", "dead first")
eq(acting({ isAsleep = true }), "asleep", "asleep")
eq(acting({}, { noSquare = true }), "absent", "not in the world")
eq(acting({ isAiming = true }), "aiming", "aiming")
eq(acting({ pressedAim = true }), "aiming", "the aim button")
eq(acting({ isAttacking = true }), "attacking", "attacking")
eq(acting({ isShoving = true }), "shoving", "shoving")
eq(acting({ isPerformingShoveAnimation = true }), "shoving", "the shove animation")
eq(acting({ moving = true, isRunning = true }), "running", "running with movement")
eq(acting({ moving = true, isSprinting = true }), "running", "sprinting with movement")
eq(acting({ isRunning = true }), nil, "running without the player's input is the survivor's own walk")
eq(acting({ isClimbing = true }), "climbing", "climbing")
eq(acting({ isbFalling = true }), "falling", "falling")
eq(acting({ isKnockedDown = true }), "knocked down", "knocked down")
eq(acting({ isPerformingGrappleAnimation = true }), "grappled", "in a grapple")
eq(acting({ vehicle = {} }), "in a vehicle", "in a vehicle")
eq(acting({ isSitOnGround = true }), "sitting", "sitting on the ground")
eq(acting({ isSittingOnFurniture = true }), "sitting", "sitting on furniture")
eq(acting({ moving = true }), "moving", "walking by input")
eq(acting({ isDraggingCorpse = true }), "dragging a corpse", "dragging a corpse")
getCore = function() return { isDoingTextEntry = function() return true end } end
eq(acting({}), "typing", "typing in a text box")
getCore = nil
ISMouseDrag = { dragging = {} }
eq(acting({}), "dragging", "dragging items (no pane named: the keyboard's player)")
ISMouseDrag = { dragging = {}, draggingFocus = { player = 1 } }
eq(acting({}, { num = 0 }), nil, "a drag from another player's inventory pane is not this player's")
eq(acting({}, { num = 1 }), "dragging", "it is the owner's")
ISMouseDrag = nil
getCell = function() return { getDrag = function(_, index) return index == 0 and {} or nil end } end
eq(acting({}, { num = 0 }), "dragging", "a placement cursor for this player")
eq(acting({}, { num = 1 }), nil, "another player's cursor is not this player's")
getCell = nil
-- A text box left focused and a drag left up are not acting for ever: only while the player is at the controls.
do
    local tb, tp = newBody({ num = 0 })
    getNumActivePlayers = function() return D.int(1) end
    getSpecificPlayer = function() return tp end
    getCore = function() return { isDoingTextEntry = function() return true end } end
    ISMouseDrag = { dragging = {} }
    Presence.observe(tb, "key")
    eq(Presence.acting(tb), "typing", "typing while the player is at the controls")
    clock.ms = clock.ms + 15000
    eq(Presence.acting(tb), nil, "a text box and a drag nobody has touched for 15 s are stale")
    getCore, ISMouseDrag, getNumActivePlayers, getSpecificPlayer = nil, nil, nil, nil
end
-- Typing belongs to the keyboard's player, not to the second one in split screen.
do
    local p0, p1 = D.player({ num = 0 }), D.player({ num = 1 })
    getNumActivePlayers = function() return D.int(2) end
    getSpecificPlayer = function(index) return index == 0 and p0 or p1 end
    getCore = function() return { isDoingTextEntry = function() return true end } end
    eq(Presence.acting(Body.of(p0)), "typing", "the keyboard's player is typing")
    eq(Presence.acting(Body.of(p1)), nil, "the second player is not")
    getCore, getNumActivePlayers, getSpecificPlayer = nil, nil, nil
end
-- Search mode is the player's own mode, not a window (the former Logistics' AutoPutAway counted it).
do
    local sb, sp = newBody()
    ISSearchManager = { players = { [sp] = { isSearchMode = true } } }
    eq(Presence.acting(sb), "searching", "foraging in search mode")
    ISSearchManager.players[sp].isSearchMode = false
    eq(Presence.acting(sb), nil, "not in search mode")
    ISSearchManager = nil
end
-- The physical aim press is the player's even while Control forces the survivor's aim.
do
    local ab, ap = newBody()
    ab.drive = { aim = true }
    ap.s.isAiming = true
    eq(Presence.acting(ab), nil, "forced aim alone is not the player's")
    ap.s.pressedAim = true
    eq(Presence.acting(ab), "aiming", "the aim button pressed during forced aim is")
    Presence.sample(ab)
    eq(Presence.lastInput(ab), clock.ms, "and sample sees it as input")
end
-- The survivor's own sitting, sleeping and vehicle under a module's claim are not the player's acting.
do
    for _, flags in ipairs({ { isSitOnGround = true }, { isSittingOnFurniture = true }, { isAsleep = true }, { vehicle = {} } }) do
        local ab, ap = newBody()
        for k, v in pairs(flags) do ap.s[k] = v end
        ab.control = { owner = { module = "autopilot", priority = 200 } }
        eq(Presence.acting(ab), nil, "under a claim, the survivor's own posture is not the player's")
        ab.control = { owner = { module = "player", priority = 400 } }
        check(Presence.acting(ab) ~= nil, "under the player's own claim it still is")
    end
    local ab, ap = newBody()
    ap.s.isDead = true
    ab.control = { owner = { module = "autopilot", priority = 200 } }
    eq(Presence.acting(ab), "dead", "dead is dead whoever holds the body")
end
ISTradingUI = { GetUIForPlayer = function() return { isVisible = function() return true end } end }
eq(acting({}), "trading", "a trade window")
ISTradingUI = { GetUIForPlayer = function() return { isVisible = function() return false end } end }
eq(acting({}), nil, "a closed trade window")
ISTradingUI = nil
-- An open ordinary window is not a reason.
ISEntityUI = { players = { { windows = { { instance = { isReallyVisible = function() return true end } } } } } }
eq(acting({}), nil, "open windows are not cause for pause")
ISEntityUI = nil
-- Own aim and attacks are not the player's.
do
    local ab, ap = newBody()
    ap.s.isAiming, ap.s.isAttacking = true, true
    ab.drive = { aim = true }
    eq(Presence.acting(ab), nil, "Control's forced aim and attack are not the player's")
    ab.drive = nil
    Presence.mine(ab, 1000)
    eq(Presence.acting(ab), nil, "nor inside the survivor's own window")
    clock.ms = clock.ms + 1000
    eq(Presence.acting(ab), "aiming", "the window ends")
end

-- the map and the menus ---------------------------------------------------------------------------------------------
local mb = newBody({ num = 0 })
eq(Presence.mapOpen(mb), false, "no map")
ISWorldMap_instance = { playerNum = 0, isVisible = function() return true end }
eq(Presence.mapOpen(mb), true, "the world map is open for this player")
ISWorldMap_instance.playerNum = 1
eq(Presence.mapOpen(mb), false, "another player's world map")
ISWorldMap_instance = nil
UIManager = { getModal = function() return { isVisible = function() return true end, getTable = function() return { playerNum = 0 } end } end }
eq(Presence.mapOpen(mb), true, "a modal dialog of this player")
UIManager = { getModal = function() return { isVisible = function() return true end, getTable = function() return { playerNum = 1 } end } end }
eq(Presence.mapOpen(mb), false, "another player's modal")
local ModalDialog = { Type = "ISModalDialog" }
-- A class derived from the stock dialog: its metatable's metatable is the stock class.
local panel = setmetatable({ player = 0, isReallyVisible = function() return true end }, { __index = ModalDialog })
setmetatable(getmetatable(panel), ModalDialog)
local list = { size = function() return 1 end, get = function() return { getTable = function() return panel end } end }
UIManager = { getModal = function() return nil end, getUI = function() return list end }
clock.ms = clock.ms + 1000
eq(Presence.mapOpen(mb), true, "a stock question that is not the registered modal is found by its class")
list.size = function() return 0 end
eq(Presence.mapOpen(mb), true, "the scan is remembered for a quarter second")
Presence.refresh(mb)
eq(Presence.mapOpen(mb), false, "unless refreshed (Escape, a new queue head): scanned again at once")
list.size = function() return 1 end
eq(Presence.mapOpen(mb), false, "that scan is kept in turn")
list.size = function() return 0 end
clock.ms = clock.ms + 300
eq(Presence.mapOpen(mb), false, "and run again after it")
UIManager = nil
local menu = { options = { {} }, isVisible = function() return true end }
getPlayerContextMenu = function(index) if index == 0 then return menu end end
eq(Presence.menuOpen(mb), true, "a right-click menu with options")
menu.isVisible = function() return false end
eq(Presence.menuOpen(mb), false, "a hidden one")
menu.instanceMap = { { options = { {} }, isVisible = function() return true end } }
menu.isOptionSingleMenu = function() return true end
eq(Presence.menuOpen(mb), true, "single-menu mode: the root hidden while a submenu is open")
getPlayerContextMenu = nil
-- clicking: a mouse button down for the player who has the mouse, never for one on a controller.
do
    local cb, cp = newBody({ num = 0 })
    local pb, pp = newBody({ num = 1 })
    pp.getJoypadBind = function() return D.int(0) end
    local downs = {}
    getNumActivePlayers, getSpecificPlayer, isMouseButtonDown = function() return D.int(2) end,
        function(index) if index == 0 then return cp end return pp end, function(index) return downs[index] == true end
    eq(Presence.clicking(cb), false, "no button down: not clicking")
    downs[0] = true
    eq(Presence.clicking(cb), true, "the left button is down")
    downs[0], downs[1] = false, true
    eq(Presence.clicking(cb), true, "so is the right")
    downs[1], downs[2] = false, true
    eq(Presence.clicking(cb), false, "the middle button is not a click on a button")
    downs[0] = true
    eq(Presence.clicking(pb), false, "a player on a controller has no mouse")
    getNumActivePlayers, getSpecificPlayer, isMouseButtonDown = nil, nil, nil
end
-- inspecting needs the player at the controls too: a map left open by somebody who walked away is no reason to wait.
ISWorldMap_instance = { playerNum = 0, isVisible = function() return true end }
Presence.observe(mb, "key")
eq(Presence.inspecting(mb), true, "a map open while the player is at the controls")
clock.ms = clock.ms + 15000
eq(Presence.inspecting(mb), false, "a map left open over 15 s of nothing")
ISWorldMap_instance = nil

-- activity ----------------------------------------------------------------------------------------------------------
local function activity(flags, opts, quietMs)
    local ab, ap = newBody(opts)
    for k, v in pairs(flags or {}) do ap.s[k] = v end
    Presence.observe(ab, "key")
    clock.ms = clock.ms + (quietMs or 0)
    return Presence.activity(ab), ab, ap
end
local function car(stopped, driver, running)
    return { isStopped = function() return stopped end, isDriver = function() return driver end,
        isEngineRunning = function() return running end }
end
eq(activity({}), "idle", "nothing going on is idle")
eq(activity({ vehicle = car(false) }), "driving", "in a car that moves")
eq(activity({ isAsleep = true }), "asleep", "asleep")
eq(activity({ vehicle = car(true, true, true) }), "driving", "at the wheel with the engine running")
eq(activity({ vehicle = car(true, false, false) }), "seated", "a passenger in a parked car")
eq(activity({ vehicle = car(true, false, false) }, nil, 60000), "afk", "seated in a car for a minute without input is afk")
eq(activity({ isAiming = true }), "fighting", "aiming")
do
    local ab = newBody()
    Presence.observe(ab, "attack")
    clock.ms = clock.ms + 2999
    eq(Presence.activity(ab), "fighting", "an attack within 3 s")
    clock.ms = clock.ms + 1
    eq(Presence.activity(ab), "idle", "and not after")
end
eq(activity({ moving = true }), "moving", "movement input")
eq(activity({}, nil, 60000), "afk", "a minute without movement or aim is afk")
do
    local ab = newBody()
    Presence.observe(ab, "key")
    clock.ms = clock.ms + 50000
    Presence.observe(ab, "step")
    clock.ms = clock.ms + 59999
    eq(Presence.activity(ab), "idle", "a step 59.999 s ago is not afk")
    clock.ms = clock.ms + 1
    eq(Presence.activity(ab), "afk", "60 s after the step it is")
    local kb = newBody()
    Presence.observe(kb, "step")
    clock.ms = clock.ms + 59000
    Presence.observe(kb, "pointer")
    clock.ms = clock.ms + 1000
    eq(Presence.activity(kb), "afk", "the pointer moving alone does not count: it is no key, click, step or aim")
    Presence.observe(kb, "key")
    eq(Presence.activity(kb), "idle", "a key press counts")
    clock.ms = clock.ms + 60000
    Presence.observe(kb, "click")
    clock.ms = clock.ms + 59999
    eq(Presence.activity(kb), "idle", "a mouse click counts, 59.999 s on it is not afk")
    clock.ms = clock.ms + 60000
    Presence.observe(kb, "chat")
    clock.ms = clock.ms + 59999
    eq(Presence.activity(kb), "idle", "typing in the chat box counts")
    -- The one reading of away: the level, or asleep or afk (worked by hand from the 15 s and 60 s thresholds).
    eq(Presence.away(nil), true, "no body: away")
    Presence.observe(kb, "key")
    eq(Presence.away(kb), false, "a key a moment ago: not away")
    clock.ms = clock.ms + 61000
    Presence.observe(kb, "pointer")
    eq(Presence.level(kb), "present", "the pointer just moved: present")
    eq(Presence.away(kb), true, "but 61 s without a key, click, step or aim: away")
    Presence.observe(kb, "key")
    clock.ms = clock.ms + 16000
    eq(Presence.level(kb), "away", "16 s of nothing at all: the level is away")
    eq(Presence.away(kb), true, "and so away")
    eq(Presence.awayActivity("asleep") and Presence.awayActivity("afk") and not Presence.awayActivity("idle"), true, "asleep and afk only")
    Presence.config.afkMs = function() return 20000 end
    local sb = newBody()
    Presence.observe(sb, "step")
    clock.ms = clock.ms + 19999
    eq(Presence.activity(sb), "idle", "the threshold is the injected setting: 20 s not yet")
    clock.ms = clock.ms + 1
    eq(Presence.activity(sb), "afk", "20 s")
    Presence.config.afkMs = function() return 60000 end
end
eq(activity({ isSitting = true }), "sitting", "sitting")
eq(activity({ isSitOnGround = true }), "sitting", "on the ground")
eq(activity({ isPlayerMoving = true }), "moving", "moving without input (the engine's walk)")
do
    local ab, ap = newBody()
    Presence.observe(ab, "key")
    local queue = ISTimedActionQueue.getTimedActionQueue(ap)
    queue.queue[1] = { Type = "ISEatFoodAction" }
    eq(Presence.activity(ab), "busy", "an action of the player's own (or any not ours) is busy")
    queue.queue[1] = { Type = "ISEatFoodAction", secondNatureOwner = { module = "x" } }
    eq(Presence.activity(ab), "idle", "an action a Second Nature module queued is not")
    queue.queue[1] = { Type = "ISWalkToTimedAction" }
    eq(Presence.activity(ab), "idle", "nor is a walk")
    queue.queue[1] = { Type = "ISPathFindAction" }
    eq(Presence.activity(ab), "idle", "nor a path")
end

-- aloneMs and quietMs ----------------------------------------------------------------------------------------------------
do
    local q = newBody({ num = 3 })
    eq(Presence.aloneMs(q), 0, "nothing seen yet: alone for no time")
    clock.ms = 5000000
    Presence.observe(q, "key")
    clock.ms = 5004000
    Presence.observe(q, "pointer")
    clock.ms = 5007000
    eq(Presence.aloneMs(q), 3000, "since the last input, the pointer included")
    eq(Presence.quietMs(q), 3000, "not pinned: the pointer counts as for away")
    Presence.pin(q, true)
    eq(Presence.quietMs(q), 7000, "pinned: since the last deliberate input, the key")
    eq(Presence.aloneMs(nil), 0, "no body")
    eq(Presence.quietMs(nil), 0, "no body")
end

-- forget ---------------------------------------------------------------------------------------------------------------
Presence.forget(b)
eq(Presence.lastInput(b), nil, "a forgotten body has seen nothing")

S.pass("core/body/presence")
