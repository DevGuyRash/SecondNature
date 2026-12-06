-- The Autopilot module contract (docs/architecture/index.md, rule 4): a module that is off does nothing, and one that is
-- on has exactly the registrations the former code made, once, however often the game boots. Run through the real
-- entry file, Boot, Features and Hooks over a recording `Events` and plain doubles for the game functions the module
-- wraps. Expected numbers are the former load-time registrations, counted by hand from the old Main.lua and the
-- modules' own calls (git history before this change), never read back from the new code.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
SecondNatureModuleContract = true
SecondNatureContractHarnessOnly = true
assert(loadfile("tests/autopilot/contracts.lua"))()
SecondNatureContractHarnessOnly = nil

-- The contract harness stands in for parts of the module; this suite runs the real files.
local names = {}
for name in pairs(package.loaded) do
    if name:sub(1, 22) == "SecondNature/Autopilot" then names[#names + 1] = name end
end
for _, name in ipairs(names) do package.loaded[name] = nil end
package.loaded["SecondNature/Core/UI/Toast"] = nil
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
    object.data = {}
    function object:addDescription() end
    function object:addTitle() end
    function object:addTextEntry(key, _, value) return add(key, value) end
    function object:addButton(key) return add(key, nil) end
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
    "OnConnectionStateChanged", "OnServerWorkshopItems", "OnInitGlobalModData" }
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
for _, n in ipairs({ "ISPanel", "ISButton", "ISCollapsableWindow", "ISToolTip", "ISUIElement", "ISPanelJoypad", "ISLabel", "ISRichTextPanel", "ISTextEntryBox" }) do _G[n] = Class:derive(n) end
-- The game's own Lua files this suite does not run, listed one by one: the module requires exactly these of the game.
-- Any other require that cannot be resolved fails the suite.
local GAME_FILES = { "Fluids/ISFluidContainer", "Fluids/ISFluidTransferAction", "Fluids/ISFluidUtil",
    "ISMeditation/ZenWellnessContextMenu", "ISUI/ISButton", "ISUI/ISCollapsableWindow", "ISUI/ISContextMenu",
    "ISUI/ISInventoryPaneContextMenu", "ISUI/ISPanel", "ISUI/ISUIElement", "ISUI/ISToolTip", "ISUI/ISToolTipInv", "ISUI/ISWorldObjectContextMenu",
    "PZAPI/ModOptions", "TimedActions/ISApplyBandage", "TimedActions/ISCleanBurn", "TimedActions/ISComfreyCataplasm",
    "TimedActions/ISDisinfect", "TimedActions/ISDrinkFluidAction", "TimedActions/ISDropWorldItemAction",
    "TimedActions/ISEatFoodAction", "TimedActions/ISGarlicCataplasm", "TimedActions/ISInventoryTransferUtil",
    "TimedActions/ISPlantainCataplasm", "TimedActions/ISQueueActionsAction", "TimedActions/ISReadABook",
    "TimedActions/ISRemoveBullet", "TimedActions/ISRemoveGlass", "TimedActions/ISSplint", "TimedActions/ISStitch",
    "TimedActions/ISTakeWaterAction", "TimedActions/ISTimedActionQueue", "TimedActions/ISWaitWhileGettingUp",
    "TimedActions/ISWearClothing", "TimedActions/LSApplyPerfumeAction", "TimedActions/WalkToTimedAction",
    "Vehicles/TimedActions/ISPathFindAction", "XpSystem/ISUI/ISCharacterInfo", "XpSystem/ISUI/ISHealthPanel",
    "XpSystem/ISUI/ISSkillProgressBar", "ISUI/ISLabel", "ISUI/ISPanelJoypad", "ISUI/ISRichTextPanel", "ISUI/ISTextEntryBox",
    -- Logistics' files are loaded too (every client file is), and ask the game for these:
    "ISUI/ISInventoryPane", "TimedActions/ISInventoryTransferUtil", "TimedActions/ISUnequipAction", "TimedActions/ISEquipWeaponAction",
    "TimedActions/ISClothingExtraAction", "TimedActions/ISAddTakeDispenserBottle", "Entity/TimedActions/ISHandcraftAction",
    "Vehicles/TimedActions/ISUnlockVehicleDoor", "Vehicles/TimedActions/ISSwitchVehicleSeat", "Vehicles/TimedActions/ISOpenVehicleDoor",
    "Vehicles/TimedActions/ISLockVehicleDoor", "Vehicles/TimedActions/ISLockDoors", "Vehicles/TimedActions/ISExitVehicle",
    "Vehicles/TimedActions/ISEnterVehicle", "Vehicles/TimedActions/ISCloseVehicleDoor" }
local stubbed = {}
for _, name in ipairs(GAME_FILES) do stubbed[name] = true end
package.loaders[#package.loaders + 1] = function(name)
    if stubbed[name] then return function() return true end end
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

-- What is registered through Hooks.on, by module and id: the event, the function and the options.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local registrations = {}
local realOn = Hooks.on
Hooks.on = function(module, event, fn, id, opts)
    registrations[module .. ":" .. tostring(id)] = { event = event, fn = fn, opts = opts }
    return realOn(module, event, fn, id, opts)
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
-- Another mod loaded after this one, and active only when the scenario below says so: at game start it wraps the
-- health panel again over whatever is there. (The item tooltip's wrapper is the core's card, outermost by its contract.)
local thirdParty = { on = false, order = {} }
Events.OnGameStart.Add(function()
    if not thirdParty.on then return end
    local inner = ISHealthPanel.render
    ISHealthPanel.render = function(...)
        thirdParty.order[#thirdParty.order + 1] = "third party"
        return inner(...)
    end
end)
-- The runtime's own events, subscribed by the entry file (Boot.install), are all there is.
local runtime = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1 + 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1, OnPlayerDeath = 1 }
for _, name in ipairs(EVENTS) do eq(#subscribed[name], runtime[name] or 0, "after loading every file: " .. name) end
unchanged("after loading every file")
print("PASS loading every client file subscribes only the runtime's own boot events and wraps nothing")

-- Autopilot off: the world starts and nothing of it is registered -------------------------------------------------------
local Boot = require "SecondNature/Core/Runtime/Boot"
local Features = require "SecondNature/Core/Runtime/Features"
Boot.switch = function() return false end   -- (every module off: this suite is Autopilot's; the others have tests/logistics/module_contract.lua)
fire("OnGameBoot")
fire("OnInitWorld")
eq(Features.on("autopilot"), false, "switched off")
local c = counts()
-- The runtime's own: boot, world, session, flush on save, disconnect and menu, the minute, the work tick and, once a
-- world has started, the clock's tick.
local started = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1 + 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1, OnTickEvenPaused = 2, OnPostUIDraw = 1, OnPlayerDeath = 1 }
for _, name in ipairs(EVENTS) do eq(c[name], started[name] or 0, "Autopilot off: " .. name) end
unchanged("Autopilot off")
print("PASS with Autopilot off no handler, wrapper or menu entry is registered")

-- The game has booted and no world has started: Rejoin's menu hooks exist, and nothing else of the module ------------
Boot.switch = function(id) return id == "autopilot" end
fire("OnGameBoot")
local menu = counts()
local rejoinOnly = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1 + 1 + 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1, OnTickEvenPaused = 2, OnPostUIDraw = 1, OnFETick = 1, OnConnectionStateChanged = 1,   -- (the clock's tick stays from the world above)
    OnServerWorkshopItems = 1, OnPlayerDeath = 1 + 1, OnCreatePlayer = 1 }
for _, name in ipairs(EVENTS) do eq(menu[name], rejoinOnly[name] or 0, "after OnGameBoot alone: " .. name) end
local menuWraps = { ["ConnectToServer.connect"] = true, ["ConnectToServer.onBackButton"] = true,
    ["ConnectToServer.OnConnectionStateChanged"] = true, ["ConnectToServer.OnConnectFailed"] = true,
    ["ConnectToServer.connectCoop"] = true, ["ConnectToServer.OnConnected"] = true, ["disconnect screen"] = true }
for _, t in ipairs(targets) do
    eq(t.owner[t.name] ~= t.original, menuWraps[t.label] == true, "after OnGameBoot alone: " .. t.label)
end
for _, a in ipairs(added) do eq(a[1][a[2]], nil, "after OnGameBoot alone: nothing added to " .. a[2]) end
eq(Features.on("autopilot"), false, "and the module is not installed")
print("PASS after OnGameBoot alone only Rejoin's menu hooks exist")

-- Autopilot on: every former registration, once -------------------------------------------------------------------------
Boot.switch = function(id) return id == "autopilot" end
fire("OnGameBoot")
fire("OnInitWorld")
eq(Features.on("autopilot"), true, "switched on")
eq(require("SecondNature/Core/Safety/Ladder").available(200), false, "Defense off: no fight-or-flee rung on the ladder")
local expected = {
    OnFillWorldObjectContextMenu = 3,       -- Autocook, Vehicle work, the world menu
    OnFillInventoryObjectContextMenu = 1,   -- the item menu
    OnPlayerUpdate = 4,                     -- Autocook, the Controller, the shelter, skill decay
    OnKeyPressed = 4,                       -- presence, the window key, the shelter, the HUD key (the keys through Settings.onKey)
    OnMouseWheel = 1,                       -- presence
    OnGameStart = 1 + 1 + 4 + 3,            -- core's session and re-wraps; the other mod's; Controller, Rejoin, shelter, the core's card (Toast);
                                            -- the core's item card wrap and its links (Tooltip, which the food section goes on), the core's HUD
    OnCreatePlayer = 3,                     -- Zen moodle, Rejoin; the core's HUD (which the panels are pieces of)
    OnSave = 1,                             -- core's flush
    OnDisconnect = 1 + 2,                   -- core's flush; Controller; the core's card (Toast)
    OnMainMenuEnter = 1 + 1,                -- core's flush; Controller
    EveryOneMinute = 1 + 2,                 -- core's flush; moodle clock, kitchen watch
    EveryTenMinutes = 2,                    -- skill decay, books
    OnTickEvenPaused = 2 + 1,               -- core's work and clock; Controller
    OnPostUIDraw = 1 + 2,                   -- core's frame end; Zen moodle scan; the core's card (Toast)
    OnPlayerDeath = 4,                      -- the core's body forget, Controller, Rejoin; the core's HUD
    OnFETick = 1, OnConnectionStateChanged = 1, OnServerWorkshopItems = 1,   -- Rejoin
    OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1,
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
-- Which handler is on which event, by id, before the player is created or the game starts.
local ids = {
    OnFillWorldObjectContextMenu = { "autocook.menu", "vehicle.menu", "world.menu" },
    OnFillInventoryObjectContextMenu = { "item.menu" },
    OnPlayerUpdate = { "autocook.update", "controller.update", "shelter.poll", "skilldecay.update" },
    OnKeyPressed = { "key:autopilot.hudKey", "key:autopilot.openWindow", "presence.key", "shelter.key" },
    OnMouseWheel = { "presence.wheel" },
    OnGameStart = { "controller.start", "rejoin.start", "shelter.start" },
    OnCreatePlayer = { "rejoin.created", "zenmoodle.ready" },
    OnSave = {}, OnDisconnect = { "controller.disconnect" },
    OnMainMenuEnter = { "controller.menu" },
    EveryOneMinute = { "kitchen.watchdog", "moodleclock.minute" },
    EveryTenMinutes = { "books.poll", "skilldecay.ten" },
    OnTickEvenPaused = { "controller.paused" }, OnPostUIDraw = { "zenmoodle.look" },
    OnPlayerDeath = { "controller.death", "rejoin.death" },
    OnFETick = { "rejoin.tick" }, OnConnectionStateChanged = { "rejoin.connection" }, OnServerWorkshopItems = { "rejoin.workshop" },
}
local byEvent = {}
for key, r in pairs(registrations) do
    local module, id = key:match("^(%w+):(.*)$")
    if module == "autopilot" then
        byEvent[r.event] = byEvent[r.event] or {}
        table.insert(byEvent[r.event], id)
    end
end
for _, name in ipairs(EVENTS) do
    local got = byEvent[name] or {}
    table.sort(got)
    eq(table.concat(got, ","), table.concat(ids[name] or {}, ","), "handlers on " .. name)
end
-- The ones that are a module's own public function are that function, not another on the same event.
local function fnOf(id) return registrations["autopilot:" .. id].fn end
eq(fnOf("autocook.menu"), require("SecondNature/Autopilot/Autocook").fill, "autocook.menu")
eq(fnOf("autocook.update"), require("SecondNature/Autopilot/Autocook").onPlayerUpdate, "autocook.update")
eq(fnOf("vehicle.menu"), require("SecondNature/Autopilot/VehicleWork").fill, "vehicle.menu")
eq(fnOf("world.menu"), require("SecondNature/Autopilot/WorldMenu").fill, "world.menu")
eq(fnOf("item.menu"), require("SecondNature/Autopilot/ItemMenu").fill, "item.menu")
eq(fnOf("zenmoodle.ready"), require("SecondNature/Autopilot/ZenMoodle").onPlayerReady, "zenmoodle.ready")
local Rejoin = require "SecondNature/Autopilot/Rejoin"
eq(fnOf("rejoin.tick"), Rejoin.tick, "rejoin.tick")
eq(fnOf("rejoin.start"), Rejoin.inGame, "rejoin.start")
eq(fnOf("rejoin.created"), Rejoin.playerCreated, "rejoin.created")
eq(fnOf("rejoin.death"), Rejoin.died, "rejoin.death")
eq(fnOf("rejoin.workshop"), Rejoin.workshopEvent, "rejoin.workshop")
eq(fnOf("shelter.start"), require("SecondNature/Autopilot/Shelter").onStart, "shelter.start")
-- What runs every frame or on input must recover on the next one, never rest for a minute.
for _, id in ipairs({ "controller.update", "controller.paused", "rejoin.tick", "shelter.poll", "shelter.key", "key:autopilot.hudKey", "key:autopilot.openWindow", "autocook.update", "skilldecay.update", "zenmoodle.look",
        "autocook.menu", "vehicle.menu", "world.menu", "item.menu" }) do
    local r = registrations["autopilot:" .. id]
    if not (r.opts and r.opts.rest == false) then error(id .. " must be registered with rest = false") end
end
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
-- The module's own game start runs to its end (the runtime guards it, which would hide a failure part-way).
do
    local ok, failure = pcall(require("SecondNature/Autopilot/Feature").gameStart)
    if not ok then error("Feature.gameStart raised: " .. tostring(failure)) end
end
print("PASS the module's game start runs to its end")

-- Another mod that wraps the health panel at game start stays outside Second Nature's wrapper, as it did when the
-- module put its wrapper in at load: the refresh runs from the runtime's handler, subscribed when the mod loaded, which
-- is before that mod's own.
do
    thirdParty.on = true
    local before = ISHealthPanel.render
    fire("OnGameStart")
    if ISHealthPanel.render == before then error("the third party wrapped at game start") end
    thirdParty.order = {}
    -- The game's function underneath answers once; the wrappers pass it on.
    ISHealthPanel.render({})
    eq(thirdParty.order[1], "third party", "the third party is outermost")
    eq(#thirdParty.order, 1, "and called once")
    thirdParty.on = false
end
print("PASS a mod that wraps at game start stays outside Second Nature's wrapper")

-- What the core's lasting handlers would do for Autopilot, watched: its panels asked whether they show (the Vitals panel
-- reads its setting), its food section asked about an item, its cards drawn. With the module on they are asked (so the
-- watch sees them); once it is off they must not be.
local D = assert(loadfile("tests/core/body/double.lua"))()
local survivor = D.player()
local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
local FoodHover = require "SecondNature/Autopilot/FoodHover"
local watched = { panel = 0, food = 0, drawn = 0 }
do
    local get, lines, isBait = HudSettings.get, FoodHover.lines, FoodHover.isBait
    HudSettings.get = function(...) watched.panel = watched.panel + 1 return get(...) end
    FoodHover.lines = function(...) watched.food = watched.food + 1 return lines(...) end
    FoodHover.isBait = function(...) watched.food = watched.food + 1 return isBait(...) end
end
UIFont = UIFont or { Small = "small", Medium = "medium", Large = "large" }
function getRenderer()
    local function count() watched.drawn = watched.drawn + 1 end
    return { renderRect = count, renderline = count }
end
function getTextManager() return { DrawString = function() watched.drawn = watched.drawn + 1 end, MeasureStringX = function() return 10 end,
    getFontHeight = function() return 12 end, DrawStringRight = function() watched.drawn = watched.drawn + 1 end } end
function getPlayerScreenLeft() return 0 end
function getPlayerScreenTop() return 0 end
function getPlayerScreenWidth() return 1280 end
function getPlayerScreenHeight() return 900 end
local food = { kind = "Food" }
local Sections = require "SecondNature/Core/UI/Tooltip/Sections"
local Hud = require "SecondNature/Core/UI/Hud"
pcall(Hud.sync, survivor)   -- (asked first; the frame itself needs the game's UI, which this suite does not have)
Sections.groups(food, survivor, {})
if watched.panel == 0 then error("with Autopilot on, its panel is asked whether it shows") end
if watched.food == 0 then error("with Autopilot on, its food section is asked about food") end
Hud.remove(0)
-- A card Autopilot left (a job that ended), drawn while it is on; it is still waiting when the module is switched off.
getSpecificPlayer = function(num) return num == 0 and survivor or nil end
require("SecondNature/Core/UI/Toast").show(0, { brand = "Second Nature", title = "Practicing Yoga" })
fire("OnPostUIDraw")
if watched.drawn == 0 then error("with Autopilot on, its card is drawn") end
getSpecificPlayer = function() return nil end

-- Switched off again at the next world: its handlers go, its wrappers pass straight through ---------------------------
Boot.switch = function() return false end   -- (every module off: this suite is Autopilot's; the others have tests/logistics/module_contract.lua)
fire("OnInitWorld")
c = counts()
-- The core's services Autopilot put in (the card, the item card's wrap, which its food section goes on, and the HUD,
-- which its panels are pieces of) are the runtime's, not the module's: they stay, and draw nothing of a module that is off.
local stays = { OnGameStart = 4, OnDisconnect = 1, OnPostUIDraw = 1, OnCreatePlayer = 1, OnPlayerDeath = 1 }
for _, name in ipairs(EVENTS) do eq(c[name], (started[name] or 0) + (stays[name] or 0), "switched off again: " .. name) end
-- Those that stay act for nobody that is off: a survivor made, a world started, frames drawn, the survivor dying and the
-- connection ending make no panel of Autopilot's, draw no card, and the item tooltip never asks Autopilot's food section.
do
    watched.panel, watched.food, watched.drawn = 0, 0, 0
    getSpecificPlayer = function(num) return num == 0 and survivor or nil end
    fire("OnCreatePlayer", 0, survivor)
    fire("OnGameStart")
    for _ = 1, 3 do fire("OnPostUIDraw") end
    eq(#Hud.frames(0), 0, "switched off: no panel of Autopilot's is made")
    eq(watched.panel, 0, "switched off: its panels are not even asked")
    eq(watched.drawn, 0, "switched off: no card is drawn")
    eq(#require("SecondNature/Core/UI/Toast").queue(0), 0, "switched off: no card waits")
    eq(#Sections.groups(food, survivor, {}), 0, "switched off: the item tooltip has nothing of Autopilot's")
    eq(watched.food, 0, "switched off: its food section is not asked")
    fire("OnPlayerDeath", survivor)
    fire("OnDisconnect")
    eq(watched.panel + watched.food + watched.drawn, 0, "switched off: death and disconnect do nothing of Autopilot's")
    getSpecificPlayer = function() return nil end
end
print("PASS switching the module off takes its handlers out, and the core's that stay do nothing for it")

-- Autopilot and Defense booted together (the default): one body, one owner ---------------------------------------------------
-- Expected: Defense (priority 300) outranks Autopilot's care (200) and displaces it; Autopilot's batches and its walks are
-- refused while Defense holds the survivor, and come back when Defense lets go (Core/Body/Control, the contract).
Boot.switch = function(id) return id ~= "map" end   -- (Map has its own contract suite)
fire("OnInitWorld")
eq(Features.on("autopilot"), true, "Autopilot on beside Defense")
eq(Features.on("defense"), true, "Defense on beside Autopilot")
eq(Features.on("logistics"), true, "and Logistics: all three boot together")
do
    -- Defense's fight-or-flee rung is registered by its install, so it is there with Defense on (and with it off the ladder is
    -- Autopilot's alone: the suite's earlier worlds had every other combination).
    local Ladder = require "SecondNature/Core/Safety/Ladder"
    eq(Ladder.available(Ladder.FIGHT), true, "Defense on: the safety ladder has its fight-or-flee rung")
end
do
    local D = assert(loadfile("tests/core/body/double.lua"))()
    local Body = require "SecondNature/Core/Body/Body"
    local Control = require "SecondNature/Core/Body/Control"
    local Autopilot = require "SecondNature/Autopilot/Controller"
    local player = D.player()
    local body = Body.of(player)
    eq(Autopilot.holdsBody(player, "eating"), true, "a free survivor is Autopilot's to queue for")
    eq(Control.owner(body).module, "autopilot", "and Autopilot holds it, at care")
    eq(Control.claim(body, "defense", "defense", "zombies"), true, "Defense displaces it")
    local ok, holder = Autopilot.holdsBody(player, "eating")
    eq(ok, false, "Autopilot's batch is refused while Defense holds the survivor")
    eq(holder.module, "defense", "and told who")
    eq(Control.claim(body, "logistics", "jobs", "hauling"), false, "Logistics (jobs) is refused while Defense holds the survivor")
    eq(Control.release(body, "defense"), true, "Defense lets go")
    eq(Autopilot.holdsBody(player, "eating"), true, "Autopilot's batches are admitted again")
    eq(Control.claim(body, "logistics", "jobs", "hauling"), false, "and Logistics still waits behind Autopilot's care")
    Control.release(body, "autopilot")
end
print("PASS Autopilot, Logistics and Defense booted together hand the survivor over both ways")
