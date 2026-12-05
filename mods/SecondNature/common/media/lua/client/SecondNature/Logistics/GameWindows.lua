-- The game's own windows and the world under the cursor. An Escape the game
-- spends closing something never stops a job; Escape leaves a crafting, building
-- or station window even from its search box; the pause menu key closes a
-- right-click menu rather than opening the pause menu over it; and a right-click opens its menu
-- while the view follows a moving player. It also keeps the book on which keys were spent closing something
-- (`spendEscape`, `holdKey`, `escapeCloses`), which the session reads to decide whether Escape stops a job.
-- Nothing here registers at load: `install()` subscribes the events and `wrap()` the game functions, through Hooks.
local Body = require "SecondNature/Core/Body/Body"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Presence = require "SecondNature/Core/Body/Presence"
local Options = require "SecondNature/Logistics/Options"

local GameWindows = {}

-- Set by the windows code: whether one of this module's own windows is open for a player (an Escape closes it).
GameWindows.escapeGuard = nil

-- Escape stops automatic work, unless the same press is closing something: a menu, one of our windows, or anything of
-- the game's that takes the key. Presses soon after one of those belong to it too, so mashing Escape to leave a
-- crafting window never stops the job.
local ESCAPE_GRACE_MS = 1000
local escapeSpentAt = {}
-- A key that closed something stays spent while it is held, however long, so holding it never reaches Cancel Action.
-- A tick that runs even while the game is paused clears this on release.
local held = {} -- player index -> { key -> true }, only while a key is held

-- The key itself: the ordinary isKeyDown reads false while a text box has focus, even with the key held.
function GameWindows.down(key)
    if GameKeyboard and GameKeyboard.isKeyDownRaw then return GameKeyboard.isKeyDownRaw(key) == true end
    return isKeyDown ~= nil and isKeyDown(key) == true
end

function GameWindows.holdKey(playerIndex, key)
    held[playerIndex] = held[playerIndex] or {}
    held[playerIndex][key] = true
end
function GameWindows.spendEscape(playerIndex, now)
    escapeSpentAt[playerIndex] = now or Clock.wallMs()
    if Keyboard then GameWindows.holdKey(playerIndex, Keyboard.KEY_ESCAPE) end
end
-- Whether a key a player's spent press took is still held down.
function GameWindows.keyHeld(playerIndex, key) return held[playerIndex] ~= nil and held[playerIndex][key] == true end
-- The keys a player's spent presses are still holding down: { key -> true }. Read only.
function GameWindows.heldKeys(playerIndex) return held[playerIndex] or {} end
function GameWindows.escapeHoldTick()
    for index, keys in pairs(held) do
        local left = false
        for key in pairs(keys) do
            if GameWindows.down(key) then left = true else keys[key] = nil end
        end
        if not left then held[index] = nil end
    end
end
function GameWindows.escapeRecentlySpent(playerIndex, now)
    now = now or Clock.wallMs()
    local last = escapeSpentAt[playerIndex]
    return last ~= nil and now >= last and now - last < ESCAPE_GRACE_MS
end

-- A world is left or a new one begins: nothing is held or spent any more.
function GameWindows.reset() escapeSpentAt, held = {}, {} end

-- The game hands a key to the topmost visible element that wants keys and
-- consumes it. A placement cursor takes Escape before any window does.
function GameWindows.takesEscape(playerIndex)
    local cell = getCell and getCell()
    if cell and cell:getDrag(playerIndex) ~= nil then return true end
    local ui = UIManager and UIManager.getUI and UIManager.getUI()
    if not ui then return false end
    for index = ui:size() - 1, 0, -1 do
        local element = ui:get(index)
        if element:isVisible() and element:isWantKeyEvents() then
            local window = element:getTable()
            if window and window.isKeyConsumed and window:isKeyConsumed(Keyboard.KEY_ESCAPE) then return true end
        end
    end
    return false
end

-- Crafting, building and station windows are the ones the game opens through ISEntityUI.
function GameWindows.windowOf(element)
    local open = {}
    for _, player in pairs(ISEntityUI and ISEntityUI.players or {}) do
        for _, slot in pairs(player.windows or {}) do
            if slot.instance then open[slot.instance] = true end
        end
    end
    local node, depth = element, 0
    while node and depth < 64 do
        if open[node] then return node end
        node, depth = node.parent, depth + 1
    end
end

-- The player a window, menu or action belongs to; one that names none belongs to the player at the controls.
local function who(number)
    if number ~= nil then return number end
    local body = Body.fromInput()
    return body and body.num or nil
end

-- A focused text box swallows every key, Escape included, and the game only
-- offers it to the box. Leave the box and close its window the way Escape would.
function GameWindows.leave(box, key)
    if key ~= Keyboard.KEY_ESCAPE or Options.get("escapeLeavesGameWindows") == false then return false end
    local window = GameWindows.windowOf(box)
    if not window or not window:isVisible() then return false end
    local owner = who(window.playerNum)
    if owner ~= nil then GameWindows.spendEscape(owner) end
    box:unfocus()
    if window.isKeyConsumed and window.onKeyRelease and window:isKeyConsumed(Keyboard.KEY_ESCAPE) then
        window:onKeyRelease(Keyboard.KEY_ESCAPE)
    else
        window:close()
    end
    return true
end

-- The game closes a right-click menu with the controller's B button, but the menu
-- never asks for keys, so the pause menu key goes on to the pause menu, which opens
-- over it. An open menu with rows takes that key the way the game's windows take
-- theirs: on the press it closes itself, its submenus and its parents as B does,
-- and eats the key so its release never reaches the pause menu. An Escape counts
-- as spent so a job keeps going. An empty menu, which the game leaves showing off
-- screen, is left alone. The game offers keys only to visible menus, and asks
-- whether the press was consumed after onKeyPress has closed the menu; only a
-- press made this frame counts, so a release of a press the menu never saw goes on.
local function pauseKey(key)
    local core = getCore()
    return core:isKey(KeybindId.MAIN_MENU, key) or core:getKey(KeybindId.MAIN_MENU) == 0 and key == Keyboard.KEY_ESCAPE
end
function GameWindows.menuConsumes(menu, key)
    if Options.get("escapeClosesMenus") == false or menu:isEmpty() or not pauseKey(key) or not isKeyPressed(key) then return false end
    local player, cell = who(menu.player), getCell and getCell()
    if player == nil then return false end
    -- The game's Escape first drops a placement cursor; a menu open beside one leaves it that.
    if cell and cell:getDrag(player) ~= nil then return false end
    return not Body.onPad(getSpecificPlayer(player), player)
end
function GameWindows.menuKeyPress(menu, key)
    if not GameWindows.menuConsumes(menu, key) then return false end
    local owner = who(menu.player)
    if owner ~= nil then
        if key == Keyboard.KEY_ESCAPE then GameWindows.spendEscape(owner) else GameWindows.holdKey(owner, key) end
    end
    menu:closeAll()
    if GameKeyboard and GameKeyboard.eatKeyPress then GameKeyboard.eatKeyPress(key) end
    return true
end
-- Every menu the game shows comes from these two: the player's menu and its
-- submenus. Only a menu Logistics made ask for keys is set back when the option is
-- off; the player's menu is made once, so turning it off takes effect here too,
-- and a menu another mod made ask for keys keeps asking.
-- Once a menu has its Java object the game keeps want-key-events there and
-- clears the Lua field, so ask the Java object.
local function asksForKeys(menu)
    local java = menu.javaObject
    if java and java.isWantKeyEvents then return java:isWantKeyEvents() == true end
    return menu.wantKeyEvents == true
end
function GameWindows.wantsKeys(menu)
    if not menu then return menu end
    if Options.get("escapeClosesMenus") ~= false then
        if not asksForKeys(menu) then
            menu.logisticsKeys = true
            menu:setWantKeyEvents(true)
        end
    elseif menu.logisticsKeys then
        menu.logisticsKeys = nil
        menu:setWantKeyEvents(false)
    end
    return menu
end

-- Escape is also the game's Cancel Action key. The press that closes a window
-- never reaches it, but the presses right after it would stop whatever the player
-- is doing. The key path calls CancelAction(playerNum) alone; a right-click menu
-- passes a second argument and is left alone. Only a press of Escape this very
-- frame, while Escape is the Cancel Action key, counts: another Cancel Action key
-- pressed while Escape is held still cancels.
function GameWindows.keepsAction(playerNum, addPreviousToRetrigger)
    return addPreviousToRetrigger == nil and isKeyPressed(Keyboard.KEY_ESCAPE)
        and getCore():isKey(KeybindId.CANCEL_ACTION, Keyboard.KEY_ESCAPE)
        and who(playerNum) ~= nil and GameWindows.escapeRecentlySpent(who(playerNum))
end

-- Walking and pathing actions ask the player itself whether Cancel Action is
-- down, which reads the raw key, so even the press that closes a window would
-- stop a walk to a station and the craft queued after it. While Escape is the
-- Cancel Action key and is being spent closing something, or is still held after
-- it, the answer is no.
function GameWindows.holdsCancel(player)
    local index = player and player.getPlayerNum and player:getPlayerNum()
    if index == nil or Body.onPad(player, index) then return false end
    -- A key that closed something, also bound to Cancel Action, still held.
    for key in pairs(GameWindows.heldKeys(index)) do
        if getCore():isKey(KeybindId.CANCEL_ACTION, key) then return true end
    end
    if not isKeyDown(Keyboard.KEY_ESCAPE) or not getCore():isKey(KeybindId.CANCEL_ACTION, Keyboard.KEY_ESCAPE) then return false end
    return GameWindows.escapeRecentlySpent(index) or GameWindows.takesEscape(index)
end

-- The game opens a world menu only when press and release land on the same
-- object. While the player moves the view scrolls under a still cursor, so the
-- release often lands on the next tile and the click is lost. Runs after the
-- game's own handler, only for a click that handler left unanswered, and opens
-- the menu for what was under the cursor when the button went down.
local pressedWhileMoving = false
-- The mouse belongs to the player no controller steers (Body.fromInput); that player is the one whose view scrolls.
local function moving()
    local body = Body.fromInput()
    return body ~= nil and Presence.activity(body) == "moving"
end
function GameWindows.rightPressed()
    pressedWhileMoving = moving()
end
function GameWindows.rightReleased(object, x, y)
    local clicks = ISObjectClickHandler
    if not clicks or object == nil or Options.get("rightClickWhileMoving") == false then return false end
    local pressed = clicks.rdownObject
    if pressed == nil or pressed == object or clicks.isDoubleClick then return false end
    if Clock.wallMs() - (clicks.lastRClickTime or 0) >= 500 then return false end
    if not (pressedWhileMoving or moving()) then return false end
    clicks.rdownObject = nil
    clicks.doRClick(pressed, x, y)
    return true
end


-- Whether the press of Escape (or the pause key) this player just made is closing something.
local function closing(playerIndex)
    if getCore and getCore().isDoingTextEntry and getCore():isDoingTextEntry() then return true end
    local body = Body.of(getSpecificPlayer and getSpecificPlayer(playerIndex))
    if body and Presence.menuOpen(body) then return true end
    if GameWindows.escapeGuard ~= nil and GameWindows.escapeGuard(playerIndex) == true then return true end
    return GameWindows.takesEscape(playerIndex) == true
end
function GameWindows.escapeCloses(playerIndex, now)
    now = now or Clock.wallMs()
    if Log.guard("logistics.gamewindows.closing", closing, playerIndex) == true or GameWindows.escapeRecentlySpent(playerIndex, now) then
        GameWindows.spendEscape(playerIndex, now)
        return true
    end
    return false
end

-- Subscribes the two right-click events (the mouse's player is resolved when they fire) and the hold-release tick.
local function guarded(site, fn, ...) return Log.guard("logistics.gamewindows." .. site, fn, ...) end

-- The game's own functions this module wraps. Idempotent: install puts them in at the world's start and gameStart puts
-- them in again, after the handlers other mods have by then added, so these follow the game's own.
function GameWindows.wrap()
    if ISTextEntryBox then
        Hooks.wrap("logistics", ISTextEntryBox, "onOtherKey", function(nextFn, box, key, ...)
            if guarded("leave", GameWindows.leave, box, key) then return end
            return nextFn(box, key, ...)
        end, { id = "gamewindows.textbox", add = true })
    end
    if CancelAction then
        Hooks.wrap("logistics", _G, "CancelAction", function(nextFn, playerNum, addPreviousToRetrigger, ...)
            if guarded("keepsAction", GameWindows.keepsAction, playerNum, addPreviousToRetrigger) then return end
            return nextFn(playerNum, addPreviousToRetrigger, ...)
        end, { id = "gamewindows.cancel" })
    end
    if IsoPlayer then
        Hooks.wrapClass("logistics", IsoPlayer, "pressedCancelAction", function(nextFn, player, ...)
            local result = nextFn(player, ...)
            if result and guarded("holdsCancel", GameWindows.holdsCancel, player) then return false end
            return result
        end, { id = "gamewindows.walk" })
    end
    if ISContextMenu then
        Hooks.wrap("logistics", ISContextMenu, "get", function(nextFn, ...)
            local menu = nextFn(...)
            guarded("wantsKeys", GameWindows.wantsKeys, menu)
            return menu
        end, { id = "gamewindows.menu.get" })
        Hooks.wrap("logistics", ISContextMenu, "getNew", function(nextFn, ...)
            local menu = nextFn(...)
            guarded("wantsKeys", GameWindows.wantsKeys, menu)
            return menu
        end, { id = "gamewindows.menu.getNew" })
        Hooks.wrap("logistics", ISContextMenu, "onKeyPress", function(nextFn, menu, key, ...)
            if guarded("menuKeyPress", GameWindows.menuKeyPress, menu, key) then return end
            return nextFn(menu, key, ...)
        end, { id = "gamewindows.menu.press", add = true })
        Hooks.wrap("logistics", ISContextMenu, "isKeyConsumed", function(nextFn, menu, key, ...)
            if guarded("menuConsumes", GameWindows.menuConsumes, menu, key) then return true end
            return nextFn(menu, key, ...) or false
        end, { id = "gamewindows.menu.consumed", add = true })
    end
end

function GameWindows.install()
    GameWindows.wrap()
    Hooks.on("logistics", "OnObjectRightMouseButtonDown", function() guarded("rightPressed", GameWindows.rightPressed) end,
        "gamewindows.rightDown")
    Hooks.on("logistics", "OnObjectRightMouseButtonUp", function(object, x, y)
        guarded("rightReleased", GameWindows.rightReleased, object, x, y)
    end, "gamewindows.rightUp")
    Hooks.on("logistics", "OnTickEvenPaused", GameWindows.escapeHoldTick, "gamewindows.hold", { rest = false })
    Hooks.on("logistics", "OnDisconnect", GameWindows.reset, "gamewindows.reset")
    Hooks.on("logistics", "OnMainMenuEnter", GameWindows.reset, "gamewindows.reset.menu")
end

function GameWindows.gameStart() GameWindows.wrap() end

return GameWindows
