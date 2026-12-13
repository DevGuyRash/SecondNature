-- One panel at the bottom left of the map that shows either what is selected or the trip.
-- It exists only while there is something to show. The rows are the core's list (Kit.rows: its row kinds, per-row menus of core
-- entries, drag and keyboard reorder, keyboard and controller), the tabs and buttons the core's widgets, the menus the core's
-- Menu; the views here only say what the rows are. The panel is an ordinary child of the map (Install attaches it as `mapDock`)
-- and belongs to the map's player.
require "ISUI/ISPanelJoypad"
local Theme = require "SecondNature/Core/UI/Theme"
local Kit = require "SecondNature/Core/UI/Kit"
local Rows = require "SecondNature/Core/UI/Kit/Rows"
local Menu = require "SecondNature/Core/UI/Menu"
local Words = require "SecondNature/Map/Words"
local Actions = require "SecondNature/Map/UI/Actions"
local Select = require "SecondNature/Map/UI/Select"
local Targets = require "SecondNature/Map/UI/Targets"
local Navigate = require "SecondNature/Map/UI/Navigate"
local MapLayer = require "SecondNature/Map/UI/MapLayer"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Memory = require "SecondNature/Core/World/Memory"
local Vehicles = require "SecondNature/Map/Vehicles"
local World = require "SecondNature/Core/World/Buildings"
local Names = require "SecondNature/Map/Names"
local Items = require "SecondNature/Map/Items"
local Loot = require "SecondNature/Map/Loot"
local Search = require "SecondNature/Map/Search"
local Why = require "SecondNature/Map/Why"
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local Format = require "SecondNature/Map/Format"
local Picked = require "SecondNature/Map/Picked"
local Places = require "SecondNature/Map/Places"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")

local Dock = ISPanelJoypad:derive("SecondNatureMapDock")
local t = Words.t
local colors = Theme.colors

local SITE = "map.dock"

-- A row with an item's own icon (the game draws it from the item's script): the core's usual row with the room for an icon kept
-- empty (`icon = false`) and the item drawn into it. Put among the core's row kinds when the first dock is made, not at load.
local function itemKind()
    if Rows.kinds.mapitem then return end
    local base = Rows.kinds.row
    Rows.kind("mapitem", {
        click = base.click,
        measure = base.measure,
        draw = function(self, row, x, y, w, h, hovered, data)
            base.draw(self, row, x, y, w, h, hovered, data)
            local m = Theme.metrics()
            -- Where the usual row puts an icon: after the tick box, when there is one.
            local left = x + (row.check ~= nil and (math.floor(m.smallH * 0.8) + m.gap) or 0)
            local size = m.smallH + 6
            self:drawScriptItemIcon(row.script, left, y + math.floor((h - size) / 2), row.faded and 0.5 or 1, size, size)
        end,
    })
end

function Dock:new(map)
    itemKind()
    MapLayer.installIcons()
    local o = ISPanelJoypad.new(self, 10, 0, 380, 200)
    o.map = map
    o.playerNum = map.playerNum
    -- The palette's own tables: a contrast change reaches the panel at once.
    o.backgroundColor, o.borderColor = colors.window, colors.border
    o.mode, o.version = nil, nil
    return o
end

-- The player this panel is for: the map's (the one map is shown to whoever opened it).
function Dock:character()
    return Select.characterOf(self.playerNum)
end

-- A context for the core Menu and Menu.run: the panel's player, the module, the list to give the controller back to.
function Dock:context(fields)
    fields.module, fields.playerIndex, fields.player = "map", self.playerNum, self:character()
    if fields.focus == nil then fields.focus = self.list end
    return fields
end

-- A row of the core's list for a heading.
local function head(text) return { kind = "head", text = text } end

-- Explore, Plan, Navigate and Memory: four views of the same things, one at a time. Plan
-- and Navigate are the one route and the one trip: choosing one changes what is shown, not
-- the route, and starting or pausing from either is the same start or pause.
function Dock:tabName()
    local sel = Select.current
    return sel and (sel.kind == "memory" and "memory" or "explore") or (self.nav and "navigate" or "plan")
end

function Dock:tabs()
    local last = Select.last
    local tabs = {}
    if Picked.count() > 0 or last then tabs[#tabs + 1] = { id = "explore", title = t("tabExplore") } end
    if Route.exists() then
        tabs[#tabs + 1] = { id = "plan", title = t("tabPlan") }
        tabs[#tabs + 1] = { id = "navigate", title = t("tabNavigate") }
    end
    tabs[#tabs + 1] = { id = "memory", title = t("tabMemory") }
    self.tabStrip:setTabs(tabs)
    self.tabStrip.current = self:tabName()
end

-- A tab chosen.
function Dock:chooseTab(id)
    Actions.cancelRoadMenu(self.list)
    local last = Select.last
    if id == "explore" then
        if Picked.count() > 0 and not last then Select.picked() elseif last then Select.set(last, "back") end
    elseif id == "plan" then
        self.nav = false
        Select.clear()
        self:showTrip()
    elseif id == "navigate" then
        self.nav = true
        Select.clear()
        self:showTrip()
    elseif id == "memory" then Select.memory() end
    -- What is shown may not be what was chosen (nothing to explore): the strip says what is shown.
    self.tabStrip.current = self:tabName()
end

function Dock:createChildren()
    local m = Theme.metrics()
    self.tabStrip = Kit.tabs(self, {}, function(id) self:chooseTab(id) end, { id = SITE })
    self.closeButton = Kit.icon(self, "Panel_Icon_Close", 20, function() self:dismiss("button") end, { id = SITE })
    self.list = Kit.rows(self, { id = SITE, module = "map", player = self.playerNum,
        onBack = function() self:dismiss("controller") if self.playerNum ~= nil then setJoypadFocus(self.playerNum, self.map) end end,
        onReorder = function(row, to)
            -- Rows may start with a heading, so translate back to stop positions.
            local trace = log:begin("stop.drag", { stop = row.stop.name, to = to }, self:character())
            local target = self.list.rows[to]
            local at = target and target.stop and Route.indexOf(target.stop) or #Route.plan.stops
            local ok = Actions.moveStop(row.stop, at)
            trace:finish(ok and "moved" or "unchanged", { route = Route.summary() })
        end })
    self.buttons = {}
    for i = 1, 3 do
        local b = Kit.button(self, "", function(button)
            if button.action then Menu.run(button.action, button.ctx)
            elseif button.open then button.open(button:getAbsoluteX(), button:getAbsoluteY() - 4) end
        end, { id = SITE })
        b:setVisible(false)
        self.buttons[i] = b
    end
end

function Dock:onMouseDown() return true end
function Dock:onMouseUp() return true end
function Dock:onMouseMove() return true end
function Dock:onRightMouseDown() return true end
function Dock:onRightMouseUp() return true end
function Dock:onMouseWheel(del)
    self.list:onMouseWheel(del)
    return true
end

-- Closing a card returns to the trip if there is one; closing the trip only
-- hides it, because clearing a route is a separate, deliberate action.
function Dock:dismiss(how)
    Actions.cancelRoadMenu(self.list)
    if Select.current then
        log:detail("dock", { what = "card closed", how = how, title = Select.current.title })
        Select.clear()
    else
        log:detail("dock", { what = "trip hidden", how = how })
        self.hideTrip = true
    end
    self.version = nil
end

function Dock:showTrip()
    self.hideTrip = false
    if Select.current then Select.clear() end
    self.version = nil
end

-- A row's own menu with the sentences behind its tag in front, as information rows.
local function explained(sentences, entries)
    local out = Actions.explainActions(sentences)
    for _, entry in ipairs(entries) do out[#out + 1] = entry end
    return out
end

-- The menu of a row that has only sentences behind it: they, as information rows.
local function explainMenu(sentences)
    return function(_, sx, sy, list)
        Navigate.openMenu(list, Actions.explainActions(sentences), { surface = list and list.surface or "card" }, sx, sy, false)
    end
end

-- `result` (optional): what the row stands for, given "Why this result" in its menu.
-- `sentences` (optional): the full sentences behind the row's tag, in front of the menu as information rows.
local function placeMenu(target, result, sentences)
    return function(_, sx, sy, list)
        local entries = result and Actions.withWhy(Actions.place, result) or Actions.place
        if sentences then entries = explained(sentences, entries) end
        Navigate.openMenu(list, entries, { surface = "card", target = target, x = target.x, y = target.y }, sx, sy, false)
    end
end

-- The surface a list's menus are logged under, by the view it shows.
function Dock.surfaceOf(view) return view.trip and "trip" or (view.navigate and "navigate" or (view.picked and "picked" or "card")) end

-- A row is known across rebuilds by its key: a place by what and where it is.
local function placeKey(target) return tostring(target.kind) .. ":" .. tostring(target.name) .. ":" .. tostring(Num.round(target.x)) .. "," .. tostring(Num.round(target.y)) end

local function placeRow(target, sub, right, result)
    return { key = placeKey(target), title = target.name, sub = sub, right = right, icon = target.icon, menu = placeMenu(target, result), run = function()
        Actions.centerOn(target.x, target.y)
        log:detail("dock", { what = "row shown on map", target = Targets.summary(target) })
    end }
end

local function moreRow(n, who)
    -- Where the server does not allow the whole map, the count is all there is.
    if not Options.allowed("unexplored") then return { title = t("unexploredMore", tostring(n)), icon = "map_eye" } end
    return { title = t("unexploredMore", tostring(n)), icon = "map_eye", run = function()
        local trace = log:begin("unexplored.show", { hidden = n }, who)
        local ok, why = Options.set("unexplored", true)
        Select.refresh()
        trace:finish(ok and "shown" or "refused", { why = not ok and tostring(why or "not set") or nil })
    end }
end

local function containerNames(containers)
    local rows = {}
    for id, chance in pairs(containers) do rows[#rows + 1] = { name = id == "other" and t("otherContainers") or Names.container(id), chance = chance } end
    Sort.sort(rows, function(a, b)
        if a.chance ~= b.chance then return a.chance > b.chance end
        return a.name < b.name
    end, nil)
    local out = {}
    for i = 1, math.min(2, #rows) do out[i] = rows[i].name end
    return table.concat(out, ", ")
end

-- The views take `who` (the panel's player: a character; nobody given: the route's follower, else the player at the controls).
local function itemView(sel, who)
    local x, y = Game.position(who)
    local w, rows = sel.where, {}
    if not w then return { title = sel.title, sub = Items.categoryName(sel.group), rows = { { title = Select.waitText(sel) } }, script = sel.group.script } end
    if #w.seen > 0 then
        rows[#rows + 1] = head(t("seenHeader"))
        for i = 1, math.min(#w.seen, 30) do
            local s = w.seen[i]
            local sub = t("seenRow", tostring(s.count), Actions.ago(getGameTime():getWorldAgeHours() - s.record.at))
            if s.record.mine then sub = t("yours") .. "  -  " .. sub end
            rows[#rows + 1] = placeRow(Targets.container(s.record), sub, Game.distance(Geom.dist(x, y, s.record.x, s.record.y)), nil)
        end
    end
    if #w.likely > 0 then
        rows[#rows + 1] = head(t("likelyHeader"))
        for k, row in ipairs(w.likely) do
            if k > Select.WHERE then break end
            local b = row.building
            local progress = Memory.progress(b)
            local word = row.special and t("someFixtures") or t("chance" .. Loot.word(row.top))
            -- Where the game's loot there is not the tables' (Why.lootTag; the building's view says why).
            local tag = Why.lootTag(row.loot, t)
            if tag then word = word .. " (" .. tag .. ")" end
            local sub = t("likelyRow", word, Names.room(row.room), containerNames(row.containers))
            if Memory.finished(b) then sub = t("progress_" .. progress) .. "  -  " .. sub end
            -- Where the game's loot there differs, "Why this result" in its menu says how.
            local why = row.loot and { kind = "building", loot = row.loot, evidence = { "likely" } } or nil
            local r = placeRow(Targets.building(b), sub, Game.distance(Geom.dist(x, y, b.cx, b.cy)), why)
            r.faded = Memory.finished(b)
            rows[#rows + 1] = r
        end
    end
    if w.hidden > 0 then rows[#rows + 1] = moreRow(w.hidden, who) end
    -- Loot off: no likely place because nothing spawns, not because none was found (Search.lootOff).
    local off = Search.lootOff()
    if off then rows[#rows + 1] = { title = Why.lootOffShort(off, t), tone = "dim", explain = { Why.lootOff(off, t) } } end
    local other = {}
    if not Tables.isEmpty(w.sources.anywhere) then other[#other + 1] = t("anyRoom", containerNames(w.sources.anywhere)) end
    if not Tables.isEmpty(w.sources.zombies) then
        local names = {}
        for outfit in pairs(w.sources.zombies) do names[#names + 1] = outfit == "any" and t("anyZombie") or string.gsub(outfit, "_", " ") end
        Sort.sort(names, Sort.lower, nil)
        for i = #names, 5, -1 do names[i] = nil end
        other[#other + 1] = t("onZombies", table.concat(names, ", "))
    end
    if not Tables.isEmpty(w.sources.vehicles) then
        local kinds = Tables.count(w.sources.vehicles)
        other[#other + 1] = t(kinds == 1 and "inVehiclesOne" or "inVehicles", tostring(kinds))
    end
    if not Tables.isEmpty(w.sources.bags) then
        local names = {}
        for bag in pairs(w.sources.bags) do names[#names + 1] = Items.name("Base." .. bag) end
        Sort.sort(names, Sort.lower, nil)
        for i = #names, 4, -1 do names[i] = nil end
        other[#other + 1] = t("inBags", table.concat(names, ", "))
    end
    if #other > 0 then
        rows[#rows + 1] = head(t("otherHeader"))
        for _, line in ipairs(other) do rows[#rows + 1] = { title = line } end
    end
    if #rows == 0 then rows[1] = { title = t("noSources") } end
    return { title = sel.title, sub = Items.categoryName(sel.group), rows = rows, script = sel.group.script }
end

local function roomsView(sel, who)
    local x, y = Game.position(who)
    local rows = {}
    if not sel.list then return { title = sel.title, rows = { { title = Select.waitText(sel) } }, icon = sel.icon } end
    for i = 1, math.min(#sel.list, Select.SHOWN) do
        local b = sel.list[i].building
        local progress = Memory.progress(b)
        local r = placeRow(Targets.building(b), progress and t("progress_" .. progress) or t(World.roomTotal(b) == 1 and "roomsCountOne" or "roomsCount", tostring(World.roomTotal(b))), Game.distance(Geom.dist(x, y, b.cx, b.cy)), nil)
        r.faded = Memory.finished(b)
        rows[#rows + 1] = r
    end
    if #sel.list == 0 then rows[1] = { title = t("noneKnown") } end
    if sel.hidden > 0 then rows[#rows + 1] = moreRow(sel.hidden, who) end
    return { title = sel.title, sub = t("placesKnown", tostring(sel.total)), rows = rows, icon = sel.icon }
end

local function buildingRows(b, rows, sel)
    local contents = sel.contents
    local records = Memory.inBuilding(b)
    local totals = {}
    for _, record in ipairs(records) do
        if not record.ignored then for item, n in pairs(Memory.itemsOf(record)) do totals[item] = (totals[item] or 0) + n end end
    end
    local _, list = Actions.contentLines(totals, 1)
    if #list > 0 then
        rows[#rows + 1] = head(t(#records == 1 and "seenHereOne" or "seenHere", tostring(#records)))
        for i = 1, math.min(#list, 40) do
            local group = Items.byType[list[i].item]
            rows[#rows + 1] = { title = list[i].name, right = "x" .. tostring(list[i].n), script = group and group.script, run = group and function() Select.item(group) end or nil }
        end
    end
    local changed = 0
    for _, record in ipairs(records) do if record.change then changed = changed + 1 end end
    if changed > 0 then rows[#rows + 1] = { title = t(changed == 1 and "changedHereOne" or "changedHere", tostring(changed)), tone = "warn" } end
    if not contents then
        rows[#rows + 1] = head(t("couldBeHere"))
        rows[#rows + 1] = { title = Select.waitText(sel) }
    elseif #contents > 0 or Search.lootOff() or (contents.loot and (contents.loot.zone == "nameless" or contents.loot.zone == "empty")) then
        rows[#rows + 1] = head(t("couldBeHere"))
        -- Where the game's loot in this building is not the tables', what it is (Why.loot); with
        -- nothing left to list, only where that is why (all of it in a region with no name).
        local loot = Why.loot(contents.loot, t)
        if loot then
            local tag = Why.lootTag(contents.loot, t)
            if tag then rows[#rows + 1] = { title = t("lootHere", tag), tone = "dim", explain = { loot } }
            else rows[#rows + 1] = { title = loot, tone = "dim", wrap = true } end
        end
        -- Loot off: nothing listed because nothing spawns (Search.lootOff), said as that.
        local off = Search.lootOff()
        if off then rows[#rows + 1] = { title = Why.lootOffShort(off, t), tone = "dim", explain = { Why.lootOff(off, t) } }
        elseif #contents == 0 then rows[#rows + 1] = { title = t("couldBeNothing") } end
        local used, n = {}, 0
        for _, row in ipairs(contents) do
            local group = Items.byType[row.item]
            if not used[group.name] then
                used[group.name] = true
                n = n + 1
                rows[#rows + 1] = { title = group.name, right = row.special and t("someFixtures") or t("chance" .. Loot.word(row.chance)), script = group.script, run = function() Select.item(group) end }
                if n >= 40 then break end
            end
        end
    end
end

local function targetView(sel, who)
    local target, rows = sel.target, {}
    local x, y = Game.position(who)
    local sub = Game.distance(Geom.dist(x, y, target.x, target.y)) .. " " .. Geom.compass(x, y, target.x, target.y)
    if target.kind == "building" then
        local b = target.ref
        local state = Memory.building(b.id)
        local progress = Memory.progress(b)
        if progress then sub = sub .. "  -  " .. ((state.known or 0) > 0 and not state.done and Actions.searchedText(b.id) or t("progress_" .. progress)) end
        buildingRows(b, rows, sel)
        -- The rule is per container; show the most hopeful one.
        for _, record in ipairs(Memory.inBuilding(b)) do
            local text, status = Actions.restockText(record)
            if text and status.state == "possible" then table.insert(rows, 1, { title = text, tone = "good" }) break end
        end
    elseif target.kind == "container" then
        local record = target.ref
        sub = sub .. "  -  " .. Actions.ago(getGameTime():getWorldAgeHours() - record.at)
        if record.mine then sub = sub .. "  -  " .. t("yours") end
        if record.gone then rows[#rows + 1] = { title = t("containerGone"), tone = "bad" } end
        local change, restock = Actions.changeText(record), Actions.restockText(record)
        if change then rows[#rows + 1] = { title = change, tone = "warn" } end
        -- A claim that says how far it is from enough runs long: broken to the list's width as it is now, none cut (Rows `wrap`).
        if restock then rows[#rows + 1] = { title = restock, wrap = true } end
        local others = Actions.othersSince(record)
        if others then rows[#rows + 1] = { title = others, tone = "warn" } end
        local revisit, progress = Actions.revisitText(record)
        -- The forecast, its score and its bin run long: broken to the list's width as it is now, none of it cut (Rows `wrap`).
        if revisit then rows[#rows + 1] = { title = revisit, tone = "dim", wrap = true } end
        if progress then rows[#rows + 1] = { title = progress, tone = "dim", wrap = true } end
        local _, list = Actions.contentLines(Memory.itemsOf(record), 1)
        for _, item in ipairs(list) do
            local group = Items.byType[item.item]
            rows[#rows + 1] = { title = item.name, right = "x" .. tostring(item.n), script = group and group.script, run = group and function() Select.item(group) end or nil }
        end
        if #list == 0 then rows[#rows + 1] = { title = t("empty") } end
    elseif target.kind == "saved" then
        local place = target.ref
        -- A long note on as many lines as it takes.
        if string.find(place.note or "", "%S") then rows[#rows + 1] = { title = place.note, wrap = true } end
        local facts = {}
        if place.folder then facts[#facts + 1] = t("inFolder", place.folder) end
        if place.tags then facts[#facts + 1] = table.concat(place.tags, ", ") end
        local floor = Words.floor(place.z)
        if floor then facts[#facts + 1] = floor end
        if not Places.shown(place) then facts[#facts + 1] = t("notOnMap") end
        if #facts > 0 then rows[#rows + 1] = { title = table.concat(facts, "  -  "), tone = "dim" } end
    elseif target.kind == "vehicle" then
        local v = target.ref
        rows[#rows + 1] = { title = t("vehicleLeft", Actions.ago(getGameTime():getWorldAgeHours() - v.at)) }
        if v.fuel and v.capacity and v.capacity > 0 then rows[#rows + 1] = { title = t("vehicleFuel", tostring(Num.round(v.fuel / v.capacity * 100))) } end
        for _, record in pairs(v.cargo or {}) do
            if record.count > 0 then
                rows[#rows + 1] = head(Targets.container(record).name)
                local _, list = Actions.contentLines(Memory.itemsOf(record), 1)
                for _, item in ipairs(list) do
                    local group = Items.byType[item.item]
                    rows[#rows + 1] = { title = item.name, right = "x" .. tostring(item.n), script = group and group.script, run = group and function() Select.item(group) end or nil }
                end
            end
        end
    end
    return { title = target.name, sub = sub, rows = rows, icon = target.icon, target = target }
end

-- Why a leg is a straight line, where the player can do something about it.
-- A straight leg for a reason that is not a fault (close by, shorter on foot) says it in its own short words,
-- with the sentence in the stop's menu (WHY_SENTENCE).
local WHY = { ["close"] = "whyClose", ["shorter on foot"] = "whyFoot", ["inside a no-go area"] = "whyArea", ["no road nearby"] = "whyNoRoad", ["no connected road"] = "whyNoWay", ["avoided roads"] = "whyAvoided", ["the chosen road cannot be reached"] = "whyChosen", ["no route under turn rules"] = "whyTurns" }

local WHY_SENTENCE = {
    ["close"] = function() return t("whyCloseWhy", Game.distance(Route.DIRECT)) end,
    ["shorter on foot"] = function() return t("whyFootWhy", tostring(Route.FOOT_WAY)) end,
}

local KIND_ICON = { item = "map_question", place = "map_skyscraper", street = "map_arroweast", saved = "map_star", vehicle = "map_steeringwheel", route = "map_target",
    building = "map_skyscraper", container = "map_lock", fixture = "map_lock", search = "map_question", collection = "map_star" }

-- Everything picked, each with a tick to let it go, in the order picked; the first few
-- hundred, past which a list is no help.
local MOST_ROWS = 200
local function pickedView(sel, who)
    local rows, x, y = {}, Game.position(who)
    local found = {}
    for _, f in ipairs(sel.found or {}) do found[f.entry.key] = f end
    -- The saved places by id, made the first time a picked one is not found: one with the id of a place here is held back, not gone.
    local byId = nil
    local function placeOf(id)
        if not byId then
            byId = {}
            for _, p in ipairs(Places.list) do if p.id ~= nil then byId[p.id] = p end end
        end
        return byId[id]
    end
    for i, e in ipairs(Picked.list) do
        if i > MOST_ROWS then
            rows[#rows + 1] = { title = t("andMore", tostring(#Picked.list - MOST_ROWS)) }
            break
        end
        local f = found[e.key]
        local target = f and f.target
        local group = e.kind == "item" and Items.byType[e.id]
        -- Until it is worked out, nothing is said about where it is.
        local where, heldBy = "", nil
        if f and not target then
            local placed = e.kind == "saved" or e.kind == "container" or e.kind == "vehicle" or e.kind == "building"
            heldBy = e.kind == "saved" and e.id ~= nil and placeOf(e.id) or nil
            where = "  -  " .. (heldBy and t("pickedHeldBack") or (placed and t("pickedGone") or t("pickedNotOne")))
        end
        local row = { title = e.title, icon = not group and KIND_ICON[e.kind] or nil, script = group and group.script or nil,
            sub = t("kind_" .. e.kind) .. where,
            right = target and Game.distance(Geom.dist(x, y, target.x, target.y)) or nil,
            explain = heldBy and { t("pickedHeldBackWhy", heldBy.name) } or nil,
            key = "pick:" .. tostring(e.key), check = Picked.has(e.key), flip = function() Picked.remove(e.key) end }
        if target then
            row.run = function() Actions.centerOn(target.x, target.y) end
            row.menu = placeMenu(target, nil, nil)
        elseif group then row.run = function() Select.item(group) end end
        rows[#rows + 1] = row
    end
    -- Picked places the pins setting leaves off the map: said, not left to be noticed.
    if (sel.unpinned or 0) > 0 then
        rows[#rows + 1] = { title = t("pickedNotPinned", tostring(sel.unpinned)), icon = "map_eye", explain = { t("pickedNotPinnedWhy", tostring(Options.get("pins"))) } }
    end
    if #rows == 0 then rows[1] = { title = t("noneKnown") } end
    return { title = t("picked"), sub = t("pickedCount", tostring(#Picked.list)), rows = rows, icon = "map_checkmark", picked = true }
end

-- Items side by side.
local function compareView(sel)
    local rows = {}
    if not sel.compare then return { title = t("compare"), rows = { { title = Select.waitText(sel) } }, icon = "map_checkmark" } end
    for _, c in ipairs(sel.compare) do
        local weight = c.weight and string.format("%.2f", c.weight) or "?"
        local sub
        -- The tables' figure for a kind of room; where the game's loot differs somewhere, a tag
        -- as the likely rows have one says so (Why.tagged, Search.lootKind).
        local off = Search.lootOff()
        if c.room then sub = t("compareRow", weight, tostring(c.seen), Why.tagged(t("chance" .. Loot.word(c.chance)), c.loot, t), Names.room(c.room))
        elseif c.elsewhere then sub = t("compareElsewhere", weight, tostring(c.seen), t("found_" .. c.elsewhere))
        -- Loot off: the tables, read at none, hold nothing, so "not in loot tables" would say too much.
        elseif off then sub = t("compareElsewhere", weight, tostring(c.seen), Why.lootOffShort(off, t))
        else sub = t("compareNone", weight, tostring(c.seen)) end
        rows[#rows + 1] = { title = c.group.name, sub = sub, script = c.group.script, right = Items.categoryName(c.group), run = function() Select.item(c.group) end }
    end
    return { title = t("compare"), sub = t("pickedCount", tostring(#rows)), rows = rows, icon = "map_checkmark" }
end

-- What is remembered: changes first, then what may have restocked, then the nearest.
local function memoryView(sel)
    local m = sel.memory
    if not m then return { title = t("memory"), rows = { { title = Select.waitText(sel) } }, icon = "map_eye" } end
    local rows, now = {}, getGameTime():getWorldAgeHours()
    local function add(row, extra)
        local r = row.record
        local target = Targets.container(r)
        local sub = Actions.ago(now - r.at) .. "  -  " .. t(r.count == 1 and "itemsCountOne" or "itemsCount", tostring(r.count))
        -- What changed (or may have restocked) on a line of its own, broken to the list's width,
        -- and when and how many under it: none of it cut (as the journal's rows).
        rows[#rows + 1] = { title = target.name, sub = not extra and sub or nil, lines = extra and { extra, sub } or nil, icon = r.mine and "map_house" or "map_lock",
            right = Game.distance(row.d), menu = placeMenu(target, nil, nil), run = function() Select.target(target) Actions.centerOn(target.x, target.y) end }
    end
    -- Reminders, due first, and the journal of changes found between visits.
    local Journal = require "SecondNature/Map/Journal"
    if #Journal.reminders > 0 then
        rows[#rows + 1] = head(t("reminders", tostring(#Journal.reminders)))
        local list = {}
        for _, r in ipairs(Journal.reminders) do list[#list + 1] = r end
        -- Stable: reminders due at the same hour keep the order they were set in (table.sort left them in any order).
        Sort.sort(list, function(a, b) return a.due < b.due end, nil)
        for _, r in ipairs(list) do
            local left = r.due - now
            local due = left <= 0 and t("reminderNow") or (left < 48 and t("reminderInHours", tostring(math.ceil(left))) or t("reminderInDays", tostring(math.ceil(left / 24))))
            rows[#rows + 1] = { title = r.name, sub = due, icon = "map_exclamation", tone = r.due <= now and "warn" or nil, run = function() Actions.centerOn(r.x, r.y) end,
                menu = function(_, sx, sy, list2) Navigate.openMenu(list2, { { id = "dismiss", icon = "map_x", label = t("reminderDismiss"), run = function() return Journal.dismiss(r) end } }, { surface = "card" }, sx, sy, false) end }
        end
    end
    -- What the player asked to be told about when they see it, each with a way to stop.
    local Watched = require "SecondNature/Map/Watched"
    if Watched.count > 0 then
        rows[#rows + 1] = head(t("watchList", tostring(Watched.count), tostring(Watched.MOST)))
        for _, e in ipairs(Watched.entries()) do
            local id, group = e.id, Items.byType[e.id]
            local name = Items.name(id)
            rows[#rows + 1] = { title = name, sub = t("watchSince", Actions.ago(now - e.at)), icon = "map_eye", script = group and group.script,
                run = group and function() Select.item(group) end or nil,
                menu = function(_, sx, sy, list2) Navigate.openMenu(list2, { Actions.unwatchEntry(id, name) }, { surface = "card" }, sx, sy, false) end }
        end
    end
    if #Journal.entries > 0 then
        rows[#rows + 1] = head(t("journal", tostring(#Journal.entries)))
        for _, e in ipairs(Journal.recent(15)) do
            -- What changed, when, and what that time cannot rule out, each on lines of its own.
            local row = Actions.journalRow(e, now, isClient())
            row.run = e.x and function() Actions.centerOn(e.x, e.y) end or nil
            rows[#rows + 1] = row
        end
    end
    if #m.changed > 0 then
        rows[#rows + 1] = head(m.changedAll > #m.changed and t("memoryChangedSome", tostring(#m.changed), tostring(m.changedAll)) or t("memoryChanged", tostring(#m.changed)))
        for _, row in ipairs(m.changed) do add(row, Actions.changeText(row.record)) end
    end
    if #m.restock > 0 then
        rows[#rows + 1] = head(t("memoryRestock", tostring(#m.restock), tostring(#m.nearest)))
        for _, row in ipairs(m.restock) do add(row, row.restock) end
    end
    if #m.nearest > 0 then
        rows[#rows + 1] = head(t("memoryNearest"))
        for _, row in ipairs(m.nearest) do add(row) end
    else rows[#rows + 1] = { title = t("memoryNothing"), explain = { t("memoryNothingWhy") } } end
    return { title = t("memory"), sub = t("memorySummary", t(m.containers == 1 and "containersCountOne" or "containersCount", tostring(m.containers)), t(m.entered == 1 and "buildingsCountOne" or "buildingsCount", tostring(m.entered)), tostring(m.searched)), rows = rows, icon = "map_eye" }
end
Dock.memoryView = memoryView -- the tests build its rows

-- A fresh layout can recreate the row while the menu waits. Match its
-- proposal and view, not the row table. Use the same edge to show and
-- to choose the suggestion, provided its network is still there.
local function proposalMenu(p, index, sx, sy, list)
    local Roads = require "SecondNature/Map/Roads"
    local Travel = require "SecondNature/Map/Travel"
    local dock, plan, scroll = list.parent, Route.plan, list.scroll
    local x, y = list:getAbsoluteX(), list:getAbsoluteY()
    local record, edges, edge = Travel.offs[p.key], Roads.edges, nil
    local function current()
        return dock.map.mapDock == dock and dock.list == list and dock:isVisible() and dock:wanted() and dock:tabName() == "plan"
            and list.player == dock.map.playerNum and list:isVisible() and list.scroll == scroll
            and list:getAbsoluteX() == x and list:getAbsoluteY() == y and list.rows[index] and list.rows[index].proposal == p.key
            and Route.plan == plan and record and Travel.offs[p.key] == record and not record.dismissed and record.x == p.x and record.y == p.y
    end
    if not current() then return end
    local entries = explained({ t("offProposalHelp") }, {
        { id = "soft", icon = "map_arroweast", label = t("road_soft"), when = function() return edge ~= nil, "no road here" end,
            run = function()
                if not Roads.ready or Roads.edges ~= edges or not current() then return false end
                return Actions.edit(t("road_soft") .. "  -  " .. Actions.roadName(Roads.keyOf(edge)), function() return Route.chooseRoad(edge, "soft") end, function() Travel.dismiss(p.key) end)
            end },
        { id = "dismiss", icon = "map_x", label = t("offDismiss"), run = function() return current() and Travel.dismiss(p.key) end },
    })
    Actions.roadMenu(dock.map, sx, sy, { ctx = dock:context({ surface = "trip" }), entries = entries, current = current,
        job = Roads.ready and Roads.nearJob(p.x, p.y, 1, 30) or nil,
        finish = function(hit) edge = hit and hit.edge end })
end

local function tripView(who)
    local rows, number = {}, 0
    local view, legs = Trip.view, {}
    for _, leg in ipairs(Route.legs) do legs[leg.stop.id] = leg end
    -- Whether each stop and the end are reached in daylight (by the time estimated for each).
    local light, lightEnd = Navigate.dusk(Route.etas(view and view.remaining or nil, nil))
    for _, stop in ipairs(Route.plan.stops) do
        local target = Targets.stop(stop)
        local leg, sub, reasonLine = legs[stop.id], nil, nil
        if not stop.done then number = number + 1 end
        if stop.done then sub = stop.skipped and t("stopSkipped") or (stop.withoutRoad and t("stopReachedWithoutRoad") or t("stopReached"))
        elseif leg then
            local d = leg.length + leg.startGap + leg.endGap
            if view and view.stop.id == stop.id then d = view.remaining end
            local via = {}
            for _, r in ipairs(leg.roads) do
                -- Streets the player has not discovered are not named.
                if via[#via] ~= r.street.name and Game.known(leg.pts[r.from * 2 - 1], leg.pts[r.from * 2]) then via[#via + 1] = r.street.name end
            end
            sub = Game.distance(d) .. "  -  " .. Format.duration(Route.seconds(Route.timeOf(leg, d)))
            if leg.pending then sub = t("working")
            -- Close by and shorter on foot: the reason is a line of its own (it is a state, and the line it would end is cut to fit).
            elseif leg.direct and WHY_SENTENCE[leg.why] then reasonLine = t(WHY[leg.why])
            elseif leg.direct then sub = sub .. "  -  " .. (WHY[leg.why] and t(WHY[leg.why]) or t("straightLine"))
            elseif #via > 0 then sub = sub .. "  -  " .. t("viaRoads", table.concat(via, ", ")) end
            if leg.missing then sub = t("withoutChosen") .. "  -  " .. sub end
        end
        -- Whether it is reached in daylight, on a line of its own under the rest (the subtitle is one line cut to fit).
        local dusk = (not stop.done and leg and not leg.pending) and light[stop.id] or nil
        -- The sentence behind a straight leg's short reason, where it has one.
        local why = (not stop.done and leg and not leg.pending and leg.direct and WHY_SENTENCE[leg.why]) and { WHY_SENTENCE[leg.why]() } or nil
        -- The rules the player set for it, before what is worked out.
        local rules = {}
        if stop.locked and not stop.back then rules[#rules + 1] = t("ruleLocked") end
        if stop.optional then rules[#rules + 1] = t("ruleOptional") end
        if stop.after then
            for _, other in ipairs(Route.plan.stops) do if other.id == stop.after then rules[#rules + 1] = t("ruleAfter", other.name) end end
        end
        local floor = Words.floor(stop.z)
        if floor then rules[#rules + 1] = floor end
        if stop.dwell then rules[#rules + 1] = t("ruleDwell", tostring(stop.dwell)) end
        if stop.approach then rules[#rules + 1] = t("ruleApproach", Game.distance(Geom.dist(stop.x, stop.y, stop.approach.x, stop.approach.y))) end
        if #rules > 0 then sub = table.concat(rules, ", ") .. ((sub and sub ~= "") and ("  -  " .. sub) or "") end
        local rowLines
        if dusk or reasonLine then
            rowLines = { sub or "" }
            if reasonLine then rowLines[#rowLines + 1] = reasonLine end
            if dusk then rowLines[#rowLines + 1] = dusk end
        end
        rows[#rows + 1] = { key = "stop" .. tostring(stop.id), movable = true, title = stop.name, sub = not (dusk or reasonLine) and (sub or "") or nil, lines = rowLines, number = stop.done and "" or tostring(number), icon = stop.done and (stop.skipped and "map_x" or "map_checkmark") or nil, faded = stop.done, stop = stop,
            explain = why, menu = placeMenu(target, nil, why), run = function() Actions.centerOn(stop.x, stop.y) end }
    end
    -- An order rule the stops break (a saved route that could not be put right): kept,
    -- and said for as long as it lasts.
    local bad, need = Route.orderProblem(Route.plan.stops)
    if bad then
        rows[#rows + 1] = { title = t("orderBroken", bad.name, need.name), sub = t("orderBrokenTag"), explain = { t("orderBrokenWhy", bad.name, need.name), t("orderBrokenHelp") }, tone = "bad", icon = "map_exclamation",
            run = function() Actions.centerOn(bad.x, bad.y) end }
    end
    -- A route not worked out because its turn rules cannot be read: no leg, so no guidance; said for as long as it lasts,
    -- with the Turns menu, any choice in which replaces them.
    local unreadable = Navigate.unreadableRow()
    if unreadable then rows[#rows + 1] = unreadable end
    -- A chosen road that the roads never driven keep out of reach: shown with the ways
    -- out, for the player to pick; nothing gives way by itself.
    for _, leg in ipairs(Route.legs) do
        if leg.direct and leg.why == "the chosen road cannot be reached" then
            local stop = leg.stop
            rows[#rows + 1] = { title = t("conflict"), sub = t("conflictTag"), tone = "bad", icon = "map_exclamation", run = function() Actions.centerOn(stop.x, stop.y) end,
                menu = function(_, sx, sy, list)
                    local choices = { { id = "soften", icon = "map_question", label = t("conflictSoften"), when = function() return Route.plan ~= nil and (#Route.plan.avoid + #(Route.plan.areas or {})) > 0, "nothing avoided" end,
                        run = function() return Actions.edit(t("conflictSoften"), function() return Route.softenAvoided() end) end } }
                    for _, v in ipairs(Route.plan.vias) do
                        if v.stop == stop.id then
                            choices[#choices + 1] = { id = "drop" .. #choices, icon = "map_x", label = t("conflictDrop", Actions.roadName(v.key)), run = function()
                                return Actions.edit(t("conflictDrop", Actions.roadName(v.key)), function() return Route.dropRoad(v.key) end)
                            end }
                        end
                    end
                    -- What keeps the road out of reach, said once, before the choices.
                    choices = explained({ t("conflictHelp") }, choices)
                    Navigate.openMenu(list, choices, { surface = "trip" }, sx, sy, false)
                end }
        end
        -- A leg with no way only because the route's turn rules refuse turning back at a junction: the same, with its ways
        -- out (Actions.turnWaysOut).
        if leg.direct and leg.why == "no route under turn rules" then
            local stop = leg.stop
            rows[#rows + 1] = { title = t("turnConflict"), sub = t("conflictTag"), tone = "bad", icon = "map_exclamation", run = function() Actions.centerOn(stop.x, stop.y) end,
                menu = function(_, sx, sy, list)
                    Navigate.openMenu(list, explained({ t("turnConflictHelp") }, Actions.turnWaysOut(stop)), { surface = "trip" }, sx, sy, false)
                end }
        end
    end
    local risk = Navigate.riskRow()
    if risk then rows[#rows + 1] = risk end
    for _, a in ipairs(Route.plan.areas or {}) do
        rows[#rows + 1] = { title = t("areaRow", Game.distance(a.r * 2)), sub = a.hard and t("areaRowHard") or t("areaRowSoft"), icon = "map_x", run = function() Actions.centerOn(a.x, a.y) end,
            menu = function(_, sx, sy, list) Navigate.openMenu(list, { { id = "remove", icon = "map_x", label = t("areaRemove"), run = function() return Actions.edit(t("areaRemove"), function() return Route.removeArea(a) end) end } }, { surface = "trip" }, sx, sy, false) end }
    end
    -- Where the player keeps leaving the planned way: a proposal, never applied by itself.
    for _, p in ipairs(require("SecondNature/Map/Travel").proposals()) do
        local index = #rows + 1
        rows[index] = { proposal = p.key, title = t("offProposal", tostring(p.n)), sub = t("offProposalTag"), icon = "map_question", run = function() Actions.centerOn(p.x, p.y) end,
            menu = function(_, sx, sy, list) proposalMenu(p, index, sx, sy, list) end }
    end
    for _, key in ipairs(Route.lostRoads()) do
        rows[#rows + 1] = { title = t("roadLost", Actions.roadName(key)), sub = t("roadLostTag"), tone = "bad", icon = "map_exclamation", run = function() Actions.centerOn(key.x, key.y) end,
            menu = function(_, sx, sy, list) Navigate.openMenu(list, explained({ t("roadLostHelp") }, Actions.lostRoads()), { surface = "trip" }, sx, sy, false) end }
    end
    local total = (view and view.total) or Route.length or 0
    -- Two estimates, each saying what it assumes.
    local turns = 0
    for _, l in ipairs(Route.legs) do turns = turns + #(l.roads or {}) end
    local expected, steady = Route.estimates(total, turns, Game.steadySpeed(), Route.timeTotal(view and view.remaining or nil))
    -- Time planned at the stops, said apart from the driving.
    local dwell = Route.dwellSeconds()
    local sub = Game.distance(total) .. "  -  " .. t("etaExpected", Format.duration(expected))
    -- With five or more legs timed, how far off such estimates have been.
    local lo, hi = require("SecondNature/Map/Travel").interval(expected)
    if lo then sub = sub .. " " .. t("etaRange", Format.duration(lo), Format.duration(hi)) end
    if steady then sub = sub .. "  -  " .. t("etaSteady", Format.duration(steady)) end
    if dwell > 0 then sub = sub .. "  -  " .. t("etaDwell", Format.duration(dwell)) end
    -- The fuel the rest of the route needs against the tank, for the vehicle the player is in, and whether
    -- the end is reached in daylight: each on a row of its own, the verdict first and the rest under it
    -- broken to the row's width. The fuel row opens the nearest gas stations, its menu the gas stations
    -- along the way (when it may not reach or is unsure) and the reasons.
    local fuelRow = Navigate.fuelRow(who)
    if fuelRow then
        fuelRow.run = function() Actions.nearestFuel() end
        fuelRow.menu = function(_, sx, sy, list) Navigate.openMenu(list, Actions.fuelChildren(), { surface = "trip" }, sx, sy, false) end
        rows[#rows + 1] = fuelRow
    end
    if lightEnd then rows[#rows + 1] = Navigate.lightRow(lightEnd) end
    return { title = Route.plan.name or t("route"), sub = sub, rows = rows, icon = "map_arroweast", trip = true }
end

-- Modules that require this one's, found once (a require is a lookup by name, 3.4 us in the game, lab batch 11, and the
-- stamp is made every frame).
local Journal, Watched, Others
local function late()
    Journal, Watched, Others = require("SecondNature/Map/Journal"), require("SecondNature/Map/Watched"), require("SecondNature/Map/Others")
end

-- The panel's player's character; nobody (a stand-in panel) is the route's follower, else the player at the controls.
local function viewerOf(dock)
    local num = dock and dock.playerNum
    return Navigate.bodyOf(Select.characterOf(num))
end

-- A value that changes whenever the contents should be rebuilt.
local function stamp(dock)
    if not Others then late() end
    local sel = Select.current
    -- Text size, the journal (reminders), and the hour, for "due in" to move on.
    local look = tostring(Theme.version) .. ":" .. tostring(Journal.version) .. "w" .. tostring(Watched.version) .. ":" .. tostring(math.floor(getGameTime():getWorldAgeHours()))
    if sel then return look .. "c" .. tostring(sel) .. tostring(sel.version) .. tostring(Picked.version) .. tostring(Route.exists()) .. tostring(Memory.version) .. tostring(Options.get("unexplored")) .. tostring(Others.version) end
    local v = Trip.view
    local nav = ""
    -- The maneuver, the street and being off the route change what Navigate says.
    if dock.nav then nav = "n" .. tostring(v and v.turn) .. tostring(v and v.off) .. tostring(v and v.street) .. tostring(v and v.waiting) .. tostring(Trip.follow) .. tostring(Options.get("voice")) end
    -- The route and Navigate views also say how much light is left (the time in ten-minute steps) and what the
    -- fuel needs (the vehicle the player is in and its tank to the nearest per cent: a refuel changes it).
    local light = tostring(math.floor(getGameTime():getWorldAgeHours() * 6)) .. Vehicles.stamp(viewerOf(dock))
    return look .. light .. "r" .. tostring(Picked.count()) .. tostring(Select.last) .. tostring(Route.version) .. tostring(Route.plan and Route.plan.active) .. tostring(Route.busy) .. (v and tostring(Num.round(v.remaining / 10)) or "") .. nav
end

Dock.stamp, Dock.tripView = stamp, tripView -- the tests read them

-- What an entry's label is: text, or a function of the context (asked here with none: the buttons say it before any menu opens).
local function labelOf(entry)
    local label = entry.label
    if type(label) == "function" then return label() end
    return label
end

local function actionButton(b, entry, ctx, label)
    b.action, b.ctx, b.open = entry, ctx, nil
    b:setText(label)
    b:setVisible(true)
end

local function menuButton(b, label, open)
    b.action, b.ctx, b.open = nil, nil, open
    b:setText(label)
    b:setVisible(true)
end

-- The core's row for each of the view's, finished: an item's own icon (its script) is drawn by the item kind, sentences behind a
-- row are its menu (a row with a menu of its own keeps that), and a row with a menu has no chevron (the list has always been
-- opened by right click, the menu key and the controller's Y).
local function openRowMenu(row, list)
    for i, entry in ipairs(list.layout) do
        if entry.row == row then return list:openMenu(i, false) end
    end
end

local function finish(rows)
    for _, row in ipairs(rows) do
        if row.script then row.kind, row.icon = "mapitem", false end
        if row.explain and not row.menu then
            row.menu = explainMenu(row.explain)
            -- A ticked row whose click would flip it: the click on the words opens the sentences, as it always has.
            if row.check ~= nil and not row.run then row.run = openRowMenu end
        end
        if row.menu then row.noChevron = true end
    end
    return rows
end

function Dock:rebuild()
    local sel = Select.current
    local who = self:character()
    local view
    if sel then
        if sel.kind == "item" then view = itemView(sel, who)
        elseif sel.kind == "rooms" then view = roomsView(sel, who)
        elseif sel.kind == "picked" then view = pickedView(sel, who)
        elseif sel.kind == "compare" then view = compareView(sel)
        elseif sel.kind == "memory" then view = memoryView(sel)
        else view = targetView(sel, who) end
    elseif self.nav then
        view = Navigate.view(placeMenu, Actions.centerOn, who)
    else
        view = tripView(who)
    end
    -- Stop rules can precede an important state (Working, a road not reached).
    -- The rows with daylight estimates already flow; give the others the same room,
    -- keeping the original rows, keys and actions for keyboard and mouse alike.
    if view.trip or view.navigate then
        for _, row in ipairs(view.rows) do
            if row.title then row.wrap = true end
            if row.sub and row.sub ~= "" and not row.lines then row.lines = { row.sub } end
        end
    end
    local keep = self.view and self.view.title == view.title
    self.view = view
    self.list.surface = Dock.surfaceOf(view)
    self.list:setRows(finish(view.rows), keep)
    for _, b in ipairs(self.buttons) do b:setVisible(false) end
    local n = 0
    local function add() n = n + 1 return self.buttons[n] end
    if view.trip then
        local ctx = self:context({ surface = "trip" })
        if Route.plan.active then actionButton(add(), { id = "pause", run = function() Route.pause() end }, ctx, t("routePause"))
        else actionButton(add(), { id = "start", run = function() Trip.playerNum = self.playerNum Route.start() self.nav = true self.version = nil end }, ctx, #Route.pending() == 0 and t("routeRestart") or t("routeStart")) end
        menuButton(add(), t("more"), function(x, y) Navigate.openMenu(self.list, Actions.routeChildren(), ctx, x, y, true) end)
    elseif view.navigate then
        -- Pause or take up the trip, pass over the stop, and the rest from a menu: reached,
        -- the map back on the player, the chime, and everything the route menu has.
        local ctx = self:context({ surface = "navigate" })
        if Route.plan.active then actionButton(add(), Actions.pauseTrip, ctx, t("routePause"))
        else actionButton(add(), Actions.resumeTrip, ctx, labelOf(Actions.resumeTrip)) end
        if #Route.pending() > 1 then actionButton(add(), Actions.skipStop, ctx, t("skipStop")) end
        menuButton(add(), t("more"), function(x, y)
            local entries = { Actions.arrived, Actions.recenter, Actions.chime }
            entries[#entries + 1] = { id = "route", icon = "map_target", label = t("route"), children = Actions.routeChildren }
            Navigate.openMenu(self.list, entries, ctx, x, y, true)
        end)
    elseif view.picked then
        local ctx = self:context({ surface = "picked" })
        for _, entry in ipairs(Actions.picked) do
            if entry.id == "route" and (not entry.when or entry.when(ctx)) then actionButton(add(), entry, ctx, labelOf(entry)) end
        end
        menuButton(add(), t("more"), function(x, y) Navigate.openMenu(self.list, Actions.picked, ctx, x, y, true) end)
    elseif view.target then
        local ctx = self:context({ surface = "card", target = view.target, x = view.target.x, y = view.target.y })
        if Game.ready and Game.loaded and view.target.kind ~= "stop" then
            actionButton(add(), Actions.place[1], ctx, t("go"))
            if Route.exists() then menuButton(add(), t("addStop"), function(x, y) Navigate.openMenu(self.list, Actions.place[2].children(ctx), ctx, x, y, true) end) end
        end
        menuButton(add(), t("more"), function(x, y) Navigate.openMenu(self.list, Actions.place, ctx, x, y, true) end)
    end
    self.buttonCount = n
end

function Dock:wanted()
    if Select.current then return true end
    return Route.exists() and not self.hideTrip
end

-- Laid out again only when something it is laid out by has changed (a frame where nothing has is most of them): the map's
-- size, the text size, the rows' height, the buttons, and where the map's own legend ends. The contents being made again
-- (Dock:sync) always lays it out.
function Dock:layoutIfChanged()
    local key = self.laidOut
    local legend = self.map.keyUI and self.map.keyUI:isVisible() and self.map.keyUI:getBottom() or false
    if key and key.w == self.map.width and key.h == self.map.height and key.theme == Theme.version and key.total == self.list.contentHeight
        and key.buttons == self.buttonCount and key.legend == legend then return false end
    self:layout()
    self.laidOut = { w = self.map.width, h = self.map.height, theme = Theme.version, total = self.list.contentHeight, buttons = self.buttonCount, legend = legend }
    return true
end

function Dock:layout()
    local m = Theme.metrics()
    local pad = m.pad
    local w = math.min(400, self.map.width * 0.34)
    -- First, as rows whose lines are broken to fit are laid out again for it (Rows:setWidth).
    self.list:setWidth(w - 2)
    Kit.place(self.tabStrip, 0, 2, w - 30, m.smallH + 10)
    self.tabStrip:arrange()
    local top = self.tabStrip.height + 2
    self.top = top
    local head = top + m.mediumH + m.smallH + pad * 2 + 2
    -- The route and Navigate headings have an icon. Keep the maneuver and its
    -- distance first, and reserve room for all the estimates and their qualifiers.
    self.routeTitle, self.routeDetail = nil, nil
    local view = self.view
    if view and (view.trip or view.navigate) then
        local room = w - pad - 34
        local title = view.title
        if view.fitTitle and Theme.width(title, m.medium) > room - 34 then title = view.fitTitle(room - 34, m.medium) end
        self.routeTitle = Navigate.detailLines(title, room - 34, m.medium)
        self.routeDetail = Navigate.detailLines(view.sub, room - 10, m.small)
        head = head + (#self.routeTitle - 1) * m.mediumH + (#self.routeDetail - 1) * m.smallH
    end
    -- A longer translation can push the final action past the panel edge. Use
    -- spare button padding first; otherwise leave room below the list for it.
    local buttons, x, offset = {}, pad, 0
    for i = 1, self.buttonCount do
        local b = self.buttons[i]
        local label = Theme.width(b.title, m.small)
        local bw = math.max(label + 24, 84)
        if self.routeTitle then
            b.font = m.small
            if x + bw > w - pad then
                if x + label + 2 * pad <= w - pad then bw = w - pad - x
                elseif x > pad then x, offset = pad, offset + m.button + 6 end
            end
        end
        buttons[i] = { x = x, offset = offset, width = bw }
        x = x + bw + 6
    end
    local foot = self.buttonCount > 0 and offset + m.button + pad * 2 or pad
    local legend = self.map.keyUI and self.map.keyUI:isVisible() and self.map.keyUI:getBottom() + 10 or 60
    local room = self.map.height - legend - 10
    local h = math.min(head + self.list.contentHeight + foot, math.max(math.min(room, self.map.height * 0.55), head + foot + m.row * 2))
    self:setWidth(w)
    self:setHeight(h)
    self:setX(10)
    self:setY(self.map.height - h - 10)
    Kit.place(self.list, 1, head, w - 2, h - head - foot)
    self.list:clamp()
    Kit.place(self.closeButton, w - 26, 6, 20, 20)
    for i, pos in ipairs(buttons) do
        Kit.place(self.buttons[i], pos.x, h - foot + pad + pos.offset, pos.width, m.button)
    end
    self.head = head
end

-- Called by the map every frame; decides whether the dock exists at all.
function Dock:sync()
    -- The map is shown to whoever opened it: the panel and its list follow.
    if self.map.playerNum ~= nil and self.map.playerNum ~= self.playerNum then
        self.playerNum = self.map.playerNum
        self.version = nil
    end
    self.list.player = self.playerNum
    if self.lastPlan ~= Route.plan then
        self.lastPlan = Route.plan
        self.hideTrip = false
    end
    -- Navigate is a view of a route: without one it is gone.
    if self.nav and not Route.exists() then self.nav = false self.version = nil end
    local want = self:wanted() and not (self.view == nil and self.version ~= nil)
    if want ~= self:isVisible() then self:setVisible(want) end
    if not want then return end
    local now = stamp(self)
    if now ~= self.version then
        self.version = now
        Log.guard(SITE .. ".rebuild", self.rebuild, self)
        Log.guard(SITE .. ".tabs", self.tabs, self)
        self.laidOut = nil
    end
    if self.view then self:layoutIfChanged() end
end

function Dock:prerender()
    ISPanelJoypad.prerender(self)
    local view = self.view
    if not view then return end
    local m = Theme.metrics()
    local x, top = m.pad, (self.top or 0) + m.pad
    if view.script then
        self:drawScriptItemIcon(view.script, x, top, 1, 32, 32)
        x = x + 40
    elseif view.icon then
        local accent = colors.accent
        self:drawTextureScaledAspect(Theme.icon(view.icon), x, top + 2, 26, 26, 1, accent.r, accent.g, accent.b)
        x = x + 34
    end
    if self.routeTitle then
        for _, line in ipairs(self.routeTitle) do
            self:drawText(line, x, top - 2, colors.text.r, colors.text.g, colors.text.b, 1, m.medium)
            top = top + m.mediumH
        end
        for _, line in ipairs(self.routeDetail) do
            self:drawText(line, x, top, colors.dim.r, colors.dim.g, colors.dim.b, 1, m.small)
            top = top + m.smallH
        end
    else
        self:drawText(Theme.fit(view.title, self.width - x - 34, m.medium), x, top - 2, colors.text.r, colors.text.g, colors.text.b, 1, m.medium)
        if view.sub then self:drawText(Theme.fit(view.sub, self.width - x - 10, m.small), x, top + m.mediumH, colors.dim.r, colors.dim.g, colors.dim.b, 1, m.small) end
    end
    self:drawRect(1, self.head - 2, self.width - 2, 1, 0.25, 1, 1, 1)
end

Dock.prerender = Log.guarded(SITE .. ".draw", Dock.prerender)

-- The cards' content, for the tests.
Dock.pickedView, Dock.itemView, Dock.roomsView, Dock.targetView, Dock.compareView = pickedView, itemView, roomsView, targetView, compareView
Dock.finish = finish

return Dock
