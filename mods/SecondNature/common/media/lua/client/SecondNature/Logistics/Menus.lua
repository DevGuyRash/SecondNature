-- Right-click menus. A row exists only when choosing it would do something to the thing that was clicked, right now.
-- Everything is declared as data for Core/UI/Menu: the rows of one menu are built as a list of entries, a group with
-- nothing in it is hidden (so an empty submenu cannot appear, and neither can an empty Logistics entry), every entry has
-- an icon and no two in one menu share one. `install()` subscribes the game's menu events through Hooks.
--
-- Exports: `install()`; `inventoryMenu(playerIndex, menu, items)`, `containerMenu(playerIndex, menu, container, square)`,
-- `paneMenu(playerIndex, menu, isLoot)`, `worldMenu(playerIndex, menu, objects, test)` (the event handlers);
-- `refreshContainers(page, phase)` (the pane refresh handler).
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Body = require "SecondNature/Core/Body/Body"
local Menu = require "SecondNature/Core/UI/Menu"
local MenuRoot = require "SecondNature/Logistics/MenuRoot"
local Safe = require "SecondNature/Core/Lang/Safe"
local App = require "SecondNature/Logistics/App"
local Catalog = require "SecondNature/Logistics/Catalog"
local Describe = require "SecondNature/Logistics/Describe"
local Facts = require "SecondNature/Logistics/Facts"
local Options = require "SecondNature/Logistics/Options"
local Selection = require "SecondNature/Logistics/Selection"
local ObjectMenu = require "SecondNature/Logistics/ObjectMenu"
local Focus = require "SecondNature/Logistics/ContainerFocus"
local PaneClicks = require "SecondNature/Logistics/PaneClicks"
local Places = require "SecondNature/Core/World/Places"
local Around = require "SecondNature/Logistics/Around"
local StorageMenu = require "SecondNature/Logistics/StorageMenu"
local Spotted = require "SecondNature/Logistics/Spotted"
local Tables = require "SecondNature/Core/Lang/Tables"

local Menus = {}
local log = Log.module("logistics")
local ownNoItems = false

-- Icons, by what each option means: the game's own textures, kept with MenuRoot (the windows' dropdowns use them too) and
-- put in the shared meanings of Core/UI/Menu under `logistics.<name>` the first time a menu is built.
Menus.art = MenuRoot.art
local function icon(name) return "logistics." .. name end

local function ui() return require "SecondNature/Logistics/UI" end

local function native(object, class) return object ~= nil and instanceof(object, class) end

-- Entries -----------------------------------------------------------------------------------------------------------

local function row(id, iconName, title, run, tip)
    -- A name is one of this file's meanings; anything else (a texture, a function) is a picture of its own.
    return { id = id, label = title, icon = type(iconName) == "string" and icon(iconName) or iconName, run = run, tooltip = tip }
end

local function check(id, iconName, title, on, run, tip)
    local entry = row(id, iconName, title, run, tip)
    entry.checked = on == true
    return entry
end

-- The item's own picture, in the item menus' way of showing what a submenu is about.
local function itemIcon(item)
    return function() return Safe.call(item, "getTexture") or icon("all") end
end

-- A submenu of entries already made; nothing when it has none.
local function sub(id, iconName, title, list, item, tip)
    if #list == 0 then return nil end
    return { id = id, label = title, icon = item and itemIcon(item) or icon(iconName), tooltip = tip,
        children = function() return list end }
end

local function add(out, entry) if entry then out[#out + 1] = entry end end

-- One choice needs no submenu, unless it deletes things: the group shows as that choice. A row is
-- { icon, title, single?, run, tip? }.
local function group(id, iconName, title, rows, item, tip)
    if #rows == 0 then return nil end
    local children = {}
    for index, entry in ipairs(rows) do
        children[index] = row(id .. "." .. index, entry.icon, entry.title, entry.run, entry.tip or (#rows == 1 and tip or nil))
    end
    local only = rows[1]
    return { id = id, label = title, icon = item and itemIcon(item) or icon(iconName), tooltip = tip,
        children = function() return children end, flatten = not (#rows == 1 and only.icon == "trash"), single = #rows == 1 and only.single or nil }
end

-- Shared facts ------------------------------------------------------------------------------------------------------

local function allowed(playerIndex)
    local player = getSpecificPlayer(playerIndex)
    if not player or Safe.call(player, "isDead") then return false end
    if isGamePaused and isGamePaused() then return false end
    if getCore and Safe.call(getCore(), "isTutorial") then return false end
    return not (ISInventoryPaneContextMenu and ISInventoryPaneContextMenu.dontCreateMenu)
end

local function storage(container) return container ~= nil and Safe.call(container, "getType") ~= "floor" end

local openContainers = Spotted.openContainers

-- "Cupboard 2" in the same order as the icons, only when names repeat.
local function nameAll(entries)
    local counts, seen = {}, {}
    for _, entry in ipairs(entries) do
        entry.name = Describe.container(entry.container)
        entry.name = entry.name:sub(1, 1):upper() .. entry.name:sub(2)
        counts[entry.name] = (counts[entry.name] or 0) + 1
    end
    for _, entry in ipairs(entries) do
        if counts[entry.name] > 1 then
            local name = entry.name
            seen[name] = (seen[name] or 0) + 1
            entry.name = name .. " " .. seen[name]
        end
    end
    return entries
end

local function session(playerIndex)
    local player = getSpecificPlayer(playerIndex)
    local app = App.get(playerIndex)
    if not app then return nil end
    return { playerIndex = playerIndex, player = player, app = app, world = app.world }
end

-- Throwing things away needs a can close enough to walk to.
local function throwTip(away) return "Carried to a trash can and deleted for good. Nearest known can: " .. Facts.awayText(away) .. "." end

local function listFilter(app)
    local list = app:getChecklist()
    return #list.ids + #list.types > 0 and list or nil
end

local function everything() return { ids = {}, types = {}, all = true } end
local function oneCategory(id) return { ids = { id }, types = {}, all = false } end

-- Taking everything takes a bag with what is in it.
local function request(scope, kind, filter, extra)
    local result = { scope = scope, includeInventory = false, includeBags = not (kind == "inventory" and filter.all), filter = filter, sourceLabels = {}, destination = { kind = kind, labels = {} } }
    for key, value in pairs(extra or {}) do
        if key == "ref" or key == "mode" or key == "near" then result.destination[key] = value else result[key] = value end
    end
    return result
end

-- Every click is one logged line, with what was asked for. The job it starts opens its own trace.
local function act(s, origin, label, what, clicked, options)
    return function()
        log:event("menu.click", { origin = origin, ask = label, clicked = clicked, request = Describe.request(what) }, s.player)
        options = options or {}
        options.origin, options.label = origin, label
        ui().act(s.playerIndex, what, options)
    end
end

-- `job` (optional) is the job the menu was shown for: if another has taken its place by the time the entry is chosen,
-- nothing is done and the player is told.
local function ask(s, origin, label, clicked, action, job)
    return function()
        log:event("menu.click", { origin = origin, ask = label, clicked = clicked }, s.player)
        if job ~= nil then
            local now = s.app:status()
            if (now.job or (now.previous and now.previous.job)) ~= job then
                log:event("menu.stale", { origin = origin, ask = label }, s.player)
                ui().say(s.playerIndex, "That job has changed, so nothing was done")
                return
            end
        end
        local ok, err = action()
        if ok == nil and err then
            log:warn("menu.refused", { origin = origin, ask = label, reason = err }, s.player)
            ui().say(s.playerIndex, err)
        end
    end
end

-- Nobody can stand where a fixture is, so its contents are dropped at the player's feet.
local function floorHere(s)
    if s.square and Safe.call(s.square, "isFree", false) == true then return s.square end
    return s.player:getCurrentSquare()
end

local tools = { ask = ask, openContainers = openContainers, nameAll = nameAll, ui = ui, row = row, check = check, sub = sub, add = add,
    icon = icon, itemIcon = itemIcon }

-- The job in progress -----------------------------------------------------------------------------------------------

local function jobRows(out, s)
    local status = s.app:status()
    if not (status.hasJob or status.consuming or status.previous) then return end
    local label = status.label or "Current job"
    local rows = {}
    if not status.hasJob and not status.consuming then
        local shown = status.previous.job
        add(rows, row("job.resumePrevious", "resume", "Resume it", ask(s, "menu.job", "resume previous", nil, function() return s.app:resumePrevious() end, shown)))
        add(rows, row("job.discardPrevious", "stop", "Discard it", ask(s, "menu.job", "discard previous", nil, function() s.app:discardPrevious(); return true end, shown)))
        add(out, sub("job", "job", "Set aside: " .. tostring(status.previous.label), rows))
        return
    end
    local shown = status.job
    if status.canResume then add(rows, row("job.resume", "resume", "Resume", ask(s, "menu.job", "resume", nil, function() return s.app:resume() end, shown))) end
    if status.canPause then add(rows, row("job.pause", "pause", "Pause", ask(s, "menu.job", "pause", nil, function() return s.app:pause() end, shown))) end
    add(rows, row("job.stop", "stop", "Stop", ask(s, "menu.job", "stop", nil, function() return s.app:cancel() end, shown)))
    add(rows, row("job.show", "show", "Show progress", function() ui().showJob(s.playerIndex) end))
    add(out, sub("job", "job", "Job: " .. label, rows))
end

-- Containers --------------------------------------------------------------------------------------------------------

local function presetRows(out, s, fits, context)
    if not Options.get("savedShortcuts") then return end
    local saved = s.app:getSetups()
    local rows = {}
    for _, preset in ipairs(saved.presets) do
        if fits(preset.setup) then
            local id, name = preset.id, preset.name
            add(rows, row("preset." .. tostring(id), "preset", name, function()
                local what, err = s.app:loadSetup(id, context)
                if not what then ui().say(s.playerIndex, err); return end
                act(s, "menu.preset", name, what, name, { context = context, area = what.scope == "area" and not what.area })()
            end))
        end
    end
    add(out, sub("presets", "preset", "Presets", rows))
end

-- A key ring is no place for planks.
local function accepts(destination, items)
    for _, item in ipairs(items) do
        if Safe.call(destination, "isItemAllowed", item) ~= false and Safe.call(destination, "isInside", item) ~= true then return true end
    end
    return false
end

local function destinations(s, container)
    local result, sample = {}, {}
    local items = Safe.call(container, "getItems")
    for index = 0, math.min(12, Safe.call(items, "size") or 0) - 1 do sample[#sample + 1] = Safe.call(items, "get", index) end
    for _, entry in ipairs(openContainers(s.playerIndex)) do
        if entry.container ~= container and storage(entry.container) and Safe.call(entry.container, "isLockedToCharacter", s.player) ~= true
            and accepts(entry.container, sample) then
            result[#result + 1] = entry
        end
    end
    return nameAll(result)
end

local function containerRows(out, s, container, origin)
    local facts = s.world:containerFacts(container)
    if not facts or facts.locked then return end
    local name, clicked = Describe.container(container), Log.describe.container(container)
    local from = { sourceContainer = container }
    local has = facts.takeable > 0
    local maybe = has or (facts.explored == false and not facts.owned)
    local count = has and (" (" .. facts.takeable .. (facts.truncated and "+" or "") .. ")") or ""
    local inventory = s.player:getInventory()
    local function go(label, what, options) return act(s, origin, label .. " - " .. name, what, clicked, options) end

    if not facts.owned and maybe then
        add(out, row("container.take", "take", "Take everything" .. count, go("take everything", request("container", "inventory", everything(), from)),
            "Into your bags first, then your main inventory."))
        local list = listFilter(s.app)
        local wanted = list and s.world:countMatching(container, list) or 0
        if list and (wanted > 0 or not facts.explored) then
            add(out, row("container.takeList", "takeSome", "Take my loot list" .. (wanted > 0 and (" (" .. wanted .. ")") or ""),
                go("take loot list", request("container", "inventory", list, from))))
        end
        local same, types = 0, {}
        for fullType, amount in pairs(facts.types or {}) do
            if s.world:countCarried(fullType) > 0 then same = same + amount; types[#types + 1] = fullType end
        end
        if same > 0 and same < facts.takeable then
            add(out, row("container.takeSame", "takeSame", "Take what I already carry (" .. same .. ")",
                go("take matching", request("container", "inventory", { ids = {}, types = types, all = false }, from))))
        end
    end
    if facts.kind == "bag" and facts.owned and has then
        add(out, row("container.unpack", "unpack", "Unpack" .. count, go("unpack", request("container", "container", everything(), { sourceContainer = container, ref = inventory })),
            "Into your main inventory. The bag stays where it is."))
    end

    if has then
        local rows = {}
        if s.world:contentsHaveHomes(container) then
            rows[#rows + 1] = { icon = "sort", title = "Where it belongs", single = "Put contents away", tip = "Storage with matching labels.",
                run = go("sort contents", request("container", "labels", everything(), from)) }
        end
        for _, entry in ipairs(destinations(s, container)) do
            if not (facts.owned and entry.container == inventory) then
                -- A bag shows its own picture, any other place a stand-in of its own (spread, below).
                rows[#rows + 1] = { icon = Safe.call(Safe.call(entry.container, "getContainingItem"), "getTexture") or "put",
                    title = entry.name, single = "Move contents to " .. entry.name,
                    run = go("move contents to " .. entry.name, request("container", "container", everything(), { sourceContainer = container, ref = entry.container })) }
            end
        end
        if s.world:rememberedVehicleLoaded() and facts.kind ~= "vehicle" then
            rows[#rows + 1] = { icon = "vehicle", title = "My vehicle", single = "Move contents to my vehicle",
                run = go("haul contents", request("container", "vehicle", everything(), from)) }
        end
        if facts.kind ~= "floor" then
            rows[#rows + 1] = { icon = "drop", title = "The floor", single = "Drop contents here",
                run = go("drop contents", request("container", "floor", everything(), { sourceContainer = container, ref = floorHere(s) })) }
        end
        add(out, group("container.move", "move", "Move contents", rows))
    end

    if storage(container) and container ~= inventory and facts.kind ~= "corpse" and facts.kind ~= "bin" then
        local rows, same, types = {}, 0, {}
        for fullType in pairs(facts.types or {}) do
            local amount = s.world:countCarried(fullType, container)
            if amount > 0 then same = same + amount; types[#types + 1] = fullType end
        end
        if same > 0 then
            rows[#rows + 1] = { icon = "takeSame", title = "More of what is inside (" .. same .. ")", single = "Put in more of the same (" .. same .. ")",
                run = go("put in matching", request("inventory", "container", { ids = {}, types = types, all = false }, { ref = container })) }
        end
        local fits, only = s.world:fitting(container), {}
        for _, item in ipairs(fits) do only[tostring(item:getID())] = true end
        if #fits > 0 then
            rows[#rows + 1] = { icon = "belongs", title = "What belongs here (" .. #fits .. ")", single = "Put in what belongs here (" .. #fits .. ")",
                run = go("put in labelled", request("inventory", "container", everything(), { ref = container, only = only,
                    title = "Put what belongs in " .. name .. " there" })) }
        end
        if not facts.owned and (facts.capacity or 0) >= 20 and s.world:countCarried(nil, container) > 0 then
            rows[#rows + 1] = { icon = "all", title = "Everything I carry", single = "Put in everything I carry",
                run = go("put in everything", request("inventory", "container", everything(), { ref = container })),
                tip = "Worn, held, favorite and Keep items stay with you." }
        end
        add(out, group("container.putIn", "putMenu", "Put in", rows))
    end

    local away = has and facts.kind ~= "main" and facts.kind ~= "bin" and s.world:binDistance()
    if away then
        add(out, row("container.trash", "trash", "Throw away contents" .. count, go("throw away contents", request("container", "trash", everything(), from)), throwTip(away)))
    end
    s.world:pass(function()
        for _, entry in ipairs(StorageMenu.container(s, container, facts, tools)) do add(out, entry) end
    end)
    presetRows(out, s, function(setup) return setup.scope == "container" or setup.destination.kind == "container" end,
        { container = container, sourceContainer = container, targetContainer = container, square = floorHere(s) })
end

-- Items -------------------------------------------------------------------------------------------------------------

local function selectedItems(items)
    local result, seen = {}, {}
    local actual = ISInventoryPane and ISInventoryPane.getActualItems and ISInventoryPane.getActualItems(items or {}) or {}
    for _, item in ipairs(actual) do
        if native(item, "InventoryItem") and not seen[item] then seen[item] = true; result[#result + 1] = item end
    end
    return result
end

-- What can be done with "all of these": one rule set for a type, a selection of
-- types, a game category and a custom category.
local function allRows(s, what, label, carried, total, picked, source, target)
    local rows, clicked, away = {}, what.clicked, s.world:binDistance()
    local function put(iconName, title, single, made, tip)
        rows[#rows + 1] = { icon = iconName, title = title, single = single, run = act(s, "menu.item", single, made, clicked), tip = tip }
    end
    local beyond = total > picked
    if carried then
        if target and beyond then
            local name = Describe.container(target)
            put("put", "Put in " .. name, "Put all " .. label .. " in " .. name, request("inventory", "container", what.filter, { ref = target }))
        end
        if what.home then
            put("sort", "Put away in " .. what.home.name, "Put away all " .. label .. " in " .. what.home.name, request("inventory", "labels", what.filter,
                -- Further storage may be meant for it more closely, but this is the one named.
                { near = what.home.tiles <= s.world.HOME_RANGE and s.world:nearHere() or nil }))
        elseif what.homes then
            put("sort", "Put away", "Put away all " .. label, request("inventory", "labels", what.filter))
        end
        if s.world:rememberedVehicleLoaded() then
            put("vehicle", "To my vehicle", "Haul all " .. label .. " to my vehicle", request("inventory", "vehicle", what.filter))
        end
        if beyond then put("drop", "Drop", "Drop all " .. label, request("inventory", "floor", what.filter, { ref = floorHere(s) })) end
        if away then put("trash", "Throw away", "Throw away all " .. label, request("inventory", "trash", what.filter), throwTip(away)) end
    else
        if beyond then put("take", "Take", "Take all " .. label, request("container", "inventory", what.filter, { sourceContainer = source })) end
        if what.everywhere and what.everywhere > total then
            put("all", "Take from all open containers (" .. what.everywhere .. ")", "Take all " .. label .. " from here",
                request("lootPane", "inventory", what.filter, { includeBags = false, excludeUnwanted = true }))
        end
        local mine = what.mine or 0
        if mine > 0 and storage(source) then
            put("put", "Put mine in here (" .. mine .. ")", "Put my " .. label .. " in here (" .. mine .. ")",
                request("inventory", "container", what.filter, { ref = source }))
        end
        if away and what.kind ~= "bin" then
            put("trash", "Throw away", "Throw away all " .. label, request("container", "trash", what.filter, { sourceContainer = source }), throwTip(away))
        end
    end
    return rows
end

local function sumOpen(s, source, sourceFacts, count)
    if not s.openFacts then
        s.openFacts = {}
        for _, entry in ipairs(openContainers(s.playerIndex)) do
            if entry.pane == "loot" and not s.world:owns(entry.container) then
                local facts = entry.container == source and sourceFacts or s.world:containerFacts(entry.container)
                if facts and not facts.locked then s.openFacts[#s.openFacts + 1] = facts end
            end
        end
    end
    local total = 0
    for _, facts in ipairs(s.openFacts) do total = total + count(facts) end
    return total
end

-- storageOnly: the rows about where it belongs, keeping and categories alone.
local function itemRows(out, s, items, item, storageOnly)
    local types, order, picked = {}, {}, #items
    for _, entry in ipairs(items) do
        local fullType = entry:getFullType()
        if not types[fullType] then types[fullType] = true; order[#order + 1] = fullType end
    end
    local function storageRows()
        s.world:pass(function()
            for _, entry in ipairs(StorageMenu.item(s, items, item, order, tools)) do add(out, entry) end
        end)
    end
    if storageOnly then storageRows(); return end
    local source = item:getContainer()
    local carried = s.world:owns(source)
    local viewed = s.app:currentContainer()
    local target = carried and storage(viewed) and not s.world:owns(viewed) and Safe.call(viewed, "isLockedToCharacter", s.player) ~= true and viewed or nil
    local facts = not carried and s.world:containerFacts(source) or nil
    local descriptor, clicked = s.world:describe(item), Log.describe.item(item)
    local function ofTypes(list)
        local total, mine, everywhere = 0, 0, 0
        for _, fullType in ipairs(list) do
            local held = s.world:countCarried(fullType)
            mine = mine + held
            total = total + (carried and held or (facts and facts.types and facts.types[fullType] or 0))
        end
        if not carried then everywhere = sumOpen(s, source, facts, function(f) local n = 0; for _, t in ipairs(list) do n = n + (f.types and f.types[t] or 0) end return n end) end
        return total, mine, everywhere
    end
    local total, mine, everywhere = ofTypes(order)
    local label = #order == 1 and tostring(item:getName()) or (#order .. " selected types")
    local home = carried and #order == 1 and s.world:home(item) or nil
    if home and (not home.container or home.carried) then home = nil end
    add(out, group("item.all", "all", "All " .. label .. " (" .. total .. ")",
        allRows(s, { filter = { ids = {}, types = order, all = false }, clicked = clicked, mine = mine, everywhere = everywhere, kind = facts and facts.kind,
                home = home, homes = carried and #order > 1 and s.world:storageAccepts(descriptor) },
            label .. " (" .. total .. ")", carried, total, picked, source, target), item))

    if #order == 1 and Options.get("categoryShortcuts") then
        local groups = { { id = Catalog.categoryId(item) } }
        for _, definition in ipairs(s.world.graph:list()) do
            if #groups < 4 and s.world.graph:matches(definition.id, descriptor) then groups[#groups + 1] = { id = definition.id } end
        end
        for _, entry in ipairs(groups) do
            local held = s.world:countCarriedCategory(entry.id)
            local here = facts and s.world:countMatching(source, oneCategory(entry.id)) or 0
            local amount = carried and held or here
            if amount > total then
                local name = App.categoryName(entry.id)
                local open = carried and 0 or sumOpen(s, source, facts, function(f) return f.categories and f.categories[entry.id] or 0 end)
                add(out, group("item.category." .. entry.id, "category", "All " .. name .. " (" .. amount .. ")",
                    allRows(s, { filter = oneCategory(entry.id), clicked = clicked, mine = held, everywhere = open, kind = facts and facts.kind,
                            homes = carried and s.world:storageAccepts(descriptor) },
                        name .. " (" .. amount .. ")", carried, amount, total, source, target)))
            end
        end
    end

    storageRows()
end

-- The world around the player ---------------------------------------------------------------------------------------

local function aroundRows(out, s)
    local square = s.player:getCurrentSquare()
    if not square then return end
    local list, away, clicked = listFilter(s.app), s.world:binDistance(), Log.describe.point(square)
    local inner = {}
    local function place(id, iconName, title, scope, options, about)
        local rows = {}
        local function put(rowIcon, text, kind, filter, tip)
            rows[#rows + 1] = { icon = rowIcon, title = text, single = title .. ": " .. text:sub(1, 1):lower() .. text:sub(2),
                run = act(s, "menu.around", text .. " - " .. title, request(scope, kind, filter), clicked, options), tip = tip }
        end
        if list then put("takeSome", "Take my loot list", "inventory", list) end
        put("take", "Take everything", "inventory", everything())
        if s.world:hasStorageLabels() then put("sort", "Put away loose items", "labels", everything()) end
        if away then put("trash", "Throw everything away", "trash", everything(), throwTip(away)) end
        add(inner, group(id, iconName, title, rows, nil, about))
    end
    local loot = getPlayerLoot and getPlayerLoot(s.playerIndex)
    local reachable = false
    for _, button in ipairs(loot and loot.backpacks or {}) do
        local facts = button.inventory and not s.world:owns(button.inventory) and not Spotted.owns(button.inventory)
            and s.world:containerFacts(button.inventory)
        if facts and not facts.locked and (facts.takeable > 0 or facts.explored == false) then reachable = true; break end
    end
    if reachable then place("around.reach", "reach", "Within reach", "reach") end
    local here = Places.around(s.player)
    for _, entry in ipairs(here and Around.rows(here) or {}) do
        -- An empty room in plain sight has nothing to offer; anything larger may still hide something.
        local facts = entry.scope == "room" and s.world:placeFacts(entry.place)
        if not facts or facts.unloaded or facts.containers > 0 or facts.groundItems > 0 then
            place("around." .. entry.scope, entry.scope == "room" and "room" or entry.scope == "floor" and "floor" or "building", entry.title, entry.scope, nil, entry.tip)
        end
    end
    local ready = #s.world:putAway()
    if ready > 0 then add(inner, row("around.putAway", "sort", "Put away what I carry (" .. ready .. ")", function() ui().putAway(s.playerIndex, "menu.around") end)) end
    if #inner > 0 then
        -- Marking an area is a drag with the mouse: not offered to a player on a controller.
        if not Body.onPad(s.player, s.playerIndex) then place("around.area", "area", "Mark an area", "area", { area = true }) end
        presetRows(inner, s, function(setup) return setup.scope ~= "container" and setup.destination.kind ~= "container" end, { square = floorHere(s) })
        add(inner, row("around.plan", "plan", "Plan a job...", function() ui().open(s.playerIndex, "plan") end))
    end
    add(out, sub("around", "around", "Around here", inner))
end

local function vehicleRows(out, s, vehicle, containers)
    local clicked = Log.describe.vehicle(vehicle)
    local mine = s.app.state.vehicle ~= nil and s.world:isRememberedVehicle(vehicle)
    local list = listFilter(s.app)
    if s.world:countCarried(nil) > 0 then
        local rows = {}
        if list and s.world:countCarriedFilter(list) > 0 then
            rows[#rows + 1] = { icon = "takeSome", title = "My loot list", single = "Load my loot list into this vehicle",
                run = act(s, "menu.vehicle", "load loot list", request("inventory", "vehicle", list, { ref = vehicle }), clicked) }
        end
        rows[#rows + 1] = { icon = "all", title = "Everything I carry", single = "Load everything I carry",
            run = act(s, "menu.vehicle", "load everything", request("inventory", "vehicle", everything(), { ref = vehicle }), clicked) }
        add(out, group("vehicle.load", "putMenu", "Load", rows))
    end
    add(out, check("vehicle.mine", "myVehicle", "My vehicle", mine, ask(s, "menu.vehicle", mine and "forget vehicle" or "remember vehicle", clicked, function()
        if mine then s.app.state.vehicle = nil; return s.app:persist() end
        return s.app:rememberVehicle(vehicle)
    end), "Hauling jobs go to this vehicle."))
    for index, entry in ipairs(nameAll(containers)) do
        local inside = {}
        containerRows(inside, s, entry.container, "menu.vehicle-part")
        add(out, sub("vehicle.inside." .. index, "inside", entry.name, inside))
    end
end

-- Entry points ------------------------------------------------------------------------------------------------------

local function context(s) return { module = "logistics", playerIndex = s.playerIndex } end

-- What the fluid menus are given: the player's session, the game's menu, and a way into the shared submenu.
local function fluids(s, parent, extra)
    local mctx = context(s)
    local given = { playerIndex = s.playerIndex, parent = parent, app = s.app, menuContext = mctx,
        branded = function(entries) return MenuRoot.add(parent, entries, mctx) end }
    for key, value in pairs(extra) do given[key] = value end
    return given
end

local function showAmount(s, parent, items, item)
    local amount = Selection.capture(s.playerIndex, items)
    if not amount then return end
    local entry = { id = "selectAmount", label = "Select amount...", icon = icon("amount"),
        tooltip = "Highlight part of this stack, then drag it or right-click it.",
        run = function()
            log:event("menu.click", { origin = "menu.amount", ask = "select amount", item = Log.describe.item(item) }, s.player)
            Selection.open(amount)
        end }
    local before = #parent.options
    Menu.fill(parent, { entry }, context(s))
    -- Highlighting works on spotted finds as they are; dragging them picks them up.
    local option = #parent.options > before and parent.options[#parent.options] or nil
    if option then option.logisticsOnCopies = true end
end

function Menus.inventoryMenu(playerIndex, parent, items)
    if not Options.get("contextMenus") or not allowed(playerIndex) then return end
    MenuRoot.register()
    local s = session(playerIndex)
    if not s then return end
    local chosen = selectedItems(items)
    local item = chosen[1]
    if not item then return end
    s.square = s.player:getCurrentSquare()
    -- A spotted find is no item yet: no Til Full, jobs or pouring on it.
    local spotted = Spotted.owns(item:getContainer())
    if Options.get("tillFullEnabled") and not spotted then
        Log.guard("logistics.menu.consume", require("SecondNature/Logistics/ConsumeMenu").add, playerIndex, parent, items, s.app)
    end
    if not Options.get("inventoryShortcuts") then return end
    showAmount(s, parent, items, item)
    local mctx = context(s)
    if spotted then
        local rows = {}
        itemRows(rows, s, chosen, item, true)
        MenuRoot.add(parent, rows, mctx)
        return
    end
    Log.guard("logistics.menu.pour", require("SecondNature/Logistics/PourMenu").add, fluids(s, parent, { items = items }))
    local rows = {}
    itemRows(rows, s, chosen, item)
    if #chosen == 1 and native(item, "InventoryContainer") then
        local contents = item:getInventory()
        if contents then
            local inside = {}
            containerRows(inside, s, contents, "menu.bag")
            add(rows, sub("inside", "inside", "Inside " .. tostring(item:getName()), inside, item))
        end
    end
    MenuRoot.add(parent, rows, mctx)
end

-- Shared by a container's icon, its title pill and the empty space in its list.
local function containerMenu(playerIndex, parent, container, square)
    if not Options.get("contextMenus") or not Options.get("inventoryShortcuts") or not container or not allowed(playerIndex) then return false end
    MenuRoot.register()
    local s = session(playerIndex)
    if not s then return false end
    s.square = square or s.player:getCurrentSquare()
    local rows = {}
    containerRows(rows, s, container, "menu.container")
    return MenuRoot.add(parent, rows, context(s)) > 0
end
Menus.containerMenu = containerMenu

function Menus.paneMenu(playerIndex, parent, isLoot)
    if ownNoItems then return end
    local page = isLoot and getPlayerLoot(playerIndex) or (not isLoot and getPlayerInventory(playerIndex)) or nil
    local container = page and page.inventoryPane and page.inventoryPane.inventory
    if not container or Spotted.owns(container) then return end
    if container:getType() ~= "floor" and not container:getContainingItem() then ObjectMenu.append(playerIndex, parent, container) end
    containerMenu(playerIndex, parent, container)
end

-- A container icon: the game's own entry, then the object's own options, then anything mods add to a container, then
-- Logistics.
local function iconMenu(page, container)
    local playerIndex = page.player
    local player = getSpecificPlayer(playerIndex)
    local parent = getPlayerContextMenu(playerIndex)
    local before = #parent.options
    if log:enabled("detailed") then log:detail("menu.icon", { container = Log.describe.container(container) }, player) end
    if not container:getContainingItem() then
        ObjectMenu.append(playerIndex, parent, container)
        ownNoItems = true
        Log.guard("logistics.menu.noItems", triggerEvent, "OnFillInventoryContextMenuNoItems", playerIndex, parent, not page.onCharacter)
        ownNoItems = false
    end
    Log.guard("logistics.menu.container", containerMenu, playerIndex, parent, container, Safe.call(Safe.call(container, "getParent"), "getSquare"))
    if #parent.options > 0 and #parent.options ~= before then
        parent.forceVisible, parent.visibleCheck = true, true
        parent:setVisible(true)
        parent:bringToTop()
    end
end

local pack = Tables.pack


-- The right-click on a container icon: select the container first, then let the icon's own menu build, then ours.
-- `nextFn` is the icon's own handler (the game's, with whatever other mods put around it).
local function iconRightClick(nextFn, clicked, x, y, ...)
    if clicked.logisticsInvoking then return nextFn(clicked, x, y, ...) end
    local owner, container = clicked.parent and clicked.parent.parent, clicked.inventory
    local callback = nextFn
    if Focus.select(owner, container, clicked) then
        -- Selecting rebuilds the sidebar; carry on with the widget that now owns this container.
        local live = Focus.button(owner, container, clicked)
        if not live or not live.onRightMouseDown then return true end
        if live ~= clicked then
            -- The live widget is called as itself, through its own chain (our wrapper is in front of it, and passes through).
            clicked, callback = live, live.onRightMouseDown
            x, y = live:getMouseX(), live:getMouseY()
        end
    end
    clicked.logisticsInvoking = true
    local result = pack(pcall(callback, clicked, x, y, ...))
    clicked.logisticsInvoking = nil
    if not result[1] then error(result[2], 0) end
    -- A bag's icon opens the bag's item menu, which already has everything.
    if owner and container and clicked.inventory == container and clicked.parent and clicked.parent.parent == owner
        and not Safe.call(container, "getContainingItem") and not Spotted.owns(container) and allowed(owner.player) then
        Log.guard("logistics.menu.icon", iconMenu, owner, container)
    end
    return unpack(result, 2, result.n)
end

function Menus.refreshContainers(page, phase)
    if phase ~= "end" then return end
    Selection.attach(page.inventoryPane)
    PaneClicks.attach(page.inventoryPane)
    for _, button in ipairs(page.backpacks or {}) do
        if type(button.onRightMouseDown) == "function" then
            Hooks.wrap("logistics", button, "onRightMouseDown", iconRightClick, { instance = true, id = "menu.iconRightClick" })
        end
    end
end

function Menus.worldMenu(playerIndex, parent, objects, test)
    if ObjectMenu.building() then return end
    if not Options.get("contextMenus") or not allowed(playerIndex) then return end
    if test then return end
    MenuRoot.register()
    local s = session(playerIndex)
    if not s then return end
    if Options.get("tillFullEnabled") then
        local ground = {}
        for _, object in ipairs(objects or {}) do if native(object, "IsoWorldInventoryObject") then ground[#ground + 1] = object end end
        if #ground > 0 then Log.guard("logistics.menu.consume", require("SecondNature/Logistics/ConsumeMenu").add, playerIndex, parent, ground, s.app) end
    end
    local containers, seen = {}, {}
    local function found(container)
        if storage(container) and not seen[container] then seen[container] = true; containers[#containers + 1] = { container = container } end
    end
    for _, object in ipairs(objects or {}) do
        s.square = s.square or Safe.call(object, "getSquare")
        for index = 0, (Safe.call(object, "getContainerCount") or 0) - 1 do found(Safe.call(object, "getContainerByIndex", index)) end
        if native(object, "IsoDeadBody") then found(Safe.call(object, "getContainer")) end
    end
    local rows = {}
    if Options.get("worldShortcuts") then
        Log.guard("logistics.menu.dispenser", require("SecondNature/Logistics/DispenserMenu").add, fluids(s, parent, { objects = objects }))
        jobRows(rows, s)
        if #containers == 1 then containerRows(rows, s, containers[1].container, "menu.world-container")
        else
            for index, entry in ipairs(nameAll(containers)) do
                local inside = {}
                containerRows(inside, s, entry.container, "menu.world-container")
                add(rows, sub("inside." .. index, "inside", entry.name, inside))
            end
        end
    end
    local vehicle = Safe.call(s.player, "getVehicle")
    -- The mouse is the keyboard player's: another seat has no pointer to pick with.
    local seat = Body.fromInput()
    if not vehicle and seat and seat.character == s.player and IsoObjectPicker and IsoObjectPicker.Instance then
        vehicle = IsoObjectPicker.Instance:PickVehicle(getMouseXScaled(), getMouseYScaled())
    end
    if vehicle and Options.get("vehicleShortcuts") then
        local parts = {}
        for index = 0, vehicle:getPartCount() - 1 do
            local container = vehicle:getPartByIndex(index):getItemContainer()
            if container and vehicle:canAccessContainer(index, s.player) then parts[#parts + 1] = { container = container } end
        end
        vehicleRows(rows, s, vehicle, parts)
    end
    if Options.get("worldShortcuts") and not vehicle then aroundRows(rows, s) end
    MenuRoot.add(parent, rows, context(s))
end

-- Subscribes the game's menu events. Nothing else here registers anything; a switched-off module has none of these.
function Menus.install()
    Hooks.on("logistics", "OnFillInventoryObjectContextMenu", Menus.inventoryMenu, "menu.item")
    if Events and not Events.OnFillInventoryContextMenuNoItems and LuaEventManager and LuaEventManager.AddEvent then
        LuaEventManager.AddEvent("OnFillInventoryContextMenuNoItems")
    end
    Hooks.on("logistics", "OnFillInventoryContextMenuNoItems", Menus.paneMenu, "menu.pane")
    Hooks.on("logistics", "OnRefreshInventoryWindowContainers", Menus.refreshContainers, "menu.refresh")
    Hooks.on("logistics", "OnFillWorldObjectContextMenu", Menus.worldMenu, "menu.world")
end

return Menus
