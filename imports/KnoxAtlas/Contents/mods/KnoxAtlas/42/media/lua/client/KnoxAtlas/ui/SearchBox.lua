-- One small field at the top of the map. It is the only thing the atlas keeps on
-- screen, and results appear under it only while something is typed.
require "ISUI/ISPanelJoypad"
require "ISUI/ISTextEntryBox"
local Theme = require "KnoxAtlas/ui/Theme"
local Rows = require "KnoxAtlas/ui/Rows"
local Menus = require "KnoxAtlas/ui/Menus"
local Actions = require "KnoxAtlas/ui/Actions"
local Select = require "KnoxAtlas/ui/Select"
local Targets = require "KnoxAtlas/ui/Targets"
local Search = require "KnoxAtlas/Search"
local Query = require "KnoxAtlas/Query"
local Chips = require "KnoxAtlas/ui/Chips"
local Picked = require "KnoxAtlas/Picked"
local Places = require "KnoxAtlas/Places"
local World = require "KnoxAtlas/World"
local Items = require "KnoxAtlas/Items"
local Names = require "KnoxAtlas/Names"
local Route = require "KnoxAtlas/Route"
local Loot = require "KnoxAtlas/Loot"
local Work = require "KnoxAtlas/Work"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local Options = require "KnoxAtlas/Options"
local Log = require "KnoxAtlas/Log"

local SearchBox = ISPanelJoypad:derive("KnoxAtlasSearch")
local t = Theme.t

function SearchBox:new(map)
    local o = ISPanelJoypad.new(self, 0, 0, 260, Theme.button + 8)
    o.map = map
    o.backgroundColor, o.borderColor = { r = Theme.bg.r, g = Theme.bg.g, b = Theme.bg.b, a = Theme.bg.a }, Theme.line
    o.lastText, o.results = "", {}
    return o
end

function SearchBox:createChildren()
    self.entry = ISTextEntryBox:new("", 28, 4, self.width - 32, Theme.button)
    self.entry:initialise()
    self.entry:instantiate()
    self.entry.backgroundColor = { r = 0, g = 0, b = 0, a = 0 }
    self.entry.borderColor = { r = 0, g = 0, b = 0, a = 0 }
    self.entry:setClearButton(true)
    self.entry:setPlaceholderText(t("searchHint"))
    self.entry.onCommandEntered = Log.guarded("search:enter", function() self:choose(self.list.index > 0 and self.list.index or self:firstRow()) end)
    self.entry.onPressDown = function() self.list:step(1) end
    self.entry.onPressUp = function() self.list:step(-1) end
    self.entry.onOtherKey = function(_, key)
        if key == Keyboard.KEY_ESCAPE then self:close()
        elseif key == Keyboard.KEY_INSERT then
            -- Ticks the highlighted result without leaving the keyboard.
            local row = self.list.rows[self.list.index]
            if row and row.tick then row.tick.flip(row) end
        end
    end
    self.entry.onMouseWheel = function(_, del) return self.list:onMouseWheel(del) end
    self:addChild(self.entry)

    -- What is picked, and what can be done with it, while anything is.
    self.bar = Chips:new(0, 0, 100)
    self.bar:initialise()
    self.map:addChild(self.bar)
    self.bar:setVisible(false)

    self.panel = ISPanelJoypad:new(0, 0, 100, 100)
    self.panel:initialise()
    self.panel.backgroundColor, self.panel.borderColor = Theme.bg, Theme.line
    self.panel:setVisible(false)
    self.panel.onMouseDown = function() return true end
    self.panel.onMouseUp = function() return true end
    self.panel.onRightMouseUp = function() return true end
    self.map:addChild(self.panel)
    self.chips = Chips:new(0, 4, 98)
    self.chips:initialise()
    self.panel:addChild(self.chips)
    self.list = Rows:new(1, 4, 98, 92)
    self.list:initialise()
    self.list.onBack = function() self:close() end
    self.panel:addChild(self.list)
end

function SearchBox:onMouseDown() return true end
function SearchBox:onMouseUp() self:open() return true end
function SearchBox:onRightMouseDown() return true end
function SearchBox:onRightMouseUp() return true end
function SearchBox:onMouseWheel() return true end

function SearchBox:isTyping() return self.entry:isFocused() end
function SearchBox:isOpen() return self.panel:isVisible() end

function SearchBox:open()
    if not Game.ready then Log.info("search", { what = "opened before the index was ready", jobs = #Work.queue }) end
    self.entry:focus()
end

function SearchBox:close()
    self.entry:setText("")
    self.entry:unfocus()
    self.lastText, self.shownFor, self.chooseWhenReady, self.shown = "", nil, false, nil
    self.menuOpen = nil
    Work.cancel("search")
    self.list:setRows({})
    self.chips:setChips({})
    self.panel:setVisible(false)
    if self.list.joyfocus then setJoypadFocus(0, self.map) end
end

local KIND_ICON = { setting = "map_wrench", search = "map_question", collection = "map_star", place = "map_skyscraper", building = "map_skyscraper", container = "map_lock", fixture = "map_lock", street = "map_arroweast", saved = "map_star", vehicle = "map_steeringwheel", route = "map_target", listed = "map_flag", source = "map_book" }

function SearchBox:pick(result, how)
    local trace = Log.begin("search.pick", { how = how, query = self.lastText, kind = result.kind, title = result.title, score = result.score })
    if result.kind == "item" then
        Select.item(result.group, function(sel)
            local w = sel.where
            local first = w.seen[1] and w.seen[1].record or (w.likely[1] and w.likely[1].building)
            if first then Actions.centerOn(first.cx or first.x, first.cy or first.y) end
        end)
    elseif result.kind == "place" or result.kind == "fixture" then
        local category = Names.category(result.room)
        Select.rooms(result.title, { result.room }, category and category.icon, function(sel)
            local first = sel.list[1]
            if first then Actions.centerOn(first.building.cx, first.building.cy) end
        end)
    elseif result.kind == "building" then
        Select.target(Targets.building(result.building))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "container" then
        Select.target(Targets.container(result.record))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "saved" then
        Select.target(Targets.saved(result.place))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "vehicle" then
        Select.target(Targets.vehicle(result.vehicle))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "street" then
        Select.target({ kind = "point", name = result.title, x = result.x, y = result.y, z = nil, icon = "map_arroweast" })
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "search" then
        -- A saved search is put back in the field, so it can be changed before it runs.
        if not Actions.sameMade(result.search.made) then Game.tell("searchOtherMods") end
        self.entry:setText(result.search.query)
        self.entry:focus()
        trace:finish(true, "query restored")
        return
    elseif result.kind == "collection" then
        Actions.openCollection(result.collection)
    elseif result.kind == "setting" then
        -- A setting is changed from its own menu, opened where the result was.
        local list = self.list
        Menus.open(Actions.settingMenu(result.setting), { surface = "results", focus = list }, getMouseX(), getMouseY())
        trace:finish(true, "menu")
        return
    elseif result.kind == "listed" then
        Select.target(Targets.listed(result.listed))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "source" then
        Menus.open(Actions.sourceMenu(result.source), { surface = "results", focus = self.list }, getMouseX(), getMouseY())
        trace:finish(true, "menu")
        return
    elseif result.kind == "route" and Game.loaded then
        Route.load(result.route)
        Actions.tellRepair()
        Actions.showTrip()
    end
    self:close()
    trace:finish(true, "shown")
end

function SearchBox:firstRow()
    for i, row in ipairs(self.list.rows) do if row.result or row.coords then return i end end
    return 0
end

-- Enter takes the first result, which must be one for what the field says now.
function SearchBox:choose(i)
    if self.shownFor ~= self.entry:getInternalText() then
        self.chooseWhenReady = true
        return
    end
    local row = self.list.rows[i]
    if row and row.result then self:pick(row.result, "keyboard")
    elseif row and row.run then Log.guard("search:command", row.run, row) end
end

-- Every setting with its name and the words of its explanation, for search.
local function settingNames()
    local out = {}
    for _, s in ipairs(Options.schema) do out[#out + 1] = { id = s.id, name = getText("UI_KnoxAtlas_opt_" .. s.id), tip = getText("UI_KnoxAtlas_opt_" .. s.id .. "_tip") } end
    return out
end

-- Searches over the next frames; what was found before stays until then.
function SearchBox:runSearch(text)
    local began = getTimestampMs()
    self.packsSeen = require("KnoxAtlas/Packs").version
    local x, y = Game.position()
    local job = Search.job(text, x, y, Options.get("results"), { known = Game.known, knownBuilding = Game.discovered(), now = getGameTime():getWorldAgeHours(), typos = Options.get("typos"), settings = settingNames(), along = Route.along })
    -- Set first: an answer that comes at once replaces it.
    if #self.list.rows == 0 then self.list:setRows({ { title = t("working") } }) end
    Work.now("search", job.step, function() if self.lastText == text then self:show(text, job, began) end end,
        function() if self.lastText == text then self.list:setRows({ { title = t("searchFailed") } }) end end)
end

-- What matched, where it adds to the name and kind already shown. Filters on the kind,
-- category or module say nothing the row does not; age and counts are shown anyway.
local WHY_TEXT = {
    id = function() return t("why_id") end,
    typo = function() return t("why_typo") end,
    pattern = function() return t("why_pattern") end,
    note = function() return t("why_note") end,
    explanation = function() return t("why_explanation") end,
    weight = function(result) return result.group.weight and t("why_weight", string.format("%.2f", result.group.weight)) end,
}

-- What an empty field shows: how to start, and + Filter.
function SearchBox:showStart(text)
    self.list:setRows({ { title = t("searchStart"), sub = t("searchStartHelp") } })
    self.shownFor = text
    self:showChips({ tree = { op = "and", list = {} }, facets = {}, labels = {} }, text)
end

-- Puts a changed query back in the field; the search follows from there.
function SearchBox:setQuery(tree, from)
    -- Chips belong to the words they were made for; once the field says something else
    -- their menus are stale and do nothing. Typed and taken back again, it is the same
    -- search, and the chips still fit it.
    if from ~= self.entry:getInternalText() then
        Log.step("query edit dropped", { why = "the field changed since the menu was opened", from = from })
        Game.tell("filterStale")
        return
    end
    local text = Query.print(tree)
    self.entry:setText(text)
    self.entry:focus()
    Log.step("query edited", { query = text })
end

-- Filters in use, which take themselves out when clicked, then filters the results
-- suggest, with how many results each leaves.
local SUGGEST = 5
function SearchBox:showChips(job, text)
    local tree, chips = job.tree, {}
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local list = self.list
    local function apply(out) self:setQuery(out, text) end
    -- While a chip's menu is open, the panel it came from stays.
    local function menu(rows)
        self.menuOpen = Menus.open(rows, { surface = "results", focus = list }, getMouseX(), getMouseY())
    end
    -- An ALL_OF query is one chip, even when it found nothing: back to plain conditions,
    -- the other scope, or one part taken out.
    if tree and tree.op == "allof" then
        self.chips:setChips({ { text = t("flt_allOfChip_" .. tree.scope), active = true, run = function() menu(FilterMenu.allOf(tree, apply)) end } })
        return
    end
    if not tree or job.problem then self.chips:setChips({}) return end
    -- Every condition in use, words too, each with its menu: remove, leave out, either.
    for _, part in ipairs(Query.parts(tree)) do
        chips[#chips + 1] = { text = part.text, active = true, run = function() menu(FilterMenu.part(tree, part, apply)) end }
    end
    -- Anything the query language can say, by clicking.
    chips[#chips + 1] = { text = t("flt_add"), strong = true, run = function() menu(FilterMenu.add(tree, job, apply)) end }
    local filtered = Query.fieldsOf(tree)
    local function offer(field, counts, label)
        -- Another value for a field already filtered on would widen the search, not narrow it.
        if filtered[field] then return end
        local list = {}
        for value, n in pairs(counts or {}) do list[#list + 1] = { value = value, n = n } end
        -- Only worth offering where it narrows things down.
        if #list < 2 then return end
        table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.value < b.value end)
        for i = 1, math.min(SUGGEST, #list) do
            local value = string.lower(list[i].value)
            if not Query.hasFilter(tree, field, value) then
                chips[#chips + 1] = { text = label(list[i].value), count = list[i].n, run = function() self:setQuery(Query.toggle(tree, field, value), text) end }
            end
        end
    end
    offer("kind", job.facets.kind, function(v) return t("kind_" .. v) end)
    offer("cat", job.facets.cat, function(v) return job.labels[v] or v end)
    offer("mod", job.facets.mod, function(v) return v end)
    self.chips:setChips(chips)
end

-- "Pick all that match": every match of the search on show, worked out again in full.
-- If the matches are no longer the ones counted (the data changed), or the picks were
-- cleared meanwhile, nothing is picked; too many to pick is said rather than cut short.
local MOST = 2000
function SearchBox:pickAll(text, total)
    if total > MOST then Game.tell("pickTooMany", tostring(MOST)) return end
    local x, y = Game.position()
    local clears = Picked.clears
    local job = Search.job(text, x, y, total, { known = Game.known, knownBuilding = Game.discovered(), now = getGameTime():getWorldAgeHours(), collect = true })
    -- The search, then its results made into picks a few at a time.
    local entries, i, searching = {}, 1, true
    Work.now("pickAll", function()
        if searching then
            if job.step() then searching = false end
            return false
        end
        for _ = 1, 50 do
            local r = job.results[i]
            if not r then return true end
            entries[#entries + 1] = Picked.entry(r) -- nil, and so nothing, for what cannot be picked
            i = i + 1
        end
        return false
    end, function()
        if Picked.clears ~= clears or self.shownFor ~= text then return end
        if job.total ~= total then Game.tell("pickChanged") return end
        Picked.addAll(entries, { query = text, total = job.total })
    end)
end

-- One chip under the field while anything is picked: how many (and how many the results
-- on show leave out), opening the list where everything else is. After clearing, a
-- chip to bring them back.
function SearchBox:syncBar()
    local n = Picked.count()
    -- The way back is offered for a minute, not for ever.
    local back = n == 0 and Picked.cleared and getTimestampMs() - Picked.cleared.at < 60000 and #Picked.cleared.list or 0
    if n == 0 and back == 0 then
        if self.bar:isVisible() then self.bar:setVisible(false) end
        return 0
    end
    local stamp = tostring(Picked.version) .. ":" .. tostring(self.shown) .. self.lastText .. tostring(back)
    if stamp ~= self.barStamp then
        self.barStamp = stamp
        local chips
        if n > 0 then
            local hidden = Util.trim(self.lastText) ~= "" and self.shown and Picked.hiddenBy(self.shown) or 0
            chips = { { text = hidden > 0 and t("pickedHidden", tostring(n), tostring(hidden)) or t("pickedCount", tostring(n)), strong = true, run = function() Select.picked() end } }
        else
            chips = { { text = t("pickedBack", tostring(back)), run = function() Picked.bringBack() end } }
        end
        self.bar:setChips(chips)
    end
    if not self.bar:isVisible() then self.bar:setVisible(true) end
    return self.bar.height
end

function SearchBox:show(text, job, began)
    local results, problem, total = job.results, job.problem, job.total
    self.shownFor = text
    local rows = {}
    -- Coordinates typed in the field: the point itself, first, with the menu of any place.
    local cx, cy, cz = Util.parseCoords(text)
    if cx then
        local target = Targets.coords(cx, cy, cz)
        rows[#rows + 1] = { title = t("coordsShow", target.name), sub = t("coordsSub"), icon = "map_target", coords = true,
            run = function()
                -- Only while the field still says these coordinates.
                if self.entry:getInternalText() ~= text then return end
                Select.target(target)
                Actions.centerOn(target.x, target.y)
                Log.step("coordinates shown", { x = cx, y = cy, z = cz })
            end,
            menu = function(_, sx, sy, list)
                if self.entry:getInternalText() ~= text then return end
                Menus.open(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
            end }
        problem = nil
    end
    if problem == "pattern" then rows[#rows + 1] = { title = t("searchBad"), sub = job.detail or "" }
    elseif problem == "slow" then rows[#rows + 1] = { title = t("searchSlow") }
    elseif problem == "field" then rows[#rows + 1] = { title = t("searchBadField", job.detail or ""), sub = t("searchFields") }
    elseif problem == "value" then rows[#rows + 1] = { title = t("searchBadValue", job.detail or "") }
    elseif problem == "syntax" then rows[#rows + 1] = { title = t("searchBadSyntax", job.detail or "") }
    elseif problem == "nothing" then rows[#rows + 1] = { title = t("searchNothingCalled", job.detail or "") }
    elseif problem == "broad" then rows[#rows + 1] = { title = t("searchTooBroad", job.detail or "") }
    elseif problem then rows[#rows + 1] = { title = t("searchMoreLetters") }
    elseif #results == 0 and not cx then rows[#rows + 1] = { title = t("searchNone"), sub = t("searchHelp") } end
    self:showChips(job, text)
    self.shown = results
    for _, result in ipairs(results) do
        local row = { title = result.title, result = result, run = function() self:pick(result, "mouse") end }
        -- A saved search or collection is opened, not picked.
        local entry = Picked.entry(result)
        if entry then
            row.tick = { on = function() return Picked.has(entry.key) end, flip = function() Picked.toggle(entry) end }
        end
        if result.kind == "item" then
            row.script = result.group.script
            -- Why it is here: its kind, then what matched, then what is known about it.
            local parts, said = { Items.categoryName(result.group) or t("kind_item") }, {}
            -- Each reason once: a range is two conditions on the same field.
            for _, why in ipairs(result.why or {}) do
                local text = not said[why] and WHY_TEXT[why] and WHY_TEXT[why](result)
                said[why] = true
                if text then parts[#parts + 1] = text end
            end
            if result.newest then parts[#parts + 1] = t("seenAgo", Actions.ago(getGameTime():getWorldAgeHours() - result.newest)) end
            row.sub = table.concat(parts, "  -  ")
            if result.seen > 0 then row.right = t("seenCount", tostring(result.seen)) end
        elseif result.parts then
            row.icon = KIND_ICON[result.kind]
            row.sub = (result.seenHere and t("seenTogether") or t("couldTogether", t("chance" .. Loot.word(result.chance)))) .. ": " .. table.concat(result.parts, ", ")
            if result.d then row.right = Game.distance(result.d) end
        else
            row.icon = result.kind == "saved" and result.place.icon or KIND_ICON[result.kind]
            local parts, said = { t("kind_" .. result.kind) }, {}
            for _, why in ipairs(result.why or {}) do
                local text = not said[why] and WHY_TEXT[why] and why ~= "weight" and WHY_TEXT[why](result)
                said[why] = true
                if text then parts[#parts + 1] = text end
            end
            row.sub = table.concat(parts, "  -  ")
            if result.kind == "place" then
                row.right = result.count > 0 and t("placesCount", tostring(result.count)) or t("noneKnown")
                local category = Names.category(result.room)
                if category then row.icon = category.icon end
            elseif result.kind == "search" then
                row.sub = result.search.query
                -- Made with other mods, another version or language, the same words may mean other things.
                if not Actions.sameMade(result.search.made) then row.right = t("otherMods") end
                row.menu = function(_, sx, sy, list) Menus.open(Actions.savedSearch(result.search), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "setting" then
                local id = result.setting
                row.sub = t("kind_setting") .. "  -  " .. t("opt_group_" .. Options.byId[id].group) .. (Options.source(id) == "world" and ("  -  " .. t("settingThisWorld")) or "")
                row.right = Options.text(id)
                row.menu = function(_, sx, sy, list) Menus.open(Actions.settingMenu(id), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "listed" then
                local v = result.listed
                local Packs = require "KnoxAtlas/Packs"
                local function name(id) local p = Packs.providers[id] return p and p.manifest and p.manifest.name or id end
                local parts = { t("kind_listed") }
                if v.cat then parts[#parts + 1] = v.cat end
                parts[#parts + 1] = #v.sources > 1 and t("listedMore", name(v.nameFrom or v.sources[1]), tostring(#v.sources - 1)) or t("listedFrom", name(v.sources[1]))
                if v.independent > 1 then parts[#parts + 1] = t("listedAgree", tostring(v.independent)) end
                for _, o in ipairs(v.others) do if o.field == "name" then parts[#parts + 1] = t("listedOther", name(o.from), o.value) end end
                if v.z == nil then parts[#parts + 1] = t("listedNoFloor") end
                row.sub = table.concat(parts, "  -  ")
                row.right = Game.distance(result.d)
                row.menu = function(_, sx, sy, list)
                    local target = Targets.listed(v)
                    Menus.open(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
                end
            elseif result.kind == "source" then
                row.sub = t("kind_source") .. "  -  " .. Actions.sourceState(result.source)
                row.menu = function(_, sx, sy, list) Menus.open(Actions.sourceMenu(result.source), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "collection" then
                row.right = t("membersCount", tostring(#result.collection.members))
                row.menu = function(_, sx, sy, list) Menus.open(Actions.savedCollection(result.collection), { surface = "results", focus = list }, sx, sy) end
            elseif result.d then row.right = Game.distance(result.d) end
            if result.kind == "saved" or result.kind == "vehicle" or result.kind == "street" then
                row.menu = function(_, sx, sy, list)
                    local target = result.kind == "saved" and Targets.saved(result.place) or (result.kind == "vehicle" and Targets.vehicle(result.vehicle))
                        or { kind = "point", name = result.title, x = result.x, y = result.y, z = result.z, icon = "map_target" }
                    Menus.open(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
                end
            end
        end
        rows[#rows + 1] = row
    end
    -- Only what can be picked is counted: sources, settings and saved searches are not.
    local pickable = {}
    for _, r in ipairs(results) do local e = Picked.entry(r) if e then pickable[#pickable + 1] = e end end
    if not problem and #pickable > 1 then
        table.insert(rows, 1, { title = t("pickShown", tostring(#pickable)), icon = "map_checkmark", run = function()
            Picked.addAll(pickable, total == #results and #pickable == #results and { query = text, total = total } or nil)
        end })
        if total > #results then
            table.insert(rows, 2, { title = t("pickAll", tostring(total)), icon = "map_checkmark", run = function() self:pickAll(text, total) end })
        end
    end
    if total and total > #results then rows[#rows + 1] = { title = t("searchMore", tostring(total - #results)) } end
    if not problem and #results > 0 and Game.loaded then rows[#rows + 1] = { title = t("saveSearch"), icon = "map_star", run = function() Actions.saveSearch(text) end } end
    -- Unknown is not no: say how many were left out for want of a value.
    if job.unknown and job.unknown > 0 then rows[#rows + 1] = { title = t("searchUnknown", tostring(job.unknown)), sub = t("searchUnknownHelp") } end
    if job.hidden and job.hidden > 0 then rows[#rows + 1] = { title = t("unexploredMore", tostring(job.hidden)) } end
    -- Listed places come only from the sources in use: say which are not.
    local Packs = require "KnoxAtlas/Packs"
    local missing = #Packs.problems()
    if job.packsBusy then rows[#rows + 1] = { title = t("sourcesBusy"), icon = "map_book" } end
    -- Shown when listed places were found, and when nothing was: either may be missing some.
    if missing > 0 and (#results == 0 or (job.facets and job.facets.kind and job.facets.kind.listed)) then
        rows[#rows + 1] = { title = t("sourcesProblem", tostring(missing)), icon = "map_book", run = function()
            -- The field searches again by itself once its text changes.
            self.entry:setText("kind:source")
        end }
    end
    self.list:setRows(rows)
    local top = {}
    for i = 1, math.min(5, #results) do top[i] = results[i].kind .. ":" .. results[i].title end
    if self.chooseWhenReady then
        self.chooseWhenReady = false
        if text == self.entry:getInternalText() then self:choose(self:firstRow()) end
    end
    Log.info("search", { query = text, problem = problem, total = total, ms = getTimestampMs() - began, top = top })
end

function SearchBox:prerender()
    -- The game has one right-click menu for everything: once the one a chip opened has
    -- closed, a menu opened later elsewhere is not this panel's.
    if self.menuOpen and not Menus.isOpen() then self.menuOpen = nil end
    -- Between the native legend and symbol panels, whatever their size.
    local left = self.map.keyUI and self.map.keyUI:isVisible() and self.map.keyUI:getRight() or 0
    local right = self.map.symbolsUI and self.map.symbolsUI:isVisible() and self.map.symbolsUI.x or self.map.width
    -- Wide while typing, while there is a search, and while its panel is in use (a click
    -- on + Filter takes focus from the field; the box must not move under the pointer).
    local active = self:isTyping() or self.lastText ~= "" or (self.panel:isVisible() and (self.panel:isMouseOver() or (self.menuOpen and Menus.isOpen()))) or false
    local w = math.min(active and 460 or 260, right - left - 24)
    self:setWidth(w)
    self:setX(math.floor((left + right - w) / 2))
    self:setY(10)
    -- Text size can change while the map is open.
    self:setHeight(Theme.button + 8)
    self.entry:setHeight(Theme.button)
    self.entry:setWidth(w - 32)
    self.backgroundColor.a = (active or self:isMouseOver()) and 0.92 or 0.75
    ISPanelJoypad.prerender(self)
    self:drawTextureScaledAspect(getTexture("media/ui/Search_Icon_On.png"), 7, (self.height - 16) / 2, 16, 16, 0.9, 1, 1, 1)

    local text = self.entry:getInternalText()
    local now = getTimestampMs()
    if text ~= self.pendingText then
        self.pendingText, self.pendingAt = text, now
    end
    if not Game.ready and (self:isTyping() or Util.trim(text) ~= "") then
        -- Someone is waiting for the index.
        Game.hurry = now
        if Util.trim(text) ~= "" and not self.waiting then
            self.waiting = true
            self.lastText = text
            self.list:setRows({ { title = t("gettingReady") } })
        end
    elseif self.packsSeen and self.packsSeen ~= require("KnoxAtlas/Packs").version and Util.trim(text) ~= "" and text == self.lastText then
        -- A source was turned off, put first or read again: what it gave is not shown as it was.
        self.packsSeen = nil
        Log.guard("search:run", self.runSearch, self, text)
    elseif text ~= self.lastText and now - self.pendingAt >= Options.get("delay") or self.waiting then
        self.waiting = false
        self.lastText = text
        if Util.trim(text) == "" then self:showStart(text)
        else Log.guard("search:run", self.runSearch, self, text) end
    end
    -- An empty field being typed in offers + Filter, to build a search by clicking.
    if Util.trim(text) == "" and self.entry:isFocused() and #self.list.rows == 0 then self:showStart(text) end
    self.bar:setX(self.x)
    self.bar:setY(self:getBottom() + 2)
    self.bar:setWidth(w)
    local barH = self:syncBar()
    -- Shown for a search, or while the field is being typed in (an empty one offers + Filter).
    -- (and while the mouse is on the panel, so a click on + Filter is not lost when the
    -- field gives up focus).
    -- A boolean: the game's setVisible does not take nil.
    local show = (#self.list.rows > 0 and (Util.trim(self.lastText) ~= "" or self.entry:isFocused() or (self.panel:isVisible() and self.panel:isMouseOver()) or (self.menuOpen and Menus.isOpen()))) and true or false
    if show then
        local h = math.min(self.list.total + 8, self.map.height * 0.6)
        self.panel:setX(self.x)
        self.panel:setY(self:getBottom() + 2 + (barH > 0 and barH + 2 or 0))
        self.panel:setWidth(w)
        self.chips:setWidth(w - 2)
        local top = self.chips.height + 4
        -- However many chips there are, two rows of results stay visible.
        h = math.max(math.min(h + top, self.map.height * 0.6), top + Theme.row * 2 + 4)
        self.panel:setHeight(h)
        self.list:setY(top)
        self.list:setWidth(w - 2)
        self.list:setHeight(h - top - 4)
        self.list:clamp()
    end
    if show ~= self.panel:isVisible() then
        self.panel:setVisible(show)
        if show then self.panel:bringToTop() end
    end
end

SearchBox.prerender = Log.guarded("search:draw", SearchBox.prerender)

return SearchBox
