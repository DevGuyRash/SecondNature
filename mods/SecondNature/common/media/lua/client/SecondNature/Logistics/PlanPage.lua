-- Plan a job: what, from where, to where, with a live look at what would move.
local Kit = require "SecondNature/Core/UI/Kit"
local Sort = require "SecondNature/Core/Lang/Sort"
local Menu = require "SecondNature/Core/UI/Menu"
local Theme = require "SecondNature/Core/UI/Theme"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Log = require "SecondNature/Core/Runtime/Log"
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Vehicles = require "SecondNature/Core/World/Vehicles"
local App = require "SecondNature/Logistics/App"
local Describe = require "SecondNature/Logistics/Describe"
local LootSearch = require "SecondNature/Logistics/LootSearch"
local Setups = require "SecondNature/Logistics/Setups"
local Places = require "SecondNature/Core/World/Places"
local Around = require "SecondNature/Logistics/Around"
local PlanList = require "SecondNature/Logistics/PlanList"
local AreaPicker = require "SecondNature/Logistics/AreaPicker"
local Spotted = require "SecondNature/Logistics/Spotted"
local MenuRoot = require "SecondNature/Logistics/MenuRoot"
local Body = require "SecondNature/Core/Body/Body"

local log = Log.module("logistics")
local Page = { id = "plan", title = "Plan a job" }

-- A picture for an entry: one of the module's meanings (Menus.art), or none (Menu.give then gives it a free one).
local function icon(name) return MenuRoot.icon(name) end
-- Whether the player is on a controller: the area picker needs a mouse, and the page's cards need rows to be reached.
local function onPad(index) return index ~= nil and Body.onPad(getSpecificPlayer(index), index) end

-- Wide places: the preview waits for "Look now" instead of running on every change.
local slow = { floor = true, building = true, area = true, radius = true, outside = true }

local function blank()
    return { scope = "inventory", includeInventory = false, includeBags = true, filter = { ids = {}, types = {}, all = false },
        sourceLabels = {}, destination = { kind = "labels", labels = {} } }
end

-- Native references stay references; only the player's own choices are copied.
local function copy(request)
    local result = Setups.copy(request)
    result.destination.labels = result.destination.labels or {}
    result.includeBags = request.includeBags ~= false
    result.scope = request.scope or "inventory"
    return result
end

local function indexOf(list, value)
    for index, entry in ipairs(list or {}) do if entry == value then return index end end
end

local function toggle(list, value)
    local index = indexOf(list, value)
    if index then table.remove(list, index) else list[#list + 1] = value end
end

function Page.app(win) return getSpecificPlayer(win.playerIndex) and App.get(win.playerIndex) or nil end

function Page.build(win, body)
    local page = { win = win, body = body }
    local id = "logistics.plan"
    page.what = Kit.card(body, "WHAT", function() Page.whatMenu(page) end, { id = id })
    page.from = Kit.card(body, "FROM", function() Page.fromMenu(page) end, { id = id })
    page.to = Kit.card(body, "TO", function() Page.toMenu(page) end, { id = id })
    page.bags = Kit.toggle(body, "Look inside bags", true, function(on) page.request.includeBags = on; Page.changed(page) end, { id = id })
    page.carried = Kit.toggle(body, "Also what I carry", false, function(on) page.request.includeInventory = on; Page.changed(page) end, { id = id })
    page.presets = Kit.button(body, "Presets", function() Page.presetMenu(page) end,
        { tone = "ghost", id = id, tooltip = "Save this job, or load one you saved." })
    page.summary = Kit.label(body, "", "dim")
    page.rows = Kit.rows(body, { id = id, module = "logistics", player = win.playerIndex, background = true })
    page.message = Kit.text(body, "", "bad")
    page.look = Kit.button(body, "Look now", function() Page.refresh(page, true) end,
        { tone = "plain", id = id, tooltip = "Check what would move, without starting." })
    page.start = Kit.button(body, "Start", function() Page.start(page) end, { tone = "primary", id = id })
    page.request = blank()
    return page
end

function Page.layout(page)
    local body, m = page.body, Theme.metrics()
    local gap = m.gap
    local card = math.floor((body.width - 2 * gap) / 3)
    for index, widget in ipairs({ page.what, page.from, page.to }) do Kit.place(widget, (index - 1) * (card + gap), 0, card) end
    local y = page.what.height + gap
    Kit.place(page.bags, 0, y)
    Kit.place(page.carried, page.bags.width + gap, y)
    Kit.place(page.presets, body.width - page.presets.width, y)
    y = y + m.row + gap
    -- The buttons sit on the last line; the message beside them has room for two.
    local footer = body.height - math.max(m.button, 2 * m.smallH)
    Kit.place(page.message, 0, footer, math.max(1, body.width - page.start.width - page.look.width - 3 * gap), math.max(m.button, 2 * m.smallH))
    Kit.place(page.start, body.width - page.start.width, body.height - m.button)
    Kit.place(page.look, body.width - page.start.width - gap - page.look.width, body.height - m.button)
    Kit.place(page.summary, 0, y)
    Kit.place(page.rows, 0, y + m.smallH + 6, body.width, math.max(1, footer - y - m.smallH - 6 - gap))
end

function Page.opened(page, context)
    local app = Page.app(page.win)
    page.context = context or page.context or {}
    if page.context.request then
        page.request = copy(page.context.request)
        page.context.request, page.presetId = nil, nil
    elseif app and not page.loaded then
        local last = app:lastSetup(page.context)
        if last then page.request = last end
    end
    page.loaded = true
    page.message:set(page.context.message or "")
    page.context.message = nil
    Page.changed(page)
end

local function searching(filter) return type(filter.query) == "string" and filter.query ~= "" end

local function chosen(request)
    local f = request.filter
    return f.all or #f.ids > 0 or #f.types > 0 or searching(f)
end

-- Cards ------------------------------------------------------------------

function Page.paint(page)
    local request, filter = page.request, page.request.filter
    local count = #filter.ids + #filter.types
    local whatTitle = filter.all and "Everything" or (searching(filter) and "Search")
        or (count == 0 and "Choose..." or Describe.what(filter, App.category))
    local whatDetail = filter.all and "Protected items always stay" or (searching(filter) and Describe.query(filter.query, 40))
        or (count == 0 and "Categories, items or a search" or PlanList.plural(count, "selection"))
    page.what:set(whatTitle, whatDetail, not chosen(request) and "accent" or "text")
    local matching = request.destination.kind == "matching"
    local from = matching and "What I carry" or Describe.from(request)
    from = from:sub(1, 1):upper() .. from:sub(2)
    local detail = ""
    if request.scope == "area" then
        local a = request.area
        detail = a and (a.x2 - a.x1 + 1) .. " x " .. (a.y2 - a.y1 + 1) .. " tiles, floor " .. a.z or "Not marked yet"
    elseif request.scope == "labeled" then detail = "Choose a label"
    elseif request.scope == "lootPane" then detail = PlanList.plural(#(request.sourceContainers or {}), "container")
    elseif request.scope == "radius" then detail = "Every tile around me, this floor"
    elseif request.scope == "outside" then detail = "Outdoor tiles only, this floor" end
    -- Labels narrow whichever source carries them, also when another caller (a saved preset) put them there.
    local labels = {}
    for _, id in ipairs(request.sourceLabels or {}) do labels[#labels + 1] = App.categoryName(id) end
    if #labels > 0 then
        local only = "only containers labelled " .. table.concat(labels, ", ")
        detail = request.scope == "labeled" and ("for " .. table.concat(labels, ", ")) or (detail ~= "" and (detail .. ", " .. only) or only)
    end
    page.from:set(from, detail)
    page.cardText = { what = { whatTitle, whatDetail }, from = { from, detail } }
    local to = Describe.to(request, App.category)
    to = to:sub(1, 1):upper() .. to:sub(2)
    local toDetail = ({ inventory = "Bags first, then main inventory", labels = "Storage that has matching labels", trash = "Deleted for good",
        vehicle = "Trunk first, then seats", matching = "Containers that already hold the same items" })[request.destination.kind] or ""
    if request.destination.kind == "labels" and #(request.destination.labels or {}) > 0 then
        local names = {}
        for _, id in ipairs(request.destination.labels) do names[#names + 1] = App.categoryName(id) end
        toDetail = "Only containers labelled " .. table.concat(names, ", ")
    end
    page.to:set(to, toDetail, request.destination.kind == "trash" and "bad" or "text")
    page.cardText.to = { to, toDetail }
    page.bags:set(request.includeBags ~= false)
    page.carried:set(request.includeInventory == true)
    page.bags:setVisible(not matching and request.scope ~= "lootPane")
    page.carried:setVisible(not matching and request.scope ~= "inventory" and request.scope ~= "lootPane" and request.destination.kind ~= "inventory")
    local trash = request.destination.kind == "trash"
    page.start:setText(trash and "Throw away" or "Start")
    page.start:setWidth(math.max(90, page.start.width))
    page.start:setTone(trash and "danger" or "primary")
    Page.layout(page)
end

-- The plan's rows. For a controller player the list also holds the page's controls, first: A runs each (the cards open
-- their menus, Start starts), since a list is all a controller reaches in a window.
function Page.setRows(page, rows)
    if onPad(page.win.playerIndex) then
        local text, head = page.cardText or {}, {}
        local function control(key, title, sub, run, enabled)
            head[#head + 1] = { key = "pad." .. key, title = title, sub = sub, tone = enabled == false and "faint" or "accent", run = enabled ~= false and run or nil }
        end
        local playing = Page.app(page.win) ~= nil
        if playing then
            control("what", "What: " .. tostring((text.what or {})[1]), (text.what or {})[2], function() Page.whatMenu(page) end)
            control("from", "From: " .. tostring((text.from or {})[1]), (text.from or {})[2], function() Page.fromMenu(page) end)
            control("to", "To: " .. tostring((text.to or {})[1]), (text.to or {})[2], function() Page.toMenu(page) end)
            control("presets", "Presets...", nil, function() Page.presetMenu(page) end)
            control("look", "Look now", "Check what would move, without starting.", function() Page.refresh(page, true) end)
            control("start", page.start.title or "Start", nil, function() Page.start(page) end)
        end
        for _, row in ipairs(rows) do head[#head + 1] = row end
        if #rows == 0 and page.rows.emptyText then head[#head + 1] = { kind = "text", text = page.rows.emptyText } end
        rows = head
    end
    page.rows:setRows(rows)
end

function Page.changed(page)
    Page.paint(page)
    page.plan, page.dueAt = nil, nil
    page.start:setEnable(chosen(page.request))
    local playing = Page.app(page.win) ~= nil
    for _, card in ipairs({ page.what, page.from, page.to, page.presets }) do card:setEnable(playing) end
    if not playing then
        page.summary:set("")
        page.rows.emptyText = "Enter a game to plan a job. Categories and settings work here already."
        Page.setRows(page, {})
        page.start:setEnable(false); page.look:setEnable(false)
        return
    end
    page.look:setEnable(chosen(page.request))
    if not chosen(page.request) then
        page.summary:set("")
        page.rows.emptyText = "Choose what to move."
        Page.setRows(page, {})
    elseif slow[page.request.scope] and not (page.request.scope == "area" and not page.request.area) then
        page.summary:set("")
        page.rows.emptyText = "This covers a lot of ground. Press Look now for a preview, or just start."
        Page.setRows(page, {})
    else
        page.dueAt = Clock.wallMs() + 200
    end
end

-- The window closes: a question the page asked closes with it.
function Page.closed(page)
    if page.prompt and page.prompt.answer then page.prompt:answer(nil, "closed") end
    page.prompt = nil
end

function Page.tick(page)
    if page.dueAt and Clock.wallMs() >= page.dueAt then Page.refresh(page) end
end

-- A copy with this moment's floor and containers filled in.
function Page.ready(page)
    local request = copy(page.request)
    if not chosen(request) then return nil, "Choose what to move." end
    if searching(request.filter) then
        -- Text from a saved preset is checked again here, as typed text is when it is applied.
        local matcher, why = LootSearch.compile(request.filter.query)
        if not matcher then return nil, tostring(why or "That search cannot be used.") end
    end
    if request.scope == "area" and not request.area then return nil, "Mark the area first." end
    if request.scope == "radius" or request.scope == "outside" then
        request.radius = request.radius or LootSearch.radius.default
        if not Num.integer(request.radius, LootSearch.radius.min, LootSearch.radius.max) then
            return nil, "Choose a distance from " .. LootSearch.radius.min .. " to " .. LootSearch.radius.max .. " tiles."
        end
    end
    if request.scope == "labeled" and #(request.sourceLabels or {}) == 0 then return nil, "Choose which labelled containers to use." end
    if request.scope == "container" and not request.sourceContainer then return nil, "Right-click the container to take from, or choose another source." end
    if request.destination.kind == "container" and not request.destination.ref then return nil, "Choose a destination container." end
    if request.destination.kind == "floor" then
        local player = getSpecificPlayer(page.win.playerIndex)
        request.destination.ref = player and player:getCurrentSquare()
    end
    if request.scope == "lootPane" then
        local sources, err = Page.app(page.win).world:smartLootSources(nil, true)
        if not sources then return nil, err end
        request.sourceContainers = sources
    end
    return request
end

function Page.refresh(page, asked)
    page.dueAt = nil
    local app = Page.app(page.win)
    local request, err = Page.ready(page)
    local plan
    if request then
        plan, err = app:preview(request)
        page.request.sourceContainers = request.sourceContainers
        Page.paint(page)
    end
    page.plan = plan
    if not plan then
        page.summary:set("")
        page.rows.emptyText = tostring(err or "Nothing to show.")
        Page.setRows(page, {})
        return
    end
    page.message:set("")
    page.summary:set(PlanList.summary(plan))
    page.rows.emptyText = "Nothing here matches."
    Page.setRows(page, PlanList.rows(plan, { tone = page.request.destination.kind == "trash" and "bad" or nil }))
    page.start:setEnable(#plan.moves > 0 or (plan.pending or 0) > 0)
    if asked then
        log:detail("plan.look", { request = Describe.request(page.request), moves = #plan.moves, staying = #plan.skipped }, app.player)
    end
end

function Page.start(page)
    local app = Page.app(page.win)
    local what, err = Page.ready(page)
    if not what then page.message:set(err, "bad"); return end
    local UI = require "SecondNature/Logistics/UI"
    local ok, outcome
    ok, err, outcome = UI.act(page.win.playerIndex, what, { origin = "window.plan", label = Describe.title(what, App.category), quiet = true })
    if not ok then page.message:set(tostring(err), "bad"); return end
    if outcome == "nothing" then
        Page.refresh(page)
        page.message:set(err or "There is nothing to move right now.", "warn")
        return
    end
    page.win:close()
    if outcome == "started" then UI.showJob(page.win.playerIndex) end
end

-- Menus ------------------------------------------------------------------
-- Each is a list of UI/Menu entries opened under the card or button that asked: hidden when it does not apply, every option
-- with its own icon, a tick on what is chosen now.

-- Opens `entries` under `widget`. The controller returns to the window when the menu closes.
function Page.dropdown(page, widget, entries)
    return Menu.open(page.win.playerIndex, entries, { module = "logistics", focus = page.win.window },
        widget:getAbsoluteX(), widget:getAbsoluteY() + widget.height)
end

-- Long category lists become a few alphabetical submenus.
function Page.categoryEntries(categories, isOn, action)
    local size = 14
    local function leaf(category)
        return { id = category.id, label = category.name, checked = function() return isOn(category.id) end,
            run = function() action(category.id) end }
    end
    local entries = {}
    if #categories <= size + 4 then
        for _, category in ipairs(categories) do entries[#entries + 1] = leaf(category) end
        return entries
    end
    for first = 1, #categories, size do
        local last = math.min(#categories, first + size - 1)
        local a, b = categories[first].name:sub(1, 3), categories[last].name:sub(1, 3)
        entries[#entries + 1] = { id = "range" .. first, label = a .. " - " .. b, children = function()
            local children = {}
            for index = first, last do children[#children + 1] = leaf(categories[index]) end
            return children
        end }
    end
    return entries
end

-- One question at a time: a new one closes the one still open. Kit.ask closes its dialog before it runs `ok`, so `ok`
-- returns nothing when it took the answer and the reason when it refused it: the question then opens again with the text as
-- the player typed it and the reason under the question, so a typo is corrected in place instead of typed afresh.
local ask
ask = function(page, opts, problem)
    if page.prompt and page.prompt.answer then page.prompt:answer(nil, "closed") end
    local shown = {}
    for key, value in pairs(opts) do shown[key] = value end
    shown.player, shown.module = page.win.playerIndex, "logistics"
    if problem then shown.text = opts.text .. "\n\n" .. problem end
    shown.ok = function(value)
        local why = opts.ok(value)
        if not why then return end
        page.message:set(why, "bad")
        if page.win.closed then return end
        local again = {}
        for key, entry in pairs(opts) do again[key] = entry end
        again.default = value
        ask(page, again, why)
    end
    page.prompt = Kit.ask(shown)
end

-- "Search...": words separated by commas, or /pattern/. LootSearch is the judge of the text; nothing changes until it
-- accepts it, so a cancelled answer leaves the page as it was and a refused one asks again.
function Page.searchPrompt(page)
    ask(page, { text = "Search for: words separated by commas, or /pattern/", intent = "plan.search", longest = 200,
        default = searching(page.request.filter) and page.request.filter.query or "",
        ok = function(text)
            local matcher, why = LootSearch.compile(text)
            if not matcher then return tostring(why or "That search cannot be used.") end
            page.request.filter = { all = false, ids = {}, types = {}, query = text }
            page.message:set("")
            Page.changed(page)
        end })
end

-- "Around me": asks how many tiles, then takes the source (scope "radius", or "outside" for outdoor tiles only).
function Page.radiusPrompt(page, name)
    local request = page.request
    local current = request.radius
    local range = LootSearch.radius
    ask(page, { text = "How many tiles around you? (" .. range.min .. " to " .. range.max .. ")", intent = "plan.radius", longest = 3,
        default = tostring(Num.integer(current, range.min, range.max) and current or range.default),
        ok = function(text)
            local tiles = text:match("^%d+$") and tonumber(text)
            if not tiles or not Num.integer(tiles, range.min, range.max) then
                return "Enter a whole number from " .. range.min .. " to " .. range.max .. "."
            end
            Page.setScope(page, name, function(now) now.radius = tiles end)
            page.message:set("")
        end })
end

function Page.whatMenu(page)
    local app = Page.app(page.win)
    local function filter() return page.request.filter end
    -- Any selection but a search ends the search: a filter is one or the other.
    local function pick(id)
        filter().all, filter().query = false, nil
        toggle(filter().ids, id)
        Page.changed(page)
    end
    local function on(id) return not filter().all and indexOf(filter().ids, id) ~= nil end
    local function listCount()
        local list = app and app:getChecklist()
        return list and #list.ids + #list.types or 0
    end
    local function split()
        local catalog = App.catalog()
        local custom, native = {}, {}
        for _, category in ipairs(catalog and catalog.categories or {}) do
            local into = category.kind == "custom" and custom or native
            into[#into + 1] = category
        end
        return custom, native
    end
    Page.dropdown(page, page.what, {
        { id = "all", label = "Everything", icon = icon("all"), checked = function() return filter().all end, run = function()
            filter().all, filter().query = not filter().all, nil
            Page.changed(page)
        end },
        { id = "list", label = function() return "My loot list (" .. listCount() .. ")" end, icon = icon("list"), when = function() return listCount() > 0 end, run = function()
            local list = app:getChecklist()
            page.request.filter = { ids = list.ids, types = list.types, all = false }
            Page.changed(page)
        end },
        { id = "search", label = "Search...", icon = icon("show"), checked = function() return searching(filter()) end,
            tooltip = "Words separated by commas match an item's name, type, category or tag. Put a /pattern/ between slashes to match with a regular expression.",
            run = function() Page.searchPrompt(page) end },
        { id = "custom", label = "My categories", icon = icon("label"), when = function() return #(split()) > 0 end, children = function()
            return Page.categoryEntries((split()), on, pick)
        end },
        { id = "native", label = "Game categories", icon = icon("category"), children = function()
            local _, native = split()
            return Page.categoryEntries(native, on, pick)
        end },
        { id = "several", label = "Pick several...", icon = icon("takeSome"), run = function()
            page.win:pick("What to move", filter(), function(selection)
                page.request.filter = { ids = selection.ids, types = selection.types, all = false }
                Page.changed(page)
            end)
        end },
        { id = "clear", label = "Clear", icon = "close", when = function() return chosen(page.request) end, run = function()
            page.request.filter = { ids = {}, types = {}, all = false }
            Page.changed(page)
        end },
    })
end

-- The containers of the loot pane (not the finds listed there as copies).
local function openContainers(playerIndex)
    local result = {}
    for _, entry in ipairs(Spotted.openContainers(playerIndex)) do
        if entry.pane == "loot" then result[#result + 1] = entry.container end
    end
    return result
end
Page.openContainers = openContainers

local function carriedContainers(playerIndex)
    local result = {}
    local page = getPlayerInventory and getPlayerInventory(playerIndex)
    for _, button in ipairs(page and page.backpacks or {}) do if button.inventory then result[#result + 1] = button.inventory end end
    return result
end

local function numbered(containers, namer)
    local names, counts, seen = {}, {}, {}
    for index, container in ipairs(containers) do
        local name = (namer or Describe.container)(container)
        name = name:sub(1, 1):upper() .. name:sub(2)
        names[index] = name
        counts[name] = (counts[name] or 0) + 1
    end
    for index, name in ipairs(names) do
        if counts[name] > 1 then seen[name] = (seen[name] or 0) + 1; names[index] = name .. " " .. seen[name] end
    end
    return names
end
Page.numbered = numbered

-- Labels any container carries, by name.
function Page.usedLabels(app)
    local used, seen = {}, {}
    for _, labels in pairs(app.state.containerLabels) do
        for _, id in ipairs(labels) do if not seen[id] then seen[id] = true; used[#used + 1] = { id = id, name = App.categoryName(id) } end end
    end
    Sort.sort(used, function(a, b) return a.name < b.name end)
    return used
end

-- The one way a request changes its source, whoever asks (the From menu, the area picker, the labels, "what I carry" for a
-- destination that needs it). Moving to another source drops what belonged to the old one: its container, the loot pane's
-- containers, its labels and its distance (labels another caller set on a source that stays are kept). The
-- matching-containers destination only works from what I carry, so it gives way; a distance belongs to the two scopes that
-- use one. `extra(request)` sets what the new source needs.
function Page.moveScope(request, name, extra)
    if request.scope ~= name then
        request.sourceContainer, request.sourceContainers, request.sourceLabels, request.radius = nil, nil, {}, nil
    end
    request.scope = name
    if request.destination.kind == "matching" and name ~= "inventory" then request.destination = { kind = "inventory", labels = {} } end
    if name ~= "radius" and name ~= "outside" then request.radius = nil end
    if extra then extra(request) end
end

-- Takes `name` as the source.
function Page.setScope(page, name, extra)
    Page.moveScope(page.request, name, extra)
    Page.changed(page)
end

function Page.fromMenu(page)
    local request, app = page.request, Page.app(page.win)
    if not app then return end
    local player = app.player
    local function scope(name, extra)
        return function() Page.setScope(page, name, extra) end
    end
    local function scoped(name) return function() return request.scope == name end end
    local entries = {
        { id = "inventory", label = "What I carry", icon = icon("unpack"), checked = scoped("inventory"), run = scope("inventory") },
        { id = "here", label = "Containers here", icon = icon("inside"), when = function() return #openContainers(page.win.playerIndex) > 0 end, children = function()
            local here, list = openContainers(page.win.playerIndex), {}
            if #here > 1 then list[#list + 1] = { id = "all", label = "All of them", icon = icon("all"), checked = scoped("lootPane"), run = scope("lootPane") } end
            for index, name in ipairs(numbered(here)) do
                local container = here[index]
                if container:getType() ~= "floor" then
                    list[#list + 1] = { id = "container" .. index, label = name,
                        checked = function() return request.scope == "container" and request.sourceContainer == container end,
                        run = scope("container", function() request.sourceContainer = container end) }
                end
            end
            return list
        end },
        { id = "reach", label = "Within reach", icon = icon("reach"), checked = scoped("reach"), run = scope("reach") },
        { id = "radius", label = "Around me...", icon = icon("around"), checked = scoped("radius"),
            tooltip = "Every tile within a distance of you on this floor, indoors and out. You choose " .. LootSearch.radius.min .. " to " .. LootSearch.radius.max .. " tiles.",
            run = function() Page.radiusPrompt(page, "radius") end },
        { id = "outside", label = "Outdoors around me...", icon = icon("move"), checked = scoped("outside"),
            tooltip = "Like Around me, but only the tiles that are outdoors. You choose " .. LootSearch.radius.min .. " to " .. LootSearch.radius.max .. " tiles.",
            run = function() Page.radiusPrompt(page, "outside") end },
    }
    local around = Places.around(player)
    for _, row in ipairs(around and Around.rows(around) or {}) do
        entries[#entries + 1] = { id = "place." .. tostring(row.scope), label = row.title, icon = icon(row.scope), tooltip = row.tip, checked = scoped(row.scope), run = scope(row.scope) }
    end
    entries[#entries + 1] = { id = "mark", label = request.area and "Mark a different area..." or "Mark an area...", icon = icon("area"), when = function() return not onPad(page.win.playerIndex) end, run = function()
        page.win:setVisible(false)
        local picker, err = AreaPicker.start(page.win.playerIndex, function(area)
            if page.win.closed then return end
            page.win:setVisible(true); page.win:bringToTop()
            if area then Page.setScope(page, "area", function(now) now.area = area end) else Page.changed(page) end
        end)
        if not picker then page.win:setVisible(true); page.message:set(err, "bad") end
    end }
    entries[#entries + 1] = { id = "marked", label = "The area I marked", icon = icon("show"), when = function() return request.area ~= nil and request.scope ~= "area" end,
        run = scope("area") }
    entries[#entries + 1] = { id = "labelled", label = "Containers labelled", icon = icon("tag"), when = function() return #Page.usedLabels(app) > 0 end, children = function()
        return Page.categoryEntries(Page.usedLabels(app), function(id) return request.scope == "labeled" and indexOf(request.sourceLabels, id) ~= nil end,
            function(id)
                Page.setScope(page, "labeled", function(now)
                    now.sourceLabels = now.sourceLabels or {}
                    toggle(now.sourceLabels, id)
                end)
            end)
    end }
    Page.dropdown(page, page.from, entries)
end

function Page.toMenu(page)
    local request, app = page.request, Page.app(page.win)
    if not app then return end
    local function destination() return request.destination end
    local function to(value)
        return function() value.labels = value.labels or {}; request.destination = value; Page.changed(page) end
    end
    local function kind(name) return function() return destination().kind == name end end
    local function carriedOnly()
        Page.moveScope(request, "inventory", function(now) now.includeBags, now.includeInventory = true, false end)
    end
    -- The open containers a destination can be (not the ground, not where the items come from).
    local function hereChoices()
        local list = {}
        for _, container in ipairs(openContainers(page.win.playerIndex)) do
            if container:getType() ~= "floor" and container ~= request.sourceContainer then list[#list + 1] = container end
        end
        return list
    end
    -- The trunks of the loaded vehicles the player can use now, found without anything being open: only trunks (never a
    -- seat or the glove box), each checked as any destination container is.
    local trunkList
    local function trunks()
        if trunkList then return trunkList end
        trunkList = {}
        for _, vehicle in ipairs(app:knownVehicles()) do
            for _, storage in ipairs(Vehicles.storage(vehicle)) do
                local container = storage.container
                if Safe.call(storage.part, "isVehicleTrunk") == true and container ~= request.sourceContainer and app.world:canAccess(container) then
                    trunkList[#trunkList + 1] = container
                end
            end
        end
        return trunkList
    end
    local function containerEntries(containers, names, prefix)
        local list = {}
        for index, container in ipairs(containers) do
            list[#list + 1] = { id = prefix .. index, label = names[index], run = to({ kind = "container", ref = container }),
                checked = function() return destination().kind == "container" and destination().ref == container end }
        end
        return list
    end
    local entries = {
        { id = "bags", label = "My bags", icon = icon("putMenu"), when = function() return request.scope ~= "inventory" end, checked = kind("inventory"),
            run = function() request.includeInventory = false; to({ kind = "inventory" })() end },
        { id = "bag", label = "One of my bags", icon = icon("unpack"), when = function() return #carriedContainers(page.win.playerIndex) > 0 end, children = function()
            local carried, list = carriedContainers(page.win.playerIndex), {}
            for index, name in ipairs(numbered(carried)) do
                local container = carried[index]
                list[#list + 1] = { id = "bag" .. index, label = name, run = to({ kind = "container", ref = container }),
                    checked = function() return destination().kind == "container" and destination().ref == container end }
            end
            return list
        end },
        { id = "here", label = "A container here", icon = icon("inside"),
            disabled = function()
                if #hereChoices() == 0 then return "Nothing is open. Open a container in the loot panel and it is listed here. A vehicle's trunk can be picked under A specific trunk." end
            end,
            children = function()
                local here = hereChoices()
                return containerEntries(here, numbered(here), "here")
            end },
        { id = "trunk", label = "A specific trunk", icon = icon("move"),
            tooltip = "One vehicle's trunk, found without opening it. Nothing goes to its seats or glove box.",
            disabled = function()
                if #trunks() == 0 then return "No loaded vehicle's trunk can be used from here. Go close to the vehicle, or open its trunk in the loot panel and pick it under A container here." end
            end,
            children = function()
                local here = trunks()
                return containerEntries(here, numbered(here, Describe.storage), "trunk")
            end },
        { id = "belongs", label = "Where it belongs", icon = icon("belongs"), tooltip = "Storage whose labels match each item.", when = function() return app:labelCount() > 0 end,
            checked = function() return destination().kind == "labels" and #(destination().labels or {}) == 0 end, run = to({ kind = "labels" }) },
        { id = "only", label = "Only storage for", icon = icon("label"), when = function() return app:labelCount() > 0 end, children = function()
            return Page.categoryEntries(Page.usedLabels(app), function(id) return destination().kind == "labels" and indexOf(destination().labels, id) ~= nil end,
                function(id)
                    if request.destination.kind ~= "labels" then request.destination = { kind = "labels", labels = {} } end
                    toggle(request.destination.labels, id)
                    Page.changed(page)
                end)
        end },
        { id = "matching", label = "Containers with the same items", icon = icon("takeSame"), children = function()
            return {
                { id = "nearby", label = "All nearby", icon = icon("around"), checked = function() return destination().kind == "matching" and destination().mode == "nearby" end,
                    run = function() carriedOnly(); to({ kind = "matching", mode = "nearby" })() end },
                { id = "displayed", label = "Only the open one", icon = icon("show"), checked = function() return destination().kind == "matching" and destination().mode == "displayed" end,
                    run = function() carriedOnly(); to({ kind = "matching", mode = "displayed" })() end },
            }
        end },
        { id = "vehicle", label = "A vehicle", icon = icon("vehicle"), when = function() return app.state.vehicle ~= nil or #app:knownVehicles() > 0 end, children = function()
            local list = {}
            if app.state.vehicle then
                list[#list + 1] = { id = "mine", label = "My vehicle", icon = icon("myVehicle"), run = to({ kind = "vehicle" }),
                    checked = function() return destination().kind == "vehicle" and not destination().ref end }
            end
            for index, vehicle in ipairs(app:knownVehicles()) do
                list[#list + 1] = { id = "car" .. index, label = Describe.vehicle(vehicle), run = to({ kind = "vehicle", ref = vehicle }),
                    checked = function() return destination().kind == "vehicle" and destination().ref == vehicle end }
            end
            return list
        end },
        { id = "floor", label = "The floor here", icon = icon("drop"), checked = kind("floor"), run = to({ kind = "floor" }) },
        { id = "trash", label = "A trash can (deletes)", icon = icon("trash"), when = function() return app.world:deletionAllowed() and #app.world:knownBins() > 0 end,
            checked = kind("trash"), run = to({ kind = "trash" }) },
    }
    Page.dropdown(page, page.to, entries)
end

function Page.presetMenu(page)
    local app = Page.app(page.win)
    if not app then return end
    local saved = app:getSetups()
    local current
    local entries = {}
    for _, preset in ipairs(saved.presets) do
        local id = preset.id
        if id == page.presetId then current = preset end
        entries[#entries + 1] = { id = "load." .. id, label = preset.name, icon = icon("preset"), checked = id == page.presetId, run = function()
            local request, err = app:loadSetup(id, page.context)
            if not request then page.message:set(err, "bad"); return end
            page.request, page.presetId = request, id
            Page.changed(page)
        end }
    end
    entries[#entries + 1] = { id = "save", label = "Save as a preset...", icon = icon("newCategory"), run = function()
        ask(page, { text = "Name this preset", default = "", intent = "plan.preset",
            ok = function(name)
                local id, err = app:saveSetup(name, page.request)
                if not id then return tostring(err or "That name cannot be used.") end
                page.presetId = id
                page.message:set("Saved. It also appears when you right-click, where it fits.", "good")
            end })
    end }
    if current then
        entries[#entries + 1] = { id = "update", label = "Update " .. current.name, icon = icon("sort"), run = function()
            local id, err = app:saveSetup(current.name, page.request, current.id)
            page.message:set(id and "Preset updated." or err, id and "good" or "bad")
        end }
    end
    if #saved.presets > 0 then
        entries[#entries + 1] = { id = "delete", label = "Delete", icon = "close", children = function()
            local list = {}
            for _, preset in ipairs(app:getSetups().presets) do
                local id = preset.id
                list[#list + 1] = { id = "delete." .. id, label = preset.name, run = function()
                    app:deleteSetup(id)
                    if page.presetId == id then page.presetId = nil end
                    page.message:set("Preset deleted.", "dim")
                end }
            end
            return list
        end }
    end
    Page.dropdown(page, page.presets, entries)
end

return Page
