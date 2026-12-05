-- Loot list, categories and storage. All three are "choose entries" screens, so
-- all three use the same picker.
local Kit = require "SecondNature/Core/UI/Kit"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Theme = require "SecondNature/Core/UI/Theme"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Body = require "SecondNature/Core/Body/Body"
local App = require "SecondNature/Logistics/App"
local Describe = require "SecondNature/Logistics/Describe"
local Facts = require "SecondNature/Logistics/Facts"
local Labels = require "SecondNature/Logistics/Labels"
local Picker = require "SecondNature/Logistics/Picker"
local StorageMenu = require "SecondNature/Logistics/StorageMenu"
local MenuRoot = require "SecondNature/Logistics/MenuRoot"
local View = require "SecondNature/Logistics/StorageView"

local Loot = { id = "loot", title = "Loot list" }
local Categories = { id = "categories", title = "Categories" }
local Storage = { id = "storage", title = "Storage" }

local function app(page) return getSpecificPlayer(page.win.playerIndex) and App.get(page.win.playerIndex) or nil end

-- Loot list ----------------------------------------------------------------

function Loot.build(win, body)
    local page = { win = win, body = body }
    page.hint = Kit.text(body, "Things to pick up whenever you loot. Right-click any item to add or remove it here.", "dim")
    page.picker = Picker.new(body, { owner = page, player = win.playerIndex, chosenTitle = "On my loot list", emptyText = "Nothing yet. Add categories or items from the left.",
        changed = function(p, selection)
            local instance = app(p)
            if instance then instance:setChecklist({ ids = selection.ids, types = selection.types }) end
        end })
    page.empty = Kit.text(body, "The loot list belongs to a character. Enter a game to edit it.", "dim")
    return page
end

function Loot.opened(page)
    local instance = app(page)
    page.picker:setVisible(instance ~= nil)
    page.empty:setVisible(instance == nil)
    if instance then
        local list = instance:getChecklist()
        page.picker:setSelection({ ids = list.ids, types = list.types })
    end
end

function Loot.layout(page)
    local m = Theme.metrics()
    Kit.place(page.hint, 0, 4, page.body.width, m.smallH)
    Kit.place(page.empty, 0, m.row + m.gap, page.body.width, m.smallH)
    page.picker:layout(0, m.row, page.body.width, page.body.height - m.row)
end

-- Categories ---------------------------------------------------------------

function Categories.build(win, body)
    local page = { win = win, body = body, definition = { types = {}, includes = {} } }
    local id = "logistics.categories"
    page.list = Kit.rows(body, { id = id, module = "logistics", player = win.playerIndex, background = true,
        emptyText = "Group items your own way. A category can hold items, game categories, and your other categories.",
        onRun = function(row) Categories.edit(page, row.definition) end })
    page.add = Kit.button(body, "New category", function() Categories.edit(page, nil); page.name:focus() end, { tone = "plain", id = id })
    page.name = Kit.entry(body, "Category name", nil, { id = id })
    page.save = Kit.button(body, "Save", function() Categories.save(page) end, { tone = "primary", id = id })
    page.remove = Kit.button(body, "Delete", function() Categories.remove(page) end, { tone = "danger", id = id })
    page.message = Kit.text(body, "", "dim")
    page.picker = Picker.new(body, { owner = page, player = win.playerIndex, chosenTitle = "In this category", changed = function(p) Categories.count(p) end })
    return page
end

local listOf = Tables.list

-- A controller player reaches only the list, so the editor's controls come first in it as rows A runs: a new category, its
-- name (asked in a dialog), its items and categories (the choose-several window) and Save and Delete.
local function padRows(page)
    local index = page.win.playerIndex
    if index == nil or not Body.onPad(getSpecificPlayer(index), index) then return {} end
    local definition = page.definition
    local rows = {
        { key = "pad.new", title = "New category", tone = "accent", run = function() Categories.edit(page, nil) end },
        { key = "pad.name", title = "Name", right = page.name:getText() ~= "" and page.name:getText() or "none yet",
            run = function()
                Kit.ask({ text = "Category name", default = page.name:getText(), player = index, intent = "categories.name", module = "logistics",
                    ok = function(value) page.name:setText(value or ""); Categories.refresh(page) end })
            end },
        { key = "pad.items", title = "Items and categories in it", right = tostring(#definition.types + #definition.includes),
            run = function()
                page.win:pick("In this category", { ids = definition.includes, types = definition.types, exclude = definition.id }, function(selection)
                    definition.includes, definition.types = listOf(selection.ids), listOf(selection.types)
                    page.picker:setSelection({ ids = definition.includes, types = definition.types })
                    Categories.count(page)
                    Categories.refresh(page)
                end)
            end },
        { key = "pad.save", title = "Save", tone = "good", run = function() Categories.save(page) end },
    }
    if definition.id then rows[#rows + 1] = { key = "pad.delete", title = "Delete", tone = "bad", run = function() Categories.remove(page) end } end
    return rows
end

function Categories.refresh(page)
    local rows = padRows(page)
    for _, definition in ipairs(App.customCategories()) do
        rows[#rows + 1] = { title = definition.name, definition = definition, current = definition.id == page.definition.id,
            right = tostring(#definition.types + #definition.includes), tone = "info" }
    end
    page.list:setRows(rows, true)
end

function Categories.edit(page, definition)
    page.definition = definition and { id = definition.id, name = definition.name, types = listOf(definition.types), includes = listOf(definition.includes) }
        or { types = {}, includes = {} }
    if not definition and page.seed then table.insert(page.definition.types, page.seed); page.seed = nil end
    page.name:setText(page.definition.name or "")
    page.remove:setVisible(page.definition.id ~= nil)
    page.message:set("")
    page.picker.options.exclude = page.definition.id
    page.picker:setSelection({ ids = page.definition.includes, types = page.definition.types })
    Categories.refresh(page)
    Categories.count(page)
end

function Categories.count(page)
    local total = #page.definition.types
    if #page.definition.includes > 0 then
        page.message:set(total > 0 and (total .. " items, plus everything in the included categories.") or "Everything in the included categories.", "dim")
    else page.message:set(total == 0 and "" or (total .. (total == 1 and " item." or " items.")), "dim") end
end

function Categories.save(page)
    local id, err = App.saveCategory({ id = page.definition.id, name = page.name:getText(), types = page.definition.types, includes = page.definition.includes })
    if not id then page.message:set(err, "bad"); return end
    for _, definition in ipairs(App.customCategories()) do if definition.id == id then Categories.edit(page, definition) end end
    if getSpecificPlayer(page.win.playerIndex) then View.refresh(page.win.playerIndex) end
    page.message:set("Saved.", "good")
end

function Categories.remove(page)
    if not page.definition.id then return end
    local ok, err = App.deleteCategory(page.definition.id)
    if not ok then page.message:set(err, "bad"); return end
    Categories.edit(page, nil)
    if getSpecificPlayer(page.win.playerIndex) then View.refresh(page.win.playerIndex) end
    page.message:set("Deleted, and removed wherever it was used.", "dim")
end

function Categories.opened(page, context)
    if context and context.type then
        page.seed = context.type
        context.type = nil
        Categories.edit(page, nil)
    elseif context and context.category then
        for _, definition in ipairs(App.customCategories()) do if definition.id == context.category then Categories.edit(page, definition) end end
        context.category = nil
    elseif not page.shown then
        Categories.edit(page, App.customCategories()[1])
    else Categories.refresh(page); page.picker:refresh(true) end
    page.shown = true
end

function Categories.layout(page)
    local body, m = page.body, Theme.metrics()
    local left = math.floor(body.width * 0.26)
    local footer = body.height - m.button
    Kit.place(page.list, 0, 0, left, footer - m.gap)
    Kit.place(page.add, 0, footer, left)
    local x, width = left + m.gap, body.width - left - m.gap
    Kit.place(page.name, x, 2, width, m.entry)
    Kit.place(page.save, x + width - page.save.width, footer)
    Kit.place(page.remove, x, footer)
    Kit.place(page.message, x + page.remove.width + m.gap, footer + 6, math.max(1, width - page.save.width - page.remove.width - 2 * m.gap), m.smallH)
    page.picker:layout(x, m.row + m.gap, width, body.height - 2 * (m.row + m.gap))
end

-- Storage ------------------------------------------------------------------

local CHECK_MS = 1000

function Storage.build(win, body)
    local page = { win = win, body = body, orders = {} }
    local id = "logistics.storage"
    page.list = Kit.rows(body, { id = id, module = "logistics", player = win.playerIndex, background = true,
        emptyText = "Label a container and Logistics knows what goes in it. Right-click one, or open it and pick it here.",
        onRun = function(row) Storage.choose(page, row.container, row.key) end })
    page.car = Kit.button(body, "Forget vehicle", function()
        local instance = app(page)
        instance.state.vehicle = nil
        instance:persist()
        Storage.refresh(page)
    end, { tone = "ghost", id = id })
    page.title = Kit.label(body, "", "dim")
    page.name = Kit.entry(body, "Name", nil, { id = id })
    page.name.onCommandEntered = function() Kit.unfocus(win.window); Storage.saveName(page) end
    page.show = Kit.button(body, "Show me", function() Storage.showMe(page) end, { tone = "plain", id = id, tooltip = "Points the way to it." })
    page.more = Kit.button(body, "More...", function() Storage.menu(page) end, { tone = "ghost", id = id })
    page.fill = Kit.label(body, "When to fill it", "dim")
    for _, order in ipairs(StorageMenu.orders) do
        local button = Kit.button(body, order.title, function() Storage.change(page, "setStorage", { order = order.id }) end,
            { tone = "ghost", id = id, tooltip = order.tip })
        button.order = order.id
        page.orders[#page.orders + 1] = button
    end
    page.rest = Kit.toggle(body, "Anything else", false, function() Storage.saveLabels(page) end,
        { id = id, tooltip = "Takes what no other storage is labelled for." })
    page.picker = Picker.new(body, { owner = page, player = win.playerIndex, chosenTitle = "Belongs in here",
        emptyText = "Nothing is put away in here yet.", changed = function() Storage.saveLabels(page) end })
    page.parts = { page.name, page.show, page.more, page.fill, page.rest, page.picker }
    for _, button in ipairs(page.orders) do page.parts[#page.parts + 1] = button end
    return page
end

local function target(page) return page.container or page.key end

-- The entry this page is about, or a plain one for a container without labels.
local function chosen(page, instance)
    for _, entry in ipairs(instance.world:storages()) do if entry.key == page.key then return entry end end
    if not page.container then return nil end
    local square = instance.world:square(page.container)
    return { key = page.key, container = page.container, name = Describe.container(page.container), tiles = 0,
        kind = page.container:getContainingItem() and Describe.container(page.container) or instance.world.plainName(page.container), nameable = page.container:getContainingItem() == nil, carried = instance.world:owns(page.container),
        point = square and { x = square:getX(), y = square:getY(), z = square:getZ() } }
end

function Storage.change(page, method, value)
    local instance = app(page)
    -- Clicking the picker takes the focus from a name that was just typed.
    Storage.saveName(page)
    if not instance or not page.key then return end
    local ok, err = instance[method](instance, target(page), value)
    if ok then View.refresh(page.win.playerIndex) end
    Storage.load(page, true)
    if not ok then page.title:set(tostring(err), "bad") end
end

function Storage.saveLabels(page) Storage.change(page, "setLabels", Labels.join(page.picker.selection, page.rest.on)) end

function Storage.saveName(page)
    local text = page.name:getText()
    if not page.key or not page.nameable or text == page.saved then return end
    page.saved = text
    Storage.change(page, "setStorage", { name = text })
end

function Storage.showMe(page)
    local instance = app(page)
    local entry = instance and page.key and chosen(page, instance)
    if not entry then return end
    local ok, text = View.show(page.win.playerIndex, entry)
    page.title:set(text, ok and "good" or "warn")
end

function Storage.menu(page)
    local instance = app(page)
    if not instance or not page.key then return end
    Storage.saveName(page)
    local rows, labels = StorageMenu.changes(instance, target(page), page.container)
    local copy = #StorageMenu.copyable(labels) > 0
    if #rows == 0 and not copy then page.title:set("Nothing to copy or paste yet.", "dim"); return end
    local entries = {}
    if copy then entries[#entries + 1] = { id = "copy", label = "Copy labels", icon = MenuRoot.icon("tag"), run = function() StorageMenu.copy(labels) end } end
    for index, entry in ipairs(rows) do
        entries[#entries + 1] = { id = "paste" .. index, label = entry.title, tooltip = entry.tip, icon = MenuRoot.icon("put"), run = function()
            if entry.clear then Storage.change(page, "setStorage", { order = "usual" }) end
            Storage.change(page, "setLabels", entry.labels)
        end }
    end
    require("SecondNature/Logistics/PlanPage").dropdown(page, page.more, entries)
end

function Storage.refresh(page)
    local instance = app(page)
    local rows = {}
    if instance then
        local PlanPage = require "SecondNature/Logistics/PlanPage"
        local session, open, here = { player = instance.player, world = instance.world }, {}, {}
        for _, container in ipairs(PlanPage.openContainers(page.win.playerIndex)) do
            if StorageMenu.labelable(session, container) then open[#open + 1] = container end
        end
        local names = PlanPage.numbered(open)
        for index, container in ipairs(open) do
            local key, labels = instance.world:key(container), instance:labels(container)
            here[key] = true
            rows[#rows + 1] = { title = names[index], container = container, key = key, current = key == page.key,
                subSpans = { { #labels > 0 and Describe.labels(labels, App.category, 4) or "No labels", Theme.colors[#labels > 0 and "info" or "faint"] } } }
        end
        if #rows > 0 then table.insert(rows, 1, { kind = "head", text = "Open right now" }) end
        local others = {}
        for _, entry in ipairs(instance.world:storages()) do
            if not here[entry.key] then
                local away = entry.carried and "carried" or entry.tiles == math.huge and "" or Num.round(entry.tiles) .. " tiles"
                others[#others + 1] = { title = entry.name, right = away, rightTone = entry.container and "dim" or "faint",
                    subSpans = { { #entry.labels > 0 and Describe.labels(entry.labels, App.category, 4) or "No labels", Theme.colors[#entry.labels > 0 and "info" or "faint"] } },
                    container = entry.container, key = entry.key, current = entry.key == page.key }
            end
        end
        if #others > 0 then
            rows[#rows + 1] = { kind = "head", text = "My other storage", right = tostring(#others) }
            for _, row in ipairs(others) do rows[#rows + 1] = row end
        end
        local vehicle = instance.state.vehicle
        page.car:setVisible(vehicle ~= nil)
        if vehicle then page.car:setText("Forget my vehicle") end
    else page.car:setVisible(false) end
    page.list:setRows(rows, true)
end

-- Shows what is saved for the chosen container. keep leaves the lists where they are scrolled.
function Storage.load(page, keep)
    local instance = app(page)
    local entry = instance and page.key and chosen(page, instance)
    -- Out of sight and without anything saved, there is nothing left to show.
    if not entry then page.container, page.key = nil, nil end
    page.nameable = entry ~= nil and entry ~= false and entry.nameable == true
    for _, part in ipairs(page.parts) do part:setVisible(entry and true or false) end
    if not entry then
        page.title:set(instance and "Choose a container on the left." or "", "dim")
        if instance then Storage.refresh(page) end
        return
    end
    page.revision = instance.storageRevision
    local selection, rest = Labels.split(instance:labels(target(page)))
    page.picker:setSelection(selection, keep)
    page.rest:set(rest)
    local order = instance:storageDetails(target(page)).order or "usual"
    for _, button in ipairs(page.orders) do button:setTone(button.order == order and "primary" or "ghost") end
    page.name:setEditable(page.nameable)
    page.name:setClearButton(page.nameable)
    local name = entry.given or page.container and instance.world:givenName(page.container)
        or entry.key:sub(1, 4) == "bag:" and entry.name or ""
    if not page.name:isFocused() then page.name:setText(name) end
    page.saved = name
    local away = entry.carried and "carried" or entry.tiles and entry.tiles < math.huge and Facts.awayText(entry.tiles)
    local why = not page.nameable and (entry.key:sub(1, 4) == "bag:" and ". Rename the bag from its own menu." or ". Go near it to rename it.") or ""
    page.title:set(entry.kind .. (away and ", " .. away or "") .. why, "dim")
    Storage.refresh(page)
end

function Storage.choose(page, container, key)
    Storage.saveName(page)
    Kit.unfocus(page.win.window)
    page.container, page.key = container, key
    Storage.load(page)
end

function Storage.opened(page, context)
    local instance = app(page)
    if page.key then Storage.saveName(page) end
    if not instance then
        page.container, page.key = nil, nil
        page.list.emptyText = "Enter a game to label storage."
        page.list:setRows({})
        page.car:setVisible(false)
    else
        local container = context and context.container
        if container then
            context.container = nil
            page.container, page.key = container, instance.world:key(container)
        elseif page.container and instance.world:key(page.container) ~= page.key then page.container, page.key = nil, nil end
    end
    Storage.load(page)
end

-- A name is saved when the player is done with it, not at every letter. Labels changed elsewhere,
-- and a container that went out of sight, show within a second.
function Storage.tick(page)
    local instance = app(page)
    if not instance or not page.key then return end
    if not page.name:isFocused() then Storage.saveName(page) end
    local stamp = Clock.wallMs()
    if page.checked and stamp >= page.checked and stamp - page.checked < CHECK_MS then return end
    page.checked = stamp
    local lost = page.container and not instance.world:valid(page.container)
    if lost then page.container = nil end
    local entry = not page.container and chosen(page, instance)
    if entry and entry.container then page.container, lost = entry.container, true end
    if lost or page.revision ~= instance.storageRevision then Storage.load(page, true) end
end

function Storage.layout(page)
    local body, m = page.body, Theme.metrics()
    local left = math.floor(body.width * 0.3)
    Kit.place(page.list, 0, 0, left, body.height - (page.car:isVisible() and (m.button + m.gap) or 0))
    Kit.place(page.car, 0, body.height - m.button)
    local x, width = left + m.gap, body.width - left - m.gap
    Kit.place(page.title, x, 5)
    local y = m.row
    Kit.place(page.more, x + width - page.more.width, y)
    Kit.place(page.show, x + width - page.more.width - m.gap - page.show.width, y)
    Kit.place(page.name, x, y + math.floor((m.row - m.entry) / 2), width - page.more.width - page.show.width - 2 * m.gap, m.entry)
    y = y + m.row + 4
    Kit.place(page.fill, x, y + 5)
    local at = x + Theme.width("When to fill it", m.small) + m.pad
    for _, button in ipairs(page.orders) do
        Kit.place(button, at, y)
        at = at + button.width + 2
    end
    Kit.place(page.rest, x + width - page.rest.width, y)
    y = y + m.row + m.gap
    page.picker:layout(x, y, width, body.height - y)
end

return { Loot = Loot, Categories = Categories, Storage = Storage }
