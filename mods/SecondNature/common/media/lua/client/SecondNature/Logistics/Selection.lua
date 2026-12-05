-- "Select amount": an exact number of the items of one stack, chosen in the inventory or loot pane. The panes' own
-- selection methods are wrapped (per pane, through Hooks) so a chosen amount past the stack render cap still shows its
-- rows, and the dialog that asks for the amount is the core's own (never one that pauses the game).
require "ISUI/ISInventoryPane"

local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Body = require "SecondNature/Core/Body/Body"
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Kit = require "SecondNature/Core/UI/Kit"
local Tables = require "SecondNature/Core/Lang/Tables"

local Selection = {}
local dialogs = {}
local scopeDepth, scopeBase = 0, nil

local pack = Tables.pack


local function actualItems(group)
    return ISInventoryPane.getActualItems({ group })
end

local function gridView(pane)
    local views = NeatInventory and NeatInventory.Views
    if views and views.isGrid(pane) then return views end
end

local function normalizeSelection(pane, selected)
    local result
    for _, group in ipairs(pane.itemslist or {}) do
        local representative = group.items[1]
        if not pane.collapsed[group.name] and #group.items > 2 and selected[representative] == "item" then
            if not result then
                result = {}
                for item, marker in pairs(selected) do result[item] = marker end
            end
            result[representative] = true
        end
    end
    return result or selected
end

local function revealSelection(pane, state)
    if not state.reveal then return end
    state.reveal = nil
    local first
    for row in pairs(pane.selected) do
        if type(row) == "number" and (not first or row < first) then first = row end
    end
    if not first then return end
    local top = math.max(0, (first - 2) * pane.itemHgt)
    local views = gridView(pane)
    if views then
        local y, height = views.itemTop(pane, first)
        top = math.max(0, y - height - (pane.headerHgt or 0))
    end
    pane:setYScroll(-math.min(top, math.max(0, pane:getScrollHeight() - pane:getHeight())))
    pane.smoothScrollY, pane.smoothScrollTargetY = nil, nil
end

local function run(pane, previous, method, state, args)
    local result = pack(previous(pane, unpack(args, 1, args.n)))
    if method == "renderdetails" and args[1] == false then revealSelection(pane, state) end
    return result
end

-- One call of a pane's own method. While an amount past the render cap is chosen, the cap is raised for the length of the
-- call (nested calls share the outermost base), and put back whatever the call does.
local function invoke(pane, previous, method, ...)
    local state = pane.logisticsSelection
    local args = pack(...)
    if method == "restoreSelection" and state.partial then
        args[1] = normalizeSelection(pane, args[1])
    end
    if not state.cap and scopeDepth == 0 then
        local result = run(pane, previous, method, state, args)
        return unpack(result, 1, result.n)
    end
    if scopeDepth == 0 then scopeBase = ISInventoryPane.MAX_ITEMS_IN_STACK_TO_RENDER end
    scopeDepth = scopeDepth + 1
    local result = pack(Hooks.swap(ISInventoryPane, "MAX_ITEMS_IN_STACK_TO_RENDER", math.max(scopeBase, state.cap or scopeBase),
        run, pane, previous, method, state, args))
    scopeDepth = scopeDepth - 1
    if scopeDepth == 0 then scopeBase = nil end
    if not result[1] then error(result[2], 0) end
    local inner = result[2]
    return unpack(inner, 1, inner.n)
end

local METHODS = { "selectIndex", "onMouseDown", "restoreSelection", "renderdetails" }
local wrappers = {}
for _, name in ipairs(METHODS) do
    wrappers[name] = function(nextFn, pane, ...) return invoke(pane, nextFn, name, ...) end
end

-- Puts the adapter on a pane (once: a pane already adapted is left as it is, and another mod's wrapper stays under or
-- over it).
function Selection.attach(pane)
    if not pane then return end
    if not pane.logisticsSelection then pane.logisticsSelection = {} end
    for _, name in ipairs(METHODS) do
        Hooks.wrap("logistics", pane, name, wrappers[name], { instance = true, id = "selection." .. name })
    end
end

local function currentPane(playerIndex, pane)
    local inventory, loot = getPlayerInventory(playerIndex), getPlayerLoot(playerIndex)
    return (inventory and inventory.inventoryPane == pane) or (loot and loot.inventoryPane == pane)
end

local function containsReference(group, references)
    for index = 2, #group.items do if references[group.items[index]] then return true end end
    return false
end

local function currentGroup(target)
    if getSpecificPlayer(target.playerIndex) ~= target.player or target.player:isDead()
        or Body.onPad(target.player, target.playerIndex) or not currentPane(target.playerIndex, target.pane)
        or target.pane.inventory ~= target.inventory then
        return nil, "The source pane changed. Close this prompt and right-click the stack again."
    end
    for _, group in ipairs(target.pane.itemslist or {}) do
        if group.name == target.groupName and containsReference(group, target.members) then return group end
    end
    return nil, "That stack is no longer shown in its original pane. Close this prompt and try again."
end

local function groupForRow(pane, row)
    if not row then return nil end
    if not instanceof(row, "InventoryItem") then
        if row.invPanel == pane and row.items then return row end
        return nil
    end
    for _, group in ipairs(pane.itemslist or {}) do
        for _, item in ipairs(actualItems(group)) do if item == row then return group end end
    end
end

local function overPane(pane)
    local x, y = getMouseX(), getMouseY()
    local left, top = pane:getAbsoluteX(), pane:getAbsoluteY()
    return x >= left and y >= top and x < left + pane:getWidth() and y < top + pane:getHeight()
end

function Selection.capture(playerIndex, contextItems)
    local player = getSpecificPlayer(playerIndex)
    if not player or player:isDead() or Body.onPad(player, playerIndex) then return nil end
    local references = {}
    for _, item in ipairs(ISInventoryPane.getActualItems(contextItems or {})) do references[item] = true end
    local pages = { getPlayerInventory(playerIndex), getPlayerLoot(playerIndex) }
    local result
    for _, page in pairs(pages) do
        local pane = page and page.inventoryPane
        if pane and overPane(pane) then
            local group = groupForRow(pane, pane.items and pane.items[pane.mouseOverOption])
            if group and containsReference(group, references) then
                local members = actualItems(group)
                if #members > 1 then
                    if result then return nil end
                    local originals = {}
                    for _, item in ipairs(members) do originals[item] = true end
                    result = { playerIndex = playerIndex, player = player, pane = pane, inventory = pane.inventory,
                        groupName = group.name, members = originals, maxCount = #members, itemName = members[1]:getName() }
                end
            end
        end
    end
    return result
end

local function amount(text, maximum)
    if type(text) ~= "string" or not text:match("^%d+$") then return nil end
    local count = tonumber(text)
    if not Num.integer(count, 1, maximum) then return nil end
    return count
end

function Selection.apply(target, text)
    local count = amount(text, target.maxCount)
    if not count then return nil, "Enter a whole number from 1 to " .. tostring(target.maxCount) .. "." end
    local group, problem = currentGroup(target)
    if not group then return nil, problem end
    Selection.attach(target.pane)
    target.pane.logisticsSelection.partial = true
    target.pane:refreshContainer()
    group, problem = currentGroup(target)
    if not group then return nil, problem end
    local members = actualItems(group)
    target.maxCount = #members
    if count > #members then return nil, "Only " .. tostring(#members) .. " items remain. Choose a smaller amount." end
    local pane, selected = target.pane, {}
    local state = pane.logisticsSelection
    local views = gridView(pane)
    if count < #members then
        state.cap = math.max(state.cap or scopeBase or ISInventoryPane.MAX_ITEMS_IN_STACK_TO_RENDER, count + 1)
    end
    if views then
        views.buildItems(pane)
        for index, row in ipairs(pane.items) do
            if row == group then views.setOpen(pane, index, count < #members); break end
        end
    else
        pane.collapsed[group.name] = count == #members
    end
    if count == #members then
        selected[group.items[1]] = "group"
    else
        for index = 1, count do selected[members[index]] = "item" end
    end
    pane.selected = {}
    pane:restoreSelection(selected)
    pane.firstSelect, pane.dragging, pane.dragStarted = nil, nil, false
    if ISMouseDrag.draggingFocus == pane then
        ISMouseDrag.dragging, ISMouseDrag.draggingFocus = nil, nil
    end
    state.reveal = true
    return true
end

local function prompt(target, problem)
    local text = target.itemName .. "\nChoose 1-" .. tostring(target.maxCount) .. " items.\nThen drag or right-click the highlighted items."
    if problem then text = text .. "\n" .. problem end
    return text
end

-- Asks for the amount. A value that does not fit asks again with the reason (the core's dialog does not validate while
-- typing); Cancel leaves the pane's selection alone.
function Selection.open(target, problem)
    if problem == nil then
        local _, stale = currentGroup(target)
        problem = stale
    end
    local index = target.playerIndex
    if dialogs[index] then Selection.close(index) end
    local box
    box = Kit.ask({ text = prompt(target, problem), default = "1", player = index, intent = "logistics.amount", module = "logistics",
        longest = 9,
        ok = function(value)
            if dialogs[index] == box then dialogs[index] = nil end
            local done, why = Selection.apply(target, value)
            if not done then Selection.open(target, why) end
        end,
        cancel = function()
            if dialogs[index] == box then dialogs[index] = nil end
        end })
    dialogs[index] = box
    return box
end

-- Takes one player's prompt away without answering it.
function Selection.close(playerIndex)
    local box = dialogs[playerIndex]
    dialogs[playerIndex] = nil
    if box and box.answer then box:answer(nil, "closed") end
end

function Selection.closeAll()
    local active = {}
    for index in pairs(dialogs) do active[#active + 1] = index end
    for _, index in ipairs(active) do Selection.close(index) end
end

function Selection.install()
    Hooks.on("logistics", "OnDisconnect", Selection.closeAll, "selection.disconnect")
    Hooks.on("logistics", "OnMainMenuEnter", Selection.closeAll, "selection.menu")
    -- A survivor who died has no stack to choose from.
    Hooks.on("logistics", "OnPlayerDeath", function(character)
        local num = character and Safe.call(character, "getPlayerNum")
        if num ~= nil then Selection.close(Num.of(num)) end
    end, "selection.death")
end

return Selection
