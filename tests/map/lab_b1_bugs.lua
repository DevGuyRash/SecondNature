-- Bugs found by game test batch 1 (DAT-09, UX-04, UX-08, QRY-08). Expected values are worked out by hand from the request, never
-- from the code under test: a search says when a source not in use could have given a result; the `pins` setting is the bound of
-- every kind of pin; a listed place says how old its data is, or that that is not known.
--   lua5.1 tests/map/lab_b1_bugs.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
local D = T.ui()
T.localPlayer()
getTimestamp = function() return 1700000000 end

local Json = require "SecondNature/Core/Lang/Json"
local Search = require "SecondNature/Map/Search"
local Packs = require "SecondNature/Map/Packs"
local Why = require "SecondNature/Map/Why"
local Options = require "SecondNature/Map/Options"
local Work = require "SecondNature/Core/Runtime/Work"
local World = require "SecondNature/Core/World/Buildings"
local Theme = require "SecondNature/Core/UI/Theme"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local SearchBox = require "SecondNature/Map/UI/SearchBox"
local Select = require "SecondNature/Map/UI/Select"
local Dock = require "SecondNature/Map/UI/Dock"

local function lines(list)
    local i = 0
    return { readLine = function() i = i + 1 return list[i] end, close = function() end }
end
local function manifestLine(id, extra)
    local m = { pack = 1, providerId = id, lineageId = "up-" .. id, version = 1, license = "CC-BY-4.0", attribution = "Mapped by " .. id,
        domains = { "places" }, builds = { "42" }, maps = { "Muldraugh, KY" }, access = "owner-published test data" }
    for k, v in pairs(extra or {}) do m[k] = v end
    return Json.encode(m)
end
local function loadPacks(packs)
    Packs.reset()
    Packs.applySettings({})
    local mods = {}
    for mod in pairs(packs) do mods[#mods + 1] = mod end
    table.sort(mods)
    local step = Packs.loadJob({ mods = mods, build = "42.22.2", maps = { "Muldraugh, KY" },
        open = function(mod) return packs[mod] and lines(packs[mod]) end,
        load = function() return function() return true end, { rows = nil, damaged = false } end, now = 1700000000 })
    for _ = 1, 10000 do if step() then break end end
end

-- The field with its list, made as the game makes it, on a map for the first player.
local function newBox()
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local box = SearchBox:new(map)
    box:initialise()
    map:addChild(box)
    return box
end

-- DAT-09 -----------------------------------------------------------------------------
-- The field shows the answer to `text` as SearchBox:show does.
local function rowsFor(text)
    local box = newBox()
    box.entry:setText(text)
    local job = Search.job(text, 0, 0, 10, {})
    for _ = 1, 10000 do if job.step() then break end end
    box:show(text, job, 0)
    local titles = {}
    for _, row in ipairs(box.list.rows) do titles[#titles + 1] = row.title end
    return titles, job, box
end
local function has(titles, wanted)
    for _, title in ipairs(titles) do if title == wanted then return true end end
    return false
end
local ONE_OFF = "sourcesProblemOne(1)"

test("a result that a source not in use would have given may be missing: the search says sources are off, with results too", function()
    T.keyWords()
    T.index()
    -- Alpha is in use and lists nothing about nails; Beta lists a place named Nails Depot and is turned off.
    loadPacks({ A = { manifestLine("alpha"), '{"id":"1","name":"Quiet Pond","x":100,"y":200,"cat":"water"}', '{"end":1}' },
        B = { manifestLine("beta"), '{"id":"9","name":"Nails Depot","x":300,"y":400}', '{"end":1}' } })
    local step = Packs.setOn("beta", false)
    while not step() do end
    eq(#Packs.problems(), 1, "one source is not in use")
    local titles = rowsFor("nails")
    local nails = false
    for _, title in ipairs(titles) do if string.find(title, "Nails", 1, true) then nails = true end end
    eq(nails, true, "the search found nails (items), none of them listed places")
    eq(has(titles, ONE_OFF), true, "and says that one source is off")
    -- A query a listed place cannot answer (only items are asked for) has nothing missing to say.
    titles = rowsFor("kind:item nails")
    eq(has(titles, ONE_OFF), false, "kind:item cannot have listed places among its answers")
    -- Nothing found: still said.
    titles = rowsFor("zzzzqq")
    eq(has(titles, ONE_OFF), true, "nothing found: said")
    -- Every source in use: nothing to say.
    step = Packs.setOn("beta", true)
    while not step() do end
    eq(#Packs.problems(), 0)
    titles = rowsFor("nails")
    eq(has(titles, ONE_OFF), false, "all sources in use: not said")
    Packs.reset()
end)

-- UX-04 ------------------------------------------------------------------------------
-- 130 tool stores 20 tiles apart, each holding nails in the loot tables, all known to the player.
local function worldOfStores()
    local Items, Memory, Places = require "SecondNature/Map/Items", require "SecondNature/Core/World/Memory", require "SecondNature/Map/Places"
    local step = Items.builder(T.list({ T.item("Nails", "Base.Nails", "Material") }))
    while not step() do end
    local stores = {}
    for i = 1, 130 do stores[i] = T.building(i * 20, 0, "toolstore") end
    step = World.builder(T.list(stores))
    while not step() do end
    T.build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40 } } } } })
    Memory.reset() Places.list, Places.routes = {}, {}
end
local function selectAndWait(fn)
    local clock, visited = getTimestampMs, WorldMapVisited
    local t = 0
    WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
    getTimestampMs = function() t = t + 1 return t end
    Select.playerNum = 0
    local ok, why = pcall(function() fn() for _ = 1, 400 do Work.tick(3, 3) end end)
    getTimestampMs, WorldMapVisited = clock, visited
    if not ok then error(why, 0) end
end

test("the pins setting is the bound of the pins of an item and of a kind of room, above 40 and 60 too", function()
    T.keyWords()
    worldOfStores()
    local Items = require "SecondNature/Map/Items"
    for _, most in ipairs({ 10, 40, 100, 120 }) do
        eq(Options.set("pins", most, "session"), true)
        selectAndWait(function() Select.item(Items.byName["Nails"]) end)
        -- 130 stores could hold nails and none was seen, so every pin is a likely place: as many as the setting allows.
        eq(#Select.pins, most, "item pins with the setting at " .. most)
        selectAndWait(function() Select.rooms("Tool stores", { "toolstore" }, "map_building") end)
        eq(#Select.pins, most, "room pins with the setting at " .. most)
    end
    Options.unsetSession("pins")
    Select.clear()
end)

test("the pins setting also bounds the pins of what is picked", function()
    T.keyWords()
    worldOfStores()
    local Picked = require "SecondNature/Map/Picked"
    Picked.clear()
    local entries = {}
    for i = 1, 130 do entries[i] = Picked.entry({ kind = "building", title = "Store " .. i, building = World.buildings[i], x = i * 20, y = 0 }) end
    Picked.addAll(entries)
    Options.set("pins", 30, "session")
    selectAndWait(function() Select.picked() end)
    eq(#Select.pins, 30, "130 picked buildings, the setting at 30 (not the constant 120)")
    Options.set("pins", 120, "session")
    selectAndWait(function() Select.picked() end)
    eq(#Select.pins, 120, "the setting at its most")
    Options.unsetSession("pins")
    Picked.clear()
    Select.clear()
end)

-- QRY-08 -----------------------------------------------------------------------------
local DAY = 86400
-- 2026-11-20 00:00 UTC in Unix seconds, as `date -u -d 2026-11-20 +%s` gives it (not worked out by the code under test).
local NOV20 = 1795132800

test("the age of a source's data from the date it gives: whole days, and why not when it cannot be had", function()
    T.keyWords()
    local function age(date, now) local days, why = Why.dateDays(date, now) return days, why end
    eq(age("2026-11-20", NOV20 + 9 * DAY + 3600), 9)
    eq(age("2026-11-20", NOV20 + 3600), 0, "the same day")
    eq(age("2026-11-20", NOV20 + DAY), 1)
    eq(age("2024-02-29", NOV20), 995, "a leap day is a real day: 2024-02-29 to 2026-11-20 is 995 days")
    eq(age("2026-11-20T08:00:00Z", NOV20 + 9 * DAY + 3600), 9, "an ISO date-time is read by its date")
    local days, why = age("2026-11-21", NOV20 + 3600)
    eq(days, nil) eq(why, "future", "tomorrow is not today")
    days, why = age("2030-01-01", NOV20) eq(days, nil) eq(why, "future", "a far-future date")
    days, why = age("2025-02-29", NOV20) eq(days, nil) eq(why, "unread", "2025 has no 29 February")
    days, why = age("2026-13-01", NOV20) eq(why, "unread")
    days, why = age("last week", NOV20) eq(why, "unread")
    days, why = age("2026-11-20x", NOV20) eq(why, "unread")
    days, why = age(nil, NOV20) eq(days, nil) eq(why, "none")
    days, why = age("", NOV20) eq(why, "none")
    days, why = age("2026-11-20", nil) eq(why, "clock", "no clock: not known")
end)

local function say(key, ...) return key .. (select("#", ...) > 0 and (":" .. table.concat({ ... }, "|")) or "") end
local function whyLines(name, now)
    local rows = Search.run("kind:listed " .. name, 0, 0, 10, {})
    eq(#rows, 1, name)
    return table.concat(Why.lines(rows[1], { say = say, now = now, ago = function() return "" end, chance = function() return "" end,
        source = function(id) return id end }), ";")
end
local function has_(text, part) return string.find(text, part, 1, true) ~= nil end

test("a listed place says its age and where it comes from: each source's date in Why this result, the oldest in the tag", function()
    T.keyWords()
    T.index()
    loadPacks({ A = { manifestLine("alpha", { updated = "2026-11-20", name = "Alpha Survey" }), '{"id":"1","name":"Valley Gas","x":100,"y":200,"cat":"fuel","key":"g"}',
            '{"id":"2","name":"Big Oak","x":300,"y":400}', '{"id":"3","name":"Old Mill","x":5,"y":6}', '{"end":3}' },
        B = { manifestLine("beta", { updated = "2026-11-10T08:00:00Z" }), '{"id":"9","name":"Valley Gas","x":100,"y":200,"key":"g"}', '{"end":1}' } })
    local now = NOV20 + 9 * DAY
    local v = Packs.view("alpha", 1)
    eq(v.dates.alpha, "2026-11-20") eq(v.dates.beta, "2026-11-10T08:00:00Z")
    -- By hand: alpha's data is 9 days old, beta's 19 (10 to 20 November, and 9 more days): the place is as old as its oldest.
    eq(Why.listedAge(v, now), 19)
    eq(Why.listedTag(v, now, say), "listedAge:listedDays:19")
    local text = whyLines("valley", now)
    eq(has_(text, "why_listedAge:alpha|2026-11-20|listedDays:9"), true, text)
    eq(has_(text, "why_listedAge:beta|2026-11-10T08:00:00Z|listedDays:19"), true, text)
    -- One source gives no date: the place's age is not known, and the line for that source says so.
    Packs.providers.beta.manifest.updated = nil
    v = Packs.view("alpha", 1)
    eq(Why.listedTag(v, now, say), "listedAgeNone", "partly known is not known")
    text = whyLines("valley", now)
    eq(has_(text, "why_listedAgeNone:beta"), true, text) eq(has_(text, "why_listedAge:alpha|2026-11-20|listedDays:9"), true, text)
    -- A date that is not read, and one after today, are not "gives no date".
    Packs.providers.alpha.manifest.updated = "20 Nov 2026"
    text = whyLines("oak", now)
    eq(has_(text, "why_listedAgeUnread:alpha|20 Nov 2026"), true, text) eq(has_(text, "why_listedAgeNone"), false, text)
    Packs.providers.alpha.manifest.updated = "2026-11-21"
    text = whyLines("mill", NOV20 + 3600)
    eq(has_(text, "why_listedAgeFuture:alpha|2026-11-21"), true, text) eq(has_(text, "why_listedAgeNone"), false, text)
    Packs.reset()
end)

-- The row of a listed place shows its age whole. A row's subtitle is one sentence of its states, broken between words to the room
-- the list has (the core's rows; the earlier shortening of a state to fewer words is not carried over), so what is checked is that
-- nothing is cut or dropped and the age is among the words, at the widths the search list has and both text sizes.
test("the row of a listed place keeps its age in view at the widths the search list has, with both text sizes", function()
    T.keyWords()
    local english = T.englishWords()
    local function pick(en, keys) if english then return en end return keys end
    T.index()
    local pack = { manifestLine("alpha", { updated = "2026-11-20", name = "Alpha Survey" }) }
    local categories = { "fuel", string.rep("x", 40) }
    for i, cat in ipairs(categories) do pack[#pack + 1] = string.format('{"id":"%d","name":"Valley Gas %d","x":100,"y":200,"cat":"%s","key":"k%d"}', i, i, cat, i) end
    pack[#pack + 1] = '{"end":2}'
    loadPacks({ A = pack, B = { manifestLine("beta", { updated = "2026-11-10" }), '{"id":"9","name":"Valley Gas 1","x":100,"y":200,"key":"k1"}', '{"end":1}' } })
    getTimestamp = function() return NOV20 + 9 * DAY end
    local box = newBox()
    box.entry:setText("valley gas")
    local job = Search.job("kind:listed valley gas", 0, 0, 10, {})
    for _ = 1, 10000 do if job.step() then break end end
    box:show("valley gas", job, 0)
    local subs = {}
    for _, row in ipairs(box.list.rows) do if row.lines and row.lines[1] and string.find(row.lines[1], pick("Listed", "kind_listed"), 1, true) then subs[#subs + 1] = row end end
    eq(#subs, 2)
    -- Beta's date (10 November) makes the first listing 19 days old, as the oldest of its sources.
    for _, row in ipairs(subs) do
        local age = row.title == "Valley Gas 1" and pick("data 19 d old", "listedAge(listedDays(19))") or pick("data 9 d old", "listedAge(listedDays(9))")
        eq(string.find(row.lines[1], age, 1, true) ~= nil, true, row.lines[1])
    end
    for _, large in ipairs({ false, true }) do
        if large then D.font(6, 12) else D.font(7, 12) end
        Theme.forget()
        Theme.apply(large and "large" or "normal", "normal")
        for _, width in ipairs({ 346, 460 }) do
            for _, row in ipairs(subs) do
                D.reset()
                local list = require("SecondNature/Core/UI/Kit").rows(nil, { id = "map.search", module = "map", player = 0 })
                list:setWidth(width) list:setHeight(400)
                list:setRows({ row })
                list:prerender()
                -- What is drawn under the title: every text but the title and the distance beside it.
                local drawn = {}
                for _, e in ipairs(D.texts_of(list)) do if e.text ~= row.title and e.text ~= row.right then drawn[#drawn + 1] = e.text end end
                local text = (string.gsub(table.concat(drawn, " "), "%s+", " "))
                local what = string.format("%s at %d px (large text %s): %s", row.title, width, tostring(large), text)
                eq(string.find(text, "...", 1, true), nil, "nothing cut: " .. what)
                -- Every character, in order (a word wider than the room is broken between characters, which spaces would show).
                eq((string.gsub(table.concat(drawn), "%s", "")), (string.gsub(row.lines[1], "%s", "")), "every word, in order: " .. what)
            end
        end
    end
    Theme.apply("normal", "normal")
    Packs.reset()
end)

-- DAT-09, the conditions that leave listed places out -----------------------------------
test("a query that leaves out the places a source not in use lists does not say sources are off", function()
    T.keyWords()
    T.index()
    loadPacks({ A = { manifestLine("alpha"), '{"id":"1","name":"Quiet Pond","x":100,"y":200}', '{"end":1}' },
        B = { manifestLine("beta"), '{"id":"9","name":"Nails Depot","x":300,"y":400}', '{"end":1}' } })
    local step = Packs.setOn("beta", false)
    while not step() do end
    local function asked(text) local _, job = rowsFor(text) return job.listedAsked end
    eq(asked("nails"), true, "no condition rules them out")
    eq(asked("nails evidence:seen"), false, "listed places are not seen ones")
    eq(asked("nails evidence:listed"), true)
    eq(asked("nails source:alpha"), false, "alpha is in use: what only it lists does not leave out beta's")
    eq(asked("nails source:beta"), true, "beta is the source not in use")
    eq(asked("nails kind:item"), false)
    eq(asked("nails -evidence:listed"), false, "NOT listed leaves them out")
    eq(asked("nails -evidence:seen"), true, "not seen: listed places are not seen ones")
    eq(asked("nails (evidence:seen | evidence:likely)"), false, "no branch allows listed")
    eq(asked("nails (evidence:seen | evidence:listed)"), true, "one branch does")
    eq(asked("nails -source:beta"), false, "not the one source not in use")
    eq(asked("nails -source:alpha"), true)
    local titles, job = rowsFor("nails evidence:likely")
    eq(#job.results > 0, true, "the search found items the loot tables give")
    eq(has(titles, ONE_OFF), false, "found, and no listed place could be among them")
    eq(has(rowsFor("nails source:beta"), ONE_OFF), true)
    Packs.reset()
end)

-- UX-04, the cards and the cost ----------------------------------------------------------
local function instructions(fn)
    local n = 0
    debug.sethook(function() n = n + 1 end, "", 1)
    local ok, a = pcall(fn)
    debug.sethook()
    if not ok then error(a, 0) end
    return n, a
end
-- The most instructions one step of a job takes, the player far off so that every building found is nearer than the last
-- and goes in at the front of the list, the worst case for the sorted insert.
local function worstStep(make)
    local job = make()
    local most = 0
    for _ = 1, 100000 do
        local n, done = instructions(job.step)
        if n > most then most = n end
        if done then break end
    end
    return most
end

test("a longer list for the pins costs a step no more than the list of 40 did", function()
    T.keyWords()
    if not T.isPlain then T.skip("counts the interpreter's instructions: plain Lua only") end
    worldOfStores()
    local Items = require "SecondNature/Map/Items"
    local was, now = {}, {}
    for _, limit in ipairs({ 40, 120 }) do
        was[limit] = worstStep(function() return Search.whereJob(Items.byName["Nails"], 10000, 0, nil, limit) end)
    end
    eq(was[120] <= was[40], true, string.format("item job: worst step %d at 120 rows, %d at 40", was[120], was[40]))
    for _, limit in ipairs({ 40, 120 }) do
        now[limit] = worstStep(function() return World.withRoomsJob({ "toolstore" }, 10000, 0, limit) end)
    end
    eq(now[120] <= now[40], true, string.format("rooms job: worst step %d at 120 rows, %d at 40", now[120], now[40]))
end)

test("the cards keep their lists at the old lengths whatever the pins setting is", function()
    T.keyWords()
    worldOfStores()
    local Items = require "SecondNature/Map/Items"
    Options.set("pins", 120, "session")
    selectAndWait(function() Select.item(Items.byName["Nails"]) end)
    eq(#Select.pins, 120)
    local view
    selectAndWait(function() view = Dock.itemView(Select.current) end)
    local likely = 0
    for _, row in ipairs(view.rows) do if row.sub and string.find(row.sub, "likelyRow", 1, true) then likely = likely + 1 end end
    eq(likely, 40, "the item card lists 40 places, as before")
    selectAndWait(function() Select.rooms("Tool stores", { "toolstore" }, "map_building") end)
    eq(#Select.pins, 120)
    selectAndWait(function() view = Dock.roomsView(Select.current) end)
    eq(#view.rows, 60, "the card of a kind of room lists 60 places, as before")
    Options.unsetSession("pins")
    Select.clear()
end)

test("a picked set over the pin limit says how many are not pinned", function()
    T.keyWords()
    worldOfStores()
    local Picked = require "SecondNature/Map/Picked"
    Picked.clear()
    local entries = {}
    for i = 1, 130 do entries[i] = Picked.entry({ kind = "building", title = "Store " .. i, building = World.buildings[i], x = i * 20, y = 0 }) end
    Picked.addAll(entries)
    local function notPinned(view)
        for _, row in ipairs(view.rows) do if row.title and string.find(row.title, "pickedNotPinned", 1, true) then return row end end
    end
    Options.set("pins", 30, "session")
    selectAndWait(function() Select.picked() end)
    local function card() local view selectAndWait(function() view = Dock.pickedView(Select.current) end) return view end
    local row = notPinned(card())
    eq(row and row.title, "pickedNotPinned(100)", "130 picked, 30 pinned")
    eq(row.explain[1], "pickedNotPinnedWhy(30)")
    Options.set("pins", 120, "session")
    selectAndWait(function() Select.picked() end)
    eq(notPinned(card()).title, "pickedNotPinned(10)", "130 picked, 120 pinned")
    Picked.clear()
    entries = {}
    for i = 1, 20 do entries[i] = Picked.entry({ kind = "building", title = "Store " .. i, building = World.buildings[i], x = i * 20, y = 0 }) end
    Picked.addAll(entries)
    selectAndWait(function() Select.picked() end)
    eq(notPinned(card()), nil, "20 picked, nothing left off")
    Options.unsetSession("pins")
    Picked.clear()
    Select.clear()
end)

test("a picked saved place held back from a plain export says so, and why, not that it is gone", function()
    T.keyWords()
    worldOfStores()
    local Picked = require "SecondNature/Map/Picked"
    local Places = require "SecondNature/Map/Places"
    local list = Places.list
    Places.list = { { id = 1, name = "Garage", x = 50, y = 60 } }
    Picked.clear()
    -- By hand: the Garage as it is (there); its name far away and another name and position (held back: the id of the Garage
    -- with another name or position); an id no place has (gone).
    -- The keys they have: a pick of the Garage (kind and id); held-back members as the load keys them (Places.loadJob); a deleted
    -- place's. And two with a coordinate missing: not the Garage either (its position is known).
    Picked.addAll({
        { key = "saved:1", kind = "saved", id = 1, title = "Garage", x = 50, y = 60 },
        { key = "saved:elsewhere:1:Garage@900,800", kind = "saved", id = 1, title = "Garage", x = 900, y = 800 },
        { key = "saved:elsewhere:1:Foreign Stash@900,800", kind = "saved", id = 1, title = "Foreign Stash", x = 900, y = 800 },
        { key = "saved:99", kind = "saved", id = 99, title = "Gone", x = 1, y = 1 },
        { key = "saved:elsewhere:1:Garage@nil,800", kind = "saved", id = 1, title = "Garage", y = 800 },
        { key = "saved:elsewhere:1:Garage@nil,nil", kind = "saved", id = 1, title = "Garage" } })
    eq(#Picked.list, 6, "six keys, six picks")
    selectAndWait(function() Select.picked() end)
    local view
    selectAndWait(function() view = Dock.pickedView(Select.current) end)
    local byTitle = {}
    for _, row in ipairs(view.rows) do if row.title then byTitle[#byTitle + 1] = row end end
    eq(byTitle[1].right ~= nil, true, "the Garage as it is is there")
    for i = 2, 3 do
        eq(string.find(byTitle[i].sub, "pickedHeldBack", 1, true) ~= nil, true, byTitle[i].title .. ": " .. byTitle[i].sub)
        eq(byTitle[i].explain and byTitle[i].explain[1], "pickedHeldBackWhy(Garage)")
        eq(byTitle[i].right, nil)
    end
    eq(string.find(byTitle[4].sub, "pickedGone", 1, true) ~= nil, true, byTitle[4].sub)
    for i = 5, 6 do
        eq(string.find(byTitle[i].sub, "pickedHeldBack", 1, true) ~= nil, true, "a coordinate missing: " .. byTitle[i].sub)
        eq(byTitle[i].right, nil)
    end
    Picked.clear()
    Select.clear()
    Places.list = list
end)

T.finish()
