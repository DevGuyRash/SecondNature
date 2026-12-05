-- The context-menu builder every module uses. A menu is declared as data and filled into the game's own context menu
-- (ISContextMenu), so right-click menus, window menus and button menus all follow the same rules:
--   * an entry that does not apply is hidden, never shown disabled; a submenu with nothing inside is hidden too;
--   * every option carries an icon, and no two options of one menu or submenu share one: an option whose icon is
--     taken, or that names none, takes the next free step of `Menu.ladder`;
--   * the player comes from the menu event (`ctx.playerIndex`, else the menu's own player) and is passed on in
--     `ctx.player`; nothing here knows player 0.
--
-- An entry is
--   { id?, label = text | fn(ctx), icon = name | texture | fn(ctx),
--     when = fn(ctx) -> ok [, why],      -- absent: always; false or nil: hidden (`why` goes to the log)
--     run = fn(ctx),                     -- chosen: a failure is logged once and never reaches the game
--     children = fn(ctx) -> entries,     -- a submenu, hidden when none of its entries applies
--     job = fn(ctx) -> step, out,        -- a submenu worked out when first pointed at: `step` runs through
--                                        --   Work (the player is waiting), then children(ctx, out) gives its entries
--     tooltip = text | fn(ctx), checked = bool | fn(ctx), info = true (a label only, nothing to choose),
--     flatten = true, single = text }    -- a submenu whose one applicable entry shows as that entry, not as a submenu
-- `icon` is a key of `Menu.icons` (a meaning), shipped art (`Theme.icon`), or a stock texture by its own name.
--
-- Built from KnoxAtlas's Actions and Menus (the entry model, lazy job submenus run through Work), LootBox's Menus (the
-- row, check, sub, group and root conveniences; tooltip escaping) and Autopilot's MenuIcons (an icon per option, a
-- ladder when one is taken).
local Theme = require "SecondNature/Core/UI/Theme"
local Text = require "SecondNature/Core/Lang/Text"
local Safe = require "SecondNature/Core/Lang/Safe"
local Log = require "SecondNature/Core/Runtime/Log"
local Work = require "SecondNature/Core/Runtime/Work"
require "ISUI/ISContextMenu"
require "ISUI/ISToolTip"

local Menu = {}

-- Meanings every module may use, as the game's own texture names. A module adds its own with `Menu.icon`.
Menu.icons = {
    stop = "Quest_Failed", close = "Panel_Icon_Close", fit = "Resize_Up", away = "mouseSleep", back = "Radial_Button_Back_White",
    switch = "Furniture_Rotate", window = "Item_WallWindow", info = "Panel_info_button", walk = "Radial_Button_Follow_Yellow",
    settings = "Item_Screwdriver", lock = "Padlock_Locked", problems = "Radial_Button_Alert_Red", fold = "TreeCollapseAll",
    unfold = "TreeExpandAll", up = "UpArrow_Up", down = "DownArrow_Up", position = "icon_movable_place", separate = "Furniture_Disassemble",
}
function Menu.icon(name, textureName) Menu.icons[name] = textureName end

-- Steps in order: a value list reads as a rising scale, and an option with no meaning of its own takes the next free one.
Menu.ladder = { "QualityStar_0", "QualityStar_1", "QualityStar_2", "QualityStar_3", "QualityStar_4", "QualityStar_5",
    "SleepClock0", "SleepClock1", "SleepClock2", "SleepClock3", "SleepClock4", "SleepClock5",
    "Item_Pencil", "Item_Clipboard", "Item_Screwdriver", "Item_Map", "Item_CarKey", "Item_BakingTray",
    "Item_Glass_Broken", "Item_CompassDirectional", "Item_WallWindow", "Item_Backpack", "Item_Hammer", "Item_Rag" }

local function value(v, ctx)
    if type(v) == "function" then return Log.guard("core.menu.value", v, ctx) end
    return v
end

-- A texture's name, so two lookups of one texture compare equal.
local function nameOf(texture)
    local ok, name = pcall(function() return texture.getName and texture:getName() end)
    return ok and name or texture
end

local function taken(menu, option, texture)
    local wanted = nameOf(texture)
    for _, other in ipairs(menu and menu.options or {}) do
        if other ~= option and other.iconTexture and nameOf(other.iconTexture) == wanted then return true end
    end
    return false
end

local function resolve(want)
    if want == nil then return nil end
    if type(want) == "string" then
        local meaning = Menu.icons[want]
        return (meaning and Theme.game(meaning)) or Theme.icon(want) or Theme.game(want)
    end
    return want
end

-- The option's icon: `want` (a key of `Menu.icons`, shipped art, a stock texture's name, or a texture) unless another
-- option of this menu has it, else the next free ladder step. Returns the option.
function Menu.give(menu, option, want)
    if not option then return option end
    local texture = resolve(want)
    if texture and not taken(menu, option, texture) then option.iconTexture = texture; return option end
    for _, name in ipairs(Menu.ladder) do
        local step = Theme.game(name)
        if step and not taken(menu, option, step) then option.iconTexture = step; return option end
    end
    return option
end

-- A tooltip on an option, the text escaped for the game's rich-text panel (only `<`, `>` and line breaks need it).
function Menu.tip(option, title, text)
    if not option or text == nil or text == false then return end
    local tip = ISToolTip:new()
    tip:initialise()
    tip:setVisible(false)
    tip:setName(title)
    tip.maxLineWidth = 420
    tip.description = Text.escapeRich(text)
    option.toolTip = tip
end

-- Choosing an entry: one logged, guarded call. A failure is logged once per entry id and never reaches the game.
function Menu.run(entry, ctx)
    local site = "core.menu.run:" .. tostring(entry.id or "entry")
    Log.module("core"):event("menu.run", { entry = entry.id }, ctx and ctx.player)
    return Log.guard(site, entry.run, ctx)
end

-- Which entries apply, as items: { entry, label, path, children?, lazy? }. A name for each is kept in `report`.
local prepare
local function applies(entry, ctx, report, path)
    if entry.when == nil then return true end
    local ok, why = Log.guard("core.menu.when:" .. tostring(entry.id or "entry"), entry.when, ctx)
    if not ok then report.hidden[path] = why or "not relevant" end
    return ok and true or false
end

prepare = function(entries, ctx, report, prefix)
    local items = {}
    if type(entries) ~= "table" then return items end
    for _, entry in ipairs(entries) do
        local label = value(entry.label, ctx)
        local path = prefix .. tostring(entry.id or label)
        if applies(entry, ctx, report, path) then
            local item = { entry = entry, label = tostring(label == nil and "" or label), path = path }
            local keep = true
            if entry.job then item.lazy = true
            elseif entry.children then
                item.children = prepare(Log.guard("core.menu.children:" .. tostring(entry.id or "entry"), entry.children, ctx), ctx, report, path .. "/")
                if #item.children == 0 then
                    report.hidden[path] = "nothing inside applies"
                    keep = false
                elseif entry.flatten and #item.children == 1 and item.children[1].entry.run then
                    local only = item.children[1]
                    item = { entry = only.entry, label = entry.single or only.label, path = only.path, want = only.entry.icon or entry.icon }
                end
            end
            if keep then items[#items + 1] = item end
        end
    end
    return items
end

local render
local serial = 0

-- A submenu worked out when it is first pointed at. Until then it says it is working; when the job finishes it is
-- filled (or says it has nothing), unless the menu has been closed or filled again for another opening meanwhile.
local function lazy(menu, option, sub, item, ctx, report)
    local entry = item.entry
    serial = serial + 1
    local key = "menu" .. serial
    local started, filled = false, false
    local function say(into, id)
        local row = into:addOption(Theme.t(id), nil, nil)
        Menu.give(into, row, "info")
    end
    say(sub, "menuWorking")
    option.onHighlightParams = {}
    local function highlighted(_, _, on)
        if not on or filled or (started and Work.busy(key)) then return end
        started = true
        local step, out = Log.guard("core.menu.job:" .. tostring(entry.id or "entry"), entry.job, ctx)
        if type(step) ~= "function" then started = false; return end
        Work.now(key, step, function()
            -- The menu may be closed by now, and its parts in use elsewhere.
            if option.onHighlight ~= highlighted or Safe.call(menu, "getSubMenu", option.subOption) ~= sub then return end
            filled = true
            sub:clear()
            local inner = { offered = {}, hidden = {} }
            local items = prepare(Log.guard("core.menu.children:" .. tostring(entry.id or "entry"), entry.children, ctx, out), ctx, inner, item.path .. "/")
            if #items == 0 then say(sub, "menuEmpty") else render(sub, items, ctx, inner) end
            -- A controller may already be inside.
            if JoypadState and JoypadState.players[1] then
                local first = 1 + ((Safe.call(sub, "isOptionSingleMenu") and Safe.call(sub, "getDefaultOptionCount")) or 0)
                sub.mouseOver = first
            end
        end, function() started = false end)
    end
    option.onHighlight = highlighted
end

render = function(menu, items, ctx, report)
    for _, item in ipairs(items) do
        local entry = item.entry
        local plain = entry.run and not item.children and not item.lazy and not entry.info
        local option = menu:addOption(item.label, entry, plain and Menu.run or nil, ctx)
        if option then
            Menu.give(menu, option, item.want or value(entry.icon, ctx))
            if item.children then
                local sub = ISContextMenu:getNew(menu)
                menu:addSubMenu(option, sub)
                render(sub, item.children, ctx, report)
            elseif item.lazy then
                local sub = ISContextMenu:getNew(menu)
                menu:addSubMenu(option, sub)
                lazy(menu, option, sub, item, ctx, report)
            end
            if entry.checked ~= nil then
                local on = entry.checked
                if type(on) == "function" then on = Log.guard("core.menu.checked", on, ctx) end
                menu:setOptionChecked(option, on == true)
            end
            Menu.tip(option, item.label, value(entry.tooltip, ctx))
            report.offered[#report.offered + 1] = item.path .. (item.children and (" (" .. #item.children .. ")") or item.lazy and " (...)" or "")
        end
    end
end

-- The player a menu is for: the event's player index, else the menu's own player (set by ISContextMenu.get).
local function playerOf(menu, ctx)
    local index = ctx.playerIndex
    if index == nil and menu then index = menu.player end
    if type(index) ~= "number" then return nil end
    local player = getSpecificPlayer(index)
    if not player then return nil end
    return index, player
end

local function describe(ctx, report)
    local logger = Log.module("core")
    if logger:enabled("detailed") then
        logger:detail("menu.fill", { offered = report.offered, hidden = report.hidden }, ctx.player)
    end
end

-- Fills `menu` (a context menu the game or this module opened) with the entries that apply to `ctx`. Returns how many
-- options were added at its top level. `ctx.playerIndex` is the menu event's player index.
function Menu.fill(menu, entries, ctx)
    ctx = ctx or {}
    local index, player = playerOf(menu, ctx)
    if not index then
        Log.module("core"):warn("menu.noPlayer", { player = ctx.playerIndex })
        return 0
    end
    ctx.playerIndex, ctx.player = index, ctx.player or player
    local report = { offered = {}, hidden = {} }
    local items = prepare(entries, ctx, report, "")
    render(menu, items, ctx, report)
    describe(ctx, report)
    return #items
end

-- One shared submenu: several callers add to the same `spec.id` ({id, label, icon, tooltip}) and it is made by the first
-- whose entries apply, never empty. Returns how many entries were added to it.
function Menu.root(menu, spec, entries, ctx)
    ctx = ctx or {}
    local index, player = playerOf(menu, ctx)
    if not index then return 0 end
    ctx.playerIndex, ctx.player = index, ctx.player or player
    local report = { offered = {}, hidden = {} }
    local items = prepare(entries, ctx, report, spec.id .. "/")
    if #items == 0 then describe(ctx, report); return 0 end
    local sub
    for _, option in ipairs(menu.options) do
        if option.secondNatureRoot == spec.id then sub = option.secondNatureSub end
    end
    if not sub then
        local option = menu:addOption(value(spec.label, ctx) or spec.id, nil, nil)
        if not option then return 0 end
        Menu.give(menu, option, value(spec.icon, ctx))
        Menu.tip(option, value(spec.label, ctx) or spec.id, value(spec.tooltip, ctx))
        sub = ISContextMenu:getNew(menu)
        menu:addSubMenu(option, sub)
        option.secondNatureRoot, option.secondNatureSub = spec.id, sub
    end
    render(sub, items, ctx, report)
    describe(ctx, report)
    return #items
end

-- Opens a new menu at a screen position for a player. With `above` the menu ends at that position instead of starting
-- there (the last entry does not sit under a pointer that has just clicked a button). Returns the menu, or nil when
-- there is no such player or nothing applies.
function Menu.open(playerIndex, entries, ctx, x, y, above)
    if not getSpecificPlayer(playerIndex) then return nil end
    ctx = ctx or {}
    ctx.playerIndex = playerIndex
    local menu = ISContextMenu.get(playerIndex, x, y)
    if Menu.fill(menu, entries, ctx) == 0 then
        menu:setVisible(false)
        return nil
    end
    if above then Safe.call(menu, "setSlideGoalY", y - menu:getHeight(), y - menu:getHeight()) end
    menu:bringToTop()
    return menu
end

return Menu
