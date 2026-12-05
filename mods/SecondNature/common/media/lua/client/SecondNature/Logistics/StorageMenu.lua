-- What belongs in a container, and where an item goes. The two halves of the same question, asked from either end.
-- `container` and `item` return the entries for Menus to put in the Logistics submenu (Core/UI/Menu entries); the label
-- helpers (`orders`, `changes`, `copyable`, `copy`, `labelable`...) are shared with the storage page of the window.
local Log = require "SecondNature/Core/Runtime/Log"
local Safe = require "SecondNature/Core/Lang/Safe"
local App = require "SecondNature/Logistics/App"
local Catalog = require "SecondNature/Logistics/Catalog"
local Describe = require "SecondNature/Logistics/Describe"
local Labels = require "SecondNature/Logistics/Labels"
local View = require "SecondNature/Logistics/StorageView"

local Menu = {}
local MAX_LABELS, MAX_OPEN, MAX_OTHER, MAX_CUSTOM, MAX_SINGLES = 5, 6, 4, 4, 20
-- Copied labels last until something else is copied.
local copied

local function labelKey(s, container)
    if not container or Safe.call(container, "getType") == "floor" or container == s.player:getInventory()
        or Safe.call(container, "isLockedToCharacter", s.player) == true then return end
    local parent = Safe.call(container, "getParent")
    if parent and instanceof(parent, "IsoDeadBody") or s.world:isTrash(container) then return end
    return s.world:key(container)
end

-- Whether a container can be labelled at all.
function Menu.labelable(s, container)
    return labelKey(s, container) ~= nil
end

-- An item has one place, so its mark is not copied to a second one.
function Menu.copyable(labels)
    local result = {}
    for _, id in ipairs(labels) do if not Labels.itemOf(id) then result[#result + 1] = id end end
    return result
end

function Menu.copy(labels)
    copied = Menu.copyable(labels)
    return true
end

-- What was copied and still exists, or nil.
function Menu.copied()
    local labels = {}
    for _, id in ipairs(copied or {}) do
        if Labels.direct(id) or id:match("^native:") or App.category(id) then labels[#labels + 1] = id end
    end
    return #labels > 0 and labels or nil
end

-- Adds labels to a list, each once. Returns nil when that adds nothing.
function Menu.merged(labels, extra)
    if not extra or #extra == 0 then return nil end
    local result, seen = {}, {}
    for _, list in ipairs({ labels, extra }) do
        for _, id in ipairs(list) do
            if not seen[id] then
                seen[id] = true
                result[#result + 1] = id
            end
        end
    end
    return #result > #labels and result or nil
end

-- The rows a container's menu and its page have in common: {title, labels, tip}.
function Menu.changes(app, target, container)
    local labels, rows = app:labels(target), {}
    local function add(title, extra)
        local merged = Menu.merged(labels, extra)
        if merged then rows[#rows + 1] = { title = title, labels = merged, tip = "Adds " .. Describe.labels(extra, App.category, 12) .. "." } end
    end
    if container then
        local types, categories = app.world:labelsInside(container)
        add("Label with the categories inside (" .. #categories .. ")", categories)
        add("Label with exactly these items (" .. #types .. ")", types)
    end
    add("Paste labels", Menu.copied())
    if #labels > 0 then rows[#rows + 1] = { title = "Clear labels", labels = {}, clear = true } end
    return rows, labels
end

Menu.orders = {
    { id = "usual", title = "As usual", tip = "Where the same thing already is, then the closest label, then the nearest." },
    { id = Labels.FIRST, title = "First", tip = "Before other storage for the same things." },
    { id = Labels.LAST, title = "Last", tip = "Only when the others are full." },
}

local function changed(s, ok, err)
    if ok then View.refresh(s.playerIndex) end
    return ok, err
end


-- Containers ---------------------------------------------------------------

function Menu.container(s, container, facts, tools)
    if not Menu.labelable(s, container) then return {} end
    local clicked = Log.describe.container(container)
    local current, details = s.app:labels(container), s.app:storageDetails(container)
    local title = "Belongs here"
    if #current > 0 then title = title .. ": " .. Describe.labels(current, App.category, 1) end
    local rows, shown = {}, {}
    local function toggle(id)
        return tools.ask(s, "menu.label", "toggle " .. id, clicked, function() return changed(s, s.app:toggleLabel(container, id)) end)
    end
    for index, id in ipairs(current) do
        shown[id] = true
        if index <= MAX_LABELS or id == Labels.REST then
            tools.add(rows, tools.check("label." .. id, id == Labels.REST and "all" or "label", App.categoryName(id), true, toggle(id)))
        end
    end
    local changes = Menu.changes(s.app, container, container)
    local function change(entry, iconName)
        tools.add(rows, tools.row("change." .. entry.title, iconName, entry.title, tools.ask(s, "menu.label", entry.title, clicked, function()
            if entry.clear then
                local ok, err = s.app:setStorage(container, { order = "usual" })
                if not ok then return nil, err end
            end
            return changed(s, s.app:setLabels(container, entry.labels))
        end), entry.tip))
    end
    for _, entry in ipairs(changes) do if entry.title:find("^Label with") then change(entry, "inside") end end
    local custom = 0
    for _, definition in ipairs(App.customCategories()) do
        if not shown[definition.id] and custom < MAX_CUSTOM then
            custom = custom + 1
            tools.add(rows, tools.check("custom." .. definition.id, "tag", definition.name, false, toggle(definition.id)))
        end
    end
    if not shown[Labels.REST] then
        tools.add(rows, tools.check("label.rest", "all", "Anything else", false, toggle(Labels.REST), "Takes what no other storage is labelled for."))
    end
    if #current > 0 then
        local order = {}
        for _, entry in ipairs(Menu.orders) do
            tools.add(order, tools.check("order." .. entry.id, "sort", entry.title, (details.order or "usual") == entry.id,
                tools.ask(s, "menu.label", "fill " .. entry.id, clicked, function()
                    return changed(s, s.app:setStorage(container, { order = entry.id }))
                end), entry.tip))
        end
        tools.add(rows, tools.sub("order", "sort", "When to fill it", order))
    end
    if #Menu.copyable(current) > 0 then
        tools.add(rows, tools.row("copy", "more", "Copy labels", tools.ask(s, "menu.label", "copy", clicked, function() return Menu.copy(s.app:labels(container)) end)))
    end
    for _, entry in ipairs(changes) do if not entry.title:find("^Label with") then change(entry, entry.clear and "stop" or "put") end end
    tools.add(rows, tools.row("more", "more", "Name and more...", function() tools.ui().open(s.playerIndex, "storage", { container = container }) end))
    return { tools.sub("belongs", "belongs", title, rows) }
end

-- Items ----------------------------------------------------------------------

-- What is open first, then known storage elsewhere, each with a way to look at it.
local function places(s, tools)
    if s.places then return s.places end
    local open, seen, others = {}, {}, {}
    local entries = tools.openContainers(s.playerIndex)
    for _, pane in ipairs({ "loot", "inventory" }) do
        for _, entry in ipairs(entries) do
            local key = entry.pane == pane and labelKey(s, entry.container)
            if key then
                seen[key] = true
                open[#open + 1] = { container = entry.container, target = entry.container }
            end
        end
    end
    tools.nameAll(open)
    for _, storage in ipairs(s.world:glance().storages) do
        if not seen[storage.key] and not storage.carried then others[#others + 1] = { name = View.where(storage), target = storage.key, container = storage.container } end
    end
    s.places = { open = open, others = others }
    return s.places
end

-- The object of a container is outlined in the world while its place is pointed at in the menu.
local function highlighter(s, container)
    local parent = container and container:getParent()
    if not parent or not parent.setOutlineHighlight or instanceof(parent, "IsoPlayer") then return nil end
    return function(_, on)
        parent:setOutlineHighlight(s.playerIndex, on == true)
        if on then
            local color = getCore():getWorldItemHighlightColor()
            parent:setOutlineHighlightCol(s.playerIndex, color:getR(), color:getG(), color:getB(), 1)
        end
    end
end

-- has(target) and set(target, on) say what a tick means. `id` keeps the entries of one list apart from another's.
local function placeRows(out, s, tools, item, id, has, set)
    local listed = places(s, tools)
    -- A key ring is no place for planks.
    local function takes(place)
        local container = place.container
        return not container or Safe.call(container, "isItemAllowed", item) ~= false and Safe.call(container, "isInside", item) ~= true
    end
    local function put(iconName, place, on)
        local entry = tools.check(id .. "." .. tostring(place.name), iconName, place.name, on, function() set(place, not on) end)
        entry.highlight = highlighter(s, place.container)
        out[#out + 1] = entry
    end
    local count = 0
    for _, place in ipairs(listed.open) do
        -- A ticked one is always listed, so that it can be unticked.
        if has(place.target) then put("put", place, true)
        elseif count < MAX_OPEN and takes(place) then count = count + 1; put("put", place, false) end
    end
    count = 0
    for _, place in ipairs(listed.others) do
        if has(place.target) then put("belongs", place, true)
        elseif count < MAX_OTHER and takes(place) then count = count + 1; put("belongs", place, false) end
    end
end

function Menu.hasLabels(s, target, ids)
    local labels = s.app:labels(target)
    for _, id in ipairs(ids) do if not Labels.has(labels, id) then return false end end
    return #ids > 0
end

local function setLabels(s, target, ids, on)
    local labels = s.app:labels(target)
    for _, id in ipairs(ids) do
        labels = Labels.without(labels, id)
        if on then labels[#labels + 1] = id end
    end
    return changed(s, s.app:setLabels(target, labels))
end

function Menu.item(s, items, item, order, tools)
    local out = {}
    local carried = s.world:owns(item:getContainer())
    local clicked, picked = Log.describe.item(item), #items
    -- One apple may be rotten or renamed; what is chosen here is for apples.
    local name, single = Describe.type(order[1]), #order == 1
    local typeIds = {}
    for index, fullType in ipairs(order) do typeIds[index] = Labels.ofType(fullType) end
    local every = single and "Every " .. name or "All of these kinds"
    local ones = picked == 1 and "Only this one" or "Only these " .. picked

    -- One click: the container it lies in, or the open one when it is carried.
    local here = carried and s.app:currentContainer() or item:getContainer()
    if Menu.labelable(s, here) and not (carried and s.world:owns(here)) and Safe.call(here, "isItemAllowed", item) ~= false then
        local on = Menu.hasLabels(s, here, typeIds)
        tools.add(out, tools.check("belongsHere", "belongs", carried and "Belongs in " .. Describe.container(here) or "Belongs here", on,
            tools.ask(s, "menu.place", on and "not here" or "here", clicked, function() return setLabels(s, here, typeIds, not on) end),
            (single and "Every " .. name or "Every item of these kinds") .. " is put away there."))
    end

    local best, _, full = s.world:home(item)
    local known = best or full
    local where = {}
    local function rows(target, id, ids)
        placeRows(target, s, tools, item, id, function(place) return Menu.hasLabels(s, place, ids) end, function(place, on)
            tools.ask(s, "menu.place", (on and "put in " or "take from ") .. place.name, clicked, function() return setLabels(s, place.target, ids, on) end)()
        end)
    end
    -- Ticks here speak for every one of the kind; narrower and wider choices follow.
    rows(where, "kind", typeIds)
    if single then
        local ids = { Catalog.categoryId(item) }
        for _, id in ipairs(s.world.graph:customMatches(s.world:describe(item))) do if #ids <= MAX_CUSTOM then ids[#ids + 1] = id end end
        local whole = #ids > 1 and {} or where
        for _, id in ipairs(ids) do
            local list = {}
            rows(list, "category." .. id, { id })
            tools.add(whole, tools.sub("category." .. id, id:match("^custom:") and "tag" or "category", "All of " .. App.categoryName(id), list))
        end
        if #ids > 1 then tools.add(where, tools.sub("categories", "category", "A whole category", whole)) end
    end
    if picked <= MAX_SINGLES then
        local list = {}
        placeRows(list, s, tools, item, "ones", function(target)
            for _, entry in ipairs(items) do
                local mark = s.app:markOf(entry)
                if not mark or not Labels.has(s.app:labels(target), mark) then return false end
            end
            return true
        end, function(place, on)
            tools.ask(s, "menu.place", (on and "only these in " or "not these in ") .. place.name, clicked, function()
                for _, entry in ipairs(items) do
                    local ok, err = s.app:setItemPlace(entry, place.target, on)
                    if not ok then return nil, err end
                end
                return changed(s, true)
            end)()
        end)
        tools.add(where, tools.sub("ones", "label", ones, list))
    end
    if known and not known.carried and known.point then
        tools.add(where, tools.row("show", "show", "Show me", tools.ask(s, "menu.place", "show", clicked, function()
            local ok, text = View.show(s.playerIndex, known)
            tools.ui().say(s.playerIndex, text, ok)
            return true
        end)))
    end
    tools.add(where, tools.row("allStorage", "more", "All storage...", function() tools.ui().open(s.playerIndex, "storage") end))
    tools.add(out, tools.sub("where", "sort", known and "Where it goes: " .. known.name or "Where it goes", where))

    -- Picking up.
    local listed = true
    for _, fullType in ipairs(order) do listed = listed and s.app:onChecklist("types", fullType) end
    local function wantEvery()
        for _, fullType in ipairs(order) do
            if s.app:onChecklist("types", fullType) == listed then
                local ok, err = s.app:toggleChecklist("types", fullType)
                if not ok then return nil, err end
            end
        end
        return true
    end
    local function marked()
        for _, entry in ipairs(items) do
            local mark = s.app:markOf(entry)
            if not mark or not s.app:onChecklist("ids", mark) then return false end
        end
        return true
    end
    local wantTip = "Take my loot list, in a room, a building or a container, picks it up."
    if carried or picked > MAX_SINGLES then
        tools.add(out, tools.check("list", "list", "Pick up when looting", listed, tools.ask(s, "menu.list", listed and "unlist" or "list", clicked, wantEvery), wantTip))
    else
        local want = {}
        tools.add(want, tools.check("list.every", "all", every, listed, tools.ask(s, "menu.list", listed and "unlist" or "list", clicked, wantEvery), wantTip))
        local on = marked()
        tools.add(want, tools.check("list.ones", "label", ones, on, tools.ask(s, "menu.list", on and "unmark" or "mark", clicked, function()
            for _, entry in ipairs(items) do
                local ok, err = s.app:setItemWanted(entry, not on)
                if not ok then return nil, err end
            end
            return true
        end), "The mark comes off once you have it."))
        tools.add(out, tools.sub("list", "list", "Pick up when looting", want))
    end

    -- Keeping.
    local kept, keptTypes = true, true
    for _, entry in ipairs(items) do kept = kept and s.app:isKept(entry) end
    for _, fullType in ipairs(order) do keptTypes = keptTypes and s.app:isTypeKept(fullType) end
    local keep = {}
    tools.add(keep, tools.check("keep.every", "all", every, keptTypes, tools.ask(s, "menu.keep", keptTypes and "unkeep kind" or "keep kind", clicked, function()
        for _, fullType in ipairs(order) do
            local ok, err = s.app:keepType(fullType, not keptTypes)
            if not ok then return nil, err end
        end
        return changed(s, true)
    end), "The ones you carry stay with you, and Logistics never throws one away. It still picks them up, puts the others away, and eats, drinks and pours."))
    tools.add(keep, tools.check("keep.ones", "label", ones, kept, tools.ask(s, "menu.keep", kept and "unkeep" or "keep", clicked, function()
        for _, entry in ipairs(items) do
            local ok, err = s.app:protect(entry, not kept)
            if not ok then return nil, err end
        end
        return changed(s, true)
    end), "Logistics never moves or deletes a kept item."))
    tools.add(out, tools.sub("keep", "keep", keptTypes and "Keep: every one" or kept and "Keep: " .. ones:sub(6) or "Keep", keep))

    -- Grouping.
    if not single then return out end
    local fullType = order[1]
    local group = {}
    local custom = App.customCategories()
    for index = 1, math.min(12, #custom) do
        local definition = custom[index]
        local inside = false
        for _, value in ipairs(definition.types) do if value == fullType then inside = true end end
        tools.add(group, tools.check("category.custom." .. definition.id, "tag", definition.name, inside,
            tools.ask(s, "menu.category", (inside and "remove from " or "add to ") .. definition.name, clicked, function()
                local kinds = Labels.without(definition.types, fullType)
                if not inside then kinds[#kinds + 1] = fullType end
                return changed(s, App.saveCategory({ id = definition.id, name = definition.name, types = kinds, includes = definition.includes }))
            end)))
    end
    -- A category for a single copy, rather than for every one.
    if picked == 1 then
        local one, labels = {}, s.app:itemLabels(item)
        local listedIds = {}
        local function tag(id)
            listedIds[id] = true
            local on = Labels.has(labels, id)
            tools.add(one, tools.check("tag." .. id, "tag", App.categoryName(id), on, tools.ask(s, "menu.tag", "tag " .. id, clicked, function()
                local kept = Labels.without(s.app:itemLabels(item), id)
                if not on then kept[#kept + 1] = id end
                return changed(s, s.app:setItemLabels(item, kept))
            end)))
        end
        for _, id in ipairs(labels) do if not Labels.itemOf(id) then tag(id) end end
        for index = 1, math.min(12, #custom) do if not listedIds[custom[index].id] then tag(custom[index].id) end end
        tools.add(group, tools.sub("category.one", "label", "Only this one", one))
    end
    tools.add(group, tools.row("category.new", "newCategory", "New category...", function() tools.ui().open(s.playerIndex, "categories", { type = fullType }) end))
    tools.add(out, tools.sub("categories", "category", "Categories", group))
    return out
end

return Menu
