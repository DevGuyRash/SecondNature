-- The rows of Logistics' fluid menus (Pour Into, Fill From, the dispenser entry): one shared click, never more than a
-- screenful in any submenu, and the entries made as Core/UI/Menu data. A row is
--   { title, start() or children, kind?, count?, all?(rows), item? or texture?, tip? }
-- (`kind` is what rows are grouped by when there are too many, `count` the vessels a row stands for, `all` makes one row for
-- a whole group, `item` or `texture` its picture). `ctx` is what PourMenu, DispenserMenu and WorldFluidMenu are given by the
-- menus: { playerIndex, player, parent (the game's menu), app, menuContext, branded(entries), origin, click, ... }.
local Log = require "SecondNature/Core/Runtime/Log"
local Menu = require "SecondNature/Core/UI/Menu"
local Safe = require "SecondNature/Core/Lang/Safe"
local Theme = require "SecondNature/Core/UI/Theme"
local MenuRoot = require "SecondNature/Logistics/MenuRoot"
local Rows = { LIMIT = 8, MORE = "media/ui/craftingMenus/Icon_List.png" }
local log = Log.module("logistics")

-- The picture of a row: its named texture, else the item's own.
local function pictureOf(row)
    if not row.item then return row.texture end
    -- Read when the entry is made, so the picture can be compared with its neighbours' (identical bottles repeat one).
    return row.texture and Theme.game(row.texture) or Safe.call(row.item, "getTexture")
end

-- An entry of ours in a menu has this on it, so it is known again (a second fill of the same menu adds nothing twice).
local function ours(option) return type(option.target) == "table" and option.target.logisticsFluid == true end

function Rows.present(menu, title)
    for _, option in ipairs(menu and menu.options or {}) do
        if ours(option) and option.name == title then return true end
    end
    return false
end

-- Another mod's entry of the same name keeps the place it already has.
function Rows.claimed(menu, title)
    for _, option in ipairs(menu.options or {}) do
        if not ours(option) and type(option.name) == "string"
            and option.name:lower():gsub("[%s%.]+$", "") == title:lower() then return true end
    end
    return false
end

local function stockFluid(menu)
    local stock = ISFluidContainerMenu
    for _, option in ipairs(menu.options or {}) do
        local child = stock and option.subOption and menu.getSubMenu and menu:getSubMenu(option.subOption)
        for _, row in ipairs(child and child.options or {}) do
            if row.onSelect and (row.onSelect == stock.transferFluids or row.onSelect == stock.showInfo) then return option.name end
        end
    end
    local name = getText and getText("ContextMenu_Fluid")
    for _, option in ipairs(menu.options or {}) do if option.name == name then return name end end
end

-- Moves the `count` options just added at the end of the menu to directly after the game's own Fluid entry (they stay
-- last when it has none).
local function afterFluid(menu, before, count)
    local name = stockFluid(menu)
    if not name or count == 0 then return end
    local at
    for index = 1, before do
        if menu.options[index].name == name then at = index; break end
    end
    if not at or at == before then return end
    local moved = {}
    for _ = 1, count do table.insert(moved, 1, table.remove(menu.options)) end
    for offset, option in ipairs(moved) do table.insert(menu.options, at + offset, option) end
    for index, option in ipairs(menu.options) do option.id = index end
end

-- The shared click: once per opening of the menu, through the session that built it.
function Rows.run(row)
    local ctx = row.ctx
    if ctx.click.used then return end
    ctx.click.used = true
    local player = getSpecificPlayer(ctx.playerIndex)
    local label = ctx.title .. " > " .. row.title
    log:event("menu.click", { origin = ctx.origin, ask = label }, player)
    local app = require("SecondNature/Logistics/App").get(ctx.playerIndex)
    local ok, reason
    if app == ctx.app then ok, reason = row.start() else reason = "The session changed; reopen the menu." end
    if not ok then
        local text = ctx.title .. ": " .. tostring(reason or "The selection is no longer available.")
        log:warn("menu.refused", { at = "start", reason = text }, player)
        if player then require("SecondNature/Logistics/Say").to(player, text) end
    end
    return ok, reason
end

local function grouped(rows)
    local groups, byKind = {}, {}
    for _, row in ipairs(rows) do
        local group = row.kind and byKind[row.kind]
        if group then group[#group + 1] = row
        else
            group = { row }
            groups[#groups + 1] = group
            if row.kind then byKind[row.kind] = group end
        end
    end
    if #groups == #rows then return rows end
    local out = {}
    for _, group in ipairs(groups) do
        local first, count, children = group[1], 0, {}
        if #group == 1 then out[#out + 1] = first
        else
            children[1] = first.all and first.all(group) or nil
            for _, row in ipairs(group) do
                children[#children + 1] = row
                count = count + (row.count or 1)
            end
            out[#out + 1] = { title = first.kind .. " (" .. count .. ")", item = first.item,
                texture = first.texture, children = children, flat = true }
        end
    end
    return out
end

local entries

-- One row as an entry: a choice that runs, or a submenu of more rows.
local function entryOf(ctx, row, index)
    row.ctx = ctx
    local entry = { id = "fluid." .. tostring(ctx.title) .. "." .. index, label = row.title, icon = pictureOf(row), tooltip = row.tip }
    if row.children then
        entry.children = function() return entries(ctx, row.children, row.flat) end
    else
        entry.run = function() return Rows.run(row) end
    end
    return entry
end

-- The entries for a list of rows: grouped when there are many, and the last of a screenful holds the rest.
entries = function(ctx, rows, flat)
    if #rows > Rows.LIMIT and not flat then rows = grouped(rows) end
    local last = #rows > Rows.LIMIT and Rows.LIMIT - 1 or #rows
    local out = {}
    for index = 1, last do out[#out + 1] = entryOf(ctx, rows[index], index) end
    if last ~= #rows then
        local rest = {}
        for index = last + 1, #rows do rest[#rest + 1] = rows[index] end
        out[#out + 1] = entryOf(ctx, { title = "More (" .. #rest .. ")", texture = Rows.MORE, children = rest, flat = true }, last + 1)
    end
    -- (Rows that repeat a picture or have none are given a free one by Menu.give.)
    return out
end
Rows.entries = entries

-- One entry with its rows; nothing at all when there is nothing to choose. `branded` puts it in the shared Logistics
-- submenu (a mod that already owns the name keeps the game's menu), otherwise it goes in the game's menu directly after
-- its own Fluid entry.
function Rows.add(ctx, title, texture, item, tip, rows, branded)
    if #rows == 0 then return false end
    local shown = branded and MenuRoot.sub(ctx.parent) or ctx.parent
    if Rows.present(shown, title) then return false end
    local inner = setmetatable({ title = title }, { __index = ctx })
    local entry = { id = "fluid." .. title, label = title, icon = pictureOf({ item = item, texture = texture }), tooltip = tip,
        logisticsFluid = true, children = function() return entries(inner, rows) end }
    if branded then return ctx.branded({ entry }) > 0 end
    local before = #ctx.parent.options
    local added = Menu.fill(ctx.parent, { entry }, ctx.menuContext)
    afterFluid(ctx.parent, before, #ctx.parent.options - before)
    return added > 0
end

-- Identical names get the place each vessel is in.
function Rows.disambiguate(rows)
    local places, counts = {}, {}
    for _, row in ipairs(rows) do
        places[row.title] = places[row.title] or {}
        if row.place and not places[row.title][row.place] then
            places[row.title][row.place] = true
            counts[row.title] = (counts[row.title] or 0) + 1
        end
    end
    for _, row in ipairs(rows) do
        if (counts[row.title] or 0) > 1 then row.suffix = " - " .. row.place end
    end
    for _, row in ipairs(rows) do if row.suffix then row.title, row.suffix = row.title .. row.suffix, nil end end
    return rows
end

return Rows
