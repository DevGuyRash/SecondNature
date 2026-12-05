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
--     tint = {r, g, b} | fn(ctx),        -- the icon drawn in this colour (one picture in several tints is several icons)
--     tooltip = text | fn(ctx), checked = bool | fn(ctx), info = true (a label only, nothing to choose),
--     disabled = reason | fn(ctx) -> reason  -- shown greyed with the reason as its tooltip, for a menu whose purpose is to
--                                            --   choose among known options (hidden stays the default: use `when`)
--     flatten = true, single = text,     -- a submenu whose one applicable entry shows as that entry, not as a submenu
--     highlight = fn(ctx, on) }          -- called as the pointer (or the controller) moves onto the option and off it, for
--                                        --   an option that shows what it is about (an outline on the object)
-- `ctx.module` (optional) names the module whose log lines and guard sites these entries use: a failing handler of one
-- module never silences another's. Each fill gets its own copy of `ctx`, with the player resolved from the event.
-- `icon` is a key of `Menu.icons` (a meaning), shipped art (`Theme.icon`), or a stock texture by its own name.
--
-- Built from the former map mod's Actions and Menus (the entry model, lazy job submenus run through Work), the former Logistics' Menus (the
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

-- Guard sites are "<module>.menu.<what>:<entry id>": the module owns the log line and the resting.
local function site(ctx, what, entry)
    return tostring(ctx and ctx.module or "core") .. ".menu." .. what .. ":" .. tostring(entry and entry.id or "entry")
end

local function value(v, ctx)
    if type(v) == "function" then return Log.guard(site(ctx, "value"), v, ctx) end
    return v
end

-- A texture's name, so two lookups of one texture compare equal.
local function nameOf(texture)
    local ok, name = pcall(function() return texture.getName and texture:getName() end)
    return ok and name or texture
end

-- An icon is its picture and its tint: the same picture in another colour is another icon.
local function sameTint(a, b)
    if a == nil or b == nil then return a == b end
    return a.r == b.r and a.g == b.g and a.b == b.b
end

local function taken(menu, option, texture, tint)
    local wanted = nameOf(texture)
    for _, other in ipairs(menu and menu.options or {}) do
        if other ~= option and other.iconTexture and nameOf(other.iconTexture) == wanted and sameTint(other.color, tint) then return true end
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
-- option of this menu has it, else the next free ladder step. `tint` ({r, g, b}) draws the picture in that colour (the
-- game's `option.color`); a ladder step is drawn as it is. Returns the option.
function Menu.give(menu, option, want, tint)
    if not option then return option end
    local texture = resolve(want)
    if texture and not taken(menu, option, texture, tint) then
        option.iconTexture = texture
        if tint then option.color = tint end
        return option
    end
    if tint then option.color = nil end
    for _, name in ipairs(Menu.ladder) do
        local step = Theme.game(name)
        if step and not taken(menu, option, step, option.color) then option.iconTexture = step; return option end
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
    Log.module(ctx and ctx.module or "core"):event("menu.run", { entry = entry.id }, ctx and ctx.player)
    return Log.guard(site(ctx, "run", entry), entry.run, ctx)
end

-- Working on a menu the game (or another mod) built: taking options out, reaching submenus, reading what an option acts
-- on. A module that borrows the game's own menu for an object or an item (Logistics) edits it with these.
Menu.PARAMS, Menu.DEPTH = 10, 8

-- Takes option `index` out of a menu and renumbers the ones after it; the option goes back to the menu's pool.
function Menu.remove(menu, index)
    local option = menu.options[index]
    if not option then return end
    table.remove(menu.options, index)
    if menu.optionPool then table.insert(menu.optionPool, option) end
    menu.numOptions = menu.numOptions - 1
    for i = index, #menu.options do menu.options[i].id = i end
end

-- Sizes a menu again after options were taken out.
function Menu.resize(menu)
    if menu.calcHeight then menu:calcHeight() end
    if menu.calcWidth then menu:setWidth(menu:calcWidth()) end
end

-- The submenu an option opens, or nil.
function Menu.submenu(menu, option)
    return option.subOption and menu:getSubMenu(option.subOption) or nil
end

-- What an option passes to its handler: its target, then param1 to param10.
function Menu.args(option)
    local values = { option.target }
    for index = 1, Menu.PARAMS do values[index + 1] = option["param" .. index] end
    return values
end

-- Every option of a menu and of its submenus, last first so a visit may remove the option it is given:
-- visit(menu, index, option, depth).
function Menu.walk(menu, visit, depth)
    depth = depth or 1
    for index = #menu.options, 1, -1 do
        local option = menu.options[index]
        local child = depth < Menu.DEPTH and Menu.submenu(menu, option) or nil
        if child then Menu.walk(child, visit, depth + 1) end
        visit(menu, index, option, depth)
    end
end

-- Which entries apply, as items: { entry, label, path, children?, lazy? }. A name for each is kept in `report`.
local prepare
local function applies(entry, ctx, report, path)
    if entry.when == nil then return true end
    local ok, why = Log.guard(site(ctx, "when", entry), entry.when, ctx)
    if not ok then report.hidden[path] = why or "not relevant" end
    return ok and true or false
end

prepare = function(entries, ctx, report, prefix)
    local items = {}
    if type(entries) ~= "table" then return items end
    for _, entry in ipairs(entries) do
        -- `when` is asked before the label: a label may read what only an entry that applies can rely on (ctx.target).
        local name = entry.id or (type(entry.label) == "string" and entry.label) or "entry"
        if applies(entry, ctx, report, prefix .. tostring(name)) then
            local label = value(entry.label, ctx)
            local path = prefix .. tostring(entry.id or label)
            local item = { entry = entry, label = tostring(label == nil and "" or label), path = path }
            local keep = true
            local reason = value(entry.disabled, ctx)
            if reason then item.disabled = type(reason) == "string" and reason or true
            elseif entry.job then item.lazy = true
            elseif entry.children then
                item.children = prepare(Log.guard(site(ctx, "children", entry), entry.children, ctx), ctx, report, path .. "/")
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

-- In the game's single-menu mode a submenu has, on top of its own options, one option per ancestor to go back to it. The game
-- adds them when it first needs them (drawing, the controller), after the options here have their icons, and gives them none.
-- They are added now, before this menu's own options, so that they count as options of the menu: each has an icon and no
-- two of the menu share one.
local function ancestors(menu)
    if Safe.call(menu, "isOptionSingleMenu") ~= true then return end
    Safe.call(menu, "addDefaultOptions")
    for _, option in ipairs(menu.options) do
        if option.isDefaultOption and not option.iconTexture then Menu.give(menu, option, "back") end
    end
end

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
    ancestors(sub)
    say(sub, "menuWorking")
    option.onHighlightParams = {}
    local function highlighted(_, _, on)
        if not on or filled or (started and Work.busy(key)) then return end
        started = true
        local step, out = Log.guard(site(ctx, "job", entry), entry.job, ctx)
        if type(step) ~= "function" then started = false; return end
        Work.now(key, step, function()
            -- The menu may be closed by now, and its parts in use elsewhere.
            if option.onHighlight ~= highlighted or Safe.call(menu, "getSubMenu", option.subOption) ~= sub then return end
            filled = true
            sub:clear()
            ancestors(sub)
            local inner = { offered = {}, hidden = {} }
            local items = prepare(Log.guard(site(ctx, "children", entry), entry.children, ctx, out), ctx, inner, item.path .. "/")
            if #items == 0 then say(sub, "menuEmpty") else render(sub, items, ctx, inner) end
            -- A controller may already be inside.
            if JoypadState and JoypadState.players[(ctx.playerIndex or 0) + 1] then
                local first = 1 + ((Safe.call(sub, "isOptionSingleMenu") and Safe.call(sub, "getDefaultOptionCount")) or 0)
                sub.mouseOver = first
            end
        end, function() started = false end)
    end
    option.onHighlight = highlighted
end

-- Adds one item as an option, with its icon, submenu, check mark and tooltip.
local function addItem(menu, item, ctx, report)
    local entry = item.entry
    local plain = entry.run and not item.children and not item.lazy and not entry.info and not item.disabled
    local option = menu:addOption(item.label, entry, plain and Menu.run or nil, ctx)
    if not option then return nil end
    Menu.give(menu, option, item.want or value(entry.icon, ctx), value(entry.tint, ctx))
    if item.disabled then
        option.notAvailable = true
        Menu.tip(option, item.label, type(item.disabled) == "string" and item.disabled or value(entry.tooltip, ctx))
    elseif item.children then
        local sub = ISContextMenu:getNew(menu)
        menu:addSubMenu(option, sub)
        render(sub, item.children, ctx, report)
    elseif item.lazy then
        local sub = ISContextMenu:getNew(menu)
        menu:addSubMenu(option, sub)
        lazy(menu, option, sub, item, ctx, report)
    end
    if entry.highlight and not item.lazy then
        option.onHighlightParams = {}
        option.onHighlight = function(_, _, on)
            Log.guard(site(ctx, "highlight", entry), entry.highlight, ctx, on == true)
        end
    end
    if entry.checked ~= nil and not item.disabled then
        local on = entry.checked
        if type(on) == "function" then on = Log.guard(site(ctx, "checked", entry), on, ctx) end
        menu:setOptionChecked(option, on == true)
    end
    if not item.disabled then Menu.tip(option, item.label, value(entry.tooltip, ctx)) end
    report.offered[#report.offered + 1] = item.path .. (item.children and (" (" .. #item.children .. ")") or item.lazy and " (...)" or item.disabled and " (disabled)" or "")
    return option
end

-- A menu holds as many options as it has distinct icons for. When there is no unique icon left for the next one, it and
-- everything after it go into a submenu "More" (which has an icon of its own: if that needs a place, the option before
-- joins the rest), so every option keeps one and none is lost.
local function overflow(menu, items, first, ctx, report)
    local more
    for _ = 1, 3 do
        more = menu:addOption(Theme.t("menuMore"), nil, nil)
        Menu.give(menu, more, "unfold")
        if more.iconTexture or first <= 1 then break end
        menu:removeLastOption()
        menu:removeLastOption()
        report.offered[#report.offered] = nil
        first = first - 1
    end
    local sub = ISContextMenu:getNew(menu)
    menu:addSubMenu(more, sub)
    local rest = {}
    for k = first, #items do rest[#rest + 1] = items[k] end
    render(sub, rest, ctx, report)
end

render = function(menu, items, ctx, report)
    ancestors(menu)
    for i, item in ipairs(items) do
        local option = addItem(menu, item, ctx, report)
        if option and not option.iconTexture then
            menu:removeLastOption()
            report.offered[#report.offered] = nil
            return overflow(menu, items, i, ctx, report)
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
    local logger = Log.module(ctx.module or "core")
    if logger:enabled("detailed") then
        logger:detail("menu.fill", { offered = report.offered, hidden = report.hidden }, ctx.player)
    end
end

-- A context of this fill's own: the caller's fields, the player resolved from the event. A second fill (another player's
-- menu, a later opening) never inherits the first one's player.
local function own(menu, ctx)
    local index, player = playerOf(menu, ctx or {})
    if not index then return nil end
    local copy = {}
    for k, v in pairs(ctx or {}) do copy[k] = v end
    copy.playerIndex, copy.player = index, player
    return copy
end

-- Fills `menu` (a context menu the game or this module opened) with the entries that apply to `ctx`. Returns how many
-- options were added at its top level. `ctx.playerIndex` is the menu event's player index.
function Menu.fill(menu, entries, ctx)
    local mine = own(menu, ctx)
    if not mine then
        Log.module(ctx and ctx.module or "core"):warn("menu.noPlayer", { player = ctx and ctx.playerIndex })
        return 0
    end
    local report = { offered = {}, hidden = {} }
    local items = prepare(entries, mine, report, "")
    render(menu, items, mine, report)
    describe(mine, report)
    return #items
end

-- One shared submenu: several callers add to the same `spec.id` ({id, label, icon, tooltip}) and it is made by the first
-- whose entries apply, never empty. Returns how many entries were added to it.
function Menu.root(menu, spec, entries, ctx)
    local mine = own(menu, ctx)
    if not mine then return 0 end
    local report = { offered = {}, hidden = {} }
    local items = prepare(entries, mine, report, spec.id .. "/")
    if #items == 0 then describe(mine, report); return 0 end
    local sub
    for _, option in ipairs(menu.options) do
        if option.secondNatureRoot == spec.id then sub = option.secondNatureSub end
    end
    if not sub then
        local option = menu:addOption(value(spec.label, mine) or spec.id, nil, nil)
        if not option then return 0 end
        Menu.give(menu, option, value(spec.icon, mine))
        Menu.tip(option, value(spec.label, mine) or spec.id, value(spec.tooltip, mine))
        sub = ISContextMenu:getNew(menu)
        menu:addSubMenu(option, sub)
        option.secondNatureRoot, option.secondNatureSub = spec.id, sub
    end
    render(sub, items, mine, report)
    describe(mine, report)
    return #items
end

-- Opens a new menu at a screen position for a player. With `above` the menu ends at that position instead of starting
-- there (the last entry does not sit under a pointer that has just clicked a button). For a player on a controller (and
-- not using the mouse) the menu takes the controller: its first option is highlighted and closing it gives the controller
-- back to `ctx.list` or `ctx.focus`, the element the menu was opened from. Returns the menu, or nil when there is no such
-- player or nothing applies.
function Menu.open(playerIndex, entries, ctx, x, y, above)
    if not getSpecificPlayer(playerIndex) then return nil end
    local from = ctx or {}
    local request = {}
    for k, v in pairs(from) do request[k] = v end
    request.playerIndex = playerIndex
    local menu = ISContextMenu.get(playerIndex, x, y)
    if Menu.fill(menu, entries, request) == 0 then
        -- Hidden as the game hides one: not visible, and no longer the menu that is "open".
        menu:hideAndChildren()
        menu.visibleCheck, menu.forceVisible = false, false
        return nil
    end
    if above then Safe.call(menu, "setSlideGoalY", y - menu:getHeight(), y - menu:getHeight()) end
    menu:bringToTop()
    local slot = JoypadState and JoypadState.players[playerIndex + 1]
    local mouse = wasMouseActiveMoreRecentlyThanJoypad and wasMouseActiveMoreRecentlyThanJoypad()
    -- ISContextMenu.get does not reset `origin`: it is set every time.
    menu.origin = (slot and not mouse) and (from.list or from.focus) or nil
    if slot and not mouse then
        menu.mouseOver = 1 + (Safe.call(menu, "getDefaultOptionCount") or 0)
        setJoypadFocus(playerIndex, menu)
    end
    return menu
end

return Menu
