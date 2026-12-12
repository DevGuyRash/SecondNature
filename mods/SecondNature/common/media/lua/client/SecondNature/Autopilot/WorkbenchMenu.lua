-- A non-rendering adapter for Lifestyle's invention workbench menu. `read` runs the provider's own menu builder into a
-- throwaway collector (nothing is shown) and answers with what that menu would let this survivor do right now:
--   {work = fn, get = fn, invent = fn, research = fn, production = fn, cost = {fullType = count},
--    alternatives = {{fullType = count}, ...}}  or  nil, reason
-- `alternatives` is set only when nothing producible is affordable: every producible recipe's cost, in provider order.
-- A callback is present only when the provider's own option is enabled, and was found by the provider's callback
-- identity, never by text. An own project that cannot go on (ruined, no room to collect it, gloomy, mental block) answers
-- nil, reason. Call a callback straight after `read`: the provider's callbacks read its private menu state,
-- which the next `read` or the player's next workbench menu replaces. Nothing here scraps, forgets or ruins a project.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"

local WorkbenchMenu = {}

local function noop() end

-- Stands in for the context menu and every submenu: it keeps each option's callback, target and extra arguments.
local function collector()
    local menu = {options = {}}
    function menu.addOption(_, name, target, onSelect, ...)
        local option = {name = name, target = target, onSelect = onSelect, params = {n = select("#", ...), ...}}
        menu.options[#menu.options + 1] = option
        return option
    end
    menu.addOptionOnTop = menu.addOption
    function menu.addSubMenu() end
    return menu
end

local function call(option)
    return function() return option.onSelect(option.target, unpack(option.params, 1, option.params.n)) end
end

-- Positive counts by full item type, as a copy.
local function needs(cost)
    local list = {}
    if type(cost) == "table" then
        for kind, count in pairs(cost) do
            count = Num.of(count, 0)
            if type(kind) == "string" and count > 0 then list[kind] = count end
        end
    end
    return list
end

function WorkbenchMenu.held(player, kind)
    local count = Num.of(player:getInventory():getItemCount(kind, true), 0)
    if count > 0 and LSUtil.getItemDrainable(player, kind, 1) then
        count = Num.of(LSUtil.getTotalItemDrainableCount(player, kind), 0)
    end
    return count
end

-- `held` answers how many of a full type the survivor has (here, a cached WorkbenchMenu.held).
local function affordable(list, held)
    for kind, count in pairs(list) do
        if held(kind) < count then return false end
    end
    return true
end

-- Runs the provider's own "open this window" callback while its panel class builds an instance that is never shown,
-- and returns that instance. The callback is the player's real option, so its own validity checks apply.
local function capture(class, option)
    local original, panel = class.new, nil
    local function build(self, ...)
        panel = original(self, ...)
        panel.addToUIManager, panel.close, panel.destroy = noop, noop, noop
        return panel
    end
    local ok = Hooks.swap(class, "new", build, option.onSelect, option.target, unpack(option.params, 1, option.params.n))
    if ok then return panel end
end

-- The first improvement the provider's research panel itself would let this survivor start: not hidden, not special
-- or exclusive, not finished, and with the panel's own research button enabled for it.
local function research(option)
    if not LSResearchMenu then return nil end
    local panel = capture(LSResearchMenu, option)
    if not panel then return nil end
    return Safe.try(function()
        for _, invention in ipairs(panel.knownInventions) do
            panel:onInvPanelConfirm(invention)
            for index, row in ipairs(panel.improvSL.items) do
                local pick, data = row.item, row.item.data
                if not pick.isHidden and not data[8] and not data[11] and data[1] < data[2] then
                    panel.improvSL.selected = index
                    panel:onScrollClick()
                    if panel.researchBtn.enable then
                        return function()
                            return LSResearchMenu.onInvPanelConfirmImprov(panel, {pick.inv, pick.iso, pick.name, pick.invLvl})
                        end
                    end
                end
            end
        end
    end)
end

-- The first recipe, in the provider's own order, that the survivor can pay for now. Only rows with a cost and with the
-- panel's own production button enabled (once the row is selected, as a click would) count. With none affordable: no
-- callback, the cost of the cheapest such recipe, and every such recipe's cost in provider order as `alternatives`, so
-- the caller can look for any of them.
local function production(player, option)
    if not LSProductionMenu then return nil end
    local panel = capture(LSProductionMenu, option)
    if not panel then return nil end
    return Safe.try(function()
        -- Each distinct item type is counted once for this whole read.
        local counts = {}
        local function held(kind)
            local count = counts[kind]
            if count == nil then
                count = WorkbenchMenu.held(player, kind)
                counts[kind] = count
            end
            return count
        end
        local groups, seen = {}, {}
        if #panel.knownInventions > 0 then groups[1] = "Gadgets" end
        for _, toy in ipairs(panel.knownToys or {}) do
            if toy.group and not seen[toy.group] then seen[toy.group] = true; groups[#groups + 1] = toy.group end
        end
        local cheapest, least, alternatives = nil, nil, {}
        for _, group in ipairs(groups) do
            panel:onInvPanelConfirm(group)
            for index, row in ipairs(panel.productionSL.items) do
                local list, total = needs(row.item.cost), 0
                local data = row.item.data
                if Tables.count(list) > 0 and data and not row.item.isHidden and not data.isHidden then
                    panel.productionSL.selected = index
                    panel:onScrollClick()
                    if panel.researchBtn.enable then
                        if affordable(list, held) then
                            return {cost = list, run = function()
                                return LSProductionMenu.onInvPanelConfirmInv(panel, data, row.item.cost)
                            end}
                        end
                        alternatives[#alternatives + 1] = list
                        for _, count in pairs(list) do total = total + count end
                        if not least or total < least then least, cheapest = total, list end
                    end
                end
            end
        end
        return {cost = cheapest or {}, alternatives = alternatives}
    end)
end

function WorkbenchMenu.read(player, object)
    local provider = InventionsMenu and InventionsMenu.workbench
    if not (player and object and provider and provider.doBuildMenu and ISContextMenu and LSUtil and LSInv) then
        return nil, "Lifestyle's invention workbench is unavailable."
    end
    -- Building the provider's menu closes this panel, which belongs to the player.
    if provider.invPanel then return nil, "A Lifestyle workbench panel is open." end

    local descriptor = player:getDescriptor()
    local sprite, data = LSUtil.getObjSpriteName(object), object:getModData()
    if LSInv.getWorkbenchEmptySprite(sprite) then
        local own = player:getModData().invData
        local id = own and own.lsWkID
        local author = descriptor and descriptor:getForename() .. " " .. descriptor:getSurname()
        if not author or data.author ~= author or not data.lsWkID or data.lsWkID ~= id then
            return nil, "The workbench holds a project that is not this survivor's."
        end
    end

    local menu = collector()
    local props = Safe.call(Safe.call(object, "getSprite"), "getProperties")
    local ok, err = Hooks.swap(ISContextMenu, "getNew", function() return menu end, provider.doBuildMenu,
        player:getPlayerNum(), menu, {}, object, sprite, Safe.call(props, "get", "CustomName"), Safe.call(props, "get", "GroupName"))
    if not ok then return nil, "Lifestyle's workbench menu failed: " .. tostring(err) end
    if #menu.options == 0 then return nil, "Lifestyle's workbench menu is not available right now." end

    local found, full = {}, false
    for _, option in ipairs(menu.options) do
        local fn = option.onSelect
        -- The provider disables its collect option, keeping the callback, when the finished project has no room to go.
        if fn and option.notAvailable and fn == provider.onScrapProject and option.target == true then full = true end
        if fn and not option.notAvailable then
            if fn == provider.onWorkAction then found.work = found.work or option
            elseif fn == provider.onScrapProject and option.target == true then found.get = found.get or option
            elseif fn == provider.onBeginInventOption then found.invent = found.invent or option
            elseif fn == provider.onResearchUI then found.research = found.research or option
            elseif fn == provider.onProductionUI then found.production = found.production or option
            end
        end
    end

    local result = {cost = {}}
    if LSInv.getWorkbenchEmptySprite(sprite) then
        -- Our own pending project: its remaining material needs, whether or not it can go on now.
        result.cost = needs(data.workCost)
        if found.get then result.get = call(found.get) end
        if found.work then result.work = call(found.work) end
        if result.get or result.work then return result end
        if full then
            return nil, "This survivor's finished project has no room in the inventory to be collected."
        end
        if data.isRuined then
            return nil, "This survivor's project on this workbench is ruined. Scrap it manually, as it is never scrapped, forgotten or discarded automatically."
        end
        -- The provider replaces "continue" with a disabled stand-in while the survivor is gloomy or mentally blocked.
        local mods = player:getModData()
        local moodles, cooldowns = mods and mods.LSMoodles, mods and mods.LSCooldowns
        local gloomy = type(moodles) == "table" and type(moodles.Gloomy) == "table" and Num.of(moodles.Gloomy.Level, 0) or 0
        local block = type(cooldowns) == "table" and Num.of(cooldowns.mentalBlock, 0) or 0
        if gloomy > 0 then return nil, "This survivor is gloomy, so the project cannot be continued yet." end
        if block > 0 then return nil, "This survivor has a mental block cooldown, so the project cannot be continued yet." end
        return result
    end

    -- An empty bench: starting anything while another project is on record would open the provider's forget panel.
    local own = player:getModData().invData
    if own and own.lsWkID then return nil, "This survivor's project is on another workbench." end
    if found.invent then result.invent = call(found.invent) end
    if found.research then result.research = research(found.research) end
    if found.production then
        local pick = production(player, found.production)
        if pick then result.production, result.cost, result.alternatives = pick.run, pick.cost, pick.alternatives end
    end
    return result
end

return WorkbenchMenu
