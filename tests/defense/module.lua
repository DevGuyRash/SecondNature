-- The Defense module contract (docs/architecture/index.md, rule 4): loading its files registers nothing; switched off it
-- installs nothing; on, it has exactly the registrations counted below, once however often the game boots, and none of them
-- prints or writes a file of its own. Expected numbers are counted by hand from the module's own design: its controller's
-- ten events, the independent kill observer, the readers' three, and what the core's HUD piece and markers add (two ticks, two start handlers, two death
-- handlers, one create-player handler).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
S.game()
local eq, check = S.eq, S.check
S.clock(1000)

local adds = {}
local function recorder()
    adds = {}
    Events = setmetatable({}, { __index = function(t, name)
        local event = { Add = function() adds[name] = (adds[name] or 0) + 1 end, Remove = function() adds[name] = (adds[name] or 0) - 1 end }
        rawset(t, name, event)
        return event
    end })
end

package.preload["ISUI/ISUIElement"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
for _, name in ipairs({ "ISUI/ISToolTip", "ISUI/ISContextMenu", "ISUI/ISButton", "ISUI/ISRichTextPanel", "ISUI/ISTextEntryBox" }) do
    package.preload[name] = function() return true end
end
ISUIElement = ISUIElement or { derive = function(self, name) return setmetatable({ Type = name }, { __index = self }) end }
ISPanel = ISPanel or { derive = function(self, name) return setmetatable({ Type = name }, { __index = self }) end }
getSpecificPlayer = function() return nil end
getNumActivePlayers = function() return 0 end
SecondNature = SecondNature or {}

local function boot(on)
    recorder()
    local Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
    local Features = S.fresh "SecondNature/Core/Runtime/Features"
    for _, name in ipairs({ "Controller", "Feature", "Readers" }) do package.loaded["SecondNature/Defense/" .. name] = nil end
    local before = {}
    local Feature = require "SecondNature/Defense/Feature"
    for k, v in pairs(adds) do before[k] = v end
    eq(next and next(before) or nil, nil, "loading the files registers nothing")
    Features.declare(Feature)
    Features.boot({ switch = function(id) return on end, core = { Hooks = Hooks } })
    return Features, Hooks, Feature
end

-- Nothing at load, and a switched-off module installs nothing: only the runtime's own clock and work handlers are there.
local Features = boot(false)
local off = {}
for k, v in pairs(adds) do off[k] = v end
eq(Features.on("defense"), false, "switched off")
for _, name in ipairs({ "OnPlayerUpdate", "OnKeyPressed", "OnMouseDown", "OnWeaponSwing", "OnHitZombie", "OnZombieDead", "OnPlayerDeath",
    "OnContainerUpdate", "OnCreatePlayer", "OnTick" }) do
    eq(off[name] or 0, 0, name .. ": nothing of Defense when it is off")
end

-- On: the counted registrations.
local FeaturesOn, Hooks = boot(true)
local on = {}
for k, v in pairs(adds) do on[k] = v end
eq(FeaturesOn.on("defense"), true, "switched on: " .. tostring(FeaturesOn.status()[3] and FeaturesOn.status()[3].why))
local expected = { OnPlayerUpdate = 2, OnKeyPressed = 1, OnMouseDown = 1, OnRightMouseDown = 1, OnMouseMove = 1, OnWeaponSwing = 1,
    OnWeaponSwingHitPoint = 1, OnHitZombie = 1, OnZombieDead = 1, OnPlayerDeath = 3, OnContainerUpdate = 1, OnObjectAdded = 1,
    OnObjectAboutToBeRemoved = 1, OnGameStart = 2, OnTick = 2, OnCreatePlayer = 1 }
for name, count in pairs(expected) do
    eq(on[name] or 0, count, name .. " handlers")
end
check(SecondNature.defense and type(SecondNature.defense.lab) == "function", "the dev-only lab function is on the module")

-- Another boot (the next world) installs nothing twice.
local Features2 = FeaturesOn
Features2.boot({ switch = function() return true end, core = { Hooks = Hooks } })
for name, count in pairs(expected) do
    eq(adds[name] or 0, count, name .. " handlers after a second boot")
end

-- The status piece's functions run for a survivor Defense has no controller for yet (the game asks about every local player).
do
    local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
    getPlayerScreenLeft, getPlayerScreenTop = function() return 0 end, function() return 0 end
    getPlayerScreenWidth, getPlayerScreenHeight = function() return 1280 end, function() return 900 end
    local Feature = require "SecondNature/Defense/Feature"
    local piece = Feature.statusPiece()
    local player = D.player()
    eq(piece.wanted(player), false, "nothing to say: the piece is not wanted")
    check(piece.passive == true, "it never takes the mouse")
end

S.pass("defense/module")
