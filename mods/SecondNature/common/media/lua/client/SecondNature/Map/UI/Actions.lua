-- Every action in the module and the conditions under which it makes sense.
-- Menus, card buttons and the controller all use these, so an action that does
-- not apply somewhere never appears there.
--
-- An action is one entry of the core's menu service (UI/Menu): `id, label, icon, when(ctx), run(ctx), children(ctx[, out]),
-- job(ctx), tooltip, checked, info`; a list of them is what `Menu.fill/open` take. The context a menu is opened with holds
-- `surface`, the thing pointed at (`target`, `x`, `y`, `road`, `group`, `record`, `building`, `vehicle`, ...), `focus` (the
-- element the menu came from, for the controller), `playerIndex` (the menu event's player) and, filled in by the menu,
-- `player` (that character). `Actions.open(entries, ctx, x, y, above)` opens a menu for a panel of the module; a run is one
-- traced action (`Actions.trace`): what was pointed at before, what came of it after. Questions are the core's dialogs
-- (`Actions.ask`), asked on the screen of the player whose action it is. `Actions.install()` puts in the module's slots
-- (nothing is put in at load).
local Menu = require "SecondNature/Core/UI/Menu"
local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Words = require "SecondNature/Map/Words"
local Body = require "SecondNature/Core/Body/Body"
local Targets = require "SecondNature/Map/UI/Targets"
local Select = require "SecondNature/Map/UI/Select"
local Work = require "SecondNature/Core/Runtime/Work"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Roads = require "SecondNature/Map/Roads"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Core/World/Memory"
local Recipes = require "SecondNature/Map/Recipes"
local Vehicles = require "SecondNature/Map/Vehicles"
local Search = require "SecondNature/Map/Search"
local Query = require "SecondNature/Map/Query"
local Loot = require "SecondNature/Map/Loot"
local Restock = require "SecondNature/Map/Restock"
local World = require "SecondNature/Core/World/Buildings"
local Kinds = require "SecondNature/Map/Kinds"
local Names = require "SecondNature/Map/Names"
local Items = require "SecondNature/Map/Items"
local Options = require "SecondNature/Map/Options"
local Watch = require "SecondNature/Map/Watch"
local Game = require "SecondNature/Map/Game"
local Format = require "SecondNature/Map/Format"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Picked = require "SecondNature/Map/Picked"
local Why = require "SecondNature/Map/Why"
local Watched = require "SecondNature/Map/Watched"
local Gas = require "SecondNature/Map/Gas"
local Dusk = require "SecondNature/Map/Dusk"
local Guidance = require "SecondNature/Map/UI/Guidance"
local Navigate = require "SecondNature/Map/UI/Navigate"
local Actions = {}
local t = Words.t

local function ready() return Game.ready and Game.loaded end

-- A submenu worked out when pointed at is not worked out of an index being built: the entry gives no job then (Index.rebuild has
-- cancelled what was under way), and the core's menu asks again at the next pointing, of the new index.
local function whenIndexIdle(job)
    return function(ctx)
        if require("SecondNature/Map/Index").busy() then return nil end
        return job(ctx)
    end
end

-- The player an action is being run for (the context's `playerIndex`), so a question it asks is on that player's screen;
-- nil outside a run, where the player the adapter speaks to is used (Game.speaker).
local current = nil
-- Set with the seat, so what Game says above a head (Game.tell) goes to the player the action is run for.
local function setSeat(num) current = num Game.seatNum = num end
local function seat()
    if current ~= nil then return current end
    local body = Game.speaker()
    return body and body.num or nil
end

-- `fn` run later (a dialog's answer, a preview that finishes) is still for the player it was asked for.
local function keep(fn)
    if type(fn) ~= "function" then return fn end
    local mine = seat()
    return function(...)
        local before = current
        setSeat(mine)
        local ran, a, b, c = pcall(fn, ...)
        setSeat(before)
        if not ran then error(a, 0) end
        return a, b, c
    end
end

-- The questions of the module, positional as its code asks them: an intent for the log, the text, what to do on each
-- answer. The core's dialogs: nothing here pauses the game or touches its speed.
-- Text for an information row of a menu is broken into lines the menu has room for, in the font the game draws its context
-- menus in (the player's choice: Large, Small, or Medium by default): the widest line is 560 px, and less on a screen narrower
-- than 960 px (the screen less 400), so a menu with its margins fits the screen with room to be placed.
local function menuFont()
    local option = getCore():getOptionContextMenuFont()
    if option == "Large" then return UIFont.Large elseif option == "Small" then return UIFont.Small end
    return UIFont.Medium
end
local function menuLines(text) return Theme.wrap(text, math.min(560, getCore():getScreenWidth() - 400), menuFont()) end

local Ask = {}
function Ask.text(intent, title, default, fn, empty, longest)
    return Kit.ask({ intent = intent, module = "map", text = title, default = default or "", empty = empty, longest = longest or 200, player = seat(), ok = keep(fn) })
end
function Ask.tell(intent, text)
    return Kit.tell({ intent = intent, module = "map", text = text, player = seat() })
end
function Ask.confirm(intent, text, fn)
    return Kit.confirm({ intent = intent, module = "map", text = text, player = seat(), yes = keep(fn) })
end
function Ask.choose(intent, text, firstLabel, first, secondLabel, second)
    return Kit.choose({ intent = intent, module = "map", text = text, player = seat(),
        first = { label = firstLabel, run = keep(first) }, second = { label = secondLabel, run = keep(second) } })
end
Actions.ask = Ask

-- Traced actions ------------------------------------------------------------

-- What was pointed at, for the log: its kind and name, the road, the item, the container, the vehicle, the building and what is
-- remembered of it.
function Actions.describe(ctx)
    local out = { surface = ctx.surface, target = Targets.summary(ctx.target), road = ctx.road and ctx.road.street.name, item = ctx.group and ctx.group.name,
        x = ctx.x and math.floor(ctx.x), y = ctx.y and math.floor(ctx.y) }
    if ctx.container then out.container = Log.describe.container(ctx.container, ctx.player, 12) end
    if ctx.vehicle then out.vehicle = Log.describe.vehicle(ctx.vehicle) end
    if ctx.building then out.building = { id = ctx.building.id, title = Kinds.title(ctx.building) } end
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

-- An entry's run as one traced interaction, from any surface: the context before and after, and what came of it (a run returns
-- a note, or false and a reason). The menu guards the call; a trace a failure leaves open is closed by the guard.
local function traced(entry, run)
    return function(ctx)
        ctx = ctx or {}
        local before = current
        setSeat(ctx.playerIndex)
        local trace = log:begin(entry.id or "action", { ctx = Actions.describe(ctx) }, ctx.player)
        local ran, result, why = pcall(run, ctx)
        if not ran then
            -- The seat goes back before the failure reaches the menu's guard, which logs it and closes the trace.
            setSeat(before)
            error(result, 0)
        end
        local done = result ~= false
        trace:finish(done and (type(result) == "string" and result or "done") or (why or "nothing changed"),
            { ok = done, after = { ctx = Actions.describe(ctx), selection = Select.describe() } })
        setSeat(before)
        return result, why
    end
end

-- Every entry of `entries` (and, when its submenu is made, of that) runs as a traced action. Once for each entry: shared
-- entries and lists made again are not wrapped twice. Returns `entries`.
local function trace(entries)
    for _, entry in ipairs(entries) do
        if entry.run and not entry.traced then entry.run, entry.traced = traced(entry, entry.run), true end
        if entry.children and not entry.tracedChildren then
            local inner = entry.children
            entry.children = function(ctx, out)
                local list = inner(ctx, out)
                return list and trace(list) or list
            end
            entry.tracedChildren = true
        end
    end
    return entries
end
Actions.trace = trace
-- One entry, traced.
local function one(entry) trace({ entry }) return entry end

-- Opening menus ------------------------------------------------------------

-- A road menu has one owner: the displayed map. Charge the work to the
-- scheduler's first slice, as the map does for drawing. Yield after at most
-- four nearest-road steps even on a coarse clock. Keep the cursor, not a
-- queued front job that could monopolize the next tick.
local LOOK = "menu.road"
local function advance(job)
    local left, ok = 4, true
    Work.now(LOOK, function()
        left = left - 1
        return job.step() or left == 0
    end, nil, function() ok = false end)
    if Work.busy(LOOK) then Work.cancel(LOOK) end
    return ok
end

-- The game reuses the menu and even the option tables. Only our unique
-- entry, still the option's target, identifies this particular opening.
local function owns(r)
    for i, option in ipairs(r.menu.options) do
        if option.target == r.wait then r.slot = i return true end
    end
    return false
end

function Actions.cancelRoadMenu(focus)
    local r = Actions.roadWait
    if not r or (focus and focus ~= r.ctx.focus) then return end
    Actions.roadWait = nil
    if not owns(r) then return end
    Menu.remove(r.menu, r.slot)
    if #r.menu.options > 0 then Menu.resize(r.menu)
    elseif r.menu:isVisible() then
        -- closeAll returns controller focus to the origin; never take it
        -- back from a different panel that now owns it.
        local pad = JoypadState and JoypadState.players[r.ctx.playerIndex + 1]
        if pad and pad.focus ~= r.menu then r.menu:hideAndChildren() else r.menu:closeAll() end
    end
end

function Actions.tickRoadMenu()
    local r = Actions.roadWait
    if not r or r.frame == Work.frame then return true end
    local map, menu, num = r.map, r.menu, r.ctx.playerIndex
    if not owns(r) or not menu:isVisible() or menu ~= getPlayerContextMenu(num)
        or (r.pad and (not JoypadState or JoypadState.players[num + 1] ~= r.pad or r.pad.focus ~= menu))
        or ISWorldMap_instance ~= map or not map:isVisible() or map.playerNum ~= num or Select.characterOf(num) ~= r.viewer
        or map:getAbsoluteX() ~= r.x or map:getAbsoluteY() ~= r.y or map.width ~= r.w or map.height ~= r.h
        or not Options.get("search") or not Roads.ready or Roads.edges ~= r.edges
        or r.epoch ~= require("SecondNature/Map/Index").epoch or not r.current()
        or not advance(r.job) then return false end
    r.frame = Work.frame
    if r.job.hits then
        r.finish(r.job.hits[1])
        Actions.roadWait = nil
        Menu.remove(menu, r.slot)
        Menu.fill(menu, r.entries, r.ctx)
        Menu.resize(menu)
    end
    return true
end

-- A pin, a building or a small lookup still opens immediately. Never
-- replace an existing native menu: developers get our entries appended.
function Actions.roadMenu(map, sx, sy, r)
    Actions.cancelRoadMenu()
    local num = r.ctx.playerIndex
    local function show(entries)
        if not r.append then return Menu.open(num, entries, r.ctx, sx, sy) end
        local menu = getPlayerContextMenu(num)
        Menu.fill(menu, entries, r.ctx)
        return menu
    end
    if not r.job then return show(r.entries) end
    if not advance(r.job) then return end
    if r.job.hits then r.finish(r.job.hits[1]) return show(r.entries) end
    r.wait = { id = "looking", label = Theme.t("menuWorking"), info = true, icon = "info" }
    r.menu = show({ r.wait })
    if not r.menu or not owns(r) then return end
    local pad = JoypadState and JoypadState.players[num + 1]
    if not r.append and pad and pad.focus == r.menu then r.pad = pad end
    r.epoch = require("SecondNature/Map/Index").epoch
    r.frame, r.edges, r.viewer, r.map = Work.frame, Roads.edges, Select.characterOf(num), map
    r.x, r.y, r.w, r.h = map:getAbsoluteX(), map:getAbsoluteY(), map.width, map.height
    Actions.roadWait = r
    return r.menu
end

-- How many menus Actions.open has opened. The game's context menu is one object per player, filled again for every menu,
-- ours or not; each fill starts by emptying its `options`, so the number put in `options` is there only while that menu is
-- the one on screen.
Actions.opened = 0

-- Opens a menu of these entries at a screen position for `ctx.playerIndex` (else the player at the controls), traced, and
-- remembers which opening it was. With `above` the menu ends at that position instead of starting there. Returns the menu and
-- the number of the opening, or nil when nothing applies.
function Actions.open(entries, ctx, x, y, above)
    local request = {}
    for k, v in pairs(ctx or {}) do request[k] = v end
    request.module = "map"
    if request.playerIndex == nil then
        local body = Body.fromInput()
        request.playerIndex = body and body.num or nil
    end
    if request.playerIndex == nil then return nil end
    local menu = Menu.open(request.playerIndex, trace(entries), request, x, y, above)
    if not menu then return nil end
    Actions.opened = Actions.opened + 1
    Actions.last = menu
    menu.options.mapOpening = Actions.opened
    return menu, Actions.opened
end

-- Whether the menu opened last is still on screen (with its submenus).
function Actions.isOpen()
    local menu = Actions.last
    return menu ~= nil and menu:isVisible()
end

-- Whether the menu that was opening number `n` (Actions.opened just after it) is still on screen, and closes it if `close`, as
-- the game closes one (closeAll: its submenus too, and the controller's focus given back); any other menu is left alone.
function Actions.isOpenFrom(n, close)
    if n == nil or not Actions.isOpen() or Actions.last.options.mapOpening ~= n then return false end
    if close then Actions.last:closeAll() end
    return true
end

-- What a preview could not show, said to the player (defined with the previews).
local tellWhy

-- Going places -------------------------------------------------------------

-- The player who sets a route going is the one who follows it (Trip.playerNum), whoever started the game's session.
local function following(ctx)
    if ctx and ctx.playerIndex ~= nil then Trip.playerNum = ctx.playerIndex end
end

local goHere = { id = "go", icon = "map_arrowsoutheast", label = function(ctx) return t("go") end,
    when = function(ctx)
        if not ctx.target then return false, "no target" end
        if not ready() then return false, "index not ready" end
        if ctx.target.kind == "stop" then return false, "already a stop" end
        return true
    end,
    run = function(ctx) following(ctx) Route.goTo(ctx.target) if Actions.showTrip then Actions.showTrip() end return "to " .. ctx.target.name end }

local function addTo(target, where)
    local ok, why = Route.addStop(target, where)
    if not ok then if why == "full" then Game.tell("routeIsFull") end return false end
    if Actions.showTrip then Actions.showTrip() end
    return where
end
local STOP_ICON = { next = "map_arrownorth", best = "map_star", last = "map_arrowsouth" }
local function addStop(where)
    return { id = "stop." .. where, label = t("stop_" .. where), icon = STOP_ICON[where], run = function(ctx) return addTo(ctx.target, where) end }
end
local addStops = { id = "addStop", icon = "map_arrownortheast", label = function() return t("addStop") end,
    when = function(ctx)
        if not Route.exists() then return false, "no route" end
        if not ctx.target or ctx.target.kind == "stop" then return false, "already a stop" end
        return ready(), "index not ready"
    end,
    children = function() return { addStop("next"), addStop("best"), addStop("last") } end }

-- Saved places -------------------------------------------------------------

-- A change to a saved place: the player is told when it could not be written (it stays in memory and the next save round writes it again).
local function change(place, field, value, later)
    local ok, failed = Places.change(place, field, value, later)
    if not ok then Game.tell("saveFailed") end
    return ok, failed
end

local savePlace = { id = "save", icon = "map_star", label = function() return t("savePlace") end,
    when = function(ctx)
        if not ctx.target then return false, "no target" end
        if not Game.loaded then return false, "still loading" end
        if ctx.target.kind == "saved" then return false, "already saved" end
        return true
    end,
    run = function(ctx)
        local target = ctx.target
        Ask.text("place.save", t("savePlaceAsk"), target.kind ~= "point" and target.name or "", function(name)
            local place, saved = Places.add(name, target.x, target.y, target.z, target.kind == "building" and target.icon or "map_star")
            -- Kept in memory and written again by the next save round; the player is told it is not on disk yet.
            if not saved then Game.tell("saveFailed") end
            Select.target(Targets.saved(place))
        end)
        return "asked for a name"
    end }

local function placeChildren(ctx)
    local place = ctx.target.ref
    local icons, colors = {}, {}
    for _, icon in ipairs(Places.icons) do
        icons[#icons + 1] = { id = icon, icon = icon, label = t("icon_" .. icon), checked = function() return place.icon == icon end, run = function() change(place, "icon", icon) Select.refresh() end }
    end
    for _, color in ipairs(Places.colors) do
        colors[#colors + 1] = { id = color.id, label = t("color_" .. color.id), checked = function() return place.color == color.id end, run = function() change(place, "color", color.id) end }
    end
    return {
        { id = "rename", label = t("rename"), icon = "Item_Pencil", run = function()
            Ask.text("place.rename", t("rename"), place.name, function(name)
                local ok, failed = Places.change(place, "name", name)
                -- Said as it is: the place saved but not the collections that hold it, or not saved at all.
                if not ok and #failed == 1 and failed[1] == "collections" then Game.tell("collectionsNotSaved")
                elseif not ok then Game.tell("saveFailed") end
                Select.target(Targets.saved(place))
            end)
        end },
        { id = "note", label = t("placeNote"), icon = "map_book", run = function()
            Ask.text("place.note", t("placeNote"), place.note or "", function(text) change(place, "note", text) Select.target(Targets.saved(place)) end, true, 1000)
        end },
        { id = "tags", label = t("placeTags"), icon = "map_diamond", run = function()
            Ask.text("place.tags", t("placeTagsAsk"), table.concat(place.tags or {}, ", "), function(text)
                local tags = Places.tagsFrom(text)
                change(place, "tags", #tags > 0 and tags or nil)
                Select.refresh()
            end, true)
        end },
        { id = "folder", label = t("placeFolder"), icon = "map_tent", children = function()
            -- The two fixed choices first: a long list of folders goes on into the menu's "More", never pushing them there.
            local rows = {}
            rows[#rows + 1] = { id = "newFolder", label = t("placeNewFolder"), icon = "Item_Pencil", run = function()
                Ask.text("place.folder", t("placeNewFolder"), "", function(name) change(place, "folder", name) Select.refresh() end)
            end }
            rows[#rows + 1] = { id = "noFolder", label = t("placeNoFolder"), icon = "close", when = function() return place.folder ~= nil, "in no folder" end, run = function() change(place, "folder", nil) Select.refresh() end }
            for _, folder in ipairs(Places.folders()) do
                rows[#rows + 1] = { id = "folder." .. folder, label = folder, checked = function() return place.folder == folder end, run = function() change(place, "folder", folder) Select.refresh() end }
            end
            return rows
        end },
        { id = "floor", label = t("placeFloor"), icon = "map_ladder", children = function()
            local rows = {}
            for z = -2, 6 do
                local label = Words.floor(z, true)
                rows[#rows + 1] = { id = "z" .. z, label = label, checked = function() return (place.z or 0) == z end, run = function() change(place, "z", z) Select.target(Targets.saved(place)) end }
            end
            return rows
        end },
        { id = "hide", label = t("placeHide"), icon = "map_eye", checked = function() return place.hidden == true end, run = function() change(place, "hidden", not place.hidden or nil) end },
        { id = "icon", label = t("icon"), icon = "map_star", children = function() return icons end },
        { id = "color", label = t("color"), icon = "map_flower", children = function() return colors end },
        { id = "remove", label = t("removePlace"), icon = "close", run = function()
            Ask.confirm("place.remove", t("removeAsk", place.name), function()
                local removed, saved = Places.remove(place)
                if removed then
                    if not saved then Game.tell("saveFailed") end
                    Select.clear()
                end
            end)
            return "asked"
        end },
    }
end
-- The menu asks for an entry's label before it asks whether the entry applies, so a label worked out from what is pointed
-- at says nothing (rather than failing) where that is not there.
local editPlace = { id = "place", icon = function(ctx) return ctx.target and ctx.target.icon end, label = function(ctx) return ctx.target and ctx.target.name or "" end,
    when = function(ctx) return ctx.target ~= nil and ctx.target.kind == "saved", "not a saved place" end, children = placeChildren }

-- Buildings ----------------------------------------------------------------

local function buildingOf(ctx)
    local id = ctx.target and ctx.target.building
    return id and World.byId[id]
end

local function buildingChildren(ctx)
    local b = buildingOf(ctx)
    local state = Memory.building(b.id)
    return {
        { id = "open", label = t("openCard"), icon = "map_eye", run = function() Select.target(Targets.building(b)) end },
        -- What "2 of 5+, basement unread" in the card's header says in full.
        { id = "searchedWhy", info = true, icon = "info", label = function() return Actions.searchedWhy(b.id) end,
            when = function() return Actions.searchedWhy(b.id) ~= nil, "every container counted, none missing, or none counted yet" end },
        { id = "done", label = t("markDone"), icon = "map_checkmark", when = function() return not (state and state.done), "already marked" end,
            run = function() Memory.markBuilding(b.id, "done", true) Select.refresh() return "marked" end },
        { id = "undone", label = t("markNotDone"), icon = "map_x", when = function() return state ~= nil and state.done == true, "not marked" end,
            run = function() Memory.markBuilding(b.id, "done", nil) Select.refresh() return "cleared" end },
        savePlace,
    }
end
local aboutBuilding = { id = "building", icon = function(ctx) local b = buildingOf(ctx) return b and Kinds.icon(b) end,
    label = function(ctx) local b = buildingOf(ctx) return b and Kinds.title(b) or "" end,
    when = function(ctx)
        if not buildingOf(ctx) then return false, "not a building" end
        if ctx.target.kind == "saved" or ctx.target.kind == "stop" then return false, "has its own menu" end
        return true
    end,
    children = buildingChildren }

-- Nearest ------------------------------------------------------------------

local function nearestJob(ctx)
    local out, i, known = {}, 1, Game.discovered()
    return function()
        local category = Names.categories[i]
        if not category then return true end
        i = i + 1
        local found, distance = World.nearest(category.rooms, ctx.x, ctx.y, known)
        out[#out + 1] = { category = category, found = found, distance = distance }
        return false
    end, out
end
local function nearestChildren(_, answers)
    local rows = {}
    for _, answer in ipairs(answers) do
        local category, found = answer.category, answer.found
        rows[#rows + 1] = { id = category.id, icon = category.icon,
            label = found and (t("cat_" .. category.id) .. "  -  " .. Game.distance(answer.distance)) or t("cat_" .. category.id),
            when = function() return found ~= nil, "none discovered" end,
            run = function()
                Select.rooms(t("cat_" .. category.id), category.rooms, category.icon, nil, nil, nil)
                if Actions.centerOn then Actions.centerOn(found.cx, found.cy) end
                return Kinds.title(found)
            end }
    end
    return rows
end
local nearest = { id = "nearest", job = whenIndexIdle(nearestJob), icon = "map_question", label = function() return t("nearest") end,
    when = function(ctx)
        if not ready() then return false, "index not ready" end
        if ctx.target and ctx.target.kind ~= "point" and ctx.surface == "map" and ctx.target.kind ~= "building" then return false, "pointing at something" end
        return ctx.x ~= nil
    end,
    children = nearestChildren }

-- Roads --------------------------------------------------------------------

-- The first point of a part of a stretch, kept until the second is chosen or it is let go:
-- { key = the stretch, x, y }.
Actions.partFrom = nil
local function onThisStretch(pending, edge)
    if not pending then return false end
    local k = Roads.keyOf(edge)
    return pending.key.street == k.street and Geom.dist(pending.key.x, pending.key.y, k.x, k.y) < 3
end

-- The road a choice is about, for the question that comes before anything changes.
local function roadLabel(edge, id) return t("road_" .. id) .. "  -  " .. Actions.roadName(Roads.keyOf(edge)) end

-- Best remaining route via a stretch (PRD 8): the road goes on whichever leg costs least to
-- add it to, with the stop order kept or, when asked, first looked at again. What was worked
-- out beyond the road is said in the question, then applied only if the player says so.
function Actions.bestVia(edge, reorder)
    local _, heading, part = Route.roadChoice(edge)
    local street = Actions.roadName(Roads.keyOf(edge))
    local ok, why = Route.previewBestVia(edge, { heading = heading, part = part, reorder = reorder }, keep(function(p, problem)
        if not p then
            log:event("preview.not.shown", { label = "best via", why = problem })
            tellWhy(problem)
            return
        end
        local now, fromElsewhere = Actions.previewNow(p)
        local text = t(p.tried == 1 and "bestViaAskOne" or "bestViaAsk", street, p.stop.name, Game.distance(p.length), Game.distance(now), tostring(p.tried))
        -- Each sentence is its own line of the dialog (a full stop is not read as the end of one: "St." is in names).
        text = text .. "\n" .. (p.reordered and t("bestViaOrder") or t("bestViaKept"))
        if fromElsewhere then text = text .. "\n" .. fromElsewhere end
        if p.unsure then text = text .. "\n" .. t("previewUnsure") end
        Ask.confirm("route.preview", text, function() return Actions.installPreview("best via", p) end)
    end))
    return ok and "previewing" or false, why
end

-- Must use (either way, or heading one way, the whole stretch or a part of it), prefer,
-- avoid if possible, never, or no preference. Each replaces whatever was chosen for the
-- stretch before, and is shown before it changes the route.
local ROAD_ICON = { use = "map_lock", prefer = "map_heart", soft = "map_triangle", avoid = "map_x" }
local function roadChildren(ctx)
    local edge = ctx.road
    local choice, heading, part = Route.roadChoice(edge)
    local function option(id, value)
        return { id = id, label = t("road_" .. id), icon = ROAD_ICON[id], checked = function() return choice == value and heading == nil and part == nil end,
            run = function() return Actions.edit(roadLabel(edge, id), function() return Route.chooseRoad(edge, value) end) end }
    end
    local rows = { option("use", "use") }
    local h1, h2 = Route.headings(edge)
    for _, h in ipairs(h1 ~= h2 and { h1, h2 } or {}) do
        rows[#rows + 1] = { id = "use" .. h, label = t("road_heading", h), checked = function() return choice == "use" and heading == h and part == nil end,
            run = function() return Actions.edit(roadLabel(edge, "use") .. " " .. h, function() return Route.chooseRoad(edge, "use", h) end) end }
    end
    -- Only a part of the stretch: where it starts, then where it ends (the stretch has no
    -- junction inside, so only a driven part can be asked for; preferring or avoiding one
    -- stays with the whole stretch).
    rows[#rows + 1] = { id = "partNow", info = true, icon = "info", label = t("road_partNow"), when = function() return part ~= nil, "the whole stretch" end }
    rows[#rows + 1] = { id = "partStart", label = t("road_partStart"), icon = "map_arrowsoutheast", when = function() return ctx.x ~= nil, "no point" end, run = function()
        Actions.partFrom = { key = Roads.keyOf(edge), x = ctx.x, y = ctx.y }
        log:event("part.started", { road = Actions.partFrom.key, x = math.floor(ctx.x), y = math.floor(ctx.y) })
        Game.tell("partStarted")
        return "part starts here"
    end }
    local function partEnd(either)
        return function()
            local from = Actions.partFrom
            -- Said as one sentence: "Drive part of E Maple St, from the first point to here".
            local label = t(either and "road_partEitherAsk" or "road_partEndAsk", Actions.roadName(Roads.keyOf(edge)))
            return Actions.edit(label, function()
                local ok = Route.choosePart(edge, from.x, from.y, ctx.x, ctx.y, either)
                if not ok then Game.tell("partTooShort") end
                return ok
            end, function() Actions.partFrom = nil end)
        end
    end
    rows[#rows + 1] = { id = "partEnd", label = t("road_partEnd"), icon = "map_target", when = function() return onThisStretch(Actions.partFrom, edge), "no first point on this stretch" end, run = partEnd(false) }
    rows[#rows + 1] = { id = "partEither", label = t("road_partEither"), icon = "switch", when = function() return onThisStretch(Actions.partFrom, edge), "no first point on this stretch" end, run = partEnd(true) }
    rows[#rows + 1] = { id = "partForget", label = t("road_partForget"), icon = "close", when = function() return Actions.partFrom ~= nil, "no first point" end,
        run = function() Actions.partFrom = nil return "forgotten" end }
    rows[#rows + 1] = option("prefer", "prefer")
    rows[#rows + 1] = option("soft", "soft")
    rows[#rows + 1] = option("avoid", "avoid")
    rows[#rows + 1] = { id = "any", label = t("road_any"), icon = "back", when = function() return choice ~= nil, "no choice made" end,
        run = function() return Actions.edit(roadLabel(edge, "any"), function() return Route.chooseRoad(edge, nil) end) end }
    rows[#rows + 1] = { id = "best", label = t("road_best"), icon = "map_star", when = function() return #Route.pending() > 0, "no stops to reach" end, children = function()
        return { { id = "bestKeep", label = t("road_bestKeep"), run = function() return Actions.bestVia(edge, false) end },
            { id = "bestOrder", label = t("road_bestOrder"), when = function() return #Route.pending() >= 3, "fewer than three stops" end, run = function() return Actions.bestVia(edge, true) end } }
    end }
    -- Only the way to a road chosen for a leg: the road and all after it are kept.
    rows[#rows + 1] = { id = "wayIn", label = t("road_wayIn"), icon = "map_door", when = function() return Route.roadApproachApplies(edge) end, run = function()
        -- What the way kept is said when it is worked out (Route.onEntry), which may be at once
        -- or later, and says the way failed instead if it did.
        Actions.entryStreet = Actions.roadName(Roads.keyOf(edge))
        local ok, info = Route.recalculateRoadApproach(edge)
        if not ok then Actions.entryStreet = nil return false, info end
        if info.whole then
            -- The whole leg is worked out, not a way: nothing is kept to say.
            Actions.entryStreet = nil
            if info.blocked then Game.tell("approachBlocked")
            elseif info.rules then Game.tell("keptNotUnderRules")
            else Game.tell("entryWhole") end
        end
        return info.whole and "whole leg" or "way to the road"
    end }
    return rows
end
local road = { id = "road", icon = "map_tire", label = function(ctx) return ctx.road and ctx.road.street.name or "" end,
    when = function(ctx)
        if not ctx.road then return false, "not on a road" end
        if not Route.exists() then return false, "no route" end
        return true
    end,
    children = roadChildren }

-- Stops --------------------------------------------------------------------

local function stopChildren(ctx)
    local stop = ctx.target.ref
    local i, n = Route.indexOf(stop), Route.plan and #Route.plan.stops or 0
    local first = Route.nextStop()
    return {
        { id = "first", label = t("stopFirst"), icon = "map_arrownorth", when = function() return not stop.done and first ~= nil and first.id ~= stop.id, "already next" end,
            run = function() return Actions.moveStop(stop, Route.indexOf(first)) end },
        { id = "up", label = t("stopUp"), icon = "up", when = function() return i ~= nil and i > 1, "first" end, run = function() return Actions.moveStop(stop, (Route.indexOf(stop) or 0) - 1) end },
        { id = "down", label = t("stopDown"), icon = "down", when = function() return i ~= nil and i < n, "last" end, run = function() return Actions.moveStop(stop, (Route.indexOf(stop) or 0) + 1) end },
        { id = "done", label = t("stopDone"), icon = "map_checkmark", when = function() return not stop.done, "already reached" end, run = function() return Route.setDone(stop, true) end },
        { id = "reopen", label = t("stopReopen"), icon = "back", when = function() return stop.done == true, "not reached" end, run = function()
            local ok, why = Route.setDone(stop, false)
            if not ok and why == "after" then Game.tell("stopOrderRule") end
            return ok, why
        end },
        { id = "lock", label = t("stopLock"), icon = "lock", checked = function() return stop.locked == true end, when = function() return not stop.back, "the way back is always last" end,
            run = function() return Actions.edit(t("stopLock") .. " " .. stop.name, function() return Route.setRule(stop, "locked", not stop.locked) end) end },
        { id = "optional", label = t("stopOptional"), icon = "map_question", checked = function() return stop.optional == true end,
            run = function() return Actions.edit(t("stopOptional") .. " " .. stop.name, function() return Route.setRule(stop, "optional", not stop.optional) end) end },
        { id = "after", label = t("stopAfter"), icon = "map_arrowwest", when = function() return n > 1 and not stop.done, "nothing to come after" end, children = function()
            local rows = { { id = "any", label = t("stopAfterAny"), checked = function() return stop.after == nil end,
                run = function() return Actions.edit(t("stopAfter") .. " " .. stop.name, function() return Route.setRule(stop, "after", nil) end) end } }
            for _, other in ipairs(Route.plan.stops) do
                if other.id ~= stop.id and not other.back then
                    rows[#rows + 1] = { id = "after" .. other.id, label = other.name, checked = function() return stop.after == other.id end,
                        run = function()
                            return Actions.edit(t("stopAfter") .. " " .. stop.name .. ": " .. other.name, function() return Route.setRule(stop, "after", other.id) end)
                        end }
                end
            end
            return rows
        end },
        { id = "floor", label = t("stopFloor"), icon = "map_ladder", children = function()
            -- Not known: reached on any floor. A floor chosen: reached only there.
            local rows = { { id = "zAny", label = t("floorAny"), checked = function() return stop.z == nil end,
                run = function() return Actions.edit(t("stopFloor") .. " " .. stop.name, function() return Route.setRule(stop, "z", nil) end) end } }
            for z = -2, 6 do
                local label = Words.floor(z, true)
                rows[#rows + 1] = { id = "z" .. z, label = label, checked = function() return stop.z == z end,
                    run = function() return Actions.edit(t("stopFloor") .. " " .. stop.name .. ": " .. label, function() return Route.setRule(stop, "z", z) end) end }
            end
            return rows
        end },
        { id = "recalc", label = t("stopRecalc"), icon = "switch", when = function() return not stop.done, "already reached" end, run = function() return Route.recalculate(stop, false) end },
        { id = "recalcOn", label = t("stopRecalcOn"), icon = "map_gears", when = function() return not stop.done, "already reached" end, run = function() return Route.recalculate(stop, true) end },
        { id = "recalcApproach", label = t("stopRecalcApproach"), icon = "map_steeringwheel", when = function() return not stop.done, "already reached" end, run = function()
            -- What the way in kept is said when it is worked out (Route.onApproach): said before,
            -- it could claim a kept road that the job then had to give up.
            -- The job can finish inside the call (Work.now's first milliseconds): then its
            -- outcome is held (approachDone) and said here, once the street is known.
            Actions.approachStreet, Actions.approachDone = nil, nil
            Actions.approachWaiting = true
            local ok, info = Route.recalculateApproach(stop)
            Actions.approachWaiting = nil
            if not ok then Actions.approachDone = nil return false, "no leg to work out" end
            if info.blocked then Game.tell("approachBlocked")
            elseif info.rules then Game.tell("keptNotUnderRules")
            elseif info.whole then Game.tell("approachWhole")
            else
                local street = info.street and Game.known(stop.x, stop.y) and info.street or t("theRoad")
                if Actions.approachDone == "kept" then Game.tell("approachKept", street)
                elseif Actions.approachDone == nil then Actions.approachStreet = street end
            end
            Actions.approachDone = nil
            return info.whole and "whole leg" or "approach only"
        end },
        { id = "dwell", label = t("stopDwell"), icon = "map_tent", children = function()
            local label = t("stopDwell") .. " " .. stop.name
            local rows = { { id = "none", label = t("stopDwellNone"), checked = function() return not stop.dwell end, run = function() return Actions.edit(label, function() return Route.setRule(stop, "dwell", nil) end) end } }
            for _, m in ipairs({ 5, 15, 30, 60 }) do
                rows[#rows + 1] = { id = "m" .. m, label = t("stopDwellMinutes", tostring(m)), checked = function() return stop.dwell == m end, run = function() return Actions.edit(label, function() return Route.setRule(stop, "dwell", m) end) end }
            end
            return rows
        end },
        { id = "approachClear", label = t("stopApproachClear"), icon = "map_x", when = function() return stop.approach ~= nil, "no other place set" end,
            run = function() return Actions.edit(t("stopApproachClear") .. " " .. stop.name, function() return Route.setRule(stop, "approach", nil) end) end },
        { id = "remove", label = t("stopRemove"), icon = "close", run = function() return Actions.edit(t("stopRemove") .. " " .. stop.name, function() return Route.removeStop(stop) end) end },
    }
end

-- A change to the whole order, worked out first and shown as before and after; it is put
-- in place only if the player says so and the route has not changed meanwhile.
-- What a preview could not show, said to the player.
tellWhy = function(problem)
    if problem == "changed" then Game.tell("previewStale")
    elseif problem == "after" then Game.tell("stopOrderRule")
    elseif problem == "locked" then Game.tell("stopLocked")
    elseif problem == "nowhere" then Game.tell("bestViaNowhere")
    elseif problem == "superseded" then return
    elseif problem == "same" then Game.tell("orderSame")
    elseif problem == "few" then Game.tell("orderFew")
    elseif problem == "full" then Game.tell("routeIsFull")
    else Game.tell("searchFailed") end
end

-- Puts a preview in place (Route.apply): exactly the one the player approved, its legs, refused only when the route
-- itself changed since. The outcome is logged, a refusal with its reason. Returns whether it was applied. (A player
-- who has moved since is handled as any movement is: by the trip's reroute.)
function Actions.installPreview(label, p)
    local applied, why = Route.apply(p)
    if not applied then
        if why == "changed" or why == "gone" then Game.tell("previewStale") end
        log:event("preview.not.applied", { label = label, why = why })
        return false
    end
    return true
end

-- What a question sets the new length against: the length of the route from where it was worked out (`p.before`), or,
-- where the length shown is not that (the legs on screen were worked out from another place), the length shown, with a
-- sentence that says so. Both preview questions, and Best via, use it.
function Actions.previewNow(p)
    -- Like with like: the length shown while following (Trip's remaining) leaves out the way from the player to the road, which
    -- `before` counts; compared without it.
    local like = p.before
    if p.shownRemaining then like = p.before - (p.beforeStartGap or 0) end
    if p.shown and math.abs(p.shown - like) > 1 then return p.shown, t("previewFromHere") end
    return p.before, nil
end

-- `start(done)` begins a preview (Route.preview, Route.previewOrder); default: `change`
-- tried on a copy. `edit`, for a change to one row, road or area rather than to the whole
-- order (PRD 8, NAV-15): such a change is put in place at once when it moves nothing on the
-- road and nothing in the order (a lock, a floor, a stay, a rule the order already keeps),
-- and is otherwise shown first as the new length against the old, with the stops reordered
-- if it does that. `edit.after` runs once it has been applied.
local function previewing(label, change, adding, start, edit)
    start = start or function(done) return Route.preview(change, done) end
    local function apply(p)
        local applied = Actions.installPreview(label, p)
        if applied and edit and edit.after then edit.after() end
        return applied
    end
    local ok, why = start(keep(function(p, problem)
        if not p then
            log:event("preview.not.shown", { label = label, why = problem })
            tellWhy(problem)
            return
        end
        -- Nothing the router reads depends on it (a lock, a stay, a floor, notes): applied, and the legs on screen are kept.
        if edit and p.unchanged then
            local applied = apply(p)
            log:event(applied and "edit applied without a preview" or "edit not applied", { label = label, why = "no leg or order depends on it", applied = applied and true or false })
            return
        end
        -- An area added for which the router, asked again for each leg on screen with the inputs it was made from, gives the same
        -- legs (Route.preview, p.far): applied, the legs on screen kept exactly, and said so, which is the router's own answer.
        if edit and p.far then
            local applied = apply(p)
            log:event(applied and "edit applied without a preview" or "edit not applied", { label = label, why = "the router gives the same legs", legs = #Route.legs, applied = applied and true or false })
            if applied then Game.tell("editNoChange", label) end
            return
        end
        -- An edit of weights (the Turns menu, `edit.sameRoad`) after which every leg goes the same way as the one on screen
        -- (Route.preview compared them, `p.sameRoad`): nothing on the road to ask about, so applied, one undo, and said so.
        if edit and edit.sameRoad and p.sameRoad then
            local applied = apply(p)
            log:event(applied and "edit applied without a preview" or "edit not applied", { label = label, why = "every leg goes the same way", legs = #p.legs, applied = applied and true or false })
            if applied then Game.tell("editNoChange", label) end
            return
        end
        local now, fromElsewhere = Actions.previewNow(p)
        local shorter = p.length < now - 0.5
        local text = shorter and t("previewAsk", label, Game.distance(p.length), Game.distance(now)) or t("previewSame", label, Game.distance(p.length), Game.distance(now))
        if edit then
            text = t("editAsk", label, Game.distance(p.length), Game.distance(now))
            if p.reordered then text = text .. "\n" .. t("editReordered") end
        end
        if fromElsewhere then text = text .. "\n" .. fromElsewhere end
        -- A leg this change leaves without a road is said first: a shorter straight line is
        -- not a better route.
        local broke
        if p.broke then
            local b = p.broke[1]
            local reason
            if b.why == "the chosen road cannot be reached" then reason = t("brokeChosen")
            elseif b.why == "no connected road" then reason = t("brokeNoWay")
            elseif b.why == "avoided roads" then reason = t("brokeAvoided")
            elseif b.why == "inside a no-go area" then reason = t("brokeArea")
            elseif b.why == "roads not ready" then reason = t("brokeNotReady")
            elseif b.why == "no route under turn rules" then reason = t("brokeTurns")
            else reason = t("brokeNoRoad") end
            broke = #p.broke == 1 and t("brokeAsk", b.stop or "?", reason) or t("brokeAskMany", b.stop or "?", reason, tostring(#p.broke))
            log:event("preview.leaves.a.leg.without.a.road", { label = label, legs = #p.broke, why = b.why, stop = b.stop })
        end
        -- A stop added: how much longer, by road, and in time.
        if adding then
            local extra = math.max(0, p.length - p.before)
            -- The time is what the header's expected time grows by (the legs' own roads and turns), not the
            -- extra distance at one pace.
            local seconds = Route.previewSeconds(p)
            if p.straight then text = t("detourAskStraight", label, Game.distance(extra), Format.duration(seconds))
            else text = t("detourAsk", label, Game.distance(extra), Format.duration(seconds)) end
            -- Where the comparison was made from is said as it is for the other questions.
            if fromElsewhere then text = text .. "\n" .. fromElsewhere end
        end
        -- What it is compared with was still being worked out: said, not passed off as known.
        if p.unsure then text = text .. "\n" .. t("previewUnsure") end
        -- The warning stays first whatever the question became (a stop added replaces the question, not the warning).
        if broke then text = broke .. "\n" .. text end
        Ask.confirm("route.preview", text, function() return apply(p) end)
    end))
    if not ok and why == "after" then Game.tell("stopOrderRule") end
    return ok and "previewing" or false, why
end

-- `ctx` (optional, a menu's context, for a caller that is not an action's run) names the player the question is for.
function Actions.preview(label, change, adding, start, edit, ctx)
    local before = current
    if ctx and ctx.playerIndex ~= nil then setSeat(ctx.playerIndex) end
    local ok, why = previewing(label, change, adding, start, edit)
    setSeat(before)
    return ok, why
end

-- One edit of a row, road or area: a change run on a copy, applied at once if it moves
-- nothing, else shown first (Actions.preview). Returns what a menu entry returns.
function Actions.edit(label, change, after, ctx)
    return Actions.preview(label, change, false, nil, { after = after }, ctx)
end

-- A way in worked out again that found nothing from the road kept: said, since the leg
-- then had to be worked out whole (Route.recalculateApproach). Put in as Route.onApproach by Actions.install.
local function onApproach(stop, failed)
    if failed then
        if failed == Route.WHOLE_FOR_RULES then Game.tell("keptNotUnderRules") else Game.tell("approachFailed") end
        if Actions.approachWaiting then Actions.approachDone = "failed" end
    elseif Actions.approachStreet then Game.tell("approachKept", Actions.approachStreet)
    elseif Actions.approachWaiting then Actions.approachDone = "kept" end
    Actions.approachStreet = nil
end

-- The same for the way to a chosen road (Route.recalculateRoadApproach).
local function onEntry(_, failed)
    if failed == Route.WHOLE_FOR_RULES then Game.tell("keptNotUnderRules")
    elseif failed then Game.tell("entryFailed")
    elseif Actions.entryStreet then Game.tell("entryKept", Actions.entryStreet) end
    Actions.entryStreet = nil
end

-- Moves a stop, saying why when the order rules refuse it.
function Actions.moveStop(stop, to)
    -- A menu left open while the route was replaced names a stop that is not in this plan any more.
    if not Route.indexOf(stop) then return false, "gone" end
    local ok, why = Route.moveStop(stop, to)
    if not ok and why == "locked" then Game.tell("stopLocked") elseif not ok and why == "after" then Game.tell("stopOrderRule") end
    return ok, why
end

-- On the map: circles to keep out of, never or if possible, and taking them away.
local function areaChildren(hard)
    return function(ctx)
        local rows = {}
        for _, r in ipairs({ 25, 50, 100, 200 }) do
            rows[#rows + 1] = { id = "r" .. r, label = t("areaRadius", Game.distance(r)), run = function()
                return Actions.edit(t(hard and "areaHard" or "areaSoft") .. " " .. t("areaRadius", Game.distance(r)), function() return Route.addArea(ctx.target.x, ctx.target.y, r, hard) end)
            end }
        end
        return rows
    end
end
local function areaWhen(ctx)
    if not ctx.target or ctx.target.kind ~= "point" then return false, "not a point" end
    if not Route.exists() then return false, "no route" end
    return true
end
local areaSoft = { id = "areaSoft", icon = "map_triangle", label = function() return t("areaSoft") end, when = areaWhen, children = areaChildren(false) }
local areaHard = { id = "areaHard", icon = "map_x", label = function() return t("areaHard") end, when = areaWhen, children = areaChildren(true) }
local areaRemove = { id = "areaRemove", icon = "close", label = function() return t("areaRemove") end,
    when = function(ctx) return ctx.x ~= nil and #Route.areasAt(ctx.x, ctx.y) > 0, "no area here" end,
    run = function(ctx)
        local areas = Route.areasAt(ctx.x, ctx.y)
        -- All of them in one change: one look at what it does, one undo.
        return Actions.edit(t("areaRemove"), function()
            local n = 0
            for _, a in ipairs(areas) do if Route.removeArea(a) then n = n + 1 end end
            return n > 0
        end)
    end }
Actions.areaRemove = areaRemove

-- On the map: where a vehicle should be left for one of the stops.
local approach = { id = "approach", icon = "map_steeringwheel", label = function() return t("stopApproach") end,
    when = function(ctx)
        if not ctx.target or ctx.target.kind ~= "point" then return false, "not a point" end
        if #Route.pending() == 0 then return false, "no stops" end
        return true
    end,
    children = function(ctx)
        local rows = {}
        for _, stop in ipairs(Route.pending()) do
            rows[#rows + 1] = { id = "for" .. stop.id, label = stop.name, run = function()
                -- What it does to the route is shown first, like other changes to it.
                return Actions.preview(t("stopApproach") .. " " .. stop.name, function()
                    return Route.setRule(stop, "approach", { x = math.floor(ctx.target.x), y = math.floor(ctx.target.y) })
                end)
            end }
        end
        return rows
    end }
local stopMenu = { id = "stopMenu", icon = "map_o", label = function(ctx) return ctx.target and ctx.target.name or "" end,
    when = function(ctx) return ctx.target ~= nil and ctx.target.kind == "stop", "not a stop" end, children = stopChildren }

-- The route ----------------------------------------------------------------

local function objective(id)
    return { id = id, label = t("obj_" .. id), checked = function() return (Route.plan and Route.plan.objective or Route.objective) == id end, run = function() Route.setObjective(id) return id end }
end

-- The route's turn rules (NAV-23): how much the turns a way takes weigh, from the choices in Route.TURN_COSTS, and whether
-- it may turn round at a junction. Weights the player picks, not measured delays (the first row says so). Each is an edit
-- of the plan, shown first when it moves the road (Actions.edit); once made, it is also what a new plan starts with.
local TURN_LEVELS = { "off", "some", "strong" }
local function turnLevel(turns)
    for _, id in ipairs(TURN_LEVELS) do
        local same = true
        for k, v in pairs(Route.TURN_COSTS[id]) do if turns[k] ~= v then same = false end end
        if same then return id end
    end
    return nil
end
-- `planOnly`: the change is for this route alone (a way out of a conflict, said "on this route"), not also what a new plan
-- starts with, as a choice in the Turns menu is.
local function editTurns(label, change, planOnly)
    local function edit()
        -- The plan's rules with one choice changed (on the preview's copy).
        local now = Route.planTurns()
        change(now)
        return Route.setTurns(now)
    end
    local function after()
        if planOnly then return end
        Route.turns = Route.planTurns() or Route.turns
        Route.dirty = true
    end
    -- Rules that cannot be read (a saved route's, kept as they were) leave nothing to compare with: the choice replaces them
    -- whole, at once, one undo, and that is said (the route was not worked out until now).
    local readable, bad = Route.planTurns()
    if not readable then
        local now = Roads.checkTurns(nil)
        change(now)
        local ok = Route.setTurns(now)
        log:event(ok and "turn rules replaced" or "turn rules not replaced", { label = label, why = bad })
        if not ok then return false end
        after()
        Game.tell("turnsReplaced", label)
        return true
    end
    -- Asked about only when the road moves: weights that leave every leg the same way are applied at once.
    return Actions.preview(label, nil, false, function(done) return Route.preview(edit, done, nil, { sameRoad = true }) end, { after = after, sameRoad = true })
end
-- A route that is not worked out because its turn rules cannot be read is said once (Route.calculate): the way out is a
-- choice in its Turns menu, which replaces them.
local function onRefuse(why) Game.tell("turnsUnreadable") end

-- The ways out of a leg that has no way only because turning back along a road at a junction is refused (NAV-19: nothing
-- gives way by itself): allow it for this route, or let go of a road chosen for the stop. Each is an edit with its preview.
function Actions.turnWaysOut(stop)
    local rows = { { id = "allowUturn", label = t("turnConflictAllow"), icon = "switch", when = function()
            local now = Route.planTurns()
            return now ~= nil and now.noUturn, "U-turns are allowed"
        end, run = function() return editTurns(t("turnConflictAllow"), function(turns) turns.noUturn = false end, true) end } }
    for _, v in ipairs(Route.plan and Route.plan.vias or {}) do
        if v.stop == stop.id then
            rows[#rows + 1] = { id = "drop" .. #rows, label = t("conflictDrop", Actions.roadName(v.key)), run = function()
                return Actions.edit(t("conflictDrop", Actions.roadName(v.key)), function() return Route.dropRoad(v.key) end)
            end }
        end
    end
    return trace(rows)
end
local function turnChildren()
    -- What the weights are, a sentence broken to fit (a menu row has one line); first, rules saved with the route that cannot
    -- be read, which any choice below replaces.
    local rows = {}
    local readable = Route.planTurns()
    if not readable then
        for _, piece in ipairs(menuLines(t("turnsUnreadableRow"))) do rows[#rows + 1] = { id = "turnsBad" .. tostring(#rows), info = true, label = piece } end
    end
    for _, piece in ipairs(menuLines(t("turnsAbout"))) do rows[#rows + 1] = { id = "turnsAbout" .. tostring(#rows), info = true, label = piece } end
    for _, id in ipairs(TURN_LEVELS) do
        local costs = Route.TURN_COSTS[id]
        local label = t("turnsOff")
        if id == "some" then label = t("turns_some", tostring(costs.turn), tostring(costs.uturn))
        elseif id == "strong" then label = t("turns_strong", tostring(costs.turn), tostring(costs.uturn)) end
        rows[#rows + 1] = { id = "turns." .. id, label = label,
            checked = function() local now = Route.planTurns() return now ~= nil and turnLevel(now) == id end,
            run = function() return editTurns(label, function(turns) Tables.assign(turns, costs) end) end }
    end
    for _, ban in ipairs({ false, true }) do
        local label = ban and t("turnsUturnBan") or t("turnsUturnAllow")
        rows[#rows + 1] = { id = ban and "uturn.ban" or "uturn.allow", label = label,
            checked = function() local now = Route.planTurns() return now ~= nil and now.noUturn == ban end,
            run = function() return editTurns(label, function(turns) turns.noUturn = ban end) end }
    end
    return trace(rows)
end
-- The Turns menu's rows, for the route panel's row of rules that cannot be read too (Navigate.unreadableRow).
Actions.turnChildren = turnChildren
local function savedRoutes()
    local rows = {}
    for _, saved in ipairs(Places.routes) do
        rows[#rows + 1] = { id = "saved." .. saved.name, label = saved.name .. "  (" .. tostring(#saved.stops) .. ")", children = function()
            return Actions.savedRouteMenu(saved)
        end }
    end
    return rows
end
-- What loading a route did to its order, said once: moved stops, a rule left broken.
function Actions.tellRepair()
    if (Route.lastRepair or 0) > 0 then Game.tell("orderRepaired") end
    if Route.lastRepairKept == false then Game.tell("orderNotKept") end
end

-- A saved route: trips on it, and keeping it.
function Actions.savedRouteMenu(saved)
    local function show()
        Actions.tellRepair()
        if Actions.showTrip then Actions.showTrip() end
    end
    local progress = Places.progress[saved.name]
    local reached = 0
    if progress then reached = #progress.done + #progress.skipped end
    return trace {
                { id = "load", label = t("routeNewTrip"), icon = "map_arrowsoutheast", run = function(ctx) following(ctx) Route.load(saved) show() return saved.name end },
                { id = "resume", label = t("routeResume", tostring(reached), tostring(#saved.stops)), icon = "walk", when = function() return progress ~= nil, "no trip to take up" end,
                    run = function(ctx) following(ctx) Route.load(saved, { resume = progress }) show() return saved.name end },
                { id = "from", label = t("routeFrom"), icon = "map_arrownortheast", when = function() return #saved.stops > 1, "one stop" end, children = function()
                    local inner = {}
                    for _, s in ipairs(saved.stops) do
                        if not s.back then inner[#inner + 1] = { id = "from" .. s.id, label = s.name, run = function(ctx) following(ctx) Route.load(saved, { from = s.id }) show() return s.name end } end
                    end
                    return inner
                end },
                { id = "rename", label = t("routeRename"), icon = "Item_Pencil", run = function()
                    Ask.text("route.rename", t("routeRenameAsk"), saved.name, function(name)
                        local ok, why = Places.renameRoute(saved.name, name)
                        if not ok and why == "taken" then Game.tell("nameTaken") elseif not ok then Game.tell("saveFailed") end
                    end)
                    return "asked"
                end },
                { id = "duplicate", label = t("routeDuplicate"), icon = "map_columns", run = function() local name = Places.duplicateRoute(saved.name) if not name then Game.tell("saveFailed") end return name end },
                { id = "tags", label = t("routeTags"), icon = "map_diamond", run = function()
                    Ask.text("route.tags", t("routeTagsAsk"), table.concat(saved.tags or {}, ", "), function(text)
                        if not Places.tagRoute(saved.name, Places.tagsFrom(text)) then Game.tell("saveFailed") end
                    end, true)
                    return "asked"
                end },
                { id = "delete", label = t("routeDelete"), icon = "close", run = function()
                    Ask.confirm("route.delete", t("removeAsk", saved.name), function()
                        local removed, wrote = Places.removeRoute(saved.name)
                        if removed and not wrote then Game.tell("saveFailed") end
                    end)
                    return "asked"
                end },
    }
end
local function pendingCount() return #Route.pending() end
-- Road choices that match nothing on this map, each with a way to let go of it.
-- A street that has not been discovered is not named here either.
function Actions.roadName(key) return key.street and Game.known(key.x, key.y) and key.street or t("theRoad") end
Actions.lostRoads = function()
    local rows = {}
    for i, key in ipairs(Route.lostRoads()) do
        rows[#rows + 1] = { id = "lost" .. tostring(i), label = t("roadForget", Actions.roadName(key)), run = function()
            return Actions.edit(t("roadForget", Actions.roadName(key)), function() return Route.dropRoad(key) end)
        end }
    end
    return trace(rows)
end
-- Fuel and light on the route ---------------------------------------------

-- Gas stations along the way (offered when the vehicle may not reach the end or it is unsure):
-- stations of the kind the game names for one, near the route still to go (not road already
-- driven), nearest along it first, how far along each is against what the tank reaches, and what is
-- known of their pumps (Gas); each can be added as a stop the way any place is. The answer is for
-- the route as it was when it began: if the route changed since, it is not shown; it is moved on to
-- where the player has got to and the tank as it is now when it is.
local function currentReach(player)
    local a = player and Vehicles.assess(Body.of(player), Vehicles.tilesToGo())
    return a and a.reach or nil
end
local function gasJob(ctx) return Gas.job(Game.discovered()) end
-- One line of an information row is as long as the menu allows: a sentence is broken to fit, measured in the font the
-- game draws the menu in (menuLines).
local function infoRows(prefix, text, rows)
    for _, piece in ipairs(menuLines(text)) do rows[#rows + 1] = { id = prefix .. tostring(#rows), info = true, label = piece } end
end
-- The full sentences behind a row's short tag, as the rows of a menu (Rows `explain`).
function Actions.explainActions(sentences)
    local rows = {}
    for _, text in ipairs(sentences or {}) do infoRows("explain", text, rows) end
    return rows
end
local function gasChildren(ctx, out)
    local rows, logged = {}, {}
    local ok, why = Gas.publish(out, currentReach(ctx.player))
    if not ok then
        log:event("vehicle", { what = "gas stations along the route", withheld = why == "working" and "a leg of the route is still being worked out" or "the route changed while they were looked for", restarts = out.restarts })
        if why == "working" then return { { id = why, info = true, icon = "info", label = t("gasWorking") } } end
        return { { id = why, info = true, icon = "info", label = t("gasStale") } }
    end
    for i, station in ipairs(out.list) do
        local target = Targets.building(station.building)
        local count = Gas.count(station)
        logged[i] = { name = target.name, id = station.building.id, off = Num.round(station.off), ahead = Num.round(station.ahead), past = station.past, loaded = station.loaded, squares = station.squares,
            skipped = station.skipped, pumps = count.pumps, fuel = count.fuel, empty = count.empty, unknown = count.unknown }
        -- The row says which, how far ahead and whether the tank reaches; how far off the route and what is
        -- known of the pumps are information rows inside it.
        local choices = {}
        infoRows("off", t("gasOff", Game.distance(station.off)), choices)
        infoRows("pumps", Gas.pumpsText(station, t), choices)
        choices[#choices + 1] = { id = "show", label = t("gasShow"), icon = "map_eye", run = function() if Actions.centerOn then Actions.centerOn(target.x, target.y) end return "shown" end }
        for _, where in ipairs({ "best", "next", "last" }) do
            choices[#choices + 1] = { id = "stop." .. where, label = t("gasAdd", t("stop_" .. where)), icon = STOP_ICON[where], run = function() return addTo(target, where) end }
        end
        rows[#rows + 1] = { id = "gas" .. tostring(i), icon = target.icon, label = t("gasRow", target.name, Gas.aheadText(station, t, Game.distance)),
            children = function() return choices end }
    end
    -- Stations in places the player has not discovered are not offered, and said so, the way the
    -- search says "more in places you haven't discovered"; with none of the rest, that is why the list is empty.
    local hidden = out.hidden or 0
    if #rows == 0 then
        if hidden > 0 then infoRows("none", t("gasNoneUnseen", tostring(hidden), Game.distance(Gas.REACH)), rows)
        else rows[1] = { id = "none", info = true, icon = "info", label = t("gasNone", Game.distance(Gas.REACH)) } end
    elseif hidden > 0 then rows[#rows + 1] = { id = "hidden", info = true, label = t("unexploredMore", tostring(hidden)) } end
    infoRows("note", t("gasNote"), rows)
    log:event("vehicle", { what = "gas stations along the route", found = out.found, listed = #out.list, behind = out.behind, hidden = hidden, restarts = out.restarts, reach = Gas.REACH, stations = logged,
        why = "stations are buildings with a gas station room, measured against the route still to go and left out when behind; those in places not discovered are counted, not offered; a pump's fuel is known only where its level is kept, never asked for" })
    return rows
end
local gasStations = { id = "gas", job = whenIndexIdle(gasJob), icon = "map_fuel", label = function() return t("gasAlong") end,
    when = function(ctx)
        if not Route.exists() or #Route.pending() == 0 then return false, "no route to go" end
        local player = ctx.player
        local a = player and Vehicles.assess(Body.of(player), Vehicles.tilesToGo())
        if not a then return false, "not in a vehicle" end
        if a.state ~= "short" and a.state ~= "unsure" then return false, "fuel: " .. a.state end
        return ready(), "index not ready"
    end,
    children = gasChildren }

-- What the fuel and the light on the route rest on, one sentence a row (the room a menu row has is
-- one line, so a sentence is broken to fit).
local function aboutChildren(ctx)
    local rows = {}
    local function say(lines)
        for _, line in ipairs(lines) do
            for _, piece in ipairs(menuLines(line)) do rows[#rows + 1] = { id = "about" .. tostring(#rows), info = true, label = piece } end
        end
    end
    local a, fuel = Navigate.fuel(ctx.player)
    if fuel then say(fuel.why) else say({ t("fuelNoVehicle") }) end
    local etas = Route.etas(Trip.view and Trip.view.remaining or nil, nil)
    local day = Dusk.env.read()
    local dusk = Dusk.stops(etas, require("SecondNature/Map/Travel").interval)
    say(Dusk.why(day, dusk[#dusk] or nil, t))
    return rows
end
local fuelAbout = { id = "fuelAbout", icon = "map_question", label = function() return t("fuelAbout") end,
    when = function() return Route.exists() and #Route.pending() > 0, "no route to go" end, children = aboutChildren }
Actions.fuelChildren = function() return { gasStations, fuelAbout } end

local function routeColors()
    local function choice(slot, icon, label)
        return { id = slot, icon = icon, label = label, run = function()
            Ask.text("route.color", t("routeRGB"), Guidance.hex(slot), function(text)
                if not Guidance.set(slot, text) then Ask.tell("route.color", t("routeRGBError")) end
            end)
        end }
    end
    return { choice("road", "map_arroweast", t("routeAhead", Guidance.hex("road"))),
        choice("turn", "map_arrowsoutheast", t("routeTurnNear", Guidance.hex("turn"))),
        { id = "defaults", icon = "map_arrowwest", label = t("routeTheme"), run = Guidance.reset } }
end

Actions.routeChildren = function()
    return trace {
        { id = "start", icon = "map_arrowsoutheast", label = function() return pendingCount() == 0 and t("routeRestart") or t("routeStart") end,
            when = function() return Route.exists() and not Route.plan.active, "already following" end, run = function(ctx) following(ctx) return Route.start() end },
        { id = "pause", label = t("routePause"), icon = "stop", when = function() return Route.exists() and Route.plan.active, "not following" end, run = function() Route.pause() end },
        { id = "prefer", label = t("routePrefer"), icon = "map_heart", when = function() return Route.exists(), "no route" end, children = function()
            return { objective("fast"), objective("short"), objective("balanced"), objective("fuel"), objective("quiet"),
                { id = "surfaces", info = true, icon = "info", label = t("surfacesUnknown") },
                { id = "highways", label = t("avoidHighways"), checked = function() return Route.plan and Route.plan.avoidHighways == true end, run = function() Route.setHighways(not (Route.plan and Route.plan.avoidHighways)) end } }
        end },
        { id = "turns", label = t("routeTurns"), icon = "map_gears", when = function() return Route.exists(), "no route" end, children = turnChildren },
        gasStations,
        fuelAbout,
        { id = "order", label = t("routeOrder"), icon = "switch", when = function() return pendingCount() >= 3, "fewer than three stops" end, run = function()
            return Actions.preview(t("routeOrder"), nil, false, Route.previewOrder)
        end },
        { id = "reverse", label = t("routeReverse"), icon = "back", when = function() return pendingCount() >= 2, "fewer than two stops" end, run = function()
            return Actions.preview(t("routeReverse"), Route.reverse)
        end },
        { id = "back", label = t("routeBack"), icon = "map_house", checked = function() for _, s in ipairs(Route.plan and Route.plan.stops or {}) do if s.back then return true end end return false end,
            when = function() return Route.exists(), "no route" end, run = function()
                local on = true
                for _, s in ipairs(Route.plan.stops) do if s.back then on = false end end
                Route.backName = t("routeBackName")
                return Actions.edit(t("routeBack"), function() return Route.setReturn(on) end)
            end },
        { id = "skipOptional", label = t("routeSkipOptional"), icon = "map_leaf", when = function()
                for _, s in ipairs(Route.pending()) do if s.optional then return true end end
                return false, "no optional stops"
            end, run = function() return Actions.edit(t("routeSkipOptional"), function() return Route.skipOptional() > 0 end) end },
        { id = "lost", label = t("roadsLost", tostring(#Route.lostRoads())), icon = "map_exclamation", when = function() return #Route.lostRoads() > 0, "every road choice matches" end, children = Actions.lostRoads },
        { id = "roads", label = t("roadsClear"), icon = "map_garbage", when = function() return Route.plan ~= nil and (#Route.plan.vias + #Route.plan.avoid + #(Route.plan.prefer or {})) > 0, "no road choices" end, run = function() return Actions.edit(t("roadsClear"), Route.clearRoads) end },
        { id = "follow", label = t("routeFollow"), icon = "walk", checked = function() return Trip.follow ~= false end, when = function() return Route.plan ~= nil and Route.plan.active, "not following a trip" end,
            run = function() Trip.follow = Trip.follow == false return Trip.follow end },
        { id = "colors", label = t("routeColors"), icon = "map_flower", children = routeColors },
        { id = "zoom", label = t("routeZoom"), icon = "map_satellite", checked = function() return Trip.zoomWithSpeed ~= false end,
            run = function() Trip.zoomWithSpeed = Trip.zoomWithSpeed == false return Trip.zoomWithSpeed end },
        { id = "drafts", label = t("routeDrafts"), icon = "map_book", when = function() return #Route.drafts > 0, "no recent plans" end, children = function()
            local rows = {}
            for i, d in ipairs(Route.drafts) do
                local first = d.stops[1] and d.stops[1].name or "?"
                rows[#rows + 1] = { id = "draft" .. i, label = t(#d.stops == 1 and "routeDraftOne" or "routeDraft", first, tostring(#d.stops)), run = function()
                    local ok = Route.restoreDraft(i)
                    if ok and Actions.showTrip then Actions.showTrip() end
                    return ok
                end }
            end
            return rows
        end },
        { id = "undo", label = t("undo"), icon = "map_arrowwest", when = function() return #Route.undo > 0, "nothing to undo" end, run = function() return Route.undoLast() end },
        { id = "redo", label = t("redo"), icon = "map_arroweast", when = function() return #Route.redo > 0, "nothing to redo" end, run = function() return Route.redoLast() end },
        { id = "save", label = t("routeSave"), icon = "map_star", when = function() return Route.exists(), "no route" end, run = function()
            Ask.text("route.save", t("routeSaveAsk"), Route.plan.name or "", function(name)
                -- The route as it is now, whatever happens while the question is open.
                local plan, copy = Route.plan, Route.export()
                if not plan then return end
                local function save()
                    if not Places.saveRoute(name, copy) then Game.tell("saveFailed") end
                    -- The trip being planned is now a trip on that saved route.
                    local saved = Places.findRoute(name)
                    if Route.plan == plan then plan.name, plan.from = name, saved and saved.rid end
                end
                -- Saving the route that was loaded under its own name is an update; any
                -- other name already in use might be a mistake.
                if Places.findRoute(name) and name ~= Route.plan.name then Ask.confirm("route.replace", t("replaceAsk", name), save) else save() end
            end)
            return "asked for a name"
        end },
        { id = "saved", label = t("routeSaved"), icon = "map_vhs", when = function() return #Places.routes > 0, "none saved" end, children = savedRoutes },
        { id = "clear", label = t("routeClear"), icon = "close", when = function() return Route.exists(), "no route" end, run = function() Route.clear() end },
    }
end
local routeMenu = { id = "route", icon = "map_arroweast", label = function() return t("route") end, when = function() return Game.loaded, "still loading" end, children = function() return Actions.routeChildren() end }

-- What the map shows -------------------------------------------------------

local function layer(id)
    return { id = id, label = t("layer_" .. id), checked = function() return Options.get(id) == true end,
        when = function() local ok, why = Options.allowed(id) return ok, why and ("not allowed: " .. why) end, run = function()
        Options.toggle(id)
        Select.refresh()
        return tostring(Options.get(id))
    end }
end
local layers = { id = "layers", icon = "map_columns", label = function() return t("layers") end,
    when = function(ctx) return ctx.surface == "map" and ctx.target ~= nil and (ctx.target.kind == "point" or ctx.target.kind == "building"), "pointing at something" end,
    children = function()
        local rows = { layer("layerSaved"), layer("layerBuildings"), layer("layerSightings"), layer("unexplored") }
        local folders = Places.folders()
        if #folders > 0 then
            local inner = {}
            for _, folder in ipairs(folders) do
                inner[#inner + 1] = { id = "folder." .. folder, label = folder, checked = function() return not Places.hiddenFolders[folder] end,
                    run = function() Places.setFolderShown(folder, Places.hiddenFolders[folder] == true) end }
            end
            rows[#rows + 1] = { id = "folders", label = t("folders"), icon = "map_tent", children = function() return inner end }
        end
        return rows
    end }

-- Vehicles -----------------------------------------------------------------

local forgetVehicle = { id = "forgetVehicle", icon = "stop", label = function() return t("vehicleForget") end,
    when = function(ctx) return ctx.target ~= nil and ctx.target.kind == "vehicle", "not a vehicle" end,
    run = function(ctx) Memory.forgetVehicle(ctx.target.ref.key) Select.clear() end }

local renameVehicle = { id = "renameVehicle", icon = "Item_Pencil", label = function() return t("rename") end,
    when = function(ctx) return ctx.target ~= nil and ctx.target.kind == "vehicle", "not a vehicle" end,
    run = function(ctx)
        local v = ctx.target.ref
        Ask.text("vehicle.rename", t("rename"), v.name, function(name) Memory.renameVehicle(v, name) log:event("vehicle.renamed", { key = v.key, name = name }) Select.target(Targets.vehicle(v)) end)
        return "asked for a name"
    end }

-- With a controller there is no bar to click: picks are reached from the map's menu.
local pickedMenu = { id = "picked", icon = "map_checkmark", label = function() return t("pickedCount", tostring(Picked.count())) end,
    when = function() return Picked.count() > 0, "nothing picked" end,
    children = function() return { { id = "list", label = t("pickedList"), icon = "map_book", run = function() Select.picked() end }, unpack(Actions.picked) } end }

local memoryMenu = { id = "memory", icon = "map_vhs", label = function() return t("memoryOpen") end,
    when = function(ctx)
        if not Game.loaded then return false, "still loading" end
        return ctx.target ~= nil and (ctx.target.kind == "point" or ctx.target.kind == "building"), "pointing at something"
    end,
    run = function() Select.memory() end }

-- A setting found by search: its choices, back to the default, and whether it is kept
-- for this world only.
function Actions.settingMenu(id)
    local s = Options.byId[id]
    local rows = {}
    local ok, why = Options.allowed(id)
    if not ok then
        rows[1] = { id = "why", info = true, icon = "info", label = t("settingNotHere_" .. why) }
        return rows
    end
    local scope = Options.scope(id)
    local function choice(value)
        return { id = "v" .. tostring(value), label = Options.text(id, value), checked = function() return Options.get(id) == value end,
            run = function() return Options.set(id, value, scope) and Options.text(id, value) end }
    end
    if s.kind == "tick" then rows[#rows + 1] = choice(true) rows[#rows + 1] = choice(false)
    elseif s.kind == "combo" then for i = 1, #s.items do rows[#rows + 1] = choice(s.items[i]) end
    elseif s.kind == "slider" then
        local steps = math.floor((s.max - s.min) / s.step)
        local every = math.max(1, math.ceil(steps / 10))
        local values, have = {}, {}
        local function offer(v) if not have[v] then have[v] = true values[#values + 1] = v end end
        for k = 0, steps, every do offer(s.min + k * s.step) end
        offer(s.max) offer(s.default) offer(Options.get(id))
        table.sort(values)
        for _, v in ipairs(values) do rows[#rows + 1] = choice(v) end
    else
        rows[#rows + 1] = { id = "page", info = true, icon = "info", label = t("settingOnPage") }
        -- A button has no value to set, reset or keep for a world.
        if s.kind == "button" then return rows end
    end
    rows[#rows + 1] = { id = "default", label = t("settingDefault", Options.text(id, s.default)), icon = "back", when = function() return Options.get(id) ~= s.default or scope ~= nil, "already the default" end,
        run = function() return Options.reset(id) end }
    if not s.everywhere then
        rows[#rows + 1] = { id = "world", label = t("settingWorld"), icon = "map_house", checked = function() return Options.source(id) == "world" end, when = function() return Game.loaded, "still loading" end,
            run = function()
                if Options.source(id) == "world" then return Options.unsetWorld(id) end
                return Options.set(id, Options.get(id), "world")
            end }
    end
    if s.kind ~= "key" then
        rows[#rows + 1] = { id = "session", label = t("settingSession"), icon = "map_moon", checked = function() return Options.source(id) == "session" end, when = function() return Game.loaded, "still loading" end,
            run = function()
                if Options.source(id) == "session" then return Options.unsetSession(id) end
                return Options.set(id, Options.get(id), "session")
            end }
    end
    rows[#rows + 1] = { id = "saveProfile", label = t("profileSave"), icon = "map_star", when = function() return Options.profilesLoaded, "still loading" end, run = function() return Actions.saveProfile() end }
    return trace(rows)
end

-- Settings profiles ---------------------------------------------------------

local UNKNOWN_NAMED = 5
-- A setting's name from a file, as one short line: line breaks (real, or written as \n, which a dialog also breaks at) made
-- one mark, and cut to 24 letters.
local function oneLine(id)
    local text = string.gsub(tostring(id), "[%c\\]+", "?")
    return #text > 24 and (string.sub(text, 1, 23) .. "~") or text
end
local function settingName(id) return Options.byId[id] and Options.label(id) or id end
local function names(list, field)
    local out = {}
    for i, e in ipairs(list) do out[i] = field and field(e) or settingName(e.id or e) end
    return table.concat(out, ", ")
end

-- What applying a profile would do, said before it is done (PRD section 13: switching a profile shows which settings
-- changed): every setting whose value changes, all of them, in one paragraph the dialog wraps; those a closer layer still
-- holds; the values not used and why; and the settings it says nothing of.
function Actions.profileText(profile, scope, plan)
    local lines = { t("profileApplyAsk_" .. scope, profile.name), "" }
    if #plan.changes == 0 then lines[#lines + 1] = t("profileNoChange")
    else
        local changes = {}
        for i, c in ipairs(plan.changes) do changes[i] = t("profileChange", settingName(c.id), Options.text(c.id, c.from), Options.text(c.id, c.to)) end
        lines[#lines + 1] = t("profileChanges", tostring(#plan.changes), table.concat(changes, "; "))
    end
    local bySession, byWorld = {}, {}
    for _, h in ipairs(plan.held) do if h.by == "session" then bySession[#bySession + 1] = h else byWorld[#byWorld + 1] = h end end
    local function heldText(list)
        local out = {}
        for i, h in ipairs(list) do out[i] = t("profileChange", settingName(h.id), Options.text(h.id, h.from), Options.text(h.id, h.to)) end
        return table.concat(out, "; ")
    end
    if #byWorld > 0 then lines[#lines + 1] = "" lines[#lines + 1] = t("profileHeldWorld", heldText(byWorld)) end
    if #bySession > 0 then lines[#lines + 1] = "" lines[#lines + 1] = t("profileHeldSession", heldText(bySession)) end
    if #plan.flagged > 0 then
        -- Every setting of this version is named. Names it does not know come from a file and are not bounded, so the
        -- first few are named (each cut short) and the rest counted, and the question stays within the screen.
        local known, unknown = {}, {}
        for _, f in ipairs(plan.flagged) do if f.why == "unknown" then unknown[#unknown + 1] = f else known[#known + 1] = f end end
        local parts = {}
        for _, f in ipairs(known) do parts[#parts + 1] = t("profileFlag_" .. string.gsub(f.why, " ", "_"), settingName(f.id)) end
        for i, f in ipairs(unknown) do
            if i > UNKNOWN_NAMED then parts[#parts + 1] = t("profileUnknownMore", tostring(#unknown - UNKNOWN_NAMED)) break end
            parts[#parts + 1] = t("profileFlag_unknown", oneLine(f.id))
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = t("profileFlagged", table.concat(parts, ", "))
    end
    if #plan.absent > 0 then lines[#lines + 1] = "" lines[#lines + 1] = t("profileAbsent", names(plan.absent)) end
    return table.concat(lines, "\n")
end

local function refusedText(why) return t("profileRefused_" .. string.gsub(why or "not saved", " ", "_")) end

-- The values in force, saved under a name the player gives (Game.saveProfile asks).
function Actions.saveProfile()
    Game.saveProfile()
    return "asked for a name"
end

-- What undoing would do, said before it is done: what is put back, and what was changed again since and is left.
function Actions.undoText(plan)
    local lines = { t("profileUndoAsk_" .. plan.scope, plan.name), "" }
    if #plan.restore == 0 then lines[#lines + 1] = t("profileUndoNothing")
    else
        local back = {}
        for i, r in ipairs(plan.restore) do
            back[i] = t("profileChange", settingName(r.id), Options.text(r.id, r.from), Options.text(r.id, r.after))
            if r.to == nil then back[i] = back[i] .. " " .. t("profileUndoFollows_" .. plan.scope) end
        end
        lines[#lines + 1] = t("profileUndoBack", table.concat(back, "; "))
    end
    if #plan.kept > 0 then lines[#lines + 1] = "" lines[#lines + 1] = t("profileUndoKept", names(plan.kept)) end
    return table.concat(lines, "\n")
end

-- A profile's menu acts on the profile of that name as it is when the row is clicked: a row left on screen after the
-- profile was deleted, renamed or read again from its file says it is not there rather than acting on an old copy.
local function live(name, intent)
    local p = Options.findProfile(name)
    if not p then Ask.tell(intent, refusedText("not there")) end
    return p
end

local APPLY_ICON = { page = "map_checkmark", world = "map_house", session = "map_moon" }
local function applyRow(name, scope)
    return { id = "apply." .. scope, label = t("profileApply_" .. scope), icon = APPLY_ICON[scope],
        when = function() if scope ~= "page" then return Game.loaded, "still loading" end return true end,
        run = function()
            local profile = live(name, "profile.apply")
            if not profile then return false end
            local plan = Options.profilePlan(profile, scope)
            local shown = Options.planKey(plan)
            Ask.confirm("profile.apply", Actions.profileText(profile, scope, plan), function()
                local now = Options.findProfile(name)
                local done, why = nil, "not there"
                if now then done, why = Options.applyProfile(now, scope, shown) end
                if not done then Ask.tell("profile.apply", refusedText(why)) return false end
                Select.refresh()
                return true
            end)
            return "asked"
        end }
end

-- A profile found by search: what it holds, applied to a layer after seeing what changes, undone after seeing what that
-- puts back, replaced with the values in force, renamed or deleted.
function Actions.profileMenu(profile)
    local name = profile.name
    local rows = {}
    rows[#rows + 1] = { id = "holds", label = t("profileHolds"), icon = "map_eye", children = function()
        local p = Options.findProfile(name)
        if not p then return { { id = "gone", info = true, icon = "info", label = refusedText("not there") } } end
        local inner = {}
        local flaggedList, flagged = Options.profilePlan(p, "page").flagged, {}
        for _, f in ipairs(flaggedList) do flagged[f.id] = f end
        for _, s in ipairs(Options.schema) do
            local value = p.values[s.id]
            if value ~= nil and not flagged[s.id] then inner[#inner + 1] = { id = "v." .. s.id, info = true, label = t("profileValue", settingName(s.id), Options.text(s.id, value)) } end
        end
        local unknown = 0
        for _, f in ipairs(flaggedList) do
            if f.why ~= "unknown" then inner[#inner + 1] = { id = "f." .. f.id, info = true, label = t("profileFlag_" .. string.gsub(f.why, " ", "_"), settingName(f.id)) }
            else
                unknown = unknown + 1
                if unknown <= UNKNOWN_NAMED then inner[#inner + 1] = { id = "u." .. unknown, info = true, label = t("profileFlag_unknown", oneLine(f.id)) } end
            end
        end
        if unknown > UNKNOWN_NAMED then inner[#inner + 1] = { id = "u.more", info = true, label = t("profileUnknownMore", tostring(unknown - UNKNOWN_NAMED)) } end
        if #inner == 0 then inner[1] = { id = "none", info = true, icon = "info", label = t("profileEmpty") } end
        return inner
    end }
    rows[#rows + 1] = applyRow(name, "page")
    rows[#rows + 1] = applyRow(name, "world")
    rows[#rows + 1] = applyRow(name, "session")
    rows[#rows + 1] = { id = "undo", label = t("profileUndo", name), icon = "back",
        when = function()
            local p = Options.findProfile(name)
            return Options.lastApplied ~= nil and p ~= nil and Options.lastApplied.uid == p.uid, "not the last applied"
        end,
        run = function()
            local plan = Options.undoPlan()
            if not plan then Ask.tell("profile.undo", refusedText("nothing to undo")) return false end
            local shown = Options.undoKey(plan)
            Ask.confirm("profile.undo", Actions.undoText(plan), function()
                local done, why = Options.undoProfile(shown)
                if not done then Ask.tell("profile.undo", refusedText(why)) return false end
                Select.refresh()
                return true
            end)
            return "asked"
        end }
    rows[#rows + 1] = { id = "replace", label = t("profileReplace"), icon = "switch", run = function()
        if not live(name, "profile.replace") then return false end
        Ask.confirm("profile.replace", t("profileReplaceAsk", name), function()
            if not live(name, "profile.replace") then return false end
            local done, why = Options.saveProfile(name, true)
            if not done then Ask.tell("profile.replace", refusedText(why)) return false end
            return true
        end)
        return "asked"
    end }
    rows[#rows + 1] = { id = "rename", label = t("rename"), icon = "Item_Pencil", run = function()
        if not live(name, "profile.rename") then return false end
        Ask.text("profile.rename", t("rename"), name, function(newName)
            local p = live(name, "profile.rename")
            if not p then return false end
            local ok, why = Options.renameProfile(p, newName)
            if not ok then Ask.tell("profile.rename", refusedText(why)) return false end
            return true
        end, false, Options.LONGEST_NAME)
        return "asked for a name"
    end }
    rows[#rows + 1] = { id = "delete", label = t("profileDelete"), icon = "close", run = function()
        if not live(name, "profile.delete") then return false end
        Ask.confirm("profile.delete", t("profileDeleteAsk", name), function()
            local p = live(name, "profile.delete")
            if not p then return false end
            local ok, why = Options.deleteProfile(p)
            if not ok then Ask.tell("profile.delete", refusedText(why)) return false end
            Select.refresh()
            return true
        end)
        return "asked"
    end }
    return trace(rows)
end

-- A recipe found by search: what it makes and what it needs, each as a search of its own
-- (`searchFor(text)` puts text in the field). The items are read from the recipe as the
-- game's crafting window reads it; an input that accepts any item, or too many to write
-- as one search, is said so and not listed.
Actions.RECIPE_LIST = 40
function Actions.recipeMenu(entry, searchFor)
    local rows = {}
    local function ids(text)
        local out = {}
        for id in string.gmatch(text, "[^|]+") do out[#out + 1] = id end
        return out
    end
    local function lowered(list)
        local out = {}
        for i, id in ipairs(list) do out[i] = string.lower(id) end
        return out
    end
    local function itemRows(prefix, text)
        local list = ids(text)
        if #list == 0 then
            rows[#rows + 1] = { id = prefix .. "none", info = true, label = t("recipe_" .. prefix .. "None") }
            return
        end
        rows[#rows + 1] = { id = prefix .. "all", label = t("recipe_" .. prefix .. "All", tostring(#list)), icon = prefix == "makes" and "map_hammer" or "map_wrench",
            when = function() return #list <= Actions.RECIPE_LIST, "too many items for one search" end,
            run = function() searchFor(Query.term("id", lowered(list))) return "searched" end }
        for i = 1, math.min(#list, 8) do
            local group = Items.byType[list[i]]
            local name = group and group.name or list[i]
            rows[#rows + 1] = { id = prefix .. i, label = t("recipe_find", name), run = function() searchFor(Query.term("id", { string.lower(list[i]) })) return list[i] end }
        end
    end
    rows[#rows + 1] = { id = "about", info = true, icon = "info", label = (entry.build and t("recipe_build") or t("recipe_craft")) .. "  -  " .. Recipes.categoryLabel(entry) }
    itemRows("makes", entry.outs)
    itemRows("needs", entry.ins)
    return trace(rows)
end

-- A vehicle model found by search (`result` has the model entry and how many of the player's
-- remembered vehicles are of it): what it is, and a search for those vehicles, by the model's
-- script ID, which a remembered vehicle keeps (`searchFor(text)` puts text in the field).
function Actions.modelMenu(result, searchFor)
    local entry = result.model
    local rows = { { id = "about", info = true, icon = "info", label = t("model_about", entry.moduleName, entry.full) } }
    if (result.count or 0) > 0 then
        rows[#rows + 1] = { id = "find", label = t("model_find", tostring(result.count)), icon = "map_steeringwheel",
            run = function() searchFor("kind:vehicle " .. Query.term("id", { entry.idList[1] })) return "searched" end }
    else
        rows[#rows + 1] = { id = "none", info = true, label = t("model_none") }
    end
    return trace(rows)
end

-- A fluid, trait, profession or skill found by search (`result.def`: kind, ID, name): what it is and that it has no
-- place (a fluid's places are not looked up). There is nothing to go to or to find from it, so the menu only says what it is.
function Actions.definitionMenu(result)
    local def = result.def
    return {
        { id = "about", info = true, icon = "info", label = t("def_about", t("kind_" .. def.kind), def.id) },
        { id = "noPlace", info = true, label = def.kind == "fluid" and t("def_fluidWhere") or t("def_noPlace") },
    }
end

-- "Why this result" in the menu of a result: every reason, the evidence and the age as rows
-- to read (Why.lines), where the row on the list can say only a line cut to fit (PRD QRY-08).
function Actions.whyThis(result)
    return { id = "why", icon = "map_question", label = function() return t("whyThis") end, children = function()
        local Packs = require "SecondNature/Map/Packs"
        local lines = Why.lines(result, { say = t, now = getTimestamp(), ago = function(newest) return Actions.ago(getGameTime():getWorldAgeHours() - newest) end, chance = Loot.word,
            source = function(id) local p = Packs.providers[id] return p and p.manifest and p.manifest.name or id end })
        local rows = {}
        for i, line in ipairs(lines) do rows[#rows + 1] = { id = "why" .. tostring(i), info = true, label = line } end
        return rows
    end }
end

-- The actions of a result's menu with "Why this result" after them (a copy: the lists are shared).
function Actions.withWhy(actions, result)
    local out = {}
    for i, action in ipairs(actions or {}) do out[i] = action end
    out[#out + 1] = Actions.whyThis(result)
    return out
end

-- Following the player on the map again after browsing it.
local followAgain = { id = "follow", icon = "walk", label = function() return t("followAgain") end,
    when = function() return Route.plan ~= nil and Route.plan.active and Trip.follow == false, "already following" end,
    run = function() Trip.follow = true return true end }
Actions.recenter = one(followAgain)

-- The trip as it goes (PRD 3, Navigate): the next stop reached or passed over, the trip
-- paused or taken up again, the chime. The strip above the hotbar and the Navigate view
-- offer these same entries.
Actions.arrived = one { id = "arrived", icon = "map_checkmark", label = function() return t("navArrived") end,
    when = function()
        if not Route.exists() then return false, "no route" end
        return Route.nextStop() ~= nil, "no stop to reach"
    end,
    run = function() return Route.setDone(Route.nextStop(), true) end }
Actions.skipStop = one { id = "skip", icon = "map_arrowsouth", label = function() return t("skipStop") end,
    when = function() return #Route.pending() > 1, "only one stop left" end,
    run = function() return Route.setDone(Route.nextStop(), true, true) end }
Actions.pauseTrip = one { id = "pause", icon = "stop", label = function() return t("routePause") end,
    when = function() return Route.exists() and Route.plan.active, "not following" end,
    run = function() Route.pause() end }
Actions.resumeTrip = one { id = "resume", icon = "map_arrowsoutheast", label = function() return #Route.pending() == 0 and t("routeRestart") or t("routeStart") end,
    when = function() return Route.exists() and not Route.plan.active, "already following" end,
    run = function(ctx) following(ctx) return Route.start() end }
Actions.chime = one { id = "voice", icon = "map_bird", label = function() return t("chime") end, checked = function() return Options.get("voice") == true end,
    run = function() Options.toggle("voice") end }

-- How much a place adds to the route if it becomes a stop where it fits best: worked out
-- on a copy, by road, and offered as a stop.
local detour = { id = "detour", icon = "map_waves", label = function() return t("detour") end,
    when = function(ctx)
        if not Route.exists() then return false, "no route" end
        if not ctx.target or ctx.target.kind == "stop" then return false, "already a stop" end
        return ready(), "index not ready"
    end,
    run = function(ctx)
        local target = ctx.target
        return Actions.preview(t("detourLabel", target.name), function() return Route.addStop(target, "best") end, true)
    end }

-- A reminder at a place, due in a few days of game time.
local remindHere = { id = "remind", icon = "map_exclamation", label = function() return t("remindHere") end,
    when = function(ctx)
        if not ctx.target or not ctx.target.x then return false, "no place" end
        return Game.loaded, "still loading"
    end,
    children = function(ctx)
        local rows = {}
        for _, days in ipairs({ 1, 3, 7 }) do
            rows[#rows + 1] = { id = "d" .. days, label = t(days == 1 and "remindInOne" or "remindIn", tostring(days)), run = function()
                local Journal = require "SecondNature/Map/Journal"
                local r = Journal.remind(ctx.target.name, ctx.target.x, ctx.target.y, getGameTime():getWorldAgeHours() + days * 24)
                return r ~= nil and ("in " .. days .. " days") or false, "too many reminders"
            end }
        end
        return rows
    end }

-- Where the cursor is, in the game's own coordinates, and going to any coordinates.
local coordsHere = { id = "coordsHere", info = true, icon = "info", label = function(ctx) return ctx.x and t("coordsHere", tostring(math.floor(ctx.x)), tostring(math.floor(ctx.y))) or "" end,
    when = function(ctx) return ctx.x ~= nil, "no point" end }
local coordsGo = { id = "coordsGo", icon = "map_satellite", label = function() return t("coordsAskMenu") end,
    when = function(ctx) return ctx.surface == "map", "only on the map" end,
    run = function(ctx)
        local default = ctx.x and (tostring(math.floor(ctx.x)) .. ", " .. tostring(math.floor(ctx.y))) or ""
        Ask.text("map.coords", t("coordsAsk"), default, function(text)
            local x, y, z = Format.parseCoords(text)
            if not x then Game.tell("coordsBad") return end
            local target = Targets.coords(x, y, z)
            Select.target(target)
            Actions.centerOn(target.x, target.y)
        end)
        return "asked"
    end }
Actions.coordsGo = coordsGo

-- A waypoint straight from coordinates: where, then a name; saved and shown.
local coordsSave = { id = "coordsSave", icon = "map_diamond", label = function() return t("coordsSaveMenu") end,
    when = function(ctx)
        if ctx.surface ~= "map" then return false, "only on the map" end
        return Game.loaded, "still loading"
    end,
    run = function(ctx)
        local default = ctx.x and (tostring(math.floor(ctx.x)) .. ", " .. tostring(math.floor(ctx.y))) or ""
        Ask.text("map.coordsSave", t("coordsAsk"), default, function(text)
            local x, y, z = Format.parseCoords(text)
            if not x then Game.tell("coordsBad") return end
            Ask.text("map.coordsName", t("placeNameAsk"), tostring(x) .. ", " .. tostring(y), function(name)
                local place, saved = Places.add(name, x + 0.5, y + 0.5, z, "map_star")
                if not saved then Game.tell("saveFailed") end
                Select.target(Targets.saved(place))
                Actions.centerOn(place.x, place.y)
            end)
        end)
        return "asked"
    end }

Actions.map = trace { coordsHere, pickedMenu, followAgain, coordsGo, coordsSave, remindHere, goHere, addStops, detour, stopMenu, approach, areaSoft, areaHard, areaRemove, editPlace, aboutBuilding, renameVehicle, forgetVehicle, road, { id = "savePoint", icon = "map_star", label = function() return t("savePlace") end,
    when = function(ctx)
        if not ctx.target then return false, "no target" end
        if not Game.loaded then return false, "still loading" end
        if ctx.target.kind == "saved" or ctx.target.kind == "building" then return false, "in its own menu" end
        return true
    end, run = savePlace.run }, nearest, routeMenu, memoryMenu, layers }

-- A row or card for one place, anywhere in the UI.
Actions.place = trace { goHere, addStops, detour, remindHere, stopMenu, editPlace, aboutBuilding, renameVehicle, forgetVehicle, savePlace, { id = "center", icon = "map_target", label = function() return t("center") end,
    when = function(ctx) return ctx.target ~= nil and ISWorldMap_instance ~= nil and ISWorldMap_instance:isVisible(), "map closed" end,
    run = function(ctx) if Actions.centerOn then Actions.centerOn(ctx.target.x, ctx.target.y) end end } }

-- Containers in the world ---------------------------------------------------

local function ago(hours)
    if hours < 1 then return t("justNow") end
    if hours < 48 then return t("hoursAgo", tostring(math.floor(hours))) end
    return t("daysAgo", tostring(math.floor(hours / 24)))
end
Actions.ago = ago

-- Contents as short lines, most plentiful first.
function Actions.contentLines(items, limit)
    local rows = {}
    for item, n in pairs(items) do rows[#rows + 1] = { name = Items.name(item), n = n, item = item } end
    Sort.sort(rows, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        if a.name ~= b.name then return a.name < b.name end
        return a.item < b.item
    end, nil)
    local out = {}
    for i = 1, math.min(#rows, limit or 12) do out[i] = rows[i].name .. (rows[i].n > 1 and (" x" .. tostring(rows[i].n)) or "") end
    if #rows > (limit or 12) then out[#out + 1] = t("andMore", tostring(#rows - (limit or 12))) end
    return out, rows
end

function Actions.restockText(record)
    -- The player's own storage is not loot.
    if record.vehicle or record.mine then return nil, { state = "off" } end
    local status = Restock.status(Restock.rules(), { at = record.at, items = record.count, looted = record.looted, playerMade = record.playerMade }, Restock.place(record.x, record.y), getGameTime():getWorldAgeHours())
    -- The rule was read, but where the container is could not be asked: said as that.
    if status.state == "unknown" and status.why == "place" then return t("restockPlaceUnknown"), status end
    if status.state == "unknown" then
        -- The rules cannot be read: what revisits say about the interval, as a range in
        -- words, or that they do not say enough.
        local Hyp = require "SecondNature/Map/Hypotheses"
        local hypo = require("SecondNature/Map/Revisit").hypo
        local range, why = Hyp.range(hypo, 0.8, Hyp.LEAST)
        if range then return t("restockRange", Actions.span(range[1]), Actions.span(range[2])), status end
        -- Too few revisits weighed: how many of how many (Hypotheses.range's own count).
        if why == "sparse" then return t("restockSparse", tostring(hypo.n), tostring(Hyp.LEAST)), status end
        if why == "other" then return t("restockOther"), status end
        if why == "never" then return t("restockNever"), status end
        return t("restockUnknown"), status
    end
    if status.state == "off" then return nil, status end
    -- Rules read from another build of the game than the one they were checked on: said so.
    if status.state == "unverified" then
        local verdict = Restock.verdict
        return t("restock_unverified", string.match(verdict and verdict.build or "?", "^[%d%.]+") or "?"), status
    end
    if status.state == "possible" then return t(status.unsure and "restock_maybe" or "restock_possible"), status end
    if status.state == "never" then return t("restock_never_" .. status.why), status end
    if status.state == "blocked" then return status.why == "full" and t("restock_full", tostring(status.limit)) or t("restock_untouched"), status end
    return t("restock_tick", tostring(math.ceil(status.hours))), status
end

-- What comparable revisits say about coming back to this container now: words until the
-- evidence passes the gate, and a percentage only after; never a claim about its stock.
function Actions.revisitText(record)
    if record.vehicle or record.mine or record.playerMade or record.looted == false then return nil end
    local Revisit = require "SecondNature/Map/Revisit"
    local cat = record.room and Names.category(record.room)
    local hours = getGameTime():getWorldAgeHours() - record.at
    local a = Revisit.advice(Revisit.groupKey(Revisit.generation(Restock.rules()), isClient(), cat and cat.id, hours))
    local text = t(a.text, tostring(a.n), tostring(a.need or ""))
    -- Other kinds of room disagree: said, not smoothed over.
    if a.conflict and a.text ~= "revisit_conflict" then text = text .. "  -  " .. t("revisitConflict") end
    if a.p then text = text .. "  -  " .. t("revisitPercent", tostring(a.p)) end
    -- How the forecasts have done so far, so a number can be judged.
    local r = Revisit.reliability(Revisit.groupKey(Revisit.generation(Restock.rules()), isClient(), cat and cat.id, hours))
    if r then text = text .. "  -  " .. t("revisitScore", tostring(r.n), string.format("%.2f", r.brier), string.format("%.2f", r.base)) end
    -- And how forecasts like this one turned out: the bin it falls in.
    if r and a.p then
        for _, bin in ipairs(r.bins) do
            -- The bin the forecast was counted in: by its value before rounding for show.
            local p = a.raw or a.p / 100
            if p >= bin.from and (p < bin.to or bin.to >= 1) then
                text = text .. "  -  " .. t("revisitBin", tostring(math.floor(bin.from * 100)), tostring(math.floor(bin.to * 100)), tostring(math.floor(bin.found * bin.n + 0.5)), tostring(bin.n))
                break
            end
        end
    end
    -- Past ten revisits of its own kind and still no percentage: how far the evidence is from the gate
    -- (a line of its own: the second thing returned).
    return text, a.progress and Why.revisitProgress(a.progress, t) or nil
end

-- In multiplayer: another player was seen in or near this container's building since it was last
-- looked into, so what is there now may be their doing, not the game's (RSP-05). A line of its own,
-- so it is not cut off behind the revisit text. None seen says nothing either way, so nothing is shown.
function Actions.othersSince(record)
    -- Your own storage too: that is where another player's doing matters most. Not vehicles: where a
    -- vehicle stood is not where it is.
    if not isClient() or record.vehicle then return nil end
    local seen = require("SecondNature/Map/Others").near(record.x, record.y, record.building, record.at, getGameTime():getWorldAgeHours())
    if seen == "seen" then return t("revisitOthers") end
    return nil
end

-- A length of time: hours under two days, else days.
function Actions.span(hours)
    if hours < 48 then
        local n = math.floor(hours)
        return t(n == 1 and "spanHoursOne" or "spanHours", tostring(n))
    end
    return t("spanDays", tostring(math.floor(hours / 24)))
end

local function changeText(record)
    if not record.change then return nil end
    local change = Memory.changeOf(record)
    local parts = {}
    local added, removed = 0, 0
    for _, n in pairs(change.added) do added = added + n end
    for _, n in pairs(change.removed) do removed = removed + n end
    if added > 0 then parts[#parts + 1] = t("changeAdded", tostring(added)) end
    if removed > 0 then parts[#parts + 1] = t("changeRemoved", tostring(removed)) end
    local turned = 0
    for _, n in pairs(change.became or {}) do turned = turned + n end
    if turned > 0 then parts[#parts + 1] = t("changeBecame", tostring(turned)) end
    -- Another player was near between the two visits: possibly theirs; or what was seen of other
    -- players then was let go (multiplayer only). Short: this is one line among others.
    if change.others == "seen" then parts[#parts + 1] = t("changeOthers") end
    if change.others == "lost" then parts[#parts + 1] = t("changeOthersLost") end
    return table.concat(parts, ", ")
end
Actions.changeText = changeText

-- What a multiplayer entry says of other players between its two visits; nil in single player.
local function othersText(state)
    if state == "seen" then return t("journalOthersSeen") end
    if state == "unseen" then return t("journalOthersUnseen") end
    if state == "lost" then return t("journalOthersLost") end
    return nil
end

-- What a journal entry says happened, by its kind.
function Actions.journalWhat(e)
    if e.kind == "gap" then
        if e.why == "away" then return t("journalGapAway") end
        if e.why == "unsynced" then return t("journalGapUnsynced") end
        if e.why == "unsaved" or e.cause == "unsaved" then return t("journalGapUnsaved") end
        if e.why == "world" then return t("journalGapWorld") end
        return t("journalGapUnrecorded")
    end
    if e.kind == "transform" then return t("journalBecame", tostring(e.turned)) end
    return t("journalCounts", tostring(e.gained), tostring(e.lost))
end

-- What a multiplayer entry says of other players, a line of its own under the name
-- (Actions.journalRow); nil in single player and for a gap.
function Actions.journalOthers(e)
    if e.kind == "gap" then return nil end
    return othersText(e.others)
end

-- A journal entry as a row of the Memory view (ui/Rows): the container's name, and under it, each
-- in full (the list breaks them to its width): what changed; when, only known to lie between the
-- two visits; that the span holds time with no record (in multiplayer, of other players too); and
-- what was seen of other players. `now` is the world's age in hours.
function Actions.journalRow(e, now, multiplayer)
    local Journal = require "SecondNature/Map/Journal"
    local lines = { Actions.journalWhat(e), t("journalBetween", ago(now - e.since), ago(now - e.at)) }
    if e.kind ~= "gap" and #Journal.gapsWithin(e.since, e.at) > 0 then
        lines[#lines + 1] = multiplayer and t("journalHoldsGapPlayers") or t("journalHoldsGap")
    end
    local others = Actions.journalOthers(e)
    if others then lines[#lines + 1] = others end
    return { title = e.name or t("journalWorld"), lines = lines, icon = e.kind == "gap" and "map_question" or "map_lock" }
end

-- "4 of 9 containers searched", or "of at least 9" when not all of it was loaded to count,
-- and with a note when a basement was never counted.
function Actions.searchedText(id)
    local total = Memory.totals(id)
    local seen, known = tostring(total.looked), tostring(total.known)
    if total.complete then return t(total.known == 1 and "searchedOfOne" or "searchedOf", seen, known) end
    if total.missing > 0 then return t("searchedOfBelow", seen, known) end
    return t(total.known == 1 and "searchedOfKnownOne" or "searchedOfKnown", seen, known)
end

-- The whole sentence behind "2 of 5+, basement unread": nil unless a basement was never counted.
function Actions.searchedWhy(id)
    local total = Memory.totals(id)
    -- Nothing counted yet: nothing to say of a basement (the status row hides itself the same way).
    if total.complete or total.missing <= 0 or (total.known or 0) <= 0 then return nil end
    return t(total.known == 1 and "searchedOfBelowWhyOne" or "searchedOfBelowWhy", tostring(total.looked), tostring(total.known))
end

local function containerChildren(ctx)
    local record = ctx.record
    -- The loot window may replace the record while the menu is open.
    local function live() return Memory.find(record.key, record.x, record.y) end
    local function flag(name)
        local now = live()
        if not now then return false, "already forgotten" end
        Memory.setFlag(now, name, not now[name])
    end
    return {
        { id = "seen", info = true, icon = "info", label = function() return t(record.count == 1 and "lastSeenOne" or "lastSeen", ago(getGameTime():getWorldAgeHours() - record.at), tostring(record.count)) end,
            tooltip = function()
                local lines = Actions.contentLines(Memory.itemsOf(record), 14)
                if #lines == 0 then lines[1] = t("empty") end
                local change, restock = changeText(record), Actions.restockText(record)
                if change then lines[#lines + 1] = " " lines[#lines + 1] = change end
                if restock then lines[#lines + 1] = restock end
                local others = Actions.othersSince(record)
                if others then lines[#lines + 1] = others end
                return table.concat(lines, "\n")
            end },
        { id = "mine", label = t("containerMine"), icon = "map_house", checked = function() return record.mine == true end, run = function() return flag("mine") end },
        { id = "ignore", label = t("containerIgnore"), icon = "map_x", checked = function() return record.ignored == true end, run = function() return flag("ignored") end },
        { id = "map", label = t("showOnMap"), icon = "map_target", run = function() return Actions.openMap(record.x, record.y, function() Select.target(Targets.container(record)) end, nil, ctx.playerIndex) end },
        { id = "forget", label = t("containerForget"), icon = "close", run = function() local now = live() return now ~= nil and Memory.forget(now) end },
    }
end
local function vehicleChildren(ctx)
    local known = Vehicles.find(ctx.vehicle)
    if known and not known.own then known = nil end
    return {
        { id = "remember", label = t("vehicleRemember"), icon = "map_star", when = function() return known == nil, "already remembered" end, run = function() Vehicles.remember(ctx.vehicle, "menu") end },
        { id = "update", label = t("vehicleUpdate"), icon = "switch", when = function() return known ~= nil and Geom.dist(known.x, known.y, ctx.vehicle:getX(), ctx.vehicle:getY()) > 3, "where it was left" end,
            run = function() Vehicles.remember(ctx.vehicle, "menu") end },
        { id = "forget", label = t("vehicleForget"), icon = "close", when = function() return known ~= nil, "not remembered" end, run = function() Memory.forgetVehicle(known.key) end },
    }
end
local function doorChildren(ctx)
    local b = ctx.building
    local state = Memory.building(b.id)
    return {
        { id = "status", info = true, icon = "info", label = function() return Actions.searchedText(b.id) end,
            when = function() return state ~= nil and (state.known or 0) > 0, "nothing counted yet" end },
        { id = "statusWhy", info = true, icon = "map_question", label = function() return Actions.searchedWhy(b.id) end,
            when = function() return Actions.searchedWhy(b.id) ~= nil, "every container counted or none missing" end },
        { id = "done", label = t("markDone"), icon = "map_checkmark", when = function() return not (state and state.done), "already marked" end, run = function() Memory.markBuilding(b.id, "done", true) end },
        { id = "undone", label = t("markNotDone"), icon = "map_x", when = function() return state ~= nil and state.done == true, "not marked" end, run = function() Memory.markBuilding(b.id, "done", nil) end },
        { id = "map", label = t("showOnMap"), icon = "map_target", run = function() return Actions.openMap(b.cx, b.cy, function() Select.target(Targets.building(b)) end, nil, ctx.playerIndex) end },
    }
end

-- One entry named after the thing pointed at, or nothing.
Actions.world = trace {
    { id = "container", icon = "map_lock", label = function(ctx) return ctx.record and t("remembered", ctx.record.name or Names.container(ctx.record.type)) or "" end,
        when = function(ctx) return ctx.record ~= nil, "not a remembered container" end, children = containerChildren },
    { id = "vehicle", icon = "map_steeringwheel", label = function() return t("vehicleMenu") end,
        when = function(ctx)
            if not Game.loaded then return false, "still loading" end
            return ctx.vehicle ~= nil, "not a vehicle"
        end, children = vehicleChildren },
    { id = "door", icon = "map_door", label = function(ctx) return ctx.building and Kinds.title(ctx.building) or "" end,
        when = function(ctx) return ctx.building ~= nil, "not a building entrance" end, children = doorChildren },
}

-- Picked results ----------------------------------------------------------------

-- Is anything picked one place that a route can go to?
local function anyPlace()
    for _, e in ipairs(Picked.list) do if Select.resolve(e) then return true end end
    return false, "nothing picked is a single place"
end

-- Puts the picked places on the route, in the order they were picked. Items and kinds of
-- room are not one place: they are left for the player to choose a place for.
function Actions.routePicked(replace)
    local stops, open = {}, 0
    for _, e in ipairs(Picked.list) do
        local target = Select.resolve(e)
        if target then stops[#stops + 1] = target else open = open + 1 end
    end
    if #stops == 0 then return false, "nothing picked is a single place" end
    -- One change: planned, not started, and one undo brings back what was there.
    local added = Route.addMany(stops, replace or not Route.exists())
    if Actions.showTrip then Actions.showTrip() end
    if open > 0 then Game.tell(open == 1 and "pickedOpenOne" or "pickedOpen", tostring(open)) end
    if added < #stops then Game.tell("routeFull", tostring(added)) end
    return tostring(added) .. " stops"
end

Actions.picked = trace {
    { id = "show", icon = "map_eye", label = function() return t("showOnMap") end, run = function() Select.picked() end },
    { id = "route", icon = "map_arrowsoutheast", label = function() return t("routeCreate") end, when = function() if not ready() then return false, "index not ready" end return anyPlace() end, run = function() return Actions.routePicked(true) end },
    { id = "addRoute", icon = "map_arrownortheast", label = function() return t("routeAddPicked") end, when = function() if not (ready() and Route.exists()) then return false, "no route" end return anyPlace() end, run = function() return Actions.routePicked(false) end },
    { id = "collection", icon = "map_star", label = function() return t("saveCollection") end, when = function() return Game.loaded, "still loading" end, run = function()
        -- Whether anything was picked when the save was asked for: an empty list saved on purpose stays possible.
        local hadPicks = #Picked.copy() > 0
        Ask.text("collection.save", t("saveCollectionAsk"), "", function(name)
            -- What is picked when the save is confirmed (the question is not modal: a place may be renamed meanwhile).
            local function save()
                local members, snapshot = Picked.copy(), Picked.snapshot
                -- Picks cleared while the question was open: nothing is saved (that empty list never replaces a collection).
                if hadPicks and #members == 0 then
                    log:event("collection.not.saved", { name = name, why = "nothing picked when confirmed" })
                    Game.tell("collectionNothingPicked")
                    return
                end
                if not Places.saveCollection(name, members, snapshot and snapshot.query, snapshot and snapshot.total) then Game.tell("saveFailed") end
            end
            if Places.find(Places.collections, name) then Ask.confirm("collection.replace", t("replaceAsk", name), save) else save() end
        end)
        return "asked for a name"
    end },
    { id = "tag", icon = "map_diamond", label = function() return t("tagPicked") end, when = function()
        for _, e in ipairs(Picked.list) do if e.kind == "saved" then return Game.loaded, "still loading" end end
        return false, "no saved place picked"
    end, run = function()
        Ask.text("picked.tag", t("placeTagsAsk"), "", function(text)
            local add, full = Places.tagsFrom(text), 0
            for _, e in ipairs(Picked.list) do
                local target = e.kind == "saved" and Select.resolve(e)
                local place = target and target.ref
                if place then
                    local tags = Places.tagsFrom(table.concat(place.tags or {}, ",") .. "," .. table.concat(add, ","))
                    if #tags < #(place.tags or {}) + #add then full = full + 1 end
                    change(place, "tags", tags, true)
                end
            end
            -- One write for all of them.
            if not Places.save() then Game.tell("saveFailed") end
            local skipped = 0
            for _, e in ipairs(Picked.list) do if e.kind ~= "saved" then skipped = skipped + 1 end end
            if skipped > 0 then Game.tell(skipped == 1 and "tagsOnlyPlacesOne" or "tagsOnlyPlaces", tostring(skipped)) end
            if full > 0 then Game.tell(full == 1 and "tagsFullOne" or "tagsFull", tostring(full)) end
        end)
        return "asked for tags"
    end },
    { id = "compare", icon = "map_columns", label = function() return t("compare") end, when = function()
        local items = 0
        for _, e in ipairs(Picked.list) do if e.kind == "item" then items = items + 1 end end
        return items >= 2, "fewer than two items"
    end, run = function() Select.compare() end },
    { id = "clear", icon = "close", label = function() return t("pickedClear") end, run = function()
        Picked.clear()
        if Select.current and (Select.current.kind == "picked" or Select.current.kind == "compare") then Select.clear() end
    end },
}

-- A saved collection: its members join what is picked, and the picks are shown.
function Actions.openCollection(collection)
    Picked.addAll(collection.members, collection.query and { query = collection.query, total = collection.total or #collection.members })
    Select.picked()
end

-- Right-click menus for a saved search and a collection in the results.
function Actions.savedSearch(saved)
    return trace { { id = "delete", label = t("routeDelete"), icon = "close", run = function()
        Ask.confirm("search.delete", t("removeAsk", saved.name), function() if not Places.removeSearch(saved.name) then Game.tell("saveFailed") end end)
        return "asked"
    end } }
end
-- A snapshot pack's provider: what it gives and why, in words.
function Actions.sourceState(id)
    local Packs = require "SecondNature/Map/Packs"
    local p = Packs.providers[id]
    if not p then return "" end
    if Packs.settings.off[id] and p.cols then return t("source_off") end
    local version = p.manifest and tostring(p.manifest.version) or "?"
    if p.state == "ok" then return t(p.cols.n == 1 and "source_okOne" or "source_ok", tostring(p.cols.n), version) .. (p.keptFailed and ("  -  " .. t("source_keptFailed")) or "") end
    if p.state == "stale" or p.state == "older" then return t("source_" .. p.state, p.why or "", version) end
    if p.state == "quarantined" then return t("source_quarantined", p.why or "") end
    if p.state == "unapproved" then return t("source_unapproved", p.why or "") end
    if p.state == "incompatible" then return t("source_incompatible", p.why or "") end
    if p.state == "absent" then return t("source_absent") end
    return t("source_error", p.why or "")
end

-- The ledger of a source as lines to show: its mod, when first seen and last read, how its data may
-- be used, its schema and what is kept of it and for how long.
function Actions.sourceLedger(id)
    local Packs = require "SecondNature/Map/Packs"
    local p, l = Packs.providers[id], Packs.ledger[id]
    local lines = {}
    if not p or not l then return lines end
    local now = getTimestamp()
    local function days(at) return at and math.max(0, math.floor((now - at) / 86400)) or nil end
    -- A number of days as the words for it ("1 day ago", "5 days ago"; "?" when it is not known).
    local function daysAgoText(n) return t(n == 1 and "daysAgoOne" or "daysAgo", tostring(n or "?")) end
    local function daysText(n) return t(n == 1 and "daysCountOne" or "daysCount", tostring(n or "?")) end
    lines[#lines + 1] = t("source_ledgerFrom", l.mod or "?", l.workshop or "-", daysAgoText(days(l.since)), daysAgoText(days(l.read)))
    if l.approved then lines[#lines + 1] = t("source_accessAllowed", l.access or "-")
    elseif l.access then lines[#lines + 1] = t("source_accessStated", l.access)
    else lines[#lines + 1] = t("source_accessNone") end
    local m = p.manifest
    if m then
        lines[#lines + 1] = t("source_schema", tostring(m.schema or 1), tostring(Packs.SCHEMA))
        local keep = Packs.keepDays(m)
        if keep == 0 then lines[#lines + 1] = t("source_keepNone")
        else lines[#lines + 1] = t(m.retention and "source_keepStated" or "source_keepDefault", daysText(keep)) end
    end
    return lines
end

function Actions.sourceMenu(id)
    local Packs = require "SecondNature/Map/Packs"
    local p = Packs.providers[id]
    local rows = {}
    if not p then return rows end
    local m = p.manifest
    local function changed(what)
        if not Game.saveSources() then Game.tell("saveFailed") end
        Select.refresh()
        return what
    end
    -- What is said of the source is broken into lines the menu has room for (infoRows): the retention line was an entry
    -- wider than a 960 px screen (lab batch 9a), and the provider's own words (its name, licence, lineage) can be as long.
    infoRows("state", Actions.sourceState(id), rows)
    if m then
        infoRows("by", t("source_by", m.attribution), rows)
        infoRows("license", t("source_license", m.license), rows)
        infoRows("lineage", t("source_lineage", m.lineage), rows)
        if #m.unsupported > 0 then infoRows("unsupported", t("source_unsupported", table.concat(m.unsupported, ", ")), rows) end
    end
    -- The ledger: where it came from, how its data may be used, its schema and how long a copy is kept.
    for _, line in ipairs(Actions.sourceLedger(id)) do infoRows("ledger", line, rows) end
    rows[#rows + 1] = { id = "allow", label = t("source_allow"), icon = "map_checkmark",
        when = function()
            local l = Packs.ledger[id]
            return p.refused == "unapproved" and not (l and l.approved) and Game.loaded and not Work.busy("packs"), "nothing to allow"
        end,
        run = function()
            Packs.approve(id, getTimestamp())
            changed("allowed")
            return Game.reloadPacks() and "reading"
        end }
    rows[#rows + 1] = { id = "use", label = t("source_use"), icon = "map_eye", checked = function() return not Packs.settings.off[id] end,
        when = function() return p.cols ~= nil, "nothing to use" end,
        run = function()
            local step = Packs.setOn(id, Packs.settings.off[id] == true)
            Work.now("packsIndex", step, function() Select.refresh() end)
            return changed(Packs.settings.off[id] and "off" or "on")
        end }
    for _, field in ipairs(Packs.FIELDS) do
        rows[#rows + 1] = { id = "first_" .. field, label = t("source_first_" .. field), checked = function() return Packs.first(field) == id end,
            when = function() return Packs.usable(id), "not in use" end,
            run = function() Packs.prefer(id, field) return changed(field) end }
    end
    -- Only what is kept with the world can be forgotten: an installed pack would be read
    -- again on the next load (turn it off instead). Not while packs are being read.
    rows[#rows + 1] = { id = "forget", label = t("source_forget"), icon = "close",
        when = function()
            if Work.busy("packs") then return false, "packs are being read" end
            -- A source that cannot be used (its pack is installed, but its data is not read) can have its copy and choices let go too.
            return p.state == "absent" or p.state == "unapproved" or p.state == "incompatible", "its pack is installed and in use (turn it off instead)"
        end,
        run = function()
            Ask.confirm("source.forget", t("source_forgetAsk", (m and m.name) or id), function()
                -- A job: it says `saveFailed` itself if it ends without the source forgotten.
                if not Game.forgetSource(id, function() Select.refresh() end) then Game.tell("saveFailed") return false end
                return true
            end)
            return "asked"
        end }
    rows[#rows + 1] = { id = "reload", label = t("source_reload"), icon = "switch", when = function() return Game.loaded and not Work.busy("packs"), "busy" end,
        run = function() return Game.reloadPacks() and "reading" end }
    return trace(rows)
end

function Actions.savedCollection(collection)
    return trace {
        { id = "open", label = t("showOnMap"), icon = "map_eye", run = function() Actions.openCollection(collection) end },
        { id = "delete", label = t("routeDelete"), icon = "close", run = function()
            Ask.confirm("collection.delete", t("removeAsk", collection.name), function() if not Places.removeCollection(collection.name) then Game.tell("saveFailed") end end)
            return "asked"
        end },
    }
end

-- What a saved search depends on besides its words: the mods, the game's version and the
-- language its names are in.
function Actions.fingerprint()
    return { mods = Game.activeMods(), game = getCore():getVersion(), language = tostring(Translator.getLanguage()) }
end

-- Was a saved search made with what is running now? Mod order does not matter.
function Actions.sameMade(made)
    if not made then return true end
    local now = Actions.fingerprint()
    local a, b = {}, {}
    for i, m in ipairs(made.mods or {}) do a[i] = m end
    for i, m in ipairs(now.mods) do b[i] = m end
    Sort.sort(a, Sort.lower, nil) Sort.sort(b, Sort.lower, nil)
    return table.concat(a, ",") == table.concat(b, ",") and made.game == now.game and made.language == now.language
end

-- Saves what is in the search field under a name.
function Actions.saveSearch(query, playerNum)
    local before = current
    setSeat(playerNum)
    Ask.text("search.save", t("saveSearchAsk"), "", function(name)
        local function save() if not Places.saveSearch(name, query, Actions.fingerprint()) then Game.tell("saveFailed") end end
        if Places.find(Places.searches, name) then Ask.confirm("search.replace", t("replaceAsk", name), save) else save() end
    end)
    setSeat(before)
end

-- Items --------------------------------------------------------------------

local function findJob(ctx)
    local x, y = Game.position(ctx.player)
    local job = Search.whereJob(ctx.group, x, y, Game.discovered(), 4)
    return job.step, job
end
local function findChildren(ctx, job)
    local rows, where = {}, job.result
    for i = 1, math.min(4, #where.seen) do
        local row = where.seen[i]
        if row.d > 4 then
            local target = Targets.container(row.record)
            rows[#rows + 1] = { id = "seen" .. tostring(i), icon = i == 1 and "map_eye" or nil, label = t("findSeen", tostring(row.count), target.name, Game.distance(row.d)),
                tooltip = function() return t(row.record.count == 1 and "lastSeenOne" or "lastSeen", ago(getGameTime():getWorldAgeHours() - row.record.at), tostring(row.record.count)) end,
                run = function() return Actions.openMap(target.x, target.y, function() Select.item(ctx.group) end, nil, ctx.playerIndex) end }
        end
    end
    for i, row in ipairs(where.likely) do
        local target = Targets.building(row.building)
        local word = row.special and t("someFixtures") or t("chance" .. Loot.word(row.top))
        -- Where the game's loot there is not the tables': a few words, and the sentence as the tip.
        local tag, why = Why.lootTag(row.loot, t), Why.loot(row.loot, t)
        if tag then word = word .. " (" .. tag .. ")" end
        rows[#rows + 1] = { id = "likely" .. tostring(i), icon = target.icon, label = t("findLikely", target.name, word, Game.distance(row.d)),
            tooltip = why and function() return why end or nil,
            run = function() return Actions.openMap(target.x, target.y, function() Select.item(ctx.group) end, nil, ctx.playerIndex) end }
    end
    rows[#rows + 1] = { id = "all", icon = "map_question", label = t("findAll"), run = function() return Actions.openMap(nil, nil, function() Select.item(ctx.group) end, nil, ctx.playerIndex) end }
    return rows
end
Actions.inventory = trace {
    { id = "find", job = whenIndexIdle(findJob), icon = "map_question", label = function(ctx) return ctx.group and t("find", ctx.group.name) or "" end,
        when = function(ctx)
            if not ready() then return false, "index not ready" end
            if not ctx.group then return false, "not one kind of item" end
            if not ISWorldMap.IsAllowed() then return false, "map not allowed here" end
            for _, item in ipairs(ctx.group.types) do
                if Loot.byItem[item] or not Tables.isEmpty(Memory.byItem[item] or {}) then return true end
            end
            local off = Search.lootOff()
            if off == "nameless" then return false, "seen nowhere, and loot is off (multiplier 0) except maybe in regions with no name, which the tables cannot list" end
            return false, off and "seen nowhere, and loot is off (multiplier 0)" or "spawns nowhere and seen nowhere"
        end,
        children = findChildren },
}

-- The watch list --------------------------------------------------------------

-- The ID an item is kept under: the one already on the list for any ID of its name's group, else the
-- first of them (the language does not change it).
local function watchedId(group)
    for _, id in ipairs(group.types) do
        if Watched.has(id) then return id, true end
    end
    return group.types[1], false
end

-- Takes an item off the list. `name` is what it was called when this was asked, for the log and the player.
function Actions.unwatch(id, name)
    if not Watched.remove(id) then return false, "not on the list" end
    local saved = Game.saveWatched()
    if not saved then Game.tell("saveFailed") end
    log:event("watched", { what = "removed", item = id, name = name, listed = Watched.count, saved = saved })
    return "stopped watching " .. tostring(name)
end

-- The entry of one watched item in the list in "What I remember" (ui/Dock): stop telling about it.
function Actions.unwatchEntry(id, name)
    return one { id = "unwatch", label = function() return t("watchStop") end,
        when = function() if not Game.loaded then return false, "still loading" end return Watched.has(id), "not on the list" end,
        run = function() return Actions.unwatch(id, name) end }
end

-- On a search result for an item: ask to be told when a container looked into holds one (Watch.watchedHere),
-- and ask to stop. The list is shown, with a way to remove each entry, in "What I remember".
Actions.item = trace {
    { id = "watch", icon = "map_eye", label = function(ctx) return t("watchItem") end,
        when = function(ctx)
            if not Game.loaded then return false, "still loading" end
            if not ctx.group then return false, "not one kind of item" end
            local _, listed = watchedId(ctx.group)
            if listed then return false, "already on the list" end
            return true
        end,
        run = function(ctx)
            local id = watchedId(ctx.group)
            local ok, why = Watched.add(id, getGameTime():getWorldAgeHours())
            if not ok then
                if why == "full" then Game.tell("watchFull", tostring(Watched.MOST))
                elseif why == "bad" then Game.tell("watchBad") end
                log:event("watched", { what = "not added", item = id, name = ctx.group.name, why = why, listed = Watched.count })
                return false, why
            end
            local saved = Game.saveWatched()
            if not saved then Game.tell("saveFailed") end
            log:event("watched", { what = "added", item = id, name = ctx.group.name, listed = Watched.count, most = Watched.MOST, saved = saved })
            Game.told("watchAdded", ctx.group.name)
            return "watching " .. ctx.group.name
        end },
    { id = "unwatch", icon = "stop", label = function(ctx) return t("watchStop") end,
        when = function(ctx)
            if not Game.loaded then return false, "still loading" end
            if not ctx.group then return false, "not one kind of item" end
            local _, listed = watchedId(ctx.group)
            if not listed then return false, "not on the list" end
            return true
        end,
        run = function(ctx) return Actions.unwatch((watchedId(ctx.group)), ctx.group.name) end },
}

-- Puts in what the module's parts call into this one, once, when the module installs (nothing is put in at load): the game's
-- map glyphs as the core's icons and the pin colour (Targets), the selection's slots for the index (Select), what a route says
-- when a way in is worked out (Route's slots) and the turns menu the navigation view opens (Navigate).
function Actions.install()
    Targets.install()
    Select.install()
    Route.onApproach, Route.onEntry, Route.onRefuse = onApproach, onEntry, onRefuse
    Navigate.turnMenu = turnChildren
end

return Actions
