-- One small field at the top of the map. It is the only thing the map keeps on screen, and results appear under it only
-- while something is typed. The field and its results are panels on the world map (`map`, whose `playerNum` is the player
-- they are for), never a modal window: nothing here pauses or slows the game. The results are the core's row list; a result's
-- menu is a list of the core's menu entries (Actions). Test seams: `field-state` is plain fields (`lastText`, `shownFor`,
-- `shown`, `waiting`, `chooseWhenReady`, `list.rows`), and `SearchBox:show(text, job, began)` takes a finished search.
require "ISUI/ISPanelJoypad"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Kit = require "SecondNature/Core/UI/Kit"
local Words = require "SecondNature/Map/Words"
local Recipes = require "SecondNature/Map/Recipes"
local Actions = require "SecondNature/Map/UI/Actions"
local Select = require "SecondNature/Map/UI/Select"
local Targets = require "SecondNature/Map/UI/Targets"
local Search = require "SecondNature/Map/Search"
local Why = require "SecondNature/Map/Why"
local Query = require "SecondNature/Map/Query"
local Chips = require "SecondNature/Map/UI/Chips"
local Picked = require "SecondNature/Map/Picked"
local Places = require "SecondNature/Map/Places"
local World = require "SecondNature/Core/World/Buildings"
local Items = require "SecondNature/Map/Items"
local Names = require "SecondNature/Map/Names"
local Route = require "SecondNature/Map/Route"
local Loot = require "SecondNature/Map/Loot"
local Work = require "SecondNature/Core/Runtime/Work"
local Packs = require "SecondNature/Map/Packs"
local Index = require "SecondNature/Map/Index"
local Game = require "SecondNature/Map/Game"
local Format = require "SecondNature/Map/Format"
local Sort = require "SecondNature/Core/Lang/Sort"
local Text = require "SecondNature/Core/Lang/Text"
local Options = require "SecondNature/Map/Options"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")

local SearchBox = ISPanelJoypad:derive("SecondNatureMapSearch")
local t = Words.t
-- Between the parts of a result's subtitle.
local SEP = "  -  "

-- A map's player number (the world map belongs to one local player).
function SearchBox:new(map)
    local m = Theme.metrics()
    local o = ISPanelJoypad.new(self, 0, 0, 260, m.button + 8)
    local c = Theme.colors.window
    o.map = map
    o.playerNum = map.playerNum or 0
    o.backgroundColor, o.borderColor = { r = c.r, g = c.g, b = c.b, a = c.a }, Theme.colors.border
    o.lastText, o.results = "", {}
    return o
end

-- The character this field is for.
function SearchBox:character() return Select.characterOf(self.playerNum) end

function SearchBox:createChildren()
    local guard = function(site, fn) return function(...) return Log.guard(site, fn, ...) end end
    self.entry = Kit.entry(self, t("searchHint"), nil, { id = "map.search" })
    self.entry:setX(28)
    self.entry:setY(4)
    self.entry.backgroundColor = { r = 0, g = 0, b = 0, a = 0 }
    self.entry.borderColor = { r = 0, g = 0, b = 0, a = 0 }
    self.entry.onCommandEntered = guard("map.search:enter", function() self:choose(self.list.index > 0 and self.list.index or self:firstRow()) end)
    self.entry.onPressDown = guard("map.search:down", function() self.list:step(1) end)
    self.entry.onPressUp = guard("map.search:up", function() self.list:step(-1) end)
    self.entry.onOtherKey = guard("map.search:key", function(_, key)
        if key == Keyboard.KEY_ESCAPE then self:close()
        elseif key == Keyboard.KEY_INSERT then
            -- Picks or unpicks the highlighted result without leaving the keyboard.
            local row = self.list.rows[self.list.index]
            if row and row.flip then row.flip(row) end
        -- The menu key opens the highlighted row's menu, as in a list that has the keyboard (Rows.onKey).
        elseif key == Keyboard.KEY_APPS or (key == Keyboard.KEY_F10 and isShiftKeyDown()) then
            if self.list.index > 0 then self.list:openMenu(self.list.index) end
        end
    end)
    self.entry.onMouseWheel = function(_, del) return self.list:onMouseWheel(del) end

    -- What is picked, and what can be done with it, while anything is.
    self.bar = Chips:new(0, 0, 100)
    self.bar:initialise()
    self.map:addChild(self.bar)
    self.bar:setVisible(false)

    self.panel = ISPanelJoypad:new(0, 0, 100, 100)
    self.panel:initialise()
    self.panel.backgroundColor, self.panel.borderColor = Theme.colors.window, Theme.colors.border
    self.panel:setVisible(false)
    self.panel.onMouseDown = function() return true end
    self.panel.onMouseUp = function() return true end
    self.panel.onRightMouseUp = function() return true end
    self.map:addChild(self.panel)
    self.chips = Chips:new(0, 4, 98)
    self.chips:initialise()
    self.panel:addChild(self.chips)
    -- The rows' menus are opened by the rows themselves (openRowMenu), so each opening is known to this panel.
    self.list = Kit.rows(self.panel, { id = "map.search", module = "map", player = self.playerNum, onBack = function() self:close() end })
    self.list:setX(1)
    self.list:setY(4)
end

function SearchBox:onMouseDown() return true end
function SearchBox:onMouseUp() self:open() return true end
function SearchBox:onRightMouseDown() return true end
function SearchBox:onRightMouseUp() return true end
function SearchBox:onMouseWheel() return true end

function SearchBox:isTyping() return self.entry:isFocused() end
function SearchBox:isOpen() return self.panel:isVisible() end

function SearchBox:open()
    if not Game.ready then log:event("search", { what = "opened before the index was ready", jobs = #Work.queue }) end
    Select.playerNum = self.playerNum
    self.entry:focus()
end

function SearchBox:close()
    self.entry:setText("")
    self.entry:unfocus()
    self.lastText, self.shownFor, self.chooseWhenReady, self.shown = "", nil, false, nil
    -- Whatever is typed next while the index is read says so again (showWaiting).
    self.waiting, self.waitingStuck = false, nil
    self.menuOpen = nil
    Work.cancel("search")
    self.list:setRows({})
    self.chips:setChips({})
    self.panel:setVisible(false)
    if self.list.joyfocus then setJoypadFocus(self.playerNum, self.map) end
end

local KIND_ICON = { recipe = "map_hammer", room = "map_house", stop = "map_target", setting = "map_wrench", search = "map_question", collection = "map_star", place = "map_skyscraper", building = "map_skyscraper", container = "map_lock", fixture = "map_lock", street = "map_arroweast", saved = "map_star", vehicle = "map_steeringwheel", model = "map_steeringwheel", fluid = "map_fuel", trait = "map_diamond", profession = "map_shirt", skill = "map_book", route = "map_target", listed = "map_diamond", source = "map_book" }

function SearchBox:pick(result, how)
    Select.playerNum = self.playerNum
    local trace = log:begin("search.pick", { how = how, query = self.lastText, kind = result.kind, title = result.title, score = result.score }, self:character())
    if result.kind == "item" then
        Select.item(result.group, function(sel)
            local w = sel.where
            local first = w.seen[1] and w.seen[1].record or (w.likely[1] and w.likely[1].building)
            if first then Actions.centerOn(first.cx or first.x, first.cy or first.y) end
        end)
    elseif result.kind == "place" or result.kind == "fixture" then
        local category = Names.category(result.room)
        Select.rooms(result.title, { result.room }, category and category.icon, result.regions, function(sel)
            local first = sel.list[1]
            if first then Actions.centerOn(first.building.cx, first.building.cy) end
        end, result.keep)
    elseif result.kind == "building" or result.kind == "room" then
        Select.target(Targets.building(result.building))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "stop" then
        -- A stop of the route: the building it stands in or beside, and the map on it.
        Select.target(Targets.building(result.building))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "recipe" then
        -- A recipe is looked at from its own menu, opened where the result was: what it
        -- makes and needs, each as a search.
        self:openRowMenu(Actions.recipeMenu(result.recipe, function(text) self.entry:setText(text) self.entry:focus() end), { surface = "results", focus = self.list }, getMouseX(), getMouseY())
        trace:finish("menu")
        return
    elseif result.kind == "model" then
        -- A vehicle model is looked at from its own menu, opened where the result was.
        self:openRowMenu(Actions.modelMenu(result, function(text) self.entry:setText(text) self.entry:focus() end), { surface = "results", focus = self.list }, getMouseX(), getMouseY())
        trace:finish("menu")
        return
    elseif result.def then
        -- A fluid, trait, profession or skill has no place: it is looked at from its own menu, opened where the result was.
        self:openRowMenu(Actions.definitionMenu(result), { surface = "results", focus = self.list }, getMouseX(), getMouseY())
        trace:finish("menu")
        return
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
        trace:finish("query restored")
        return
    elseif result.kind == "collection" then
        Actions.openCollection(result.collection)
    elseif result.kind == "setting" then
        -- A setting is changed from its own menu, opened where the result was.
        local list = self.list
        self:openRowMenu(Actions.settingMenu(result.setting), { surface = "results", focus = list }, getMouseX(), getMouseY())
        trace:finish("menu")
        return
    elseif result.kind == "listed" then
        Select.target(Targets.listed(result.listed))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "profile" then
        self:openRowMenu(Actions.profileMenu(result.profile), { surface = "results", focus = self.list }, getMouseX(), getMouseY())
        trace:finish("menu")
        return
    elseif result.kind == "source" then
        self:openRowMenu(Actions.sourceMenu(result.source), { surface = "results", focus = self.list }, getMouseX(), getMouseY())
        trace:finish("menu")
        return
    elseif result.kind == "route" and Game.loaded then
        Route.load(result.route)
        Actions.tellRepair()
        Actions.showTrip()
    end
    self:close()
    trace:finish("shown")
end

function SearchBox:firstRow()
    for i, row in ipairs(self.list.rows) do if row.result or row.coords then return i end end
    return 0
end

-- Enter takes the first result, which must be one for what the field says now.
function SearchBox:choose(i)
    -- A notice that the field is waiting (the roads could not be read) is the answer to what is typed now:
    -- Enter opens what it explains, and queues no choice of a result.
    local shown = self.list.rows[i]
    if self.waiting and shown and shown.explain and not shown.run and not shown.result then self.list:openMenu(i) return end
    if self.shownFor ~= self.entry:getInternalText() then
        self.chooseWhenReady = true
        return
    end
    local row = self.list.rows[i]
    if row and row.result then self:pick(row.result, "keyboard")
    elseif row and row.run then Log.guard("map.search:command", row.run, row)
    elseif row and row.explain then self.list:openMenu(i) end
end

-- Every setting with its name and the words of its explanation, for search.
local function settingNames()
    local out = {}
    for _, s in ipairs(Options.schema) do
        -- Its state: as shipped, changed on the Mod Options page, or kept for this world only.
        local source = Options.source(s.id)
        out[#out + 1] = { id = s.id, name = Options.label(s.id), tip = Options.tip(s.id),
            state = source == "session" and "session" or (source == "world" and "world" or (source == "page" and "changed" or "default")) }
    end
    return out
end

-- The stops a trip search looks at: those of the route not reached yet, without the way back.
local function tripStops()
    local out = {}
    for _, s in ipairs(Route.pending()) do
        if not s.back then out[#out + 1] = { name = s.name, x = s.x, y = s.y, building = s.building } end
    end
    return out
end

-- What a recipe is to this player: free to anyone, learned (from a book or magazine), or not
-- yet. Not known without a player.
local function recipeStateOf(player)
    return function(script)
        if not player then return nil end
        if not script:needToBeLearn() then return "free" end
        return script:hasPlayerLearned(player) and "learned" or "locked"
    end
end

-- Everything a search may ask of the game, the same for the field and for picking all: for the player of this field.
local function searchEnv(player, extra)
    local env = { known = Game.known, knownBuilding = Game.discovered(), now = getGameTime():getWorldAgeHours(), typos = Options.get("typos"), settings = settingNames(), profiles = Options.profiles, along = Route.along,
        stops = tripStops, recipeState = recipeStateOf(player) }
    for k, v in pairs(extra or {}) do env[k] = v end
    return env
end

-- Searches over the next frames; what was found before stays until then.
function SearchBox:runSearch(text)
    local began = Clock.wallMs()
    self.packsSeen = Packs.version
    self.profilesSeen = Options.profilesVersion
    -- The index this search reads: one read again since is searched again (prerender).
    self.indexEpoch = Index.epoch
    -- Whether undiscovered places were left out of it: the full map switched either way asks again.
    self.revealSeen = Options.get("unexplored") == true
    local character = self:character()
    local x, y = Game.position(character)
    local job = Search.job(text, x, y, Options.get("results"), searchEnv(character, nil))
    -- Set first: an answer that comes at once replaces it.
    if #self.list.rows == 0 then self.list:setRows({ { title = t("working") } }) end
    Work.now("search", job.step, function() if self.lastText == text then self:show(text, job, began) end end,
        function() if self.lastText == text then self.list:setRows({ { title = t("searchFailed") } }) end end)
end

-- How long ago, in the words of the rest of the mod.
local function agoText(newest) return Actions.ago(getGameTime():getWorldAgeHours() - newest) end

-- What a result says about itself: for each condition what it matched, then where the
-- evidence comes from and how long ago it was seen (QRY-08).
-- The parts of a row's subtitle: what the caller gave, what each condition matched, and its evidence and age.
local function why(result, parts)
    local reasons = Why.reasons(result.why, t)
    for _, text in ipairs(reasons) do parts[#parts + 1] = text end
    for _, text in ipairs(Why.evidenceParts(result, t, agoText) or {}) do parts[#parts + 1] = text end
    return parts
end
-- A row's subtitle from them: said in full under the title, broken to the room the row has.
local function subtitle(row, parts)
    row.lines = { table.concat(parts, SEP) }
end

-- A menu of a result, or of what picking one opens: which opening it was is kept (rowMenu), so
-- that only it is closed once the results it came from are no longer shown (showWaiting).
function SearchBox:openRowMenu(actions, ctx, sx, sy)
    ctx.playerIndex = self.playerNum
    local menu, opening = Actions.open(actions, ctx, sx, sy, nil)
    if menu then self.rowMenu = opening end
    return menu ~= nil
end

-- Lets go of the menus this panel opened that are still on screen: what they act on is not what is shown any more.
function SearchBox:closeMenus()
    Actions.isOpenFrom(self.menuOpen, true)
    Actions.isOpenFrom(self.rowMenu, true)
    self.menuOpen, self.rowMenu = nil, nil
end

-- A row that says more in a menu of information rows (a notice's full sentences): by its menu key, right click, or a click.
function SearchBox:explained(row, sentences)
    row.explain = sentences
    row.menu = function(_, sx, sy, list) self:openRowMenu(Actions.explainActions(sentences), { surface = "results", focus = list }, sx, sy) end
    return row
end

-- The index is not ready for `text`: the field says so ("Reading the map...", or that the
-- roads could not be read when `stuck`), and nothing of an older answer stays under it, as
-- if it were this one's: not its chips (made for other words), a menu one of them or one of its
-- results opened, not its results for the bar to count, and Enter waits for the answer (shownFor).
function SearchBox:showWaiting(text, stuck)
    self.waiting, self.waitingStuck = true, stuck
    self.lastText, self.shownFor, self.shown = text, nil, nil
    if stuck then self.list:setRows({ self:explained({ title = t("roadsMissing") }, { t("roadsMissingWhy") }) })
    else self.list:setRows({ { title = t("gettingReady") } }) end
    self.chips:setChips({})
    self:closeMenus()
end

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
        log:event("query.edit.dropped", { why = "the field changed since the menu was opened", from = from })
        Game.tell("filterStale")
        return
    end
    local text = Query.print(tree)
    self.entry:setText(text)
    self.entry:focus()
    log:event("query.edited", { query = text })
end

-- Filters in use, which take themselves out when clicked, then filters the results
-- suggest, with how many results each leaves.
local SUGGEST = 5
function SearchBox:showChips(job, text)
    local tree, chips = job.tree, {}
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    local list = self.list
    local function apply(out) self:setQuery(out, text) end
    -- While a chip's menu is open, the panel it came from stays. menuOpen is which opening it
    -- was (Actions.isOpenFrom), so no other menu is taken for it.
    local function menu(rows)
        local opened, opening = Actions.open(rows, { surface = "results", focus = list, playerIndex = self.playerNum }, getMouseX(), getMouseY())
        self.menuOpen = opened and opening or nil
    end
    -- An ALL_OF query is one chip, even when it found nothing: back to plain conditions,
    -- the other scope, or one part taken out.
    if tree and tree.op == "allof" then
        self.chips:setChips({ { text = t("flt_allOfChip_" .. tree.scope, tostring(tree.radius or "")), active = true, run = function() menu(FilterMenu.allOf(tree, apply)) end } })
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
    local function offer(field, counts, label, most)
        -- Another value for a field already filtered on would widen the search, not narrow it.
        if filtered[field] then return end
        local list = {}
        for value, n in pairs(counts or {}) do list[#list + 1] = { value = value, n = n } end
        -- Only worth offering where it narrows things down.
        if #list < 2 then return end
        Sort.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.value) < tostring(b.value) end, nil)
        for i = 1, math.min(most or SUGGEST, #list) do
            local value = list[i].value
            if type(value) == "number" then
                -- A number (a floor): ticking several is either of them, written floor=0 | floor=1.
                if not Query.hasNumber(tree, field, value) then
                    chips[#chips + 1] = { text = label(value), count = list[i].n, run = function() self:setQuery(Query.toggleNumber(tree, field, value), text) end }
                end
            else
                value = string.lower(value)
                if not Query.hasFilter(tree, field, value) then
                    chips[#chips + 1] = { text = label(list[i].value), count = list[i].n, run = function() self:setQuery(Query.toggle(tree, field, value), text) end }
                end
            end
        end
    end
    offer("kind", job.facets.kind, function(v) return t("kind_" .. v) end)
    offer("cat", job.facets.cat, function(v) return job.labels[v] or v end)
    offer("mod", job.facets.mod, function(v) return v end)
    -- The rest of the facets, fewer of each: all of them are in + Filter, with their counts.
    offer("evidence", job.facets.evidence, function(v) return t("facet_evidence_" .. v) end, 3)
    offer("fresh", job.facets.fresh, function(v) return t("facet_fresh_" .. v) end, 3)
    offer("state", job.facets.state, function(v) return t("facet_state_" .. v) end, 3)
    offer("region", job.facets.region, Text.capital, 3)
    offer("floor", job.facets.floor, function(v) return Words.floor(v, true) end, 3)
    offer("source", job.facets.source, function(v) return v end, 3)
    offer("detour", job.facets.detour, function(v) return t("facet_detour_" .. v) end, 3)
    offer("access", job.facets.access, function(v) return t("facet_access_" .. v) end, 3)
    self.chips:setChips(chips)
end

-- "Pick all that match": every match of the search on show, worked out again in full.
-- If the matches are no longer the ones counted (the data changed), or the picks were
-- cleared meanwhile, nothing is picked; too many to pick is said rather than cut short.
local MOST = 2000
function SearchBox:pickAll(text, total)
    if total > MOST then Game.tell("pickTooMany", tostring(MOST)) return end
    local character = self:character()
    local x, y = Game.position(character)
    local clears = Picked.clears
    local job = Search.job(text, x, y, total, searchEnv(character, { collect = true }))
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
    local back = n == 0 and Picked.cleared and Clock.wallMs() - Picked.cleared.at < 60000 and #Picked.cleared.list or 0
    if n == 0 and back == 0 then
        if self.bar:isVisible() then self.bar:setVisible(false) end
        return 0
    end
    local stamp = tostring(Picked.version) .. ":" .. tostring(self.shown) .. self.lastText .. tostring(back)
    if stamp ~= self.barStamp then
        self.barStamp = stamp
        local chips
        if n > 0 then
            local hidden = Text.trim(self.lastText) ~= "" and self.shown and Picked.hiddenBy(self.shown) or 0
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
    -- Facet values kept from earlier answers go when the index is read again (Index.epoch):
    -- not offered from data that has been replaced.
    if self.facetEpoch ~= Index.epoch then self.facetMemo, self.facetEpoch = {}, Index.epoch end
    self.facetMemo = self.facetMemo or {}
    require("SecondNature/Map/UI/FilterMenu").keepFacets(self.facetMemo, job)
    local results, problem, total = job.results, job.problem, job.total
    self.shownFor = text
    local rows = {}
    -- Coordinates typed in the field: the point itself, first, with the menu of any place.
    local cx, cy, cz = Format.parseCoords(text)
    if cx then
        local target = Targets.coords(cx, cy, cz)
        rows[#rows + 1] = { title = t("coordsShow", target.name), sub = t("coordsSub"), icon = "map_target", coords = true,
            run = function()
                -- Only while the field still says these coordinates.
                if self.entry:getInternalText() ~= text then return end
                Select.target(target)
                Actions.centerOn(target.x, target.y)
                log:event("coordinates.shown", { x = cx, y = cy, z = cz })
            end,
            menu = function(_, sx, sy, list)
                if self.entry:getInternalText() ~= text then return end
                self:openRowMenu(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
            end }
        problem = nil
    end
    if problem == "pattern" then rows[#rows + 1] = { title = t("searchBad"), lines = { job.detail or "" } }
    elseif problem == "slow" then rows[#rows + 1] = self:explained({ title = t("searchSlow") }, { t("searchSlowWhy") })
    elseif problem == "field" then rows[#rows + 1] = { title = t("searchBadField", job.detail or ""), lines = { t("searchFields") } }
    elseif problem == "value" then
        -- A field that takes only some words (detour: near, short, long, far) says which, whatever was given it.
        local field, words = Query.valuesOf(job.detail)
        if field then
            local list = #words > 1 and t("searchValuesList", table.concat(words, ", ", 1, #words - 1), words[#words]) or words[1]
            -- The title is short (a long list is cut to the row); the words are lines under it, as for a field that does not exist.
            rows[#rows + 1] = { title = t("searchBadValue", job.detail or ""), lines = { t("searchBadValues", field, list) } }
        else rows[#rows + 1] = { title = t("searchBadValue", job.detail or "") } end
    elseif problem == "syntax" then rows[#rows + 1] = { title = t("searchBadSyntax", job.detail or "") }
    elseif problem == "nothing" then rows[#rows + 1] = { title = t("searchNothingCalled", job.detail or "") }
    elseif problem == "broad" then rows[#rows + 1] = self:explained({ title = t("searchTooBroad", job.detail or "") }, { t("searchTooBroadWhy", job.detail or "") })
    elseif problem == "notrip" then rows[#rows + 1] = { title = t("searchNoTrip") }
    elseif problem == "uncovered" then
        -- Some part no stop could supply: unknown stops are said, not counted as "no".
        local unknown = (job.unknownStops or 0) > 0
        local row = { title = t("searchUncovered", job.detail or ""), lines = unknown and { t(job.unknownStops == 1 and "searchUncoveredUnknownOne" or "searchUncoveredUnknown", tostring(job.unknownStops)) } or nil }
        rows[#rows + 1] = unknown and self:explained(row, { t(job.unknownStops == 1 and "searchUncoveredUnknownWhyOne" or "searchUncoveredUnknownWhy", tostring(job.unknownStops)) }) or row
    elseif problem then rows[#rows + 1] = { title = t("searchMoreLetters") }
    elseif #results == 0 and not cx then rows[#rows + 1] = { title = t("searchNone"), lines = { t("searchHelp") } } end
    self:showChips(job, text)
    self.shown = results
    for _, result in ipairs(results) do
        local row = { title = result.title, result = result, key = tostring(#rows) .. ":" .. result.kind .. ":" .. tostring(result.title), run = function() self:pick(result, "mouse") end }
        -- Every result's menu ends with "Why this result": all of its reasons, evidence and age.
        local function open(actions, ctx, sx, sy) return self:openRowMenu(Actions.withWhy(actions, result), ctx, sx, sy) end
        -- A saved search or collection is opened, not picked.
        local entry = Picked.entry(result)
        if entry then
            -- A tick box: `check` is kept up to date with the picks (SearchBox:syncChecks), whoever changes them.
            row.pickKey = entry.key
            row.check = Picked.has(entry.key)
            row.flip = function() Picked.toggle(entry) row.check = Picked.has(entry.key) end
        end
        if result.kind == "item" then
            row.icon = Targets.scriptIcon(result.group.script)
            -- Why it is here: its kind, then what each condition matched, then its evidence
            -- and age.
            subtitle(row, why(result, { Items.categoryName(result.group) or t("kind_item") }))
            if result.seen > 0 then row.right = t("seenCount", tostring(result.seen)) end
            -- Tell me when I see this, and stop telling me (the watch list).
            row.menu = function(_, sx, sy, list) open(Actions.item, { surface = "results", group = result.group, focus = list }, sx, sy) end
        elseif result.parts then
            row.icon = KIND_ICON[result.kind]
            local bits = {}
            if result.kind == "stop" then bits[1] = t("stopSupplies", table.concat(result.here, ", "))
            else
                -- Whether they were seen together or could be, and how likely; which they are goes first.
                bits[1] = result.seenHere and t("seenTogether") or t("couldTogether", t("chance" .. Loot.word(result.chance)))
                bits[2] = table.concat(result.parts, ", ")
            end
            if result.radius then bits[#bits + 1] = t("withinTiles", tostring(result.radius), tostring(math.floor(result.apart or 0))) end
            if result.seenParts and result.seenParts > 0 and not result.seenHere then bits[#bits + 1] = t("seenOfParts", tostring(result.seenParts), tostring(#result.parts)) end
            for _, text in ipairs(Why.evidenceParts(result, t, agoText) or {}) do bits[#bits + 1] = text end
            subtitle(row, bits)
            if result.d then row.right = Game.distance(result.d) end
        else
            row.icon = result.kind == "saved" and result.place.icon or KIND_ICON[result.kind]
            local parts = { t("kind_" .. result.kind) }
            if result.kind == "recipe" then parts = { result.recipe.build and t("recipe_build") or t("recipe_craft"), Recipes.categoryLabel(result.recipe) } end
            subtitle(row, why(result, parts))
            if result.kind == "place" then
                row.right = result.count > 0 and t(result.count == 1 and "placesCountOne" or "placesCount", tostring(result.count)) or t("noneKnown")
                local category = Names.category(result.room)
                if category then row.icon = category.icon end
            elseif result.kind == "search" then
                row.lines = { result.search.query }
                -- Made with other mods, another version or language, the same words may mean other things.
                if not Actions.sameMade(result.search.made) then row.right = t("otherMods") end
                row.menu = function(_, sx, sy, list) open(Actions.savedSearch(result.search), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "recipe" then
                row.menu = function(_, sx, sy, list)
                    open(Actions.recipeMenu(result.recipe, function(text) self.entry:setText(text) self.entry:focus() end), { surface = "results", focus = list }, sx, sy)
                end
            elseif result.kind == "model" then
                row.right = result.count > 0 and t("modelYours", tostring(result.count)) or nil
                row.menu = function(_, sx, sy, list)
                    open(Actions.modelMenu(result, function(text) self.entry:setText(text) self.entry:focus() end), { surface = "results", focus = list }, sx, sy)
                end
            elseif result.def then
                row.menu = function(_, sx, sy, list)
                    open(Actions.definitionMenu(result), { surface = "results", focus = list }, sx, sy)
                end
            elseif result.kind == "setting" then
                local id = result.setting
                local parts = { t("kind_setting"), Options.groupLabel(id) }
                if Options.source(id) == "world" then parts[#parts + 1] = t("settingThisWorld")
                elseif Options.source(id) == "session" then parts[#parts + 1] = t("settingThisSession") end
                subtitle(row, why(result, parts))
                row.right = Options.text(id)
                row.menu = function(_, sx, sy, list) open(Actions.settingMenu(id), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "listed" then
                local v = result.listed
                -- The kind (which is its evidence class: listed, not seen, not likely) and the age. Which sources, whether they
                -- agree and the dates they give are in Why this result.
                local parts = { t("kind_listed"), Why.listedTag(v, getTimestamp(), t) }
                if v.cat then parts[#parts + 1] = v.cat end
                subtitle(row, parts)
                row.right = Game.distance(result.d)
                row.menu = function(_, sx, sy, list)
                    local target = Targets.listed(v)
                    open(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
                end
            elseif result.kind == "source" then
                subtitle(row, why(result, { t("kind_source"), Actions.sourceState(result.source) }))
                row.menu = function(_, sx, sy, list) open(Actions.sourceMenu(result.source), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "profile" then
                local p = result.profile
                local n = 0
                for _ in pairs(p.values) do n = n + 1 end
                local parts = { t("kind_profile") }
                if Options.lastApplied and Options.lastApplied.uid == p.uid then parts[2] = t("profileApplied_" .. Options.lastApplied.scope) end
                subtitle(row, why(result, parts))
                row.right = t("profileSettings", tostring(n))
                row.menu = function(_, sx, sy, list) open(Actions.profileMenu(p), { surface = "results", focus = list }, sx, sy) end
            elseif result.kind == "collection" then
                row.right = t("membersCount", tostring(#result.collection.members))
                row.menu = function(_, sx, sy, list) open(Actions.savedCollection(result.collection), { surface = "results", focus = list }, sx, sy) end
            elseif result.d then row.right = Game.distance(result.d) end
            if result.kind == "saved" or result.kind == "vehicle" or result.kind == "street" then
                row.menu = function(_, sx, sy, list)
                    local target = result.kind == "saved" and Targets.saved(result.place) or (result.kind == "vehicle" and Targets.vehicle(result.vehicle))
                        or { kind = "point", name = result.title, x = result.x, y = result.y, z = result.z, icon = "map_target" }
                    open(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
                end
            end
        end
        if not row.menu then
            row.menu = function(_, sx, sy, list) open({}, { surface = "results", focus = list }, sx, sy) end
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
    if not problem and #results > 0 and Game.loaded then rows[#rows + 1] = { title = t("saveSearch"), icon = "map_star", run = function() Actions.saveSearch(text, self.playerNum) end } end
    -- Unknown is not no: say how many were left out for want of a value.
    if job.unknown and job.unknown > 0 then rows[#rows + 1] = { title = t(job.unknown == 1 and "searchUnknownOne" or "searchUnknown", tostring(job.unknown)), sub = t("searchUnknownHelp") } end
    if job.hidden and job.hidden > 0 then rows[#rows + 1] = { title = t("unexploredMore", tostring(job.hidden)) } end
    -- A trip is judged on the stops that stand in or beside a building; the others are not known.
    if not problem and (job.unknownStops or 0) > 0 then rows[#rows + 1] = self:explained({ title = t(job.unknownStops == 1 and "tripUnknownStopsOne" or "tripUnknownStops", tostring(job.unknownStops)) }, { t(job.unknownStops == 1 and "tripUnknownStopsWhyOne" or "tripUnknownStopsWhy", tostring(job.unknownStops)) }) end
    -- Listed places come only from the sources in use: say which are not.
    local missing = #Packs.problems()
    if job.packsBusy then rows[#rows + 1] = { title = t("sourcesBusy"), icon = "map_book" } end
    if job.recipesMissing then rows[#rows + 1] = self:explained({ title = t("recipesMissing") }, { t("recipesMissingWhy") }) end
    if job.modelsMissing then rows[#rows + 1] = self:explained({ title = t("modelsMissing") }, { t("modelsMissingWhy") }) end
    if job.defsMissing then
        local kinds = {}
        for _, kind in ipairs(job.defsMissingKinds or {}) do kinds[#kinds + 1] = t("kind_" .. kind) end
        rows[#rows + 1] = self:explained({ title = t("defsMissing") }, { t("defsMissingWhy", table.concat(kinds, ", ")) })
    end
    -- A part of the index that could not be read is not "nothing there".
    local failedParts = Index.failedNames()
    if #failedParts > 0 then rows[#rows + 1] = self:explained({ title = t("indexMissing", table.concat(failedParts, ", ")) }, { t("indexMissingWhy", table.concat(failedParts, ", ")) }) end
    -- Loot off, for a search that asks about the loot tables or found items (Search.job's
    -- lootAsked, the kind facet): no likely place is among them because nothing spawns, which
    -- "nothing found" alone hides. A street or saved place found by name says nothing of loot.
    local itemsFound = job.facets and job.facets.kind and (job.facets.kind.item or 0) > 0
    local off = (job.lootAsked or itemsFound) and Search.lootOff() or nil
    if off then rows[#rows + 1] = self:explained({ title = Why.lootOffShort(off, t) }, { Why.lootOff(off, t) }) end
    -- Shown when nothing was found, and whenever the query could have had listed places among its
    -- results (Search.job's listedAsked): a source not in use may have given one that is not here.
    if missing > 0 and (#results == 0 or job.listedAsked) then
        rows[#rows + 1] = { title = t(missing == 1 and "sourcesProblemOne" or "sourcesProblem", tostring(missing)), icon = "map_book", run = function()
            -- The field searches again by itself once its text changes.
            self.entry:setText("kind:source")
        end }
    end
    self.list:setRows(rows)
    -- What was asked and what came of it: the best few, and why each matched and on what evidence.
    local top, because = {}, {}
    for i = 1, math.min(5, #results) do
        top[i] = results[i].kind .. ":" .. results[i].title
        because[i] = table.concat(results[i].why or {}, ";") .. " | " .. table.concat(results[i].evidence or {}, ",")
    end
    if self.chooseWhenReady then
        self.chooseWhenReady = false
        if text == self.entry:getInternalText() then self:choose(self:firstRow()) end
    end
    log:event("search", { query = text, problem = problem, total = total, ms = Clock.wallMs() - began, top = top, because = because, unknown = job.unknown, hidden = job.hidden })
end

-- The rows (their heights, the lines broken to fit them) and the chips of the answer on show and of the bar above it, laid out
-- again with the fonts as they are now; what is on show stays (the scroll, the rows, the chips), and nothing is asked again.
function SearchBox:layoutAgain()
    self.list:setRows(self.list.rows, true)
    if self.chips.all then self.chips:setChips(self.chips.all) end
    if self.bar.all then self.bar:setChips(self.bar.all) end
end

-- The tick boxes of the results follow what is picked, however it was picked (a row, "pick all", the card, a collection).
function SearchBox:syncChecks()
    if self.picksSeen == Picked.version then return end
    self.picksSeen = Picked.version
    for _, row in ipairs(self.list.rows) do
        if row.pickKey ~= nil then row.check = Picked.has(row.pickKey) end
    end
end

local SEARCH_ICON = nil
-- An element moved or sized only where it is to be somewhere else: each set is a call into Java (vanilla setWidth also
-- sends the x again), and most frames nothing has moved.
local function place(el, x, y, w, h)
    if x and el.x ~= x then el:setX(x) end
    if y and el.y ~= y then el:setY(y) end
    if w and el.width ~= w then el:setWidth(w) end
    if h and el.height ~= h then el:setHeight(h) end
end

function SearchBox:frame()
    local m = Theme.metrics()
    -- The game has one world map for everybody: it is shown to whoever opened it last, and the field and its list follow.
    if self.map.playerNum ~= nil and self.map.playerNum ~= self.playerNum then
        self.playerNum = self.map.playerNum
        self.list.player = self.playerNum
        if Select.playerNum ~= nil then Select.playerNum = self.playerNum end
    end
    -- The game has one right-click menu for everything: once the one a chip opened has
    -- closed, a menu opened later elsewhere is not this panel's.
    if self.menuOpen and not Actions.isOpenFrom(self.menuOpen, false) then self.menuOpen = nil end
    -- Between the native legend and symbol panels, whatever their size.
    local left = self.map.keyUI and self.map.keyUI:isVisible() and self.map.keyUI:getRight() or 0
    local right = self.map.symbolsUI and self.map.symbolsUI:isVisible() and self.map.symbolsUI.x or self.map.width
    -- Wide while typing, while there is a search, and while its panel is in use (a click
    -- on + Filter takes focus from the field; the box must not move under the pointer).
    local active = self:isTyping() or self.lastText ~= "" or (self.panel:isVisible() and (self.panel:isMouseOver() or Actions.isOpenFrom(self.menuOpen, false))) or false
    local w = math.min(active and 460 or 260, right - left - 24)
    -- Set only when it is another (each set is a call into Java, and most frames nothing has moved). Text size can change
    -- while the map is open.
    local x, h = math.floor((left + right - w) / 2), m.button + 8
    place(self, nil, nil, w, nil)
    place(self, x, 10, nil, h)
    place(self.entry, nil, nil, w - 32, m.entry)
    place(self.entry, 28, 4, nil, nil)
    -- What was laid out by the font it had (the rows' heights and lines broken to fit, where each chip goes) is laid out again
    -- when the text size changes (the core setting; Theme.version moves): until then the rows and chips of an answer on show
    -- kept the sizes of the old font, until the text or the width changed.
    if self.themeSeen ~= Theme.version then
        self.themeSeen = Theme.version
        self:layoutAgain()
    end
    -- The palette changes in place (contrast); the panel's own copy of the window colour follows it.
    local window = Theme.colors.window
    self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b = window.r, window.g, window.b
    self.backgroundColor.a = (active or self:isMouseOver()) and 0.92 or 0.75
    ISPanelJoypad.prerender(self)
    if not SEARCH_ICON then SEARCH_ICON = Theme.game("media/ui/Search_Icon_On.png") end
    if SEARCH_ICON then self:drawTextureScaledAspect(SEARCH_ICON, 7, (self.height - 16) / 2, 16, 16, 0.9, 1, 1, 1) end
    self:syncChecks()

    local text = self.entry:getInternalText()
    local now = Clock.wallMs()
    if text ~= self.pendingText then
        self.pendingText, self.pendingAt = text, now
    end
    if not Game.ready and (self:isTyping() or Text.trim(text) ~= "") then
        -- Someone is waiting for the index.
            -- Not ready because the roads could not be read, and nothing being built: that is said,
        -- not shown as still getting ready.
        local stuck = Index.failed.roads and not Index.busy()
        if Text.trim(text) ~= "" then
            if not self.waiting or self.waitingStuck ~= stuck then self:showWaiting(text, stuck) end
        elseif text ~= self.lastText then
            -- Emptied while waiting: how to start, not the answer the words before had (nor a
            -- menu one of its chips opened).
            -- An Enter pressed for those words is not for whatever is typed next.
            self.waiting, self.lastText, self.chooseWhenReady = false, text, false
            self:closeMenus()
            self:showStart(text)
        end
    elseif self.packsSeen and self.packsSeen ~= Packs.version and Text.trim(text) ~= "" and text == self.lastText then
        -- A source was turned off, put first or read again: what it gave is not shown as it was.
        self.packsSeen = nil
        self:closeMenus()
        Log.guard("map.search:run", self.runSearch, self, text)
    elseif self.profilesSeen and self.profilesSeen ~= Options.profilesVersion and Text.trim(text) ~= "" and text == self.lastText and not self.waiting then
        -- A profile was saved, renamed, deleted, applied or undone (lab batch 13: a row still said "applied" after the undo).
        self.profilesSeen = nil
        self:closeMenus()
        Log.guard("map.search:run", self.runSearch, self, text)
    elseif self.revealSeen ~= nil and self.revealSeen ~= (Options.get("unexplored") == true) and Text.trim(text) ~= "" and text == self.lastText and not self.waiting then
        -- The full map was switched on or off since this answer: what it left out or took in
        -- of the places not discovered is asked again, and a menu opened from the old answer closed.
        self.revealSeen = nil
        self:closeMenus()
        Log.guard("map.search:run", self.runSearch, self, text)
    elseif self.indexEpoch and self.indexEpoch ~= Index.epoch and Text.trim(text) ~= "" and text == self.lastText and not self.waiting then
        -- The index was read again (or what reads it was stopped) between two frames of this
        -- panel, too quickly to be seen not ready (the per-building loot rule takes one step):
        -- what is shown, or was being worked out, is asked again all the same, and a menu opened
        -- from the old answer is closed (its entries act on what was replaced).
        self:closeMenus()
        Log.guard("map.search:run", self.runSearch, self, text)
    elseif text ~= self.lastText and now - self.pendingAt >= Options.get("delay") or self.waiting then
        self.waiting = false
        self.lastText = text
        if Text.trim(text) == "" then self:showStart(text)
        else Log.guard("map.search:run", self.runSearch, self, text) end
    end
    -- An empty field being typed in offers + Filter, to build a search by clicking.
    if Text.trim(text) == "" and self.entry:isFocused() and #self.list.rows == 0 then self:showStart(text) end
    place(self.bar, self.x, self:getBottom() + 2, w, nil)
    local barH = self:syncBar()
    -- Shown for a search, or while the field is being typed in (an empty one offers + Filter).
    -- (and while the mouse is on the panel, so a click on + Filter is not lost when the
    -- field gives up focus).
    -- A boolean: the game's setVisible does not take nil.
    local show = (#self.list.rows > 0 and (Text.trim(self.lastText) ~= "" or self.entry:isFocused() or (self.panel:isVisible() and self.panel:isMouseOver()) or Actions.isOpenFrom(self.menuOpen, false))) and true or false
    if show then
        local h = math.min(self.list.contentHeight + 8, self.map.height * 0.6)
        place(self.panel, self.x, self:getBottom() + 2 + (barH > 0 and barH + 2 or 0), w, nil)
        place(self.chips, nil, nil, w - 2, nil)
        local top = self.chips.height + 4
        -- However many chips there are, two rows of results stay visible.
        h = math.max(math.min(h + top, self.map.height * 0.6), top + (m.smallH * 2 + 12) * 2 + 4)
        place(self.panel, nil, nil, nil, h)
        place(self.list, nil, top, w - 2, h - top - 4)
        self.list:clamp()
    end
    if show ~= self.panel:isVisible() then
        self.panel:setVisible(show)
        if show then self.panel:bringToTop() end
    end
end

-- Every frame, and it recovers on the next one if it failed (Log.guardSteady).
function SearchBox:prerender()
    Log.guardSteady("map.search:draw", self.frame, self)
end

return SearchBox
