-- One way to choose categories and item types, used by the loot list, category
-- members, storage labels and job selections. Left: search and browse. Right:
-- what is chosen. Clicking moves entries across. `options`: selection, owner, changed(owner, selection), exclude (a category
-- id left out of the browse list), chosenTitle, emptyText, mode, player (the local player's index, for the lists).
local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local App = require "SecondNature/Logistics/App"
local Describe = require "SecondNature/Logistics/Describe"
local Body = require "SecondNature/Core/Body/Body"

local Picker = {}
Picker.__index = Picker
local LIMIT = 250

function Picker.new(parent, options)
    local self = setmetatable({ parent = parent, options = options or {}, mode = options.mode or "categories", query = "" }, Picker)
    self.selection = options.selection or { ids = {}, types = {} }
    local function toggle(row) self:toggle(row) end
    self.search = Kit.entry(parent, "Search", function(text) self.query = string.lower(text or ""); self:browse() end, { id = "logistics.picker" })
    self.categoryTab = Kit.button(parent, "Categories", function() self:setMode("categories") end, { tone = "ghost", id = "logistics.picker" })
    self.itemTab = Kit.button(parent, "Items", function() self:setMode("items") end, { tone = "ghost", id = "logistics.picker" })
    self.list = Kit.rows(parent, { id = "logistics.picker", module = "logistics", player = options.player, onRun = toggle,
        emptyText = "No matches.", background = true })
    self.chosenLabel = Kit.label(parent, options.chosenTitle or "Chosen", "accent")
    self.chosen = Kit.rows(parent, { id = "logistics.picker", module = "logistics", player = options.player, onRun = toggle,
        emptyText = options.emptyText or "Click entries on the left to add them.", background = true })
    self:refresh()
    return self
end

local function has(list, value)
    for index, entry in ipairs(list) do if entry == value then return index end end
end

function Picker:setMode(mode)
    self.mode = mode
    self:browse()
end

function Picker:setSelection(selection, keep)
    self.selection = selection
    self:refresh(keep)
end

function Picker:toggle(row)
    if row.what ~= "type" and row.what ~= "category" then return end
    local list = row.what == "type" and self.selection.types or self.selection.ids
    local index = has(list, row.key)
    if index then table.remove(list, index) else list[#list + 1] = row.key end
    self:refresh(true)
    if self.options.changed then self.options.changed(self.options.owner, self.selection) end
end

function Picker:browse(keep)
    local catalog, err = App.catalog()
    local rows, hidden = {}, 0
    local query = self.query
    local function matches(text) return query == "" or string.lower(text):find(query, 1, true) ~= nil end
    local function add(row)
        if #rows < LIMIT then rows[#rows + 1] = row else hidden = hidden + 1 end
    end
    local confirm = self.options.confirm
    if confirm and self.options.player ~= nil and Body.onPad(getSpecificPlayer(self.options.player), self.options.player) then
        rows[1] = { title = confirm.title, tone = "accent", key = "confirm", run = function() confirm.run() end }
    end
    if not catalog then rows[#rows + 1] = { title = tostring(err), tone = "warn", key = "problem" }
    elseif self.mode == "items" then
        for _, item in ipairs(catalog.items) do
            if matches(item.name .. " " .. item.fullType) then
                if #rows < LIMIT then
                    add({ title = item.name, key = item.fullType, what = "type", icon = Describe.texture(item.fullType) or false,
                        check = has(self.selection.types, item.fullType) ~= nil, tooltip = item.name .. "\n" .. item.fullType })
                else hidden = hidden + 1 end
            end
        end
    else
        local custom, native = {}, {}
        for _, category in ipairs(catalog.categories) do
            if category.id ~= self.options.exclude and matches(category.name .. " " .. category.id) then
                local into = category.kind == "custom" and custom or native
                into[#into + 1] = category
            end
        end
        for _, pair in ipairs({ { "My categories", custom }, { "Game categories", native } }) do
            if #pair[2] > 0 then
                rows[#rows + 1] = { kind = "head", text = pair[1], right = tostring(#pair[2]) }
                for _, category in ipairs(pair[2]) do
                    add({ title = category.name, key = category.id, what = "category", check = has(self.selection.ids, category.id) ~= nil,
                        tone = category.kind == "custom" and "info" or "text" })
                end
            end
        end
    end
    if hidden > 0 then rows[#rows + 1] = { title = tostring(hidden) .. " more. Type to narrow the list.", tone = "faint", key = "more" } end
    self.list:setRows(rows, keep)
    self.categoryTab:setTone(self.mode == "categories" and "primary" or "ghost")
    self.itemTab:setTone(self.mode == "items" and "primary" or "ghost")
end

function Picker:refresh(keep)
    local rows = {}
    for _, id in ipairs(self.selection.ids) do
        rows[#rows + 1] = { title = App.categoryName(id), key = id, what = "category", right = "remove", rightTone = "faint",
            tone = id:match("^custom:") and "info" or "text" }
    end
    for _, fullType in ipairs(self.selection.types) do
        rows[#rows + 1] = { title = Describe.type(fullType), key = fullType, what = "type", icon = Describe.texture(fullType) or false,
            right = "remove", rightTone = "faint", tooltip = fullType }
    end
    self.chosen:setRows(rows, keep)
    self.chosenLabel:set((self.options.chosenTitle or "Chosen") .. (#rows > 0 and ("  " .. #rows) or ""))
    self:browse(keep)
end

function Picker:layout(x, y, width, height)
    local m = Theme.metrics()
    local left = math.floor((width - m.gap) * 0.56)
    local right = width - left - m.gap
    local tabs = self.categoryTab.width + self.itemTab.width + m.gap
    Kit.place(self.search, x, y + math.floor((m.row - m.entry) / 2), left - tabs, m.entry)
    Kit.place(self.categoryTab, x + left - tabs + m.gap, y)
    Kit.place(self.itemTab, x + left - self.itemTab.width, y)
    Kit.place(self.list, x, y + m.row + m.gap, left, height - m.row - m.gap)
    Kit.place(self.chosenLabel, x + left + m.gap, y + 5)
    Kit.place(self.chosen, x + left + m.gap, y + m.row + m.gap, right, height - m.row - m.gap)
end

function Picker:setVisible(visible)
    for _, widget in ipairs({ self.search, self.list, self.chosen, self.chosenLabel }) do widget:setVisible(visible) end
    self.categoryTab:setVisible(visible); self.itemTab:setVisible(visible)
end

return Picker
