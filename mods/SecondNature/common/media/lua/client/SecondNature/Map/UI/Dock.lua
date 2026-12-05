-- One panel at the bottom left that shows either what is selected or the trip.
-- It exists only while there is something to show.
require "ISUI/ISPanelJoypad"
require "ISUI/ISButton"
local Theme = require "SecondNature/Map/UI/Theme"
local Rows = require "SecondNature/Map/UI/Rows"
local Menus = require "SecondNature/Map/UI/Menus"
local Actions = require "SecondNature/Map/UI/Actions"
local Select = require "SecondNature/Map/UI/Select"
local Targets = require "SecondNature/Map/UI/Targets"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Memory = require "SecondNature/Map/Memory"
local Vehicles = require "SecondNature/Map/Vehicles"
local World = require "SecondNature/Map/World"
local Names = require "SecondNature/Map/Names"
local Items = require "SecondNature/Map/Items"
local Loot = require "SecondNature/Map/Loot"
local Search = require "SecondNature/Map/Search"
local Why = require "SecondNature/Map/Why"
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local Format = require "SecondNature/Map/Format"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Chips = require "SecondNature/Map/UI/Chips"
local Navigate = require "SecondNature/Map/UI/Navigate"
local Picked = require "SecondNature/Map/Picked"
local Places = require "SecondNature/Map/Places"

local Dock = ISPanelJoypad:derive("SecondNatureMapDock")
local t = Theme.t

function Dock:new(map)
    local o = ISPanelJoypad.new(self, 10, 0, 380, 200)
    o.map = map
    o.backgroundColor, o.borderColor = Theme.bg, Theme.line
    o.mode, o.version = nil, nil
    return o
end

-- Explore, Plan, Navigate and Memory: four views of the same things, one at a time. Plan
-- and Navigate are the one route and the one trip: choosing one changes what is shown, not
-- the route, and starting or pausing from either is the same start or pause.
function Dock:tabs()
    local sel = Select.current
    local here = sel and (sel.kind == "memory" and "memory" or "explore") or (self.nav and "navigate" or "plan")
    local chips = {}
    local last = Select.last
    if Picked.count() > 0 or last then
        chips[#chips + 1] = { text = t("tabExplore"), strong = here == "explore", run = function()
            if Picked.count() > 0 and not last then Select.picked() elseif last then Select.set(last, "back") end
        end }
    end
    if Route.exists() then
        chips[#chips + 1] = { text = t("tabPlan"), strong = here == "plan", run = function() self.nav = false Select.clear() self:showTrip() end }
        chips[#chips + 1] = { text = t("tabNavigate"), strong = here == "navigate", run = function() self.nav = true Select.clear() self:showTrip() end }
    end
    chips[#chips + 1] = { text = t("tabMemory"), strong = here == "memory", run = function() Select.memory() end }
    self.tabStrip:setChips(chips)
end

function Dock:createChildren()
    self.tabStrip = Chips:new(0, 2, 200)
    self.tabStrip:initialise()
    self:addChild(self.tabStrip)
    self.closeButton = ISButton:new(0, 0, 20, 20, "", self, Log.guarded("dock:close", function() self:dismiss("button") end))
    self.closeButton:initialise()
    self.closeButton:setImage(getTexture("media/ui/inventoryPanes/Button_Close.png"))
    self.closeButton:setDisplayBackground(false)
    self:addChild(self.closeButton)
    self.list = Rows:new(1, 0, 100, 100)
    self.list:initialise()
    self.list.onBack = function() self:dismiss("controller") setJoypadFocus(0, self.map) end
    self.list.onReorder = function(row, to)
        -- Rows may start with a header, so translate back to stop positions.
        local trace = Log.begin("stop.drag", { stop = row.stop.name, to = to })
        local target = self.list.rows[to]
        local at = target and target.stop and Route.indexOf(target.stop) or #Route.plan.stops
        local ok = Actions.moveStop(row.stop, at)
        trace:finish(ok, ok and "moved" or "unchanged", { route = Route.summary() })
    end
    self:addChild(self.list)
    self.buttons = {}
    for i = 1, 3 do
        local b = ISButton:new(0, 0, 80, Theme.button, "", self, function(_, button)
            Log.guard("dock:button", function()
                if button.action then Menus.run(button.action, button.ctx)
                elseif button.open then button.open(button:getAbsoluteX(), button:getAbsoluteY() - 4) end
            end)
        end)
        b:initialise()
        b.borderColor = Theme.line
        self:addChild(b)
        self.buttons[i] = b
    end
end

function Dock:onMouseDown() return true end
function Dock:onMouseUp() return true end
function Dock:onMouseMove() return true end
function Dock:onRightMouseDown() return true end
function Dock:onRightMouseUp() return true end
function Dock:onMouseWheel(del) return self.list:onMouseWheel(del) end

-- Closing a card returns to the trip if there is one; closing the trip only
-- hides it, because clearing a route is a separate, deliberate action.
function Dock:dismiss(how)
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
local function explained(sentences, actions)
    local out = Actions.explainActions(sentences)
    for _, action in ipairs(actions) do out[#out + 1] = action end
    return out
end

-- `result` (optional): what the row stands for, given "Why this result" in its menu.
-- `sentences` (optional): the full sentences behind the row's tag, in front of the menu as information rows.
local function placeMenu(target, result, sentences)
    return function(_, sx, sy, list)
        local actions = result and Actions.withWhy(Actions.place, result) or Actions.place
        if sentences then actions = explained(sentences, actions) end
        Menus.open(actions, { surface = "card", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
    end
end

-- The surface a list's menus are logged under, by the view it shows.
function Dock.surfaceOf(view) return view.trip and "trip" or (view.navigate and "navigate" or (view.picked and "picked" or "card")) end

local function placeRow(target, sub, right, result)
    return { title = target.name, sub = sub, right = right, icon = target.icon, menu = placeMenu(target, result), run = function()
        Actions.centerOn(target.x, target.y)
        log:detail("dock", { what = "row shown on map", target = Targets.summary(target) })
    end }
end

local function moreRow(n)
    -- Where the server does not allow the whole map, the count is all there is.
    if not Options.allowed("unexplored") then return { title = t("unexploredMore", tostring(n)), icon = "map_eye", info = true } end
    return { title = t("unexploredMore", tostring(n)), icon = "map_eye", run = function()
        local trace = Log.begin("show unexplored", { hidden = n })
        local ok, why = Options.set("unexplored", true)
        Select.refresh()
        if ok then trace:finish(true, "shown") else trace:finish(false, "refused: " .. tostring(why or "not set")) end
    end }
end

local function containerNames(containers)
    local rows = {}
    for id, chance in pairs(containers) do rows[#rows + 1] = { name = id == "other" and t("otherContainers") or Names.container(id), chance = chance } end
    Sort.sort(rows, function(a, b)
        if a.chance ~= b.chance then return a.chance > b.chance end
        return a.name < b.name
    end)
    local out = {}
    for i = 1, math.min(2, #rows) do out[i] = rows[i].name end
    return table.concat(out, ", ")
end

local function itemView(sel)
    local x, y = Game.position()
    local w, rows = sel.where, {}
    if not w then return { title = sel.title, sub = Items.categoryName(sel.group), rows = { { title = Select.waitText(sel) } }, script = sel.group.script } end
    if #w.seen > 0 then
        rows[#rows + 1] = { header = true, title = t("seenHeader") }
        for i = 1, math.min(#w.seen, 30) do
            local s = w.seen[i]
            local sub = t("seenRow", tostring(s.count), Actions.ago(getGameTime():getWorldAgeHours() - s.record.at))
            if s.record.mine then sub = t("yours") .. "  -  " .. sub end
            rows[#rows + 1] = placeRow(Targets.container(s.record), sub, Game.distance(Geom.dist(x, y, s.record.x, s.record.y)))
        end
    end
    if #w.likely > 0 then
        rows[#rows + 1] = { header = true, title = t("likelyHeader") }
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
    if w.hidden > 0 then rows[#rows + 1] = moreRow(w.hidden) end
    -- Loot off: no likely place because nothing spawns, not because none was found (Search.lootOff).
    local off = Search.lootOff()
    if off then rows[#rows + 1] = { title = Why.lootOffShort(off, t), color = Theme.dim, explain = { Why.lootOff(off, t) } } end
    local other = {}
    if not Tables.isEmpty(w.sources.anywhere) then other[#other + 1] = t("anyRoom", containerNames(w.sources.anywhere)) end
    if not Tables.isEmpty(w.sources.zombies) then
        local names = {}
        for outfit in pairs(w.sources.zombies) do names[#names + 1] = outfit == "any" and t("anyZombie") or string.gsub(outfit, "_", " ") end
        Sort.sort(names, Sort.lower)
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
        Sort.sort(names, Sort.lower)
        for i = #names, 4, -1 do names[i] = nil end
        other[#other + 1] = t("inBags", table.concat(names, ", "))
    end
    if #other > 0 then
        rows[#rows + 1] = { header = true, title = t("otherHeader") }
        for _, line in ipairs(other) do rows[#rows + 1] = { title = line } end
    end
    if #rows == 0 then rows[1] = { title = t("noSources") } end
    return { title = sel.title, sub = Items.categoryName(sel.group), rows = rows, script = sel.group.script }
end

local function roomsView(sel)
    local x, y = Game.position()
    local rows = {}
    if not sel.list then return { title = sel.title, rows = { { title = Select.waitText(sel) } }, icon = sel.icon } end
    for i = 1, math.min(#sel.list, Select.SHOWN) do
        local b = sel.list[i].building
        local progress = Memory.progress(b)
        local r = placeRow(Targets.building(b), progress and t("progress_" .. progress) or t(World.roomTotal(b) == 1 and "roomsCountOne" or "roomsCount", tostring(World.roomTotal(b))), Game.distance(Geom.dist(x, y, b.cx, b.cy)))
        r.faded = Memory.finished(b)
        rows[#rows + 1] = r
    end
    if #sel.list == 0 then rows[1] = { title = t("noneKnown") } end
    if sel.hidden > 0 then rows[#rows + 1] = moreRow(sel.hidden) end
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
        rows[#rows + 1] = { header = true, title = t(#records == 1 and "seenHereOne" or "seenHere", tostring(#records)) }
        for i = 1, math.min(#list, 40) do
            local group = Items.byType[list[i].item]
            rows[#rows + 1] = { title = list[i].name, right = "x" .. tostring(list[i].n), script = group and group.script, run = group and function() Select.item(group) end or nil }
        end
    end
    local changed = 0
    for _, record in ipairs(records) do if record.change then changed = changed + 1 end end
    if changed > 0 then rows[#rows + 1] = { title = t(changed == 1 and "changedHereOne" or "changedHere", tostring(changed)), color = Theme.accent } end
    if not contents then
        rows[#rows + 1] = { header = true, title = t("couldBeHere") }
        rows[#rows + 1] = { title = Select.waitText(sel) }
    elseif #contents > 0 or Search.lootOff() or (contents.loot and (contents.loot.zone == "nameless" or contents.loot.zone == "empty")) then
        rows[#rows + 1] = { header = true, title = t("couldBeHere") }
        -- Where the game's loot in this building is not the tables', what it is (Why.loot); with
        -- nothing left to list, only where that is why (all of it in a region with no name).
        local loot = Why.loot(contents.loot, t)
        if loot then
            local tag = Why.lootTag(contents.loot, t)
            if tag then rows[#rows + 1] = { title = t("lootHere", tag), color = Theme.dim, explain = { loot } }
            else rows[#rows + 1] = { title = loot, color = Theme.dim, wrap = true } end
        end
        -- Loot off: nothing listed because nothing spawns (Search.lootOff), said as that.
        local off = Search.lootOff()
        if off then rows[#rows + 1] = { title = Why.lootOffShort(off, t), color = Theme.dim, explain = { Why.lootOff(off, t) } }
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

local function targetView(sel)
    local target, rows = sel.target, {}
    local x, y = Game.position()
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
            if text and status.state == "possible" then table.insert(rows, 1, { title = text, color = Theme.good }) break end
        end
    elseif target.kind == "container" then
        local record = target.ref
        sub = sub .. "  -  " .. Actions.ago(getGameTime():getWorldAgeHours() - record.at)
        if record.mine then sub = sub .. "  -  " .. t("yours") end
        if record.gone then rows[#rows + 1] = { title = t("containerGone"), color = Theme.bad } end
        local change, restock = Actions.changeText(record), Actions.restockText(record)
        if change then rows[#rows + 1] = { title = change, color = Theme.accent } end
        -- A claim that says how far it is from enough runs long: broken to the list's width as it is now, none cut (Rows `wrap`).
        if restock then rows[#rows + 1] = { title = restock, wrap = true } end
        local others = Actions.othersSince(record)
        if others then rows[#rows + 1] = { title = others, color = Theme.accent } end
        local revisit, progress = Actions.revisitText(record)
        -- The forecast, its score and its bin run long: broken to the list's width as it is now, none of it cut (Rows `wrap`).
        if revisit then rows[#rows + 1] = { title = revisit, color = Theme.dim, wrap = true } end
        if progress then rows[#rows + 1] = { title = progress, color = Theme.dim, wrap = true } end
        local _, list = Actions.contentLines(Memory.itemsOf(record), 1)
        for _, item in ipairs(list) do
            local group = Items.byType[item.item]
            rows[#rows + 1] = { title = item.name, right = "x" .. tostring(item.n), script = group and group.script, run = group and function() Select.item(group) end or nil }
        end
        if #list == 0 then rows[#rows + 1] = { title = t("empty") } end
    elseif target.kind == "saved" then
        local place = target.ref
        -- A long note on as many lines as it takes.
        if string.find(place.note or "", "%S") then rows[#rows + 1] = { title = place.note, color = Theme.text, wrap = true } end
        local facts = {}
        if place.folder then facts[#facts + 1] = t("inFolder", place.folder) end
        if place.tags then facts[#facts + 1] = table.concat(place.tags, ", ") end
        local floor = Theme.floor(place.z)
        if floor then facts[#facts + 1] = floor end
        if not Places.shown(place) then facts[#facts + 1] = t("notOnMap") end
        if #facts > 0 then rows[#rows + 1] = { title = table.concat(facts, "  -  "), color = Theme.dim } end
    elseif target.kind == "vehicle" then
        local v = target.ref
        rows[#rows + 1] = { title = t("vehicleLeft", Actions.ago(getGameTime():getWorldAgeHours() - v.at)) }
        if v.fuel and v.capacity and v.capacity > 0 then rows[#rows + 1] = { title = t("vehicleFuel", tostring(Num.round(v.fuel / v.capacity * 100))) } end
        for _, record in pairs(v.cargo or {}) do
            if record.count > 0 then
                rows[#rows + 1] = { header = true, title = Targets.container(record).name }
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
local function pickedView(sel)
    local rows, x, y = {}, Game.position()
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
            tick = { on = function() return Picked.has(e.key) end, flip = function() Picked.remove(e.key) end } }
        if target then
            row.run = function() Actions.centerOn(target.x, target.y) end
            row.menu = placeMenu(target)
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
            right = Game.distance(row.d), menu = placeMenu(target), run = function() Select.target(target) Actions.centerOn(target.x, target.y) end }
    end
    -- Reminders, due first, and the journal of changes found between visits.
    local Journal = require "SecondNature/Map/Journal"
    if #Journal.reminders > 0 then
        rows[#rows + 1] = { header = true, title = t("reminders", tostring(#Journal.reminders)) }
        local list = {}
        for _, r in ipairs(Journal.reminders) do list[#list + 1] = r end
        -- Stable: reminders due at the same hour keep the order they were set in (table.sort left them in any order).
        Sort.sort(list, function(a, b) return a.due < b.due end)
        for _, r in ipairs(list) do
            local left = r.due - now
            local due = left <= 0 and t("reminderNow") or (left < 48 and t("reminderInHours", tostring(math.ceil(left))) or t("reminderInDays", tostring(math.ceil(left / 24))))
            rows[#rows + 1] = { title = r.name, sub = due, icon = "map_exclamation", color = r.due <= now and Theme.accent or nil, run = function() Actions.centerOn(r.x, r.y) end,
                menu = function(_, sx, sy, list2) Menus.open({ { id = "dismiss", label = t("reminderDismiss"), run = function() return Journal.dismiss(r) end } }, { surface = "card", focus = list2 }, sx, sy) end }
        end
    end
    -- What the player asked to be told about when they see it, each with a way to stop.
    local Watched = require "SecondNature/Map/Watched"
    if Watched.count > 0 then
        rows[#rows + 1] = { header = true, title = t("watchList", tostring(Watched.count), tostring(Watched.MOST)) }
        for _, e in ipairs(Watched.entries()) do
            local id, group = e.id, Items.byType[e.id]
            local name = Items.name(id)
            rows[#rows + 1] = { title = name, sub = t("watchSince", Actions.ago(now - e.at)), icon = "map_eye", script = group and group.script,
                run = group and function() Select.item(group) end or nil,
                menu = function(_, sx, sy, list2) Menus.open({ Actions.unwatchEntry(id, name) }, { surface = "card", focus = list2 }, sx, sy) end }
        end
    end
    if #Journal.entries > 0 then
        rows[#rows + 1] = { header = true, title = t("journal", tostring(#Journal.entries)) }
        for _, e in ipairs(Journal.recent(15)) do
            -- What changed, when, and what that time cannot rule out, each on lines of its own.
            local row = Actions.journalRow(e, now, isClient())
            row.run = e.x and function() Actions.centerOn(e.x, e.y) end or nil
            rows[#rows + 1] = row
        end
    end
    if #m.changed > 0 then
        rows[#rows + 1] = { header = true, title = m.changedAll > #m.changed and t("memoryChangedSome", tostring(#m.changed), tostring(m.changedAll)) or t("memoryChanged", tostring(#m.changed)) }
        for _, row in ipairs(m.changed) do add(row, Actions.changeText(row.record)) end
    end
    if #m.restock > 0 then
        rows[#rows + 1] = { header = true, title = t("memoryRestock", tostring(#m.restock), tostring(#m.nearest)) }
        for _, row in ipairs(m.restock) do add(row, row.restock) end
    end
    if #m.nearest > 0 then
        rows[#rows + 1] = { header = true, title = t("memoryNearest") }
        for _, row in ipairs(m.nearest) do add(row) end
    else rows[#rows + 1] = { title = t("memoryNothing"), explain = { t("memoryNothingWhy") } } end
    return { title = t("memory"), sub = t("memorySummary", t(m.containers == 1 and "containersCountOne" or "containersCount", tostring(m.containers)), t(m.entered == 1 and "buildingsCountOne" or "buildingsCount", tostring(m.entered)), tostring(m.searched)), rows = rows, icon = "map_eye" }
end
Dock.memoryView = memoryView -- the tests build its rows

local function tripView()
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
        local floor = Theme.floor(stop.z)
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
        rows[#rows + 1] = { title = stop.name, sub = not (dusk or reasonLine) and (sub or "") or nil, lines = rowLines, number = stop.done and "" or tostring(number), icon = stop.done and (stop.skipped and "map_x" or "map_checkmark") or nil, faded = stop.done, stop = stop,
            explain = why, menu = placeMenu(target, nil, why), run = function() Actions.centerOn(stop.x, stop.y) end }
    end
    -- An order rule the stops break (a saved route that could not be put right): kept,
    -- and said for as long as it lasts.
    local bad, need = Route.orderProblem(Route.plan.stops)
    if bad then
        rows[#rows + 1] = { title = t("orderBroken", bad.name, need.name), sub = t("orderBrokenTag"), explain = { t("orderBrokenWhy", bad.name, need.name), t("orderBrokenHelp") }, color = Theme.bad, icon = "map_exclamation",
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
            rows[#rows + 1] = { title = t("conflict"), sub = t("conflictTag"), color = Theme.bad, icon = "map_exclamation", run = function() Actions.centerOn(stop.x, stop.y) end,
                menu = function(_, sx, sy, list)
                    local choices = { { id = "soften", label = t("conflictSoften"), when = function() return Route.plan ~= nil and (#Route.plan.avoid + #(Route.plan.areas or {})) > 0, "nothing avoided" end,
                        run = function() return Actions.edit(t("conflictSoften"), function() return Route.softenAvoided() end) end } }
                    for _, v in ipairs(Route.plan.vias) do
                        if v.stop == stop.id then
                            choices[#choices + 1] = { id = "drop" .. #choices, label = t("conflictDrop", Actions.roadName(v.key)), run = function()
                                return Actions.edit(t("conflictDrop", Actions.roadName(v.key)), function() return Route.dropRoad(v.key) end)
                            end }
                        end
                    end
                    -- What keeps the road out of reach, said once, before the choices.
                    choices = explained({ t("conflictHelp") }, choices)
                    Menus.open(choices, { surface = "trip", focus = list }, sx, sy)
                end }
        end
        -- A leg with no way only because the route's turn rules refuse turning back at a junction: the same, with its ways
        -- out (Actions.turnWaysOut).
        if leg.direct and leg.why == "no route under turn rules" then
            local stop = leg.stop
            rows[#rows + 1] = { title = t("turnConflict"), sub = t("conflictTag"), color = Theme.bad, icon = "map_exclamation", run = function() Actions.centerOn(stop.x, stop.y) end,
                menu = function(_, sx, sy, list)
                    Menus.open(explained({ t("turnConflictHelp") }, Actions.turnWaysOut(stop)), { surface = "trip", focus = list }, sx, sy)
                end }
        end
    end
    local risk = Navigate.riskRow()
    if risk then rows[#rows + 1] = risk end
    for _, a in ipairs(Route.plan.areas or {}) do
        rows[#rows + 1] = { title = t("areaRow", Game.distance(a.r * 2)), sub = a.hard and t("areaRowHard") or t("areaRowSoft"), icon = "map_x", run = function() Actions.centerOn(a.x, a.y) end,
            menu = function(_, sx, sy, list) Menus.open({ { id = "remove", label = t("areaRemove"), run = function() return Actions.edit(t("areaRemove"), function() return Route.removeArea(a) end) end } }, { surface = "trip", focus = list }, sx, sy) end }
    end
    -- Where the player keeps leaving the planned way: a proposal, never applied by itself.
    for _, p in ipairs(require("SecondNature/Map/Travel").proposals()) do
        local Roads = require "SecondNature/Map/Roads"
        rows[#rows + 1] = { title = t("offProposal", tostring(p.n)), sub = t("offProposalTag"), icon = "map_question", run = function() Actions.centerOn(p.x, p.y) end,
            menu = function(_, sx, sy, list)
                Menus.open(explained({ t("offProposalHelp") }, {
                    { id = "soft", label = t("road_soft"), when = function() return Roads.ready and Roads.at(p.x, p.y, 30) ~= nil, "no road here" end,
                        run = function()
                            local edge = Roads.at(p.x, p.y, 30)
                            return Actions.edit(t("road_soft") .. "  -  " .. Actions.roadName(Roads.keyOf(edge)), function() return Route.chooseRoad(edge, "soft") end, function() require("SecondNature/Map/Travel").dismiss(p.key) end)
                        end },
                    { id = "dismiss", label = t("offDismiss"), run = function() return require("SecondNature/Map/Travel").dismiss(p.key) end },
                }), { surface = "trip", focus = list }, sx, sy)
            end }
    end
    for _, key in ipairs(Route.lostRoads()) do
        rows[#rows + 1] = { title = t("roadLost", Actions.roadName(key)), sub = t("roadLostTag"), color = Theme.bad, icon = "map_exclamation", run = function() Actions.centerOn(key.x, key.y) end,
            menu = function(_, sx, sy, list) Menus.open(explained({ t("roadLostHelp") }, Actions.lostRoads()), { surface = "trip", focus = list }, sx, sy) end }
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
    local fuelRow = Navigate.fuelRow()
    if fuelRow then
        fuelRow.run = function() Actions.nearestFuel() end
        fuelRow.menu = function(_, sx, sy, list) Menus.open(Actions.fuelChildren(), { surface = "trip", focus = list }, sx, sy) end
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
    local light = tostring(math.floor(getGameTime():getWorldAgeHours() * 6)) .. Vehicles.stamp(Game.player())
    return look .. light .. "r" .. tostring(Picked.count()) .. tostring(Select.last) .. tostring(Route.version) .. tostring(Route.plan and Route.plan.active) .. tostring(Route.busy) .. (v and tostring(Num.round(v.remaining / 10)) or "") .. nav
end

Dock.stamp, Dock.tripView = stamp, tripView -- the tests read them

local function actionButton(b, action, ctx, label)
    b.action, b.ctx, b.open = action, ctx, nil
    b:setTitle(label)
    b:setVisible(true)
end

local function menuButton(b, label, open)
    b.action, b.ctx, b.open = nil, nil, open
    b:setTitle(label)
    b:setVisible(true)
end

function Dock:rebuild()
    local sel = Select.current
    local view
    if sel then
        if sel.kind == "item" then view = itemView(sel)
        elseif sel.kind == "rooms" then view = roomsView(sel)
        elseif sel.kind == "picked" then view = pickedView(sel)
        elseif sel.kind == "compare" then view = compareView(sel)
        elseif sel.kind == "memory" then view = memoryView(sel)
        else view = targetView(sel) end
    elseif self.nav then
        view = Navigate.view(placeMenu, Actions.centerOn)
    else
        view = tripView()
    end
    local keep = self.view and self.view.title == view.title
    self.view = view
    self.list:setRows(view.rows, keep)
    self.list.surface = Dock.surfaceOf(view)
    self.list.reorder = view.trip == true
    for _, b in ipairs(self.buttons) do b:setVisible(false) end
    local n = 0
    local function add() n = n + 1 return self.buttons[n] end
    if view.trip then
        local ctx = { surface = "trip" }
        if Route.plan.active then actionButton(add(), { id = "pause", run = function() Route.pause() end }, ctx, t("routePause"))
        else actionButton(add(), { id = "start", run = function() Route.start() self.nav = true self.version = nil end }, ctx, #Route.pending() == 0 and t("routeRestart") or t("routeStart")) end
        menuButton(add(), t("more"), function(x, y) Menus.open(Actions.routeChildren(), ctx, x, y, true) end)
    elseif view.navigate then
        -- Pause or take up the trip, pass over the stop, and the rest from a menu: reached,
        -- the map back on the player, the chime, and everything the route menu has.
        local ctx = { surface = "navigate", focus = self.list }
        if Route.plan.active then actionButton(add(), Actions.pauseTrip, ctx, t("routePause"))
        else actionButton(add(), Actions.resumeTrip, ctx, Actions.resumeTrip.label()) end
        if #Route.pending() > 1 then actionButton(add(), Actions.skipStop, ctx, t("skipStop")) end
        menuButton(add(), t("more"), function(x, y)
            local rows = { Actions.arrived, Actions.recenter, Actions.chime }
            rows[#rows + 1] = { id = "route", label = t("route"), children = Actions.routeChildren }
            Menus.open(rows, ctx, x, y, true)
        end)
    elseif view.picked then
        local ctx = { surface = "picked" }
        for _, action in ipairs(Actions.picked) do
            if action.id == "route" and (not action.when or action.when(ctx)) then actionButton(add(), action, ctx, action.label()) end
        end
        menuButton(add(), t("more"), function(x, y) Menus.open(Actions.picked, ctx, x, y, true) end)
    elseif view.target then
        local ctx = { surface = "card", target = view.target, x = view.target.x, y = view.target.y, focus = self.list }
        if Game.ready and Game.loaded and view.target.kind ~= "stop" then
            actionButton(add(), Actions.place[1], ctx, t("go"))
            if Route.exists() then menuButton(add(), t("addStop"), function(x, y) Menus.open(Actions.place[2].children(ctx), ctx, x, y, true) end) end
        end
        menuButton(add(), t("more"), function(x, y) Menus.open(Actions.place, ctx, x, y, true) end)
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
    if key and key.w == self.map.width and key.h == self.map.height and key.theme == Theme.version and key.total == self.list.total
        and key.buttons == self.buttonCount and key.legend == legend then return false end
    self:layout()
    self.laidOut = { w = self.map.width, h = self.map.height, theme = Theme.version, total = self.list.total, buttons = self.buttonCount, legend = legend }
    return true
end

function Dock:layout()
    local pad = Theme.pad
    local w = math.min(400, self.map.width * 0.34)
    -- First, as rows whose lines are broken to fit are laid out again for it (Rows:setWidth).
    self.list:setWidth(w - 2)
    self.tabStrip:setWidth(w - 30)
    local top = self.tabStrip.height
    self.top = top
    local head = top + Theme.mediumH + Theme.smallH + pad * 2 + 2
    local foot = self.buttonCount > 0 and Theme.button + pad * 2 or pad
    local legend = self.map.keyUI and self.map.keyUI:isVisible() and self.map.keyUI:getBottom() + 10 or 60
    local room = self.map.height - legend - 10
    local h = math.min(head + self.list.total + foot, math.max(math.min(room, self.map.height * 0.55), head + foot + Theme.row * 2))
    self:setWidth(w)
    self:setHeight(h)
    self:setX(10)
    self:setY(self.map.height - h - 10)
    self.list:setY(head)
    self.list:setHeight(h - head - foot)
    self.list:clamp()
    self.closeButton:setX(w - 26)
    self.closeButton:setY(6)
    local x = pad
    for i = 1, self.buttonCount do
        local b = self.buttons[i]
        local bw = math.max(Theme.width(b.title) + 24, 84)
        b:setX(x)
        b:setY(h - pad - Theme.button)
        b:setWidth(bw)
        b:setHeight(Theme.button)
        x = x + bw + 6
    end
    self.head = head
end

function Dock:update()
    ISPanelJoypad.update(self)
end

-- Called by the map every frame; decides whether the dock exists at all.
function Dock:sync()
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
        Log.guard("dock:rebuild", self.rebuild, self)
        Log.guard("dock:tabs", self.tabs, self)
        self.laidOut = nil
    end
    if self.view then self:layoutIfChanged() end
end

function Dock:prerender()
    ISPanelJoypad.prerender(self)
    local view = self.view
    if not view then return end
    local x, top = Theme.pad, (self.top or 0) + Theme.pad
    if view.script then
        self:drawScriptItemIcon(view.script, x, top, 1, 32, 32)
        x = x + 40
    elseif view.icon then
        self:drawTextureScaledAspect(Theme.icon(view.icon), x, top + 2, 26, 26, 1, Theme.accent[1], Theme.accent[2], Theme.accent[3])
        x = x + 34
    end
    local title = view.title
    -- The maneuver line of the Navigate view gives way in the street's name, not the distance.
    if view.fitTitle and Theme.width(title, Theme.medium) > self.width - x - 34 then title = view.fitTitle(self.width - x - 34, Theme.medium) end
    self:drawText(Theme.fit(title, self.width - x - 34, Theme.medium), x, top - 2, Theme.text[1], Theme.text[2], Theme.text[3], 1, Theme.medium)
    if view.sub then self:drawText(Theme.fit(view.sub, self.width - x - 10), x, top + Theme.mediumH, Theme.dim[1], Theme.dim[2], Theme.dim[3], 1, Theme.small) end
    self:drawRect(1, self.head - 2, self.width - 2, 1, 0.25, 1, 1, 1)
end

Dock.prerender = Log.guarded("dock:draw", Dock.prerender)

-- The cards' content, for the tests.
Dock.pickedView, Dock.itemView, Dock.roomsView, Dock.targetView = pickedView, itemView, roomsView, targetView

return Dock
