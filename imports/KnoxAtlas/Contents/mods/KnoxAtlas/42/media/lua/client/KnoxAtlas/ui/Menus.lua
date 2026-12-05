-- Turns actions into native context menus and logs the whole exchange: what the
-- player pointed at, what was offered, what was left out and why, what was chosen.
--
-- An action is { id, label, icon?, when?, run?, children?, checked?, tip? } where
--   when(ctx)      -> true, or false and a short reason
--   label(ctx)     -> text (or a plain string)
--   children(ctx)  -> list of actions for a submenu
--   job(ctx)       -> for a submenu that takes work: a step function and a table. It runs
--                     over a few frames once the entry is pointed at, then
--                     children(ctx, table) is asked
-- An entry whose submenu ends up empty is not shown; a lazy one says so instead.
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Targets = require "KnoxAtlas/ui/Targets"
local Theme = require "KnoxAtlas/ui/Theme"
local World = require "KnoxAtlas/World"
local Memory = require "KnoxAtlas/Memory"
local Vehicles = require "KnoxAtlas/Vehicles"
local Work = require "KnoxAtlas/Work"
local Util = require "KnoxAtlas/Util"
local Index = require "KnoxAtlas/Index"
local Menus = { actions = {} }

function Menus.define(action)
    Menus.actions[#Menus.actions + 1] = action
    return action
end

function Menus.describe(ctx)
    local out = { surface = ctx.surface, target = Targets.summary(ctx.target), road = ctx.road and ctx.road.street.name, item = ctx.group and ctx.group.name,
        x = ctx.x and math.floor(ctx.x), y = ctx.y and math.floor(ctx.y) }
    if ctx.container then out.container = Snap.container(ctx.container, 12) end
    if ctx.vehicle then out.vehicle = Snap.vehicle(ctx.vehicle) end
    if ctx.building then out.building = { id = ctx.building.id, title = World.title(ctx.building) } end
    local id = (ctx.building and ctx.building.id) or (ctx.target and ctx.target.building)
    local state = id and Memory.building(id)
    if state then out.buildingState = { seen = state.seen, known = state.known, done = state.done, entered = state.entered } end
    if ctx.vehicle then
        local known = Vehicles.find(ctx.vehicle)
        out.vehicleKept = known and known.own or false
    end
    if ctx.record then out.remembered = { key = ctx.record.key, items = ctx.record.count, at = ctx.record.at, mine = ctx.record.mine, ignored = ctx.record.ignored } end
    return out
end

local function text(v, ctx)
    if type(v) == "function" then return v(ctx) end
    return v
end

-- Runs an action as one traced interaction, from any surface.
function Menus.run(action, ctx)
    local trace = Log.begin(action.id, { ctx = Menus.describe(ctx), state = Snap.state() })
    local ok, result, why = Log.guard("action:" .. action.id, action.run, ctx)
    if not ok then
        trace:finish(false, "failed")
        return false
    end
    local done = result ~= false
    -- The record may have been replaced while the action ran.
    if ctx.record and not ctx.record.vehicle then ctx.record = Memory.find(ctx.record.key, ctx.record.x, ctx.record.y) end
    trace:finish(done, done and (type(result) == "string" and result or "done") or (why or "nothing changed"),
        { after = { ctx = Menus.describe(ctx), player = Snap.player(), route = Snap.extra.route(), selection = Snap.extra.selection() } })
    return done
end

local function allowed(action, ctx, report, path)
    if not action.when then return true end
    local ok, why = action.when(ctx)
    if not ok then report.hidden[path] = why or "not relevant" end
    return ok
end

-- A controller can step into a submenu before it is ever drawn.
local function controller()
    return JoypadState.players[1] ~= nil and not wasMouseActiveMoreRecentlyThanJoypad()
end

-- Each opening has its own job, so looking at one entry does not stop another's.
local waiting = 0

local fill
fill = function(menu, actions, ctx, report, prefix)
    local added = 0
    for _, action in ipairs(actions) do
        local path = prefix .. action.id
        if allowed(action, ctx, report, path) then
            local label = text(action.label, ctx)
            -- A submenu that takes work is worked out when it is first pointed at.
            local lazy = action.job ~= nil
            local children = action.children and not lazy and action.children(ctx)
            local show = true
            local sub, count = nil, 0
            if children then
                -- The submenu is filled first so an empty one never appears.
                local visible, inner = {}, { hidden = {} }
                for _, child in ipairs(children) do
                    if allowed(child, ctx, inner, path .. "/" .. child.id) then visible[#visible + 1] = child end
                end
                show = #visible > 0
                if show then for k, why in pairs(inner.hidden) do report.hidden[k] = why end
                else report.hidden[path] = "nothing inside applies" end
                children = visible
            end
            if show then
                local option = menu:addOption(label, action, action.run and not action.children and Menus.run or nil, ctx)
                if children then
                    sub = ISContextMenu:getNew(menu)
                    menu:addSubMenu(option, sub)
                    count = fill(sub, children, ctx, report, path .. "/")
                end
                if lazy then
                    sub = ISContextMenu:getNew(menu)
                    menu:addSubMenu(option, sub)
                    sub:addOption(Theme.t("working"), nil, nil)
                    waiting = waiting + 1
                    local key = "menu" .. tostring(waiting)
                    local started, filled, began = false, false, nil
                    option.onHighlightParams = {}
                    local function highlighted(_, _, on)
                        -- Started and no longer under way, unfilled: its job was cancelled (the
                        -- index being read again), so pointing at it again asks again, once the
                        -- index is built: not of the data being replaced.
                        if not on or filled or (started and Work.busy(key)) or Index.busy() then return end
                        started = true
                        began = getTimestampMs()
                        local epoch = Index.epoch
                        local step, out = action.job(ctx)
                        Work.now(key, step, function()
                            -- The menu may be closed by now and its parts in use elsewhere.
                            if option.onHighlight ~= highlighted or not Util.indexOf(menu.options, option) or menu:getSubMenu(option.subOption) ~= sub then return end
                            -- Worked out on an index since replaced: not shown; asked again when pointed at.
                            if Index.epoch ~= epoch then started = false return end
                            filled = true
                            local inner = { offered = {}, hidden = {} }
                            sub:clear()
                            if fill(sub, action.children(ctx, out), ctx, inner, path .. "/") == 0 then sub:addOption(Theme.t("noneKnown"), nil, nil).notAvailable = true end
                            -- A controller may already be inside.
                            if JoypadState.players[1] then sub.mouseOver = 1 + (sub:isOptionSingleMenu() and sub:getDefaultOptionCount() or 0) end
                            Log.info("menu", { opened = path, offered = inner.offered, hidden = inner.hidden, ms = getTimestampMs() - began })
                        end, function() started = false end)
                    end
                    option.onHighlight = highlighted
                end
                if action.icon then option.iconTexture = Theme.icon(text(action.icon, ctx)) end
                if action.texture then option.iconTexture = text(action.texture, ctx) end
                if action.checked then menu:setOptionChecked(option, action.checked(ctx) == true) end
                if action.tip then
                    local tip = text(action.tip, ctx)
                    if tip then
                        local box = ISToolTip:new()
                        box:initialise()
                        box:setVisible(false)
                        box.description = tip
                        option.toolTip = box
                    end
                end
                if action.info then option.notAvailable = false option.onSelect = nil end
                report.offered[#report.offered + 1] = children and (path .. " (" .. tostring(count) .. ")") or (lazy and (path .. " (...)") or path)
                added = added + 1
            end
        end
    end
    return added
end

-- Adds actions to an existing native menu. Returns how many appeared.
function Menus.fill(menu, actions, ctx)
    local report = { offered = {}, hidden = {} }
    local added = fill(menu, actions, ctx, report, "")
    if added > 0 or ctx.surface == "map" then
        Log.info("menu", { ctx = Menus.describe(ctx), offered = report.offered, hidden = report.hidden, player = Snap.player() })
    else
        Log.debug("menu", { ctx = Menus.describe(ctx), offered = {}, hidden = report.hidden })
    end
    return added
end

-- Opens a new menu at a screen position.
-- With `above`, the menu ends at that position instead of starting there, so the
-- last entry does not appear under a pointer that has just clicked a button.
function Menus.open(actions, ctx, screenX, screenY, above)
    local menu = ISContextMenu.get(0, screenX, screenY)
    local added = Menus.fill(menu, actions, ctx)
    if added == 0 then menu:setVisible(false) return false end
    if above then menu:setSlideGoalY(screenY - menu:getHeight(), screenY - menu:getHeight()) end
    -- Where closeAll gives a controller's focus back; the game's one menu keeps the last one's
    -- (ISContextMenu.get does not reset it), so it is set every time.
    menu.origin = controller() and ctx.focus or nil
    if controller() then
        menu.mouseOver = 1
        setJoypadFocus(0, menu)
    end
    Menus.last = menu
    Menus.opened = Menus.opened + 1
    menu.options.knoxAtlasOpening = Menus.opened
    return true
end
-- How many menus Menus.open has opened. The game's context menu is one object, filled again for
-- every menu, ours or not (ISContextMenu.get); each fill starts with clear(), whose
-- table.wipe(self.options) empties the whole table (KahluaTableImpl.wipe is Map.clear, javap),
-- so the number put in `options` is there only while that menu is the one on screen. The game's
-- Lua reads `options` with ipairs only.
Menus.opened = 0

-- Whether the menu opened last is still on screen (with its submenus).
function Menus.isOpen()
    local m = Menus.last
    return m ~= nil and m:isVisible()
end

-- Whether the menu that was opening number `n` (Menus.opened just after it) is still on screen,
-- and closes it if `close`, as the game closes one (closeAll: its submenus too, and the
-- controller's focus given back); any other menu is left alone.
function Menus.isOpenFrom(n, close)
    if n == nil or not Menus.isOpen() or Menus.last.options.knoxAtlasOpening ~= n then return false end
    if close then Menus.last:closeAll() end
    return true
end

return Menus
