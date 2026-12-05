-- The character adapter: the record every Body service and every module takes instead of a bare player. See
-- docs/core/index.md, "Body".
--   Body.of(character)      the record for a character (one per character object, kept until forgotten);
--                           nil for no character
--   Body.fromInput()        the local player the keyboard and mouse belong to: the one place that picks a player
--                           without being given one (key and mouse events carry no character)
--   Body.locals()           iterator over the local players' bodies, in player order
--   Body.known(character)   the record already kept for a character, or nil (makes none)
--   Body.all()              iterator over every record kept (what world teardown lets go of before Body.clear)
--   Body.forget(character)  drop a character's record (it died or was replaced); Body.clear() drops every record (world
--                           teardown). Kahlua's weak tables are not weak, so the runtime wiring calls these
--   Body.keys(fn)           the Data/Owner resolver: fn(character) -> keys; `body:keys()` asks it once per body
-- The cache holds a character only until Body.forget/clear, or until a new character takes the same local player number.
-- A body has: character, num (player number), isLocal, and the methods inventory(), loot() (the loot pane),
-- square() (the current square), queue() (the action queue), keys(). Per-character state of the Body services hangs
-- off the body (body.presence, body.control, body.drive), not off globals or player number 0.
-- Everything here is a plain function and a table: nothing touches the game until it is called.
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"

local Body = {}

local bodies = {}
local byNum = {} -- local player number -> its current body, so a replaced character's record goes
local resolver = nil

local Methods = {}
Methods.__index = Methods

function Methods:inventory() return Safe.call(self.character, "getInventory") end

function Methods:square() return Safe.call(self.character, "getCurrentSquare") end

-- The loot pane of this player (the game's per-player UI data), nil before the pane exists.
function Methods:loot()
    if self.num == nil or type(getPlayerLoot) ~= "function" then return nil end
    return Safe.try(getPlayerLoot, self.num)
end

function Methods:queue()
    if not (ISTimedActionQueue and ISTimedActionQueue.getTimedActionQueue) then return nil end
    return Safe.try(ISTimedActionQueue.getTimedActionQueue, self.character)
end

-- The owner keys (Data/Owner): nil until a resolver is set. Kept once found.
function Methods:keys()
    if self.ownerKeys == nil and resolver then self.ownerKeys = Safe.try(resolver, self.character) end
    return self.ownerKeys
end

function Body.keys(fn) resolver = type(fn) == "function" and fn or nil end

function Body.of(character)
    if character == nil then return nil end
    local body = bodies[character]
    if body then return body end
    body = setmetatable({
        character = character,
        num = Num.of(Safe.call(character, "getPlayerNum"), nil),
        isLocal = Safe.call(character, "isLocalPlayer") == true,
    }, Methods)
    if body.isLocal and body.num ~= nil then
        local old = byNum[body.num]
        if old and old.character ~= character then bodies[old.character] = nil end
        byNum[body.num] = body
    end
    bodies[character] = body
    return body
end

function Body.known(character)
    return character ~= nil and bodies[character] or nil
end

function Body.all()
    local list = {}
    for _, body in pairs(bodies) do list[#list + 1] = body end
    local index = 0
    return function()
        index = index + 1
        return list[index]
    end
end

function Body.forget(character)
    local body = bodies[character]
    bodies[character] = nil
    if body and body.num ~= nil and byNum[body.num] == body then byNum[body.num] = nil end
end

function Body.clear()
    bodies, byNum = {}, {}
end

local function activePlayers()
    local count = type(getNumActivePlayers) == "function" and Num.of(Safe.try(getNumActivePlayers), 0) or 0
    return math.max(0, count)
end

local function player(index)
    if type(getSpecificPlayer) ~= "function" then return nil end
    return Safe.try(getSpecificPlayer, index)
end

function Body.locals()
    local index = -1
    local count = activePlayers()
    return function()
        while index < count - 1 do
            index = index + 1
            local character = player(index)
            if character then return Body.of(character) end
        end
        return nil
    end
end

-- Whether the player is steered by a controller: the game keeps a joypad record per such player
-- (JoypadState.players, read through getJoypadData), and the character knows its pad (getJoypadBind, -1 for none).
local function onPad(character, index)
    if type(getJoypadData) == "function" then
        local data = Safe.try(getJoypadData, index)
        if data ~= nil then return true end
    end
    local bind = Num.of(Safe.call(character, "getJoypadBind"), -1)
    return bind >= 0
end

-- `Body.onPad(character, index)`: whether that local player is steered by a controller (for a window or a menu that must
-- offer the controller a way to act).
Body.onPad = onPad

-- The game gives the keyboard and the mouse to a player no controller steers (JoypadState.useKeyboardMouse hands
-- them back to player 0): the first such local player, else player 0, whose screen the mouse is over anyway.
function Body.fromInput()
    local first = nil
    for index = 0, activePlayers() - 1 do
        local character = player(index)
        if character then
            first = first or character
            if not onPad(character, index) then return Body.of(character) end
        end
    end
    return first and Body.of(first) or nil
end

return Body
