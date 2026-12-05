-- The Autopilot module contract (docs/architecture/index.md, rule 4): a module that is off does nothing, and one that is
-- on has exactly the registrations the former code made, once, however often the game boots. Run through the real
-- entry file, Boot, Features and Hooks over a recording `Events` and plain doubles for the game functions the module
-- wraps. Expected numbers are the former load-time registrations, counted by hand from the old Main.lua and the
-- modules' own calls (git history before this change), never read back from the new code.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
SecondNatureModuleContract = true
SecondNatureContractHarnessOnly = true
assert(loadfile("tests/contracts.lua"))()
SecondNatureContractHarnessOnly = nil

-- The contract harness stands in for parts of the module; this suite runs the real files.
local names = {}
for name in pairs(package.loaded) do
    if name:sub(1, 22) == "SecondNature/Autopilot" then names[#names + 1] = name end
end
for _, name in ipairs(names) do package.loaded[name] = nil end
package.preload["SecondNature/Autopilot/CompletionHUD"] = nil
PZActionCompletionHUD = nil
function getSpecificPlayer() return nil end
function getPlayer() return nil end

-- Mod Options as the game's PZAPI offers it, to the extent Options reads it at load.
PZAPI = { ModOptions = { settings = {} } }
function PZAPI.ModOptions:getOptions(id) return self.settings[id] end
function PZAPI.ModOptions:save() end
function PZAPI.ModOptions:create(id)
    local object = { options = {} }
    local function add(key, value)
        local option = { id = key, value = value }
        function option:getValue() return self.value end
        function option:setValue(v) self.value = v end
        object.options[key] = option
        return option
    end
    function object:addDescription() end
    function object:apply() end
    function object:getOption(key) return self.options[key] end
    function object:addTickBox(key, _, value) return add(key, value) end
    function object:addSlider(key, _, _, _, _, value) return add(key, value) end
    function object:addKeyBind(key, _, value) return add(key, value) end
    function object:addComboBox(key)
        local option = add(key, 1)
        function option:addItem() end
        return option
    end
    self.settings[id] = object
    return object
end

local function eq(actual, expected, message)
    if actual ~= expected then error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2) end
end

-- Every event the game has that the module or the runtime uses, recording what is subscribed.
local EVENTS = { "OnGameBoot", "OnInitWorld", "OnGameStart", "OnCreatePlayer", "OnSave", "OnDisconnect", "OnMainMenuEnter",
    "EveryOneMinute", "EveryTenMinutes", "OnTickEvenPaused", "OnPostUIDraw", "OnPlayerUpdate", "OnPlayerDeath",
    "OnKeyPressed", "OnMouseWheel", "OnFillWorldObjectContextMenu", "OnFillInventoryObjectContextMenu", "OnFETick",
    "OnConnectionStateChanged", "OnServerWorkshopItems" }
local subscribed = {}
Events = {}
for _, name in ipairs(EVENTS) do
    local list = {}
    subscribed[name] = list
    Events[name] = {
        Add = function(fn) list[#list + 1] = fn end,
        Remove = function(fn) for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end end,
    }
end
local function counts()
    local out = {}
    for _, name in ipairs(EVENTS) do out[name] = #subscribed[name] end
    return out
end
local function fire(name, ...)
    local copy = {}
    for i, fn in ipairs(subscribed[name]) do copy[i] = fn end
    for _, fn in ipairs(copy) do fn(...) end
end

-- The game's classes and functions the module wraps, each a plain function the module must leave alone while it is off.
local function noop() end
local targets = {}
local function game(owner, name, label)
    owner[name] = owner[name] or function() end
    targets[#targets + 1] = { owner = owner, name = name, original = owner[name], label = label }
end
local Class = {}
function Class:derive(name) return setmetatable({ Type = name }, { __index = self }) end
for _, n in ipairs({ "ISPanel", "ISButton", "ISCollapsableWindow", "ISToolTip", "ISUIElement" }) do _G[n] = Class:derive(n) end
-- The game's own Lua files, which this suite does not run: whatever the module requires of them is a placeholder.
package.loaders[#package.loaders + 1] = function(name)
    if name:sub(1, 13) ~= "SecondNature/" then return function() return true end end
end
ISToolTipInv, ISCharacterInfo, ISHealthPanel, ISNewHealthPanel = {}, {}, {}, {}
ISSkillProgressBar = Class:derive("ISSkillProgressBar")
ISSkillProgressBar.new = noop
ZenWellnessContextMenu, LSMoodleManager, ISToggleStoveAction, ISOvenUI, ISMicrowaveUI = { Options = {} }, {}, {}, {}, {}
ConnectToServer = {}
game(ISToolTipInv, "render", "ISToolTipInv.render")
game(ISCharacterInfo, "render", "ISCharacterInfo.render")
game(ISSkillProgressBar, "updateTooltip", "ISSkillProgressBar.updateTooltip")
for _, name in ipairs({ "createChildren", "render", "update", "doBodyPartContextMenu" }) do
    game(ISHealthPanel, name, "ISHealthPanel." .. name)
end
game(ZenWellnessContextMenu, "doBuildMenu", "ZenWellnessContextMenu.doBuildMenu")
game(LSMoodleManager, "newType", "LSMoodleManager.newType")
game(ISToggleStoveAction, "perform", "ISToggleStoveAction.perform")
game(ISOvenUI, "onClick", "ISOvenUI.onClick")
game(ISMicrowaveUI, "onClick", "ISMicrowaveUI.onClick")
for _, name in ipairs({ "connect", "onBackButton", "OnConnectionStateChanged", "OnConnectFailed", "connectCoop", "OnConnected" }) do
    game(ConnectToServer, name, "ConnectToServer." .. name)
end
ISServerDisconnectUI_OnServerDisconnectUI = noop
targets[#targets + 1] = { owner = _G, name = "ISServerDisconnectUI_OnServerDisconnectUI", original = noop, label = "disconnect screen" }
-- The two health panel methods the game leaves undefined are added: nothing there until the module is on.
local added = { { ISHealthPanel, "onRightMouseUp" }, { ISNewHealthPanel, "onRightMouseUp" } }
-- ISTimedActionQueue.add is the one function a swap changes, and only for a moment: never a wrapper.
local queueAdd = ISTimedActionQueue.add

local function unchanged(label)
    for _, t in ipairs(targets) do eq(t.owner[t.name], t.original, label .. ": " .. t.label .. " is the game's own") end
    for _, a in ipairs(added) do eq(a[1][a[2]], nil, label .. ": nothing added to " .. a[2]) end
    eq(ISTimedActionQueue.add, queueAdd, label .. ": ISTimedActionQueue.add")
end

-- Loading every client file registers and changes nothing ------------------------------------------------------------
local p = assert(io.popen("cd mods/SecondNature/common/media/lua/client && find SecondNature -name '*.lua' | sort"))
local files = {}
for line in p:lines() do files[#files + 1] = (line:gsub("%.lua$", "")) end
p:close()
assert(#files > 100, "the client tree was listed")
files[#files + 1] = "SecondNature"   -- the entry file, beside the folder
for _, name in ipairs(files) do
    require(name)
end
-- The runtime's own events, subscribed by the entry file (Boot.install), are all there is.
local runtime = { OnGameBoot = 1, OnInitWorld = 1, OnGameStart = 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1, OnTickEvenPaused = 1, OnPostUIDraw = 1 }
for _, name in ipairs(EVENTS) do eq(#subscribed[name], runtime[name] or 0, "after loading every file: " .. name) end
unchanged("after loading every file")
print("PASS loading every client file subscribes only the runtime's own boot events and wraps nothing")

-- Autopilot off: the world starts and nothing of it is registered -------------------------------------------------------
local Boot = require "SecondNature/Core/Runtime/Boot"
local Features = require "SecondNature/Core/Runtime/Features"
Boot.switch = function(id) return id ~= "autopilot" end
fire("OnGameBoot")
fire("OnInitWorld")
eq(Features.on("autopilot"), false, "switched off")
local c = counts()
-- The runtime's own: boot, world, session, flush on save, disconnect and menu, the minute, the work tick and, once a
-- world has started, the clock's tick.
local started = { OnGameBoot = 1, OnInitWorld = 1, OnGameStart = 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1, OnTickEvenPaused = 2, OnPostUIDraw = 1 }
for _, name in ipairs(EVENTS) do eq(c[name], started[name] or 0, "Autopilot off: " .. name) end
unchanged("Autopilot off")
print("PASS with Autopilot off no handler, wrapper or menu entry is registered")

-- Autopilot on: every former registration, once -------------------------------------------------------------------------
Boot.switch = function() return true end
fire("OnGameBoot")
fire("OnInitWorld")
eq(Features.on("autopilot"), true, "switched on")
local expected = {
    OnFillWorldObjectContextMenu = 3,       -- Autocook, Vehicle work, the world menu
    OnFillInventoryObjectContextMenu = 1,   -- the item menu
    OnPlayerUpdate = 4,                     -- Autocook, the Controller, the shelter, skill decay
    OnKeyPressed = 3,                       -- the window key, the shelter, the HUD key
    OnMouseWheel = 1,                       -- presence
    OnGameStart = 1 + 6,                    -- core's session; the module, Controller, Rejoin, shelter, HUD, completion card
    OnCreatePlayer = 3,                     -- Zen moodle, Rejoin, HUD
    OnSave = 1 + 1,                         -- core's flush; the module's own log
    OnDisconnect = 1 + 2,                   -- core's flush; Controller, completion card
    OnMainMenuEnter = 1 + 1,                -- core's flush; Controller
    EveryOneMinute = 1 + 3,                 -- core's flush; the module's log, moodle clock, kitchen watch
    EveryTenMinutes = 2,                    -- skill decay, books
    OnTickEvenPaused = 2 + 1,               -- core's work and clock; Controller
    OnPostUIDraw = 1 + 2,                   -- core's frame end; Zen moodle scan, completion card
    OnPlayerDeath = 3,                      -- Controller, Rejoin, HUD
    OnFETick = 1, OnConnectionStateChanged = 1, OnServerWorkshopItems = 1,   -- Rejoin
    OnGameBoot = 1, OnInitWorld = 1,
}
c = counts()
for _, name in ipairs(EVENTS) do eq(c[name], expected[name] or 0, "Autopilot on: " .. name) end
local wrapped = {}
for _, t in ipairs(targets) do
    if t.owner[t.name] == t.original then error("wrapped: " .. t.label) end
    wrapped[t] = t.owner[t.name]
end
for _, a in ipairs(added) do eq(type(a[1][a[2]]), "function", "added: " .. a[2]) end
eq(ISTimedActionQueue.add, queueAdd, "ISTimedActionQueue.add is never replaced for good")
print("PASS with Autopilot on every former registration is present exactly once")

-- A second boot (the next world, or back to the menu and in again) does not double anything ------------------------
fire("OnGameBoot")
fire("OnInitWorld")
fire("OnGameBoot")
local again = counts()
for _, name in ipairs(EVENTS) do eq(again[name], c[name], "a second boot: " .. name) end
for _, t in ipairs(targets) do eq(t.owner[t.name], wrapped[t], "a second boot: " .. t.label .. " is not wrapped again") end
-- The world's start puts the wrappers in again (mods loaded since may have replaced these): still one layer each.
fire("OnGameStart")
for _, t in ipairs(targets) do eq(t.owner[t.name], wrapped[t], "game start: " .. t.label .. " keeps its one wrapper") end
print("PASS a second boot does not register or wrap anything twice")

-- Switched off again at the next world: its handlers go, its wrappers pass straight through ---------------------------
Boot.switch = function(id) return id ~= "autopilot" end
fire("OnInitWorld")
c = counts()
for _, name in ipairs(EVENTS) do eq(c[name], started[name] or 0, "switched off again: " .. name) end
print("PASS switching the module off takes its handlers out")
