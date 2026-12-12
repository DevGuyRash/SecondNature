-- The Logistics module contract (docs/architecture/index.md, rule 4): loading its files registers nothing, a module that
-- is off has nothing registered (no handler, no wrapper over a game function, no key, no menu event, no button in the
-- game's lists), and one that is on has exactly the registrations listed here, once, however often the game boots.
-- Run through the real entry file, Boot, Features and Hooks over a recording `Events` and plain doubles for the game
-- functions the module wraps. The expected registrations are the former module's own subscriptions (counted by hand from
-- its sources: the Events.X.Add lines of its UI, App, Menus, Spotted, StorageView, GameWindows, Navigation and Selection
-- files and its wrapped game functions), with the log, completion card and tooltip hook that are now the core's left out
-- and the key handlers that are now the settings page's added; never read back from the new code.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
S.game()

local EVENTS = { "OnGameBoot", "OnInitWorld", "OnInitGlobalModData", "OnGameStart", "OnCreatePlayer", "OnSave", "OnDisconnect",
    "OnMainMenuEnter", "EveryOneMinute", "OnTickEvenPaused", "OnTick", "OnPostUIDraw", "OnPlayerUpdate", "OnPlayerDeath",
    "OnKeyPressed", "OnKeyStartPressed", "OnFillWorldObjectContextMenu", "OnFillInventoryObjectContextMenu",
    "OnFillInventoryContextMenuNoItems", "OnRefreshInventoryWindowContainers", "OnForagePool", "OnObjectRightMouseButtonDown",
    "OnObjectRightMouseButtonUp" }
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
    for _, name in ipairs(EVENTS) do out[name] = #(subscribed[name] or {}) end
    return out
end
local function fire(name, ...)
    local copy = {}
    for i, fn in ipairs(subscribed[name] or {}) do copy[i] = fn end
    for _, fn in ipairs(copy) do fn(...) end
end
-- The game's own event machinery: the module makes the one event of its own through it.
local made = {}
LuaEventManager = { AddEvent = function(name)
    made[#made + 1] = name
    local list = {}
    subscribed[name] = list
    Events[name] = { Add = function(fn) list[#list + 1] = fn end,
        Remove = function(fn) for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end end }
end }
Events.OnFillInventoryContextMenuNoItems = nil
subscribed.OnFillInventoryContextMenuNoItems = nil

-- Mod Options as the game's PZAPI offers it, to the extent the settings page reads it.
PZAPI = { ModOptions = { settings = {} } }
function PZAPI.ModOptions:getOptions(id) return self.settings[id] end
function PZAPI.ModOptions:save() end
function PZAPI.ModOptions:create(id)
    local object = { options = {}, data = {} }
    local function add(key, value)
        local option = { id = key, value = value }
        function option:getValue() return self.value end
        function option:setValue(v) self.value = v end
        object.options[key] = option
        return option
    end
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

-- The game's classes and functions the module wraps, each a plain function the module must leave alone while it is off.
local targets = {}
local function game(owner, name, label)
    owner[name] = owner[name] or function() return "game" end
    targets[#targets + 1] = { owner = owner, name = name, original = owner[name], label = label }
end
local Class = {}
function Class:derive(name) return setmetatable({ Type = name }, { __index = self }) end
for _, n in ipairs({ "ISPanel", "ISButton", "ISCollapsableWindow", "ISToolTip", "ISUIElement", "ISPanelJoypad", "ISLabel",
    "ISRichTextPanel", "ISTextEntryBox", "ISInventoryTransferAction", "ISInventoryPaneContextMenu", "ISRecipeTooltip",
    "VehicleUtils", "ISTimedActionQueue", "ISHotbar", "ISSearchManager", "ISContextMenu", "ISToolTipInv", "ISInventoryPane", "ISWidgetInput" }) do
    _G[n] = _G[n] or Class:derive(n)
end
-- The game's own Lua files this suite does not run: the module requires exactly these of the game.
local GAME_FILES = { "ISUI/ISButton", "ISUI/ISCollapsableWindow", "ISUI/ISContextMenu", "ISUI/ISInventoryPane", "ISUI/ISLabel",
    "ISUI/ISPanel", "ISUI/ISPanelJoypad", "ISUI/ISRichTextPanel", "ISUI/ISTextEntryBox", "ISUI/ISToolTip", "ISUI/ISToolTipInv",
    "Fluids/ISFluidTransferAction", "Entity/TimedActions/ISHandcraftAction", "TimedActions/ISAddTakeDispenserBottle",
    "TimedActions/ISClothingExtraAction", "TimedActions/ISDropWorldItemAction", "TimedActions/ISDropVehicleItemAction", "TimedActions/ISEquipWeaponAction",
    "TimedActions/ISInventoryTransferUtil", "TimedActions/ISTimedActionQueue", "TimedActions/ISUnequipAction",
    "TimedActions/ISWearClothing", "Vehicles/TimedActions/ISCloseVehicleDoor", "Vehicles/TimedActions/ISEnterVehicle",
    "Vehicles/TimedActions/ISExitVehicle", "Vehicles/TimedActions/ISLockDoors", "Vehicles/TimedActions/ISLockVehicleDoor",
    "Vehicles/TimedActions/ISOpenVehicleDoor", "Vehicles/TimedActions/ISPathFindAction", "Vehicles/TimedActions/ISSwitchVehicleSeat",
    "Vehicles/TimedActions/ISUnlockVehicleDoor", "PZAPI/ModOptions", "ISUI/InventoryWindow/ISInventoryWindowContainerControls",
    "ISUI/LootWindow/ISLootWindowContainerControls" }
local stubbed = {}
for _, name in ipairs(GAME_FILES) do stubbed[name] = true end
package.loaders[#package.loaders + 1] = function(name)
    if stubbed[name] then return function() return true end end
end
ISTimedActionQueue.queues = {}
game(ISInventoryTransferAction, "new", "ISInventoryTransferAction.new")
game(ISInventoryPaneContextMenu, "createMenu", "ISInventoryPaneContextMenu.createMenu")
game(ISInventoryPaneContextMenu, "getContainers", "ISInventoryPaneContextMenu.getContainers")
game(ISRecipeTooltip, "getContainers", "ISRecipeTooltip.getContainers")
game(VehicleUtils, "getContainers", "VehicleUtils.getContainers")
game(ISTimedActionQueue, "add", "ISTimedActionQueue.add")
game(ISTimedActionQueue, "addAfter", "ISTimedActionQueue.addAfter")
game(ISUIElement, "addToUIManager", "ISUIElement.addToUIManager")
game(ISHotbar, "attachItem", "ISHotbar.attachItem")
game(ISSearchManager, "spotIcon", "ISSearchManager.spotIcon")
game(ISSearchManager, "removeIcon", "ISSearchManager.removeIcon")
game(ISWidgetInput, "onRightMouseUp", "ISWidgetInput.onRightMouseUp")
game(ISWidgetInput, "onRightMouseUpOutside", "ISWidgetInput.onRightMouseUpOutside")
game(ISContextMenu, "get", "ISContextMenu.get")
game(ISContextMenu, "getNew", "ISContextMenu.getNew")
game(ISToolTipInv, "render", "ISToolTipInv.render")
CancelAction = function() return "game" end
targets[#targets + 1] = { owner = _G, name = "CancelAction", original = CancelAction, label = "CancelAction" }
-- The player class, as the game's Java exposes it to Lua: its methods are in its metatable.
IsoPlayer = { class = "IsoPlayer" }
local playerMethods = { pressedCancelAction = function() return "game" end }
__classmetatables = { IsoPlayer = { __index = playerMethods } }
targets[#targets + 1] = { owner = playerMethods, name = "pressedCancelAction", original = playerMethods.pressedCancelAction,
    label = "IsoPlayer.pressedCancelAction" }
-- Two methods the game leaves undefined are added only while the module is on.
local added = { { ISContextMenu, "onKeyPress" }, { ISContextMenu, "isKeyConsumed" }, { ISTextEntryBox, "onOtherKey" } }
-- The game's lists of inventory buttons: the module's buttons are in them only while it is on.
ISInventoryWindowControlHandler = Class:derive("ISInventoryWindowControlHandler")
ISInventoryWindowContainerControls = { AddHandler = function(class) table.insert(ISInventoryWindowContainerControls_HandlerList, class) end }
ISInventoryWindowContainerControls_HandlerList = { { Type = "ISInventoryWindowControlHandler_TransferAll" },
    { Type = "ISInventoryWindowControlHandler_Displayed" }, { Type = "ISInventoryWindowControlHandler_Nearby" } }
ISLootWindowContainerControls = { AddHandler = function(class) table.insert(ISLootWindowContainerControls_HandlerList, class) end,
    AddFloorHandler = function(class) table.insert(ISLootWindowContainerControls_FloorHandlerList, class) end }
ISLootWindowContainerControls_HandlerList = { { Type = "ISLootWindowObjectControlHandler_TakeAll" },
    { Type = "ISLootWindowObjectControlHandler_TakeSameType" } }
ISLootWindowContainerControls_FloorHandlerList = { { Type = "ISLootWindowFloorControlHandler_TakeAll" },
    { Type = "ISLootWindowFloorControlHandler_TakeSameType" } }
local lists = { ISInventoryWindowContainerControls_HandlerList, ISLootWindowContainerControls_HandlerList,
    ISLootWindowContainerControls_FloorHandlerList }
local listSizes = { 3, 2, 2 }
local function listsUntouched(label)
    for i, list in ipairs(lists) do eq(#list, listSizes[i], label .. ": the game's button list " .. i .. " is as it was") end
end
function getSpecificPlayer() return nil end
function getPlayer() return nil end

local function unchanged(label)
    for _, t in ipairs(targets) do eq(t.owner[t.name], t.original, label .. ": " .. t.label .. " is the game's own") end
    for _, a in ipairs(added) do eq(a[1][a[2]], nil, label .. ": nothing added to " .. a[2]) end
end

-- What is registered through Hooks.on, by module and id.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local registrations = {}
local realOn = Hooks.on
Hooks.on = function(module, event, fn, id, opts)
    registrations[module .. ":" .. tostring(id)] = { event = event, fn = fn, opts = opts, module = module }
    return realOn(module, event, fn, id, opts)
end
local function mine()
    local byEvent = {}
    for key, r in pairs(registrations) do
        if r.module == "logistics" then
            local id = key:match("^logistics:(.*)$")
            byEvent[r.event] = byEvent[r.event] or {}
            table.insert(byEvent[r.event], id)
        end
    end
    for _, list in pairs(byEvent) do table.sort(list) end
    return byEvent
end

-- Loading every file of the core and of the module registers and changes nothing --------------------------------------
local p = assert(io.popen("cd mods/SecondNature/common/media/lua/client && find SecondNature/Core SecondNature/Logistics -name '*.lua' | sort"))
local files = {}
for line in p:lines() do files[#files + 1] = (line:gsub("%.lua$", "")) end
p:close()
check(#files > 100, "the files were listed")
local logisticsFiles = 0
for _, name in ipairs(files) do
    if name:find("^SecondNature/Logistics/") then logisticsFiles = logisticsFiles + 1 end
    require(name)
end
check(logisticsFiles >= 40, "the module's files were loaded")
require "SecondNature"
-- The runtime's own events, subscribed by the entry file (Boot.install), are all there is.
local runtime = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1, OnSave = 1, OnDisconnect = 1,
    OnMainMenuEnter = 1, EveryOneMinute = 1, OnPlayerDeath = 1 }
local c = counts()
for _, name in ipairs(EVENTS) do eq(c[name], runtime[name] or 0, "after loading every file: " .. name) end
unchanged("after loading every file")
listsUntouched("after loading every file")
eq(#made, 0, "after loading every file no event is made")
S.pass("loading every file of the module subscribes only the runtime's own boot events and wraps nothing")

-- Logistics off: the world starts and nothing of it is registered ------------------------------------------------------
local Boot = require "SecondNature/Core/Runtime/Boot"
local Features = require "SecondNature/Core/Runtime/Features"
Boot.switch = function(id) return id ~= "logistics" and false end
local function boot()
    fire("OnGameBoot")
    fire("OnInitWorld")
end
boot()
check(not Features.on("logistics"), "switched off")
c = counts()
local started = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1, OnSave = 1, OnDisconnect = 1,
    OnMainMenuEnter = 1, EveryOneMinute = 1, OnTickEvenPaused = 2, OnPostUIDraw = 1, OnPlayerDeath = 1 }
for _, name in ipairs(EVENTS) do eq(c[name], started[name] or 0, "Logistics off: " .. name) end
check(next(mine()) == nil, "Logistics off: nothing is registered under the module")
unchanged("Logistics off")
listsUntouched("Logistics off")
eq(#made, 0, "Logistics off: its own event is not made")
fire("OnGameStart")
-- (A module that is off has no gameStart run either.)
unchanged("Logistics off after game start")
S.pass("with Logistics off no handler, wrapper, key, menu event or button is registered")

-- Logistics on: every former registration, once ------------------------------------------------------------------------
Boot.switch = function(id) return id == "logistics" end
boot()
check(Features.on("logistics"), "switched on")
local expected = {
    OnDisconnect = { "app.disconnect", "gamewindows.reset", "selection.disconnect", "ui.disconnect" },
    OnMainMenuEnter = { "app.menu", "gamewindows.reset.menu", "selection.menu", "ui.menu" },
    OnGameStart = { "ui.start" },
    OnKeyStartPressed = { "app.escape", "navigation.key" },
    OnKeyPressed = { "key:logistics.currentJob" },
    OnFillInventoryObjectContextMenu = { "menu.item" },
    OnFillInventoryContextMenuNoItems = { "menu.pane" },
    OnFillWorldObjectContextMenu = { "menu.world" },
    OnForagePool = { "spotted.pool" },
    OnRefreshInventoryWindowContainers = { "menu.refresh", "spotted.containers", "storage.containers" },
    OnObjectRightMouseButtonDown = { "gamewindows.rightDown" },
    OnObjectRightMouseButtonUp = { "gamewindows.rightUp" },
    OnPlayerUpdate = { "app.update", "autoputaway.update" },
    OnPlayerDeath = { "selection.death" },
    OnSave = { "app.save" },
    OnTick = { "app.tick", "spotted.tick", "ui.tick" },
    OnTickEvenPaused = { "gamewindows.hold" },
}
local got = mine()
for _, name in ipairs(EVENTS) do
    eq(table.concat(got[name] or {}, ","), table.concat(expected[name] or {}, ","), "Logistics on: handlers on " .. name)
end
eq(table.concat(made, ","), "OnFillInventoryContextMenuNoItems", "its one event of its own is made once")
-- Handlers that run every frame or on input must recover on the next one, never rest for a minute.
for _, id in ipairs({ "app.tick", "app.update", "autoputaway.update", "spotted.tick", "ui.tick", "gamewindows.hold", "navigation.key",
        "key:logistics.currentJob" }) do
    local r = registrations["logistics:" .. id]
    if not (r.opts and r.opts.rest == false) then error(id .. " must be registered with rest = false") end
end
-- The game's functions it wraps.
local wrapped = {}
for _, t in ipairs(targets) do
    check(t.owner[t.name] ~= t.original, "wrapped: " .. t.label)
    wrapped[t] = t.owner[t.name]
end
for _, a in ipairs(added) do eq(type(a[1][a[2]]), "function", "added: " .. a[2]) end
-- The buttons: Condense, Put Away, Displayed, Nearby and the four Smart Take.
eq(#ISInventoryWindowContainerControls_HandlerList, 3 + 4, "the inventory window's buttons are in the game's list")
eq(#ISLootWindowContainerControls_HandlerList, 2 + 2, "Smart Take is in the loot window's list")
eq(#ISLootWindowContainerControls_FloorHandlerList, 2 + 2, "and in the floor list")
S.pass("with Logistics on every former registration is present exactly once")

-- A second boot (the next world, or back to the menu and in again) does not double anything --------------------------
boot()
fire("OnGameBoot")
local again = counts()
for _, name in ipairs(EVENTS) do eq(again[name], counts()[name], "a second boot: " .. name) end
got = mine()
for _, name in ipairs(EVENTS) do
    eq(table.concat(got[name] or {}, ","), table.concat(expected[name] or {}, ","), "a second boot: handlers on " .. name)
end
for _, t in ipairs(targets) do eq(t.owner[t.name], wrapped[t], "a second boot: " .. t.label .. " is not wrapped again") end
fire("OnGameStart")
for _, t in ipairs(targets) do eq(t.owner[t.name], wrapped[t], "game start: " .. t.label .. " keeps its one wrapper") end
eq(#ISInventoryWindowContainerControls_HandlerList, 3 + 4, "a second boot does not add its buttons again")
eq(#made, 1, "or make its event again")
S.pass("a second boot does not register or wrap anything twice")

-- What the core's lasting services would do for Logistics, watched: its storage section asked about an item, its cards
-- drawn, its item card's choice. With the module on they act (so the watch sees them); once it
-- is off they must not.
local D = assert(loadfile("tests/core/body/double.lua"))()
local survivor = D.player()
local View = require "SecondNature/Logistics/StorageView"
local watched = { section = 0, drawn = 0 }
do
    local lines = View.lines
    View.lines = function(...) watched.section = watched.section + 1 return lines(...) end
end
UIFont = UIFont or { Small = "small", Medium = "medium", Large = "large" }
function getRenderer()
    local function count() watched.drawn = watched.drawn + 1 end
    return { renderRect = count, renderline = count }
end
function getTextManager() return { DrawString = function() watched.drawn = watched.drawn + 1 end, MeasureStringX = function() return 10 end,
    getFontHeight = function() return 12 end } end
function getPlayerScreenLeft() return 0 end
function getPlayerScreenTop() return 0 end
function getPlayerScreenWidth() return 1280 end
function getPlayerScreenHeight() return 900 end
local item = { kind = "InventoryItem" }
local Sections = require "SecondNature/Core/UI/Tooltip/Sections"
local Card = require "SecondNature/Core/UI/Tooltip/Card"
local Toast = require "SecondNature/Core/UI/Toast"
getSpecificPlayer = function(num) return num == 0 and survivor or nil end
Sections.groups(item, survivor, {})
check(watched.section > 0, "with Logistics on, its storage section is asked about an item")
Toast.show(0, { brand = "LOGISTICS", title = "Moved 3 items" })
fire("OnPostUIDraw")
check(watched.drawn > 0, "with Logistics on, its card is drawn")
check(Card.options.enabled and Card.options.enabled(survivor), "with Logistics on, its item card shows (on by default)")
getSpecificPlayer = function() return nil end

-- Turned off between two worlds: its handlers go and its wrappers pass straight through --------------------------------
Boot.switch = function() return false end
boot()
check(not Features.on("logistics"), "switched off again")
c = counts()
-- Every handler the module had is gone. What stays belongs to the core and is idle: the services it started for the
-- module (the item card's links and hook, the completion card, the markers) remain, as they do for any module.
local idle = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1 + 4, OnSave = 1, OnDisconnect = 1 + 1,
    OnMainMenuEnter = 1, EveryOneMinute = 1, OnTickEvenPaused = 2, OnTick = 2, OnPostUIDraw = 2, OnPlayerDeath = 2 }
for _, name in ipairs(EVENTS) do eq(c[name], idle[name] or 0, "turned off again: " .. name) end
-- Those that stay act for nobody that is off: a world started, ticks and frames, the survivor dying and the connection
-- ending draw no card of Logistics', and the item tooltip neither asks its storage section nor shows its item card.
do
    watched.section, watched.drawn = 0, 0
    getSpecificPlayer = function(num) return num == 0 and survivor or nil end
    fire("OnGameStart")
    for _ = 1, 3 do fire("OnTick"); fire("OnPostUIDraw") end
    eq(watched.drawn, 0, "switched off: no card is drawn")
    eq(#Toast.queue(0), 0, "switched off: no card waits")
    eq(#Sections.groups(item, survivor, {}), 0, "switched off: the item tooltip has nothing of Logistics'")
    eq(watched.section, 0, "switched off: its storage section is not asked")
    check(not (Card.options.enabled and Card.options.enabled(survivor)), "switched off: its item card does not show")
    fire("OnPlayerDeath", survivor)
    fire("OnDisconnect")
    eq(watched.section + watched.drawn, 0, "switched off: death and disconnect do nothing of Logistics'")
    getSpecificPlayer = function() return nil end
end
check(next(mine()) ~= nil, "(the record of what it registered is kept, the handlers are not)")
for _, t in ipairs(targets) do
    eq(t.original(), "game", t.label .. " (the game's own)")
end
eq(CancelAction(0, false), "game", "a wrapped game function answers as the game's own while the module is off")
eq(ISContextMenu.get(), "game", "so does the context menu's")
eq(ISTimedActionQueue.add(), "game", "so does the queue's")
eq(playerMethods.pressedCancelAction(), "game", "and the player's cancel")
S.pass("a module switched off between two worlds has no handler and leaves its wrappers passing straight through")
