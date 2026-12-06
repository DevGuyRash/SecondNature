-- The buttons this module adds to the inventory and loot windows: Smart Take and Smart Take Matching on the loot
-- window, Match Displayed and Match Nearby, Condense and Put Away on the inventory window. The game's window controls
-- keep their handler classes in lists (`ISInventoryWindowContainerControls_HandlerList` and the loot window's),
-- which Hooks does not express, so `install()` inserts the classes into those lists itself: idempotent, and
-- `uninstall()` takes them out again. A class that is in a list while the module is off shows nothing. The classes are
-- built when `install()` runs (the game's window files are required then), never at load.
local Body = require "SecondNature/Core/Body/Body"
local Name = require "SecondNature/Core/Items/Name"
local Safe = require "SecondNature/Core/Lang/Safe"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Theme = require "SecondNature/Core/UI/Theme"
local Options = require "SecondNature/Logistics/Options"
local Presence = require "SecondNature/Core/Body/Presence"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"

local log = Log.module("logistics")
local Matching = {}

local function session(playerNum) return require("SecondNature/Logistics/App").get(playerNum) end
local function ui() return Matching.UI or require "SecondNature/Logistics/UI" end
local function off() return Hooks.isOff("logistics") end
-- The player walking: the view and the containers around them change constantly.
local function walking(player)
    local body = Body.of(player)
    return body ~= nil and Presence.activity(body) == "moving"
end

local modes = {
    displayed = {
        peer = "ISInventoryWindowControlHandler_TransferSameType",
        title = "Match Displayed",
        tooltip = "Put items from all your bags into the open container, if it already holds the same kind.",
    },
    nearby = {
        peer = "ISInventoryWindowControlHandler_TransferSameTypeMultiContainer",
        title = "Match Nearby",
        tooltip = "Put items from all your bags into nearby containers that already hold the same kind.",
    },
}

local function peerPresent(mode)
    for _, class in ipairs(ISInventoryWindowContainerControls_HandlerList) do
        if class.Type == modes[mode].peer then return true end
    end
    return false
end

-- Put Away and Smart Take appear only while they have something to do. Their question costs more,
-- so the answer is kept for a moment because the windows ask every frame.
local function worthwhile(self, count)
    local page = self.lootWindow or self.inventoryWindow
    if page and page.isCollapsed then return false end
    local app = session(self.playerNum)
    if not app then return false end
    local stamp, inventory, loot = Clock.wallMs(), getPlayerInventory and getPlayerInventory(self.playerNum), getPlayerLoot(self.playerNum)
    local seen = tostring(inventory and inventory.inventoryPane and inventory.inventoryPane.refreshContainerCount) .. ":"
        .. tostring(loot and loot.inventoryPane and loot.inventoryPane.refreshContainerCount)
    local first = self.worthwhile == nil or self.checkedFor ~= self.container
    -- Walking and running jobs change containers constantly; the answer can wait for them.
    if first or (self.checkedSeen ~= seen and stamp - self.checkedAt >= 700 and not walking(self.playerObj)
        and not (app.active and app:active())) then
        self.checkedAt, self.checkedFor, self.checkedSeen = stamp, self.container, seen
        self.worthwhile = Log.guard("logistics.matching." .. tostring(self.Type), count, self) == true
    end
    return self.worthwhile
end

local function hidden(self)
    if self.isMouseOver and self.control then self:onMouseOutButton() end
    return false
end

-- What the Match buttons' answer depends on, as far as the windows show it.
local function shown(inventory, loot)
    local mine, theirs = inventory and inventory.inventoryPane, loot and loot.inventoryPane
    return tostring(mine and mine.refreshContainerCount) .. ":" .. tostring(theirs and theirs.refreshContainerCount) .. ":"
        .. tostring(theirs and theirs.inventory) .. ":" .. tostring(loot and loot.backpacks and #loot.backpacks)
end

-- The Match buttons ask a quick question, so they answer within a tenth of a second when the
-- windows change and look again twice a second, walking or not, job or not: something can change
-- without the windows saying so, such as a container's contents arriving from the server. Both
-- buttons share one reading of a moment.
local AGAIN_MS, SOON_MS = 500, 100
local presence = {}
local function present(app, playerNum, key, stamp)
    local known = presence[playerNum]
    if known and known.app == app and known.key == key and stamp >= known.at and stamp - known.at < SOON_MS then return known.value end
    local value = Log.guard("logistics.matching.presence", function() return app.world:matchingPresence() end) or {}
    presence[playerNum] = {app = app, key = key, at = stamp, value = value}
    return value
end


-- The handler classes, made once the game's window controls are there (nil when this build has none).
local built
local function build()
    if built ~= nil then return built end
    -- The game's control scripts define globals and return nothing, so only whether the require succeeded says they are there.
    local available = (pcall(require, "ISUI/InventoryWindow/ISInventoryWindowContainerControls"))
    if not available or not ISInventoryWindowControlHandler or not ISInventoryWindowControlHandler.derive
        or not ISInventoryWindowContainerControls or not ISInventoryWindowContainerControls.AddHandler
        or type(ISInventoryWindowContainerControls_HandlerList) ~= "table" then
        built = false
        return built
    end
    built = true
    Matching.lootAvailable = (pcall(require, "ISUI/LootWindow/ISLootWindowContainerControls"))
    local Handler = ISInventoryWindowControlHandler:derive("LogisticsMatchingTransfer")
    function Handler:shouldBeVisible()
        if off() then return hidden(self) end
        if getCore():isTutorial() or not peerPresent(self.mode) then return hidden(self) end
        if Options.get("matchingTransferButtons") == false then return hidden(self) end
        local player = self.playerObj
        local loot = getPlayerLoot(self.playerNum)
        if not player or not player:getCurrentSquare() or not loot or not loot.inventoryPane or not loot.inventoryPane.inventory then return hidden(self) end
        if player:getInventory():isEmpty() or self.inventoryWindow.isCollapsed then return hidden(self) end
        if self.mode == "displayed" and loot.inventoryPane.inventory:isEmpty() then return hidden(self) end
        local app = session(self.playerNum)
        if not app then return hidden(self) end
        local stamp = Clock.wallMs()
        local since = self.answeredAt and stamp - self.answeredAt
        -- Within a tenth of a second nothing is asked, so nothing is worked out either.
        if not since or since < 0 or since >= SOON_MS then
            local key = shown(self.inventoryWindow, loot)
            if not since or since < 0 or since >= AGAIN_MS or key ~= self.answeredFor then
                self.answeredAt, self.answeredFor = stamp, key
                self.answer = present(app, self.playerNum, key, stamp)[self.mode] == true
            end
        end
        if not self.answer then return hidden(self) end
        return true
    end

    function Handler:getControl()
        local button = self:getButtonControl(modes[self.mode].title)
        local height = getTextManager():getFontHeight(UIFont.Small)
        button.textColor = Theme.colors.good
        button:setHeight(height + 4)
        button:setTooltip(modes[self.mode].tooltip)
        button:setOnMouseOverFunction(self.onMouseOverButton)
        button:setOnMouseOutFunction(self.onMouseOutButton)
        self.control = button
        return button
    end

    -- What a click would move, for the highlight while hovering.
    function Handler:getItemsToTransfer()
        local app = session(self.playerNum)
        if not app then return {}, {} end
        local records, _, err = app.world:matchingRecords(self.mode)
        self.matchingError = err
        local items, selected = {}, {}
        for _, record in ipairs(records or {}) do
            items[#items + 1] = record.item
            selected[record.item] = true
        end
        return items, selected
    end

    function Handler:onMouseOverButton()
        local stamp = Clock.wallMs()
        local loot = getPlayerLoot(self.playerNum)
        local inventoryRevision = self.inventoryWindow.inventoryPane.refreshContainerCount
        local lootRevision = loot and loot.inventoryPane and loot.inventoryPane.refreshContainerCount
        local inventoryContainer = self.inventoryWindow.inventoryPane.inventory
        local lootContainer = loot and loot.inventoryPane and loot.inventoryPane.inventory
        if not self.isMouseOver or not self.highlightStamp or stamp - self.highlightStamp >= 250
            or self.inventoryRevision ~= inventoryRevision or self.lootRevision ~= lootRevision
            or self.inventoryContainer ~= inventoryContainer or self.lootContainer ~= lootContainer then
            local _, selected = self:getItemsToTransfer()
            self.itemsToTransferMap = selected
            self.highlightStamp, self.inventoryRevision, self.lootRevision = stamp, inventoryRevision, lootRevision
            self.inventoryContainer, self.lootContainer = inventoryContainer, lootContainer
        end
        self.isMouseOver = true
        self.inventoryWindow.inventoryPane:setItemsToHighlight(self.control, self.itemsToTransferMap)
    end

    function Handler:onMouseOutButton()
        self.inventoryWindow.inventoryPane:setItemsToHighlight(self.control, nil)
        self.isMouseOver, self.highlightStamp, self.itemsToTransferMap = false, nil, nil
    end

    function Handler:perform()
        if isGamePaused() then return end
        local app = session(self.playerNum)
        if not app then return end
        log:event("toolbar.match", { mode = self.mode, ask = modes[self.mode].title }, app.player)
        local records, _, err = app.world:matchingRecords(self.mode)
        if not records then ui().say(self.playerNum, err); log:warn("toolbar.refused", { reason = err }, app.player); return nil, err end
        local types, seen = {}, {}
        for _, record in ipairs(records) do
            local fullType = tostring(record.item:getFullType())
            if not seen[fullType] then types[#types + 1] = fullType; seen[fullType] = true end
        end
        if #types == 0 then
            log:event("toolbar.nothing", { mode = self.mode }, app.player)
            ui().say(self.playerNum, "Nothing matches")
            return true
        end
        return ui().act(self.playerNum, {shortcutIntent = "matching:" .. self.mode, scope = "inventory", includeInventory = false, includeBags = true,
            filter = {all = false, ids = {}, types = types}, sourceLabels = {},
            destination = {kind = "matching", mode = self.mode, labels = {}}})
    end

    function Handler:new()
        return ISInventoryWindowControlHandler.new(self)
    end

    local Displayed = Handler:derive("LogisticsMatchingTransferDisplayed")
    Displayed.mode = "displayed"
    local Nearby = Handler:derive("LogisticsMatchingTransferNearby")
    Nearby.mode = "nearby"
    local Condense = ISInventoryWindowControlHandler:derive("LogisticsCondense")

    function Condense:shouldBeVisible()
        if off() then return false end
        if getCore():isTutorial() then return false end
        local peer
        for _, class in ipairs(ISInventoryWindowContainerControls_HandlerList) do
            if class.Type == "ISInventoryWindowControlHandler_TransferAll" then peer = true; break end
        end
        if not peer then return false end
        if Options.get("condenseButton") == false then return false end
        local player = self.playerObj
        return player ~= nil and player:getCurrentSquare() ~= nil and not player:getInventory():isEmpty()
    end

    function Condense:getControl()
        local mode = Options.get("condenseRebalance") and "Optimize bag contents" or "Pack main inventory, heaviest first"
        local scope = Options.get("condenseUseUnequipped") and "Equipped and unequipped carried bags" or "Equipped bags only"
        local nested = Options.get("condenseNested") and "Nested contents included" or "Nested contents left in place"
        local button = self:getButtonControl("Condense")
        button:setTooltip(mode .. ".\n" .. scope .. ". " .. nested
            .. ".\nThe bags themselves stay where they are.")
        self.control = button
        return button
    end

    function Condense:perform()
        if isGamePaused() then return end
        ui().condense(self.playerNum)
    end

    function Condense:new()
        return ISInventoryWindowControlHandler.new(self)
    end

    -- Put Away: what is carried and belongs in storage at hand.
    local PutAway = Handler:derive("LogisticsPutAway")
    local MAX_TIP = 10

    function PutAway:shouldBeVisible()
        if off() then return hidden(self) end
        if getCore():isTutorial() or Options.get("putAwayButton") == false then return hidden(self) end
        local player = self.playerObj
        if not player or not player:getCurrentSquare() or player:getInventory():isEmpty() then return hidden(self) end
        local app = session(self.playerNum)
        if not app or Tables.isEmpty(app.state.containerLabels) or self.inventoryWindow.isCollapsed then return hidden(self) end
        -- Coming home, or a new label, changes the answer without anything moving in the windows.
        local near = app.world:nearStorage()
        if near ~= self.near then self.near, self.checkedSeen = near, nil end
        if not worthwhile(self, function(handler) return #(handler:getItemsToTransfer()) > 0 end) then return hidden(self) end
        return true
    end

    function PutAway:getControl()
        local button = self:getButtonControl("Put Away (" .. (self.count or 0) .. ")")
        button:setHeight(getTextManager():getFontHeight(UIFont.Small) + 4)
        button.textColor = Theme.colors.warn
        button:setTooltip(self.tip)
        button:setOnMouseOverFunction(self.onMouseOverButton)
        button:setOnMouseOutFunction(self.onMouseOutButton)
        self.control = button
        return button
    end

    -- "Nails (8): Kitchen crate", most first.
    function PutAway.preview(entries)
        local groups, byText = {}, {}
        for _, entry in ipairs(entries) do
            local text = tostring(Name.of(entry.item, "item")) .. "|" .. entry.storage.key
            local known = byText[text]
            if not known then
                known = {name = tostring(Name.of(entry.item, "item")), storage = entry.storage, count = 0}
                byText[text] = known
                groups[#groups + 1] = known
            end
            known.count = known.count + 1
        end
        Sort.sortBy(groups, function(entry) return -entry.count, entry.name end)
        local lines = {"Walk over and put these in their places."}
        for index = 1, math.min(MAX_TIP, #groups) do
            local entry = groups[index]
            lines[#lines + 1] = entry.name .. (entry.count > 1 and " (" .. entry.count .. ")" or "") .. ": " .. entry.storage.name
        end
        if #groups > MAX_TIP then lines[#lines + 1] = "and " .. (#groups - MAX_TIP) .. " more" end
        return table.concat(lines, "\n")
    end

    function PutAway:getItemsToTransfer()
        local app = session(self.playerNum)
        if not app then return {}, {} end
        local entries, items, selected = app.world:putAway(), {}, {}
        self.count, self.tip = #entries, PutAway.preview(entries)
        for index, entry in ipairs(entries) do items[index], selected[entry.item] = entry.item, true end
        return items, selected
    end

    function PutAway:perform()
        if isGamePaused() then return end
        return ui().putAway(self.playerNum, "toolbar.put-away")
    end

    local SmartTake = ISInventoryWindowControlHandler:derive("LogisticsSmartTake")

    function SmartTake:shouldBeVisible()
        if off() then return hidden(self) end
        if getCore():isTutorial() then return hidden(self) end
        if Options.get("matchingTransferButtons") == false then return hidden(self) end
        local list = self.floor and ISLootWindowContainerControls_FloorHandlerList or ISLootWindowContainerControls_HandlerList
        local present = false
        for _, class in ipairs(list or {}) do if class.Type == self.peer then present = true; break end end
        if not present or not self.playerObj or not self.playerObj:getCurrentSquare()
            or not self.container then return hidden(self) end
        if not worthwhile(self, function(handler)
            local app = session(handler.playerNum)
            return app ~= nil and app.world:smartLootAny(handler.mode, handler.container, Options.get("smartTakeAllContainers"))
        end) then return hidden(self) end
        return true
    end

    function SmartTake:getControl()
        local title = self.mode == "all" and "Smart Take All" or "Smart Take Matching"
        local button = self:getButtonControl(title)
        local height = getTextManager():getFontHeight(UIFont.Small)
        button:setHeight(height + 4)
        button.textColor = Theme.colors.good
        button:setTooltip((self.mode == "all" and "Take everything from the open containers."
            or "Take what you already carry some of, anywhere in your bags.")
            .. "\nBags with similar items first, then other bags, then main inventory.")
        button:setOnMouseOverFunction(self.onMouseOverButton)
        button:setOnMouseOutFunction(self.onMouseOutButton)
        self.control = button
        return button
    end

    function SmartTake:getItemsToTransfer()
        local app = session(self.playerNum)
        if not app then return {}, {} end
        local records = app.world:smartLootRecords(self.mode, self.container, Options.get("smartTakeAllContainers"))
        local items, selected = {}, {}
        for _, record in ipairs(records or {}) do
            items[#items + 1], selected[record.item] = record.item, true
        end
        return items, selected
    end

    function SmartTake:onMouseOverButton()
        local stamp = Clock.wallMs()
        if not self.isMouseOver or self.highlightContainer ~= self.container
            or not self.highlightStamp or stamp - self.highlightStamp >= 250 then
            local _, selected = self:getItemsToTransfer()
            self.itemsToTransferMap, self.highlightStamp, self.highlightContainer = selected, stamp, self.container
        end
        self.isMouseOver = true
        self.lootWindow.inventoryPane:setItemsToHighlight(self.control, self.itemsToTransferMap)
    end

    function SmartTake:onMouseOutButton()
        if self.lootWindow and self.lootWindow.inventoryPane then self.lootWindow.inventoryPane:setItemsToHighlight(self.control, nil) end
        self.isMouseOver, self.highlightStamp, self.itemsToTransferMap = false, nil, nil
    end

    function SmartTake:perform()
        if isGamePaused() then return end
        local app = session(self.playerNum)
        if not app then return end
        local allContainers = Options.get("smartTakeAllContainers")
        log:event("toolbar.smart.take", { mode = self.mode, ask = self.mode == "all" and "Smart Take All" or "Smart Take Matching",
            container = Log.describe.container(self.container, app.player), allContainers = allContainers }, app.player)
        local records, err, sources = app.world:smartLootRecords(self.mode, self.container, allContainers)
        if not records then ui().say(self.playerNum, err); log:warn("toolbar.refused", { reason = err }, app.player); return nil, err end
        if #records == 0 then
            log:event("toolbar.nothing", { mode = self.mode }, app.player)
            ui().say(self.playerNum, "Nothing to take")
            return true
        end
        local types, seen = {}, {}
        for _, record in ipairs(records) do
            local fullType = tostring(record.item:getFullType())
            if not seen[fullType] then types[#types + 1], seen[fullType] = fullType, true end
        end
        return ui().act(self.playerNum, {shortcutIntent = "smart:" .. self.mode, scope = allContainers and "lootPane" or "container",
            sourceContainer = not allContainers and self.container or nil, sourceContainers = allContainers and sources or nil,
            includeInventory = false, includeBags = false, excludeUnwanted = true, sourceLabels = {},
            filter = {all = self.mode == "all", ids = {}, types = types}, destination = {kind = "inventory", labels = {}}})
    end

    function SmartTake:new() return ISInventoryWindowControlHandler.new(self) end

    local smartClasses = {}
    for _, floor in ipairs({false, true}) do
        for _, mode in ipairs({"all", "matching"}) do
            local prefix = floor and "ISLootWindowFloorControlHandler_" or "ISLootWindowObjectControlHandler_"
            local suffix = mode == "all" and "TakeAll" or "TakeSameType"
            local class = SmartTake:derive("LogisticsSmart" .. (floor and "Floor" or "Object") .. suffix)
            class.floor, class.mode, class.peer = floor, mode, prefix .. suffix
            smartClasses[#smartClasses + 1] = class
        end
    end


    Matching.Displayed, Matching.Nearby, Matching.Condense, Matching.PutAway = Displayed, Nearby, Condense, PutAway
    Matching.SmartTake, Matching.smartClasses = SmartTake, smartClasses
    return built
end

local function installSmartTake()
    if not Matching.lootAvailable or not ISLootWindowContainerControls then return end
    for _, class in ipairs(Matching.smartClasses) do
        local list = class.floor and ISLootWindowContainerControls_FloorHandlerList or ISLootWindowContainerControls_HandlerList
        local add = class.floor and ISLootWindowContainerControls.AddFloorHandler or ISLootWindowContainerControls.AddHandler
        if type(list) == "table" and type(add) == "function" then
            add(class)
            for index = #list, 1, -1 do if list[index].Type == class.Type then table.remove(list, index) end end
            for index, peer in ipairs(list) do
                if peer.Type == class.peer then table.insert(list, index + 1, class); break end
            end
        end
    end
end

local function insertBefore(class, peer)
    ISInventoryWindowContainerControls.AddHandler(class)
    local list = ISInventoryWindowContainerControls_HandlerList
    for index = #list, 1, -1 do
        if list[index].Type == class.Type then table.remove(list, index) end
    end
    for index, candidate in ipairs(list) do
        if candidate.Type == peer then table.insert(list, index, class); return end
    end
    list[#list + 1] = class
end

local function insertAfter(class, peer)
    ISInventoryWindowContainerControls.AddHandler(class)
    local list = ISInventoryWindowContainerControls_HandlerList
    for index = #list, 1, -1 do
        if list[index].Type == class.Type then table.remove(list, index) end
    end
    for index, candidate in ipairs(list) do
        if candidate.Type == peer then table.insert(list, index + 1, class); return end
    end
    list[#list + 1] = class
end

-- Puts the buttons into the game's lists (again at every world start: a list another mod rebuilt gets them back).
function Matching.install(host)
    if host then Matching.UI = host end
    if not build() then return false end
    installSmartTake()
    insertBefore(Matching.Condense, "ISInventoryWindowControlHandler_TransferAll")
    insertBefore(Matching.PutAway, Matching.Condense.Type)
    insertAfter(Matching.Displayed, modes.displayed.peer)
    insertAfter(Matching.Nearby, modes.nearby.peer)
    return true
end

local function remove(list, class)
    for index = #(list or {}), 1, -1 do
        if list[index].Type == class.Type then table.remove(list, index) end
    end
end

-- Takes the buttons out of the lists again.
function Matching.uninstall()
    if not built then return end
    for _, class in ipairs({ Matching.Condense, Matching.PutAway, Matching.Displayed, Matching.Nearby }) do
        remove(ISInventoryWindowContainerControls_HandlerList, class)
    end
    for _, class in ipairs(Matching.smartClasses) do
        remove(class.floor and ISLootWindowContainerControls_FloorHandlerList or ISLootWindowContainerControls_HandlerList, class)
    end
end

return Matching
