-- The session (App) over the real core: Owner keys, Schema over Store on the game's file API as a double, Hooks, Options.
-- The world and action boundaries (World, Jobs, Til Full, the automatic drivers, GameWindows) are doubles; the category
-- graph, the catalogue, Setups, Recovery and the saved data run for real. Expected values are the former suite's.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local events = S.events({ "OnTick", "OnPlayerUpdate", "OnKeyStartPressed", "OnSave", "OnDisconnect", "OnMainMenuEnter" })
package.loaded['TimedActions/ISTimedActionQueue'] = true

local jobState, resumeCalls, resumeError = "idle", 0, nil
local calls = {created = 0, previews = 0, starts = 0, pauses = 0, recoveries = 0}
local worldName, username = "server:alpha/season-one", "Alice:one"
local player = { getUsername = function() return username end, getPlayerNum = function() return 0 end,
    getCurrentSquare = function() return nil end }
function getSpecificPlayer() return player end
function getNumActivePlayers() return 1 end
function getWorld() return { getWorld = function() return worldName end } end
function isClient() return false end
ModData = { getOrCreate = function(name) game.modData = game.modData or {}; game.modData[name] = game.modData[name] or {}; return game.modData[name] end }
function ZombRand() return 1234 end
local clock = 0
function getTimestampMs() return clock end
function getAllItems()
    return { size = function() return 1 end, get = function()
        return { getObsolete = function() return false end, isHidden = function() return false end,
            getFullName = function() return "Example.Widget" end, getDisplayName = function() return "Widget" end,
            getDisplayCategory = function() return "ModdedCategory" end }
    end }
end
function getText(key) return key end
package.loaded["SecondNature/Logistics/World"] = { new = function(_, state)
    return { key = function(_, container) return container.id end, itemId = function(_, item) return item.id end,
        _observe = function() end, forgetGlance = function() end, rename = function(_, container, name) container.named = name; return container.fixture == true end,
        endpoints = {}, valid = function() return true end, givenName = function() end, observeNearby = function() return calls.seen == true end,
        protected = function(_, item) return state.keep[item.id] == true end,
        rememberVehicle = function(_, vehicle)
            if not vehicle then return nil, "Vehicle unavailable" end
            state.vehicle = { id = 1, x = 1, y = 2, z = 0, script = "Base.Car" }
            return true
        end }
end }
package.loaded["SecondNature/Logistics/Jobs"] = { new = function()
    calls.created = calls.created + 1
    return { status = function() return { state = jobState, hasJob = jobState ~= "idle" and jobState ~= "cancelled", canPause = jobState == "running",
            canResume = jobState == "paused", canStart = true } end, cancel = function() return true end,
        tick = function() end,
        preview = function(_, request) calls.previews = calls.previews + 1; calls.request = request; return {request = request} end,
        refusal = function() return calls.refusal end,
        start = function(_, plan, options) calls.starts = calls.starts + 1; calls.plan, calls.options = plan, options; return true end,
        pause = function() calls.pauses = calls.pauses + 1; jobState = "paused"; return true end,
        recoverPersonalGear = function() calls.recoveries = calls.recoveries + 1; return true end,
        approveBin = function(_, review, options) calls.review, calls.approvalOptions = review, options; return true end,
        resume = function()
            resumeCalls = resumeCalls + 1
            if resumeError then return nil, resumeError end
            jobState = "running"
            return true
        end }
end }
package.loaded["SecondNature/Logistics/TillFull"] = {new = function() error("Unexpected consumption boundary") end}
-- The drivers that act on each update: what App hands them is checked below.
local driven = {needs = {}, home = {}}
package.loaded["SecondNature/Logistics/AutoNeeds"] = {onPlayerUpdate = function(who) driven.needs[#driven.needs + 1] = who end,
    forget = function() driven.forgotten = (driven.forgotten or 0) + 1 end}
package.loaded["SecondNature/Logistics/AutoPutAway"] = {yield = function() end, forget = function(instance) instance.forgotten = true; instance.state.trip = nil end,
    onPlayerUpdate = function(who) driven.home[#driven.home + 1] = who end}
-- Escape: whether a press closes something is GameWindows' answer (its own suite checks how it is reached).
local closing, keysDown = false, {}
-- The double answers to the names the real module exports (App calls these two), so a rename cannot hide behind it.
do
    local real = require "SecondNature/Logistics/GameWindows"
    assert(type(real.escapeCloses) == "function" and type(real.down) == "function", "GameWindows exports what App calls")
    package.loaded["SecondNature/Logistics/GameWindows"] = nil
end
package.loaded["SecondNature/Logistics/GameWindows"] = {escapeCloses = function() return closing end, down = function(key) return keysDown[key] == true end}
-- No spotted find stands in for any item here (its own suite covers that).
package.loaded["SecondNature/Logistics/Spotted"] = {standIn = function() return false end}
local App = require "SecondNature/Logistics/App"
local placesForgotten = 0
do
    local Places = require "SecondNature/Core/World/Places"
    local forget = Places.forget
    Places.forget = function(...) placesForgotten = placesForgotten + 1 return forget(...) end
end
local Options = require "SecondNature/Logistics/Options"
local Schema = require "SecondNature/Core/Data/Schema"
local User = require "SecondNature/Core/World/Memory/User"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
Log.module("logistics"):setLevel("detailed")
local STATE = {version = 2, steps = {}}
-- The state as Logistics 1.0 kept it (labels, names and bins in the file itself), for the tests of what is taken over from it.
local LEGACY_STATE = {version = 1, steps = {}}
local function same(actual, expected)
    assert(#actual == #expected, "List length differs")
    for index, value in ipairs(expected) do assert(actual[index] == value, "List value differs") end
end
local passed = 0
local function test(name, run)
    run()
    passed = passed + 1
    S.pass(name)
end

-- Seen from here, the session waits for the world and the person's keys; the first get settles them.
App.install()

test("nothing is registered at load, and App.install registers the module's frame, update, key and save handlers", function()
    assert(events.count("OnTick") == 1 and events.count("OnPlayerUpdate") == 1 and events.count("OnKeyStartPressed") == 1)
    assert(events.count("OnSave") == 1 and events.count("OnDisconnect") == 1 and events.count("OnMainMenuEnter") == 1)
end)

test("passive session lookup leaves the main menu and categories free of player jobs", function()
    assert(App.peek(0) == nil and calls.created == 0)
    assert(App.catalog() and App.peek(0) == nil and calls.created == 0)
end)

test("an update hands the event's character to the automatic eating and makes no session", function()
    events.fire("OnPlayerUpdate", player)
    assert(driven.needs[1] == player and #driven.home == 0 and App.peek(0) == nil and calls.created == 0)
end)

test("a passive session does not survey the world until something else asks for it", function()
    local nearbyReads = 0
    local passive = assert(App.get(0, true)); assert(passive.needsOnly)
    passive.world.observeNearby = function() nearbyReads = nearbyReads + 1; return false end
    App.tick(); assert(nearbyReads == 0)
    assert(App.get(0) == passive and not passive.needsOnly); App.tick(); assert(nearbyReads == 1)
    App.reset()
end)

test("a session waits until the world and the person's keys are known", function()
    local was = worldName
    worldName = nil
    local app, why = App.get(0)
    assert(app == nil and why and App.peek(0) == nil)
    worldName = was
    assert(App.get(0))
    App.reset()
end)

local medicine, supplies
test("main-menu custom categories preserve native and nested memberships", function()
    medicine = assert(App.saveCategory({ name = "Medical", types = { "Base.Bandage" }, includes = {} }))
    supplies = assert(App.saveCategory({ name = "Run supplies", types = {}, includes = { medicine, "native:Food" } }))
    same(App.category(supplies).includes, { medicine, "native:Food" })
    local edit = App.category(supplies)
    assert(edit.typeSet == nil)
    edit.name, edit.includes[1] = "Unsaved", "native:Food"
    assert(App.categoryName(supplies) == "Run supplies")
    same(App.category(supplies).includes, { medicine, "native:Food" })
    local catalog = assert(App.catalog())
    assert(catalog.items[1].fullType == "Example.Widget")
    assert(catalog.categories[1].id == "native:ModdedCategory")
    assert(not App.saveCategory({ id = medicine, name = "Medical", types = {}, includes = { supplies } }))
    same(App.category(medicine).types, { "Base.Bandage" })
end)

local crate, item = { id = "crate:drawer:0" }, { id = "item:12" }
test("world/player identity punctuation supports labels Keep and reusable checklists", function()
    local app = assert(App.get(0))
    assert(app:setLabels(crate, { supplies, "native:Food" }))
    assert(app:setItemLabels(item, { medicine, supplies }))
    assert(app:protect(item, true))
    assert(app:setChecklist({ ids = { supplies }, types = { "Base.WaterBottle" }, all = false }))
    assert(not app:rememberVehicle(nil))
    App.reset()
    app = assert(App.get(0))
    same(app:labels(crate), { supplies, "native:Food" })
    same(app:itemLabels(item), { medicine, supplies })
    assert(app:isKept(item))
    same(app:getChecklist().ids, { supplies })
    same(app:getChecklist().types, { "Base.WaterBottle" })
end)

test("different worlds and players retain independent saved intentions", function()
    worldName = "server:beta/season-one"
    App.reset()
    same(assert(App.get(0)):labels(crate), {})
    worldName, username = "server:alpha/season-one", "Bob:two"
    App.reset()
    same(assert(App.get(0)):itemLabels(item), {})
    username = "Alice:one"
    App.reset()
    assert(assert(App.get(0)):isKept(item))
end)

test("a native player whose username settles later binds the final account preferences", function()
    username = "Bob"
    local provisional = assert(App.get(0))
    same(provisional:labels(crate), {})
    assert(provisional:setLabels(crate, { "native:ModdedCategory" }))
    username = "Alice:one"
    local settled = assert(App.get(0))
    same(settled:labels(crate), { supplies, "native:Food" })
    assert(settled:rememberVehicle({}))
    App.reset()
    settled = assert(App.get(0))
    same(settled:labels(crate), { supplies, "native:Food" })
    assert(settled.state.vehicle.id == 1)
end)

test("deleting a category never reuses its identity for a different category", function()
    local obsolete = assert(App.saveCategory({ name = "Old", types = {}, includes = {} }))
    assert(App.deleteCategory(obsolete))
    App.reset()
    local replacement = assert(App.saveCategory({ name = "New", types = {}, includes = {} }))
    assert(replacement ~= obsolete)
end)

test("Resume forwards success and a current native refusal to the existing job", function()
    local app = assert(App.get(0))
    jobState, resumeError = "cancelled", "Stop aiming before resuming"
    local ok, err = app:resume()
    assert(ok == nil and err == resumeError and resumeCalls == 1 and app:status().state == "cancelled")
    resumeError = nil
    assert(app:resume() and resumeCalls == 2 and app:status().state == "running")
    jobState = "idle"
end)

test("an existing player session can be inspected without rebuilding its job or recovery", function()
    local app = assert(App.get(0))
    local created = calls.created
    assert(App.peek(0) == app and App.peek(0).recovery == app.recovery)
    assert(calls.created == created)
end)

test("Pause and bin review mode choices reach only the existing job", function()
    local app = assert(App.get(0))
    local plan, options, review = {}, {reviewBins = false}, {}
    local created, pauses = calls.created, calls.pauses
    assert(app:start(plan, options) and calls.plan == plan and calls.options.reviewBins == false and options.reviewBins == false)
    assert(app:approveBin(review, options) and calls.review == review and calls.approvalOptions == options)
    assert(app:pause() and calls.pauses == pauses + 1 and app:status().state == "paused")
    assert(calls.created == created)
    jobState = "idle"
end)

test("review scopes are independent and use explicit preference values", function()
    Options.set("confirmQuickMoves", false); Options.set("confirmQuickCleanup", true); Options.set("confirmBinReviews", false)
    assert(Options.get("confirmQuickMoves") == false and Options.get("confirmQuickCleanup") == true)
    local ordinary, ordinaryKey = App.reviewPreference({destination = {kind = "matching"}})
    local cleanup, cleanupKey = App.reviewPreference({destination = {kind = "trash"}})
    local bins, binsKey = App.reviewPreference(nil, true)
    assert(ordinary == false and ordinaryKey == "confirmQuickMoves")
    assert(cleanup == true and cleanupKey == "confirmQuickCleanup")
    assert(bins == false and binsKey == "confirmBinReviews")
end)

test("new jobs use the current bin preference while explicit one-job options win without mutation", function()
    local app = assert(App.get(0))
    Options.set("confirmBinReviews", false)
    assert(app:start({}) and calls.options.reviewBins == false)
    assert(Options.set("confirmBinReviews", true))
    assert(app:start({}) and calls.options.reviewBins == true)
    local options = {reviewBins = false, marker = "current job only"}
    assert(app:start({}, options) and calls.options.reviewBins == false and calls.options.marker == options.marker)
    assert(options.reviewBins == false and calls.options ~= options)
    assert(Options.get("confirmBinReviews") == true)
end)

test("a failed write keeps protection in effect, reports it, and never blocks later work", function()
    local app = assert(App.get(0))
    game.refuse = true
    local fresh = {id = "item:fresh"}
    local ok, err = app:protect(fresh, true)
    assert(not ok and err and app:isKept(fresh) and app:status().warning)
    assert(app:preview({scope = "room"}), "A disk problem is not a reason to refuse a job")
    game.refuse = nil
    assert(app:protect(fresh, true) and app:status().warning == nil)
end)

test("categories can be edited while a job runs, pauses or waits", function()
    assert(App.get(0))
    for _, state in ipairs({"running", "paused", "needs_review"}) do
        jobState = state
        assert(App.saveCategory({name = "While " .. state, types = {}, includes = {}}))
    end
    jobState = "idle"
end)

test("deleting a category clears it from storage, tags, loot list and other categories", function()
    local app = assert(App.get(0))
    local doomed = assert(App.saveCategory({name = "Doomed", types = {"Base.Nails"}, includes = {}}))
    local holder = assert(App.saveCategory({name = "Holder", types = {}, includes = {doomed, "native:Food"}}))
    assert(app:setLabels(crate, {doomed, "native:Food"}) and app:setItemLabels(item, {doomed}))
    assert(app:setChecklist({ids = {doomed}, types = {"Base.Nails"}}))
    assert(App.deleteCategory(doomed))
    same(app:labels(crate), {"native:Food"}); same(app:itemLabels(item), {})
    same(app:getChecklist().ids, {}); same(App.category(holder).includes, {"native:Food"})
end)

test("one damaged saved value costs only itself", function()
    App.reset()
    local app = assert(App.get(0))
    local path = app.path
    local data = assert(Schema.load(path .. "/state", STATE))
    data.containerLabels = {["crate:ok"] = {"native:Food", "custom:99999"}, ["crate:bad"] = "Food"}
    data.vehicle = {id = "broken"}
    assert(Schema.save(path .. "/state", data, LEGACY_STATE))
    App.reset()
    app = assert(App.get(0))
    assert(app.state.vehicle == nil)
    same(app:labels({id = "crate:ok"}), {"native:Food"}); same(app:labels({id = "crate:bad"}), {})
end)

test("labels, names and bins a state kept itself are taken into World/Memory once, and the state lets go of them", function()
    App.reset()
    local app = assert(App.get(0))
    local path = app.path
    local data = assert(Schema.load(path .. "/state", STATE))
    data.containerLabels = {["crate:old"] = {"native:Food"}}
    data.storage = {["crate:old"] = {name = "Pantry", order = "first"}}
    data.trash = {["world:5:6:0:#0:bin:0:bin"] = 30}
    assert(Schema.save(path .. "/state", data, LEGACY_STATE))
    App.reset()
    User.reset()
    app = assert(App.get(0))
    same(app:labels({id = "crate:old"}), {"native:Food"})
    assert(app:storageDetails({id = "crate:old"}).name == "Pantry", "the name came over")
    assert(app.state.trash["world:5:6:0:#0:bin:0:bin"] == 30, "the bin came over")
    local record = app.store:get("crate:old")
    assert(record.prov == "user" and record.labels[1] == "native:Food", "they are user records of the memory")
    local saved = assert(Schema.load(path .. "/state", STATE))
    assert(saved.legacy == nil, "the state no longer holds the old fields")
    assert(saved.containerLabels == nil, "nor the labels")
    -- A later session finds them in the store alone.
    App.reset()
    User.reset()
    app = assert(App.get(0))
    same(app:labels({id = "crate:old"}), {"native:Food"})
    assert(app:setLabels({id = "crate:new"}, {"native:Tool"}))
    local file = assert(Schema.load(path .. "/state", STATE))
    assert(file.containerLabels == nil, "a label set now is not written into the state")
    App.reset()
    User.reset()
    app = assert(App.get(0))
    same(app:labels({id = "crate:new"}), {"native:Tool"})
end)

test("an unreadable categories file costs no custom label, on disk or in memory", function()
    App.reset()
    local app = assert(App.get(0))
    local custom = assert(App.saveCategory({name = "Tools I like", types = {"Example.Widget"}, includes = {}}))
    assert(app:setLabels({id = "crate:mine"}, {custom, "native:Food"}) and app:setItemLabels(item, {custom}))
    assert(app:setChecklist({ids = {custom}, types = {}}))
    local kept = {}
    for _, slot in ipairs({".a.txt", ".b.txt"}) do kept[slot], game.files["SecondNature/logistics/categories" .. slot] = game.files["SecondNature/logistics/categories" .. slot], "garbage\n" end
    App.reset()
    app = assert(App.get(0))
    same(app:labels({id = "crate:mine"}), {custom, "native:Food"}); same(app:itemLabels(item), {custom}); same(app:getChecklist().ids, {custom})
    assert(app:setLabels({id = "crate:mine"}, {custom}))
    local fresh = assert(App.saveCategory({name = "New one", types = {}, includes = {}}))
    assert(fresh ~= custom, "A new category must not take over an old label")
    assert(app:setLabels({id = "crate:other"}, {"native:Food"}))
    for slot, text in pairs(kept) do game.files["SecondNature/logistics/categories" .. slot] = text end
    App.reset()
    app = assert(App.get(0))
    same(app:labels({id = "crate:mine"}), {custom})
    assert(App.category(custom).name == "Tools I like")
end)

test("what is seen along the way is saved at most every half minute, and when the game saves or ends", function()
    App.reset()
    local app = assert(App.get(0))
    local writes, persist = 0, app.persist
    for key in pairs(app.state.trash) do app.state.trash[key] = nil end
    function app:persist() writes = writes + 1; return persist(self) end
    local function seeBin(name) app.state.trash[name] = 20; calls.seen = true; clock = clock + 1000; App.tick(); calls.seen = false end
    clock = 1000000
    for index = 1, 29 do seeBin("bin:" .. index) end
    assert(writes == 0)
    for _ = 1, 3 do seeBin("bin:30") end
    assert(writes == 1)
    seeBin("bin:31"); assert(app:start({}) and writes == 1, "Starting a job is not a reason to write")
    App.save(); App.save(); assert(writes == 2)
    seeBin("bin:32"); App.reset()
    assert(writes == 3 and App.get(0).state.trash["bin:32"])
    clock = 0
end)

-- Job ownership: the engine is a double with real pause/resume states.
local Runner = {}
Runner.__index = Runner
local function runner(state) return setmetatable({state = state or "idle", log = {}}, Runner) end
function Runner:status() return {state = self.state, intent = self.intent, sourceContainer = self.sourceContainer, carried = self.carried, hasJob = self.state ~= "idle", canPause = self.state == "running", canResume = self.state == "paused",
    canStart = self.state == "idle", done = 3, total = 9} end
function Runner:pause(trigger) self.log[#self.log + 1] = "pause"; self.trigger = trigger; self.state = self.settles == false and "pausing" or "paused"; return true end
function Runner:resume() self.log[#self.log + 1] = "resume"; self.state = "running"; return true end
function Runner:cancel() self.log[#self.log + 1] = "cancel"; self.state = "idle"; return true end
function Runner:preview(request) self.log[#self.log + 1] = "preview"; return {request = request, moves = {{}}} end
function Runner:refusal() return self.refuses end
function Runner:start(plan)
    self.log[#self.log + 1] = "start"
    if self.fails then return nil, self.fails end
    self.state, self.intent, self.sourceContainer = "running", plan.request.shortcutIntent, plan.request.sourceContainer
    return true
end
function Runner:tick() end
local function working(state)
    App.reset()
    local app = assert(App.get(0))
    app.jobs = runner(state)
    app.jobs.label = "Clean kitchen"
    app.newRunner = function() return runner("idle") end
    return app
end
local want = {scope = "room", destination = {kind = "inventory"}, filter = {all = true}}

test("planning and nothing-to-do leave a running job alone", function()
    local app = working("running")
    local old = app.jobs
    assert(app:preview(want) and old.state == "running" and #old.log == 0)
end)

test("a new job sets the running one aside, and it can be resumed afterwards", function()
    local app = working("running")
    local old = app.jobs
    local plan = assert(app:preview(want))
    assert(app:start(plan))
    assert(old.state == "paused" and app.jobs ~= old and app.jobs.state == "running" and app.parked == old)
    assert(app:status().previous.label == "Clean kitchen")
    app.jobs.state = "idle"
    assert(app:resumePrevious() and app.jobs == old and old.state == "running" and app.parked == nil)
end)

test("pressing the same toolbar button again resumes its paused job and leaves a running one alone", function()
    local app = working("running")
    local job = app.jobs
    job.intent = "matching:nearby"
    local again = {shortcutIntent = "matching:nearby"}
    local found, outcome = app:again(again)
    assert(found and outcome == "running" and #job.log == 0)
    job.state = "paused"
    found, outcome = app:again(again)
    assert(found and outcome == "resumed" and job.state == "running" and app.jobs == job and app.parked == nil)
    assert(not app:again({shortcutIntent = "matching:displayed"}), "Another button is another action")
    assert(not app:again({}), "Menus always start fresh")
    job.intent, job.sourceContainer = "smart:all", "crate A"
    assert(app:again({shortcutIntent = "smart:all", sourceContainer = "crate A"}))
    assert(not app:again({shortcutIntent = "smart:all", sourceContainer = "crate B"}), "Another displayed container is another action")
    job.state = "idle"
    assert(not app:again({shortcutIntent = "smart:all", sourceContainer = "crate A"}), "A finished job is not resumed")
end)

test("pressing the button of a job that was set aside brings it back, whatever is running", function()
    local app = working("running")
    local first = app.jobs
    first.intent = "condense"
    assert(app:start(assert(app:preview(want))))
    local second = app.jobs
    assert(app.parked == first and second.state == "running")
    local found, outcome = app:again({shortcutIntent = "condense"})
    assert(found and outcome == "resumed" and app.jobs == first and first.state == "running")
    assert(second.state == "paused" and app.parked == second)
end)

test("a newer click of one button replaces its older job, unless that one is carrying something", function()
    for carried, parked in pairs({[0] = false, [3] = true}) do
        local app = working("paused")
        local old = app.jobs
        old.intent, old.sourceContainer, old.carried = "smart:all", "crate A", carried
        local fresh = {scope = "container", shortcutIntent = "smart:all", sourceContainer = "crate B", destination = {kind = "inventory"}, filter = {all = true}}
        assert(app:start(assert(app:preview(fresh))))
        assert(app.jobs ~= old and app.jobs.state == "running" and (app.parked == old) == parked)
        assert(old.state == (parked and "paused" or "idle"))
    end
end)

test("a job that cannot start does not disturb the one in progress", function()
    local app = working("running")
    local old = app.jobs
    local plan = assert(app:preview(want))
    app.spare.refuses = "Get out of the vehicle before starting this job"
    local ok, err = app:start(plan)
    assert(ok == nil and err == app.spare.refuses and old.state == "running" and #old.log == 0 and app.jobs == old)
    app.spare.refuses, app.spare.fails = nil, "Preview this job again before starting"
    ok, err = app:start(plan)
    assert(ok == nil and err:find("Preview", 1, true) and app.jobs == old and old.state == "running" and app.parked == nil)
    old.state = "paused"
    assert(not app:start(plan) and old.state == "paused", "A job the player paused stays paused")
end)

test("takeover waits for the old job's native action to settle", function()
    local app = working("running")
    local old = app.jobs
    old.settles = false
    assert(app:start(assert(app:preview(want))))
    assert(app.jobs == old and app.takeover, "Still settling")
    App.tick(); assert(app.jobs == old)
    old.state = "paused"
    App.tick()
    assert(app.jobs ~= old and app.jobs.state == "running" and not app.takeover)
end)

test("drinking pauses the running job and carries on with it afterwards", function()
    local app = working("running")
    local controller = {busy = true, state = "running", name = "Til Full", ticks = 0}
    function controller:isBusy() return self.busy end
    function controller:alreadySatisfied() return false end
    function controller:tick() self.ticks = self.ticks + 1 end
    function controller:status() return {state = self.state} end
    function controller:cancel() self.busy = false; return true end
    local module = package.loaded["SecondNature/Logistics/TillFull"]
    local before = module.new
    module.new = function() return controller end
    assert(app:tillFull({item}, "fluid"))
    assert(app.jobs.state == "paused" and app.consumption == controller and controller.ticks > 0)
    App.tick(); assert(app.jobs.state == "paused", "Not while still drinking")
    controller.busy = false
    App.tick(); assert(app.jobs.state == "running")
    local status = app:status()
    assert(status.state == "running" and status.canPause and status.label == "Clean kitchen" and not status.consuming, "The job is shown, not the finished drink")
    module.new = before
end)

test("a job started before a pending drink begins replaces that drink", function()
    local app = working("running")
    local began = 0
    local module = package.loaded["SecondNature/Logistics/TillFull"]
    local before = module.new
    module.new = function() return {alreadySatisfied = function() return false end, isBusy = function() return false end, tick = function() began = began + 1 end, state = "finished"} end
    app.jobs.settles = false
    assert(app:tillFull({item}, "fluid") and app.borrowed)
    assert(app:start(assert(app:preview(want))) and app.borrowed == nil)
    App.tick(); assert(began == 0)
    module.new = before
end)

test("drinking never resumes a job the player paused", function()
    local app = working("paused")
    local controller = {busy = false, state = "finished"}
    function controller:isBusy() return self.busy end
    function controller:alreadySatisfied() return false end
    function controller:tick() end
    function controller:status() return {state = self.state} end
    local module = package.loaded["SecondNature/Logistics/TillFull"]
    local before = module.new
    module.new = function() return controller end
    assert(app:tillFull({item}, "fluid"))
    App.tick(); App.tick()
    assert(app.jobs.state == "paused")
    module.new = before
end)

test("an automatic sip yields to the player's own request", function()
    local app = working("idle")
    local sip = {automatic = true, busy = true}
    function sip:isBusy() return self.busy end
    function sip:cancel() self.busy = false; return true end
    function sip:tick() end
    function sip:status() return {state = "running"} end
    app.consumption = sip
    assert(app:start(assert(app:preview(want))) and not sip.busy)
end)

test("Escape pauses a job unless that press is closing something", function()
    local app = working("running")
    Keyboard = {KEY_ESCAPE = 1}
    clock = 10000
    closing = true; events.fire("OnKeyStartPressed", 1); assert(app.jobs.state == "running")
    closing = false; events.fire("OnKeyStartPressed", 2); assert(app.jobs.state == "running")
    events.fire("OnKeyStartPressed", 1); assert(app.jobs.state == "paused" and app.jobs.trigger == "escape")
    Keyboard = nil
end)

test("an Escape press with no session still asks whether it closes something", function()
    App.reset()
    Keyboard = {KEY_ESCAPE = 1}
    local asked = 0
    local windows = package.loaded["SecondNature/Logistics/GameWindows"]
    local before = windows.escapeCloses
    windows.escapeCloses = function(index) asked = asked + 1; assert(index == 0); return true end
    App.onKeyStartPressed(1)
    assert(asked == 1 and App.peek(0) == nil)
    windows.escapeCloses = before
    Keyboard = nil
end)

test("an Escape pressed in a text box is the box's, and leaving the box with it held makes no press", function()
    App.reset()
    Keyboard = {KEY_ESCAPE = 1}
    local typing, pressed = true, 0
    getCore = function() return {isDoingTextEntry = function() return typing end} end
    local start = App.onKeyStartPressed
    App.onKeyStartPressed = function() pressed = pressed + 1 end
    clock = 100000; App.escapeDown = false; keysDown[1] = true; App.tick()
    assert(pressed == 0, "Typed in the box")
    typing = false; App.tick()
    assert(pressed == 0, "Left the box with Escape still held")
    keysDown[1] = false; App.tick(); keysDown[1] = true; App.tick()
    assert(pressed == 1, "A real press afterwards is a press")
    -- Escape in a box takes its focus away before the tick: typing on one tick, the press on the next.
    keysDown[1], typing = false, true; App.tick()
    keysDown[1], typing = true, false; App.tick()
    assert(pressed == 1, "The Escape that left the box is the box's")
    keysDown[1] = false; App.tick(); keysDown[1] = true; App.tick()
    assert(pressed == 2, "The next one is a press")
    App.onKeyStartPressed = start
    keysDown[1] = nil
    Keyboard, getCore = nil, nil
end)

local function thing(id, fullType) return {id = id, getFullType = function() return fullType end, getID = function() return id end} end

test("kinds, single items and anything else are labels, saved and read back, with or without the container", function()
    App.reset()
    local app = assert(App.get(0))
    local crate = {id = "world:1:2:0:#0:crate:0:crate"}
    assert(app:setLabels(crate, {"type:Base.Nails", "native:Food", "rest:", "custom:99"}))
    same(app:labels(crate), {"type:Base.Nails", "native:Food", "rest:"})
    same(app:labels(crate.id), {"type:Base.Nails", "native:Food", "rest:"})
    assert(app:toggleLabel(crate.id, "native:Food") and app:toggleLabel(crate.id, "type:Base.Saw"))
    App.reset()
    same(assert(App.get(0)):labels(crate), {"type:Base.Nails", "rest:", "type:Base.Saw"})
    assert(App.categoryName("rest:") == "Anything else")
end)

test("a name and an order are saved by key, and cleared by an empty name and the usual order", function()
    App.reset()
    local app = assert(App.get(0))
    assert(app:setStorage("vehicle:7:Base.Car:TruckBed", {name = "  Haul\n ", order = "first"}))
    App.reset()
    app = assert(App.get(0))
    local details = app:storageDetails("vehicle:7:Base.Car:TruckBed")
    assert(details.name == "Haul" and details.order == "first")
    assert(app:setStorage("vehicle:7:Base.Car:TruckBed", {order = "usual"}) and app:setStorage("vehicle:7:Base.Car:TruckBed", {name = ""}))
    assert(app.state.storage["vehicle:7:Base.Car:TruckBed"] == nil)
end)

test("one item has one place, and its mark goes when no place or list names it", function()
    App.reset()
    local app = assert(App.get(0))
    local axe, rack, shed = thing("41", "Base.Axe"), {id = "rack"}, {id = "shed"}
    local mark = "item:41:Base.Axe"
    assert(app:setItemPlace(axe, rack, true))
    same(app:labels(rack), {mark}); same(app:itemLabels(axe), {mark})
    assert(app:setItemPlace(axe, shed, true))
    assert(#app:labels(rack) == 0); same(app:labels(shed), {mark})
    assert(app:setItemWanted(axe, true) and app:onChecklist("ids", mark))
    assert(app:setItemPlace(axe, shed, false))
    same(app:itemLabels(axe), {mark})
    assert(app:setItemWanted(axe, false))
    assert(#app:itemLabels(axe) == 0 and not app:onChecklist("ids", mark))
end)

test("removing several pickup marks preserves item labels still used by a container or the list", function()
    local previous = worldName
    worldName = "pickup labels"
    local app = assert(App.get(0))
    local a, b, c, d = "item:1:Example.A", "item:2:Example.B", "item:3:Example.C", "item:4:Example.D"
    local first, second = thing("1", "Example.A"), thing("2", "Example.B")
    assert(app:setLabels("rack", {a, b, c, d}))
    assert(app:setLabels("shelf", {c}))
    assert(app:setChecklist({ids = {d}, types = {}}))
    assert(app:setItemLabels(first, {a, "native:Food", b, c, d}))
    assert(app:setItemLabels(second, {b, a}))
    assert(app:setLabels("rack", {}))
    App.reset()
    app = assert(App.get(0))
    same(app:itemLabels(first), {"native:Food", c, d})
    same(app:itemLabels(second), {})
    worldName = previous
end)

test("a mark to pick something up comes off once it is carried", function()
    App.reset()
    local app = assert(App.get(0))
    local axe, carried = thing(52, "Base.Axe"), {}
    player.getInventory = function() return {getItems = function()
        return {size = function() return #carried end, get = function(_, index) return carried[index + 1] end} end} end
    assert(app:setItemWanted(axe, true))
    clock = clock + 2000; App.tick()
    assert(app:onChecklist("ids", "item:52:Base.Axe"))
    carried[1] = thing(52, "Base.Axe")
    clock = clock + 2000; App.tick()
    assert(not app:onChecklist("ids", "item:52:Base.Axe"))
    player.getInventory = nil
end)

test("pickup checks keep same-ID items of other types and clear carried marks in checklist order", function()
    App.reset()
    local app = assert(App.get(0))
    local first, second, missing = "item:73:Example.One", "item:75:Example.Two", "item:73:Example.Other"
    local before = app:getChecklist()
    assert(app:setChecklist({ids = {first, missing, "native:Food", second}, types = {"Example.Bag"}}))
    local function inventory(items)
        return {getItems = function() return {size = function() return #items end,
            get = function(_, index) return items[index + 1] end} end}
    end
    local bag = thing(74, "Example.Bag")
    bag.getInventory = function() return inventory({thing(73, "Example.One")}) end
    player.getInventory = function() return inventory({thing(75, "Example.Two"), bag}) end
    local save, writes = Schema.save, {}
    Schema.save = function(path, state, spec)
        if path == app.path .. "/state" then writes[#writes + 1] = app:getChecklist().ids end
        return save(path, state, spec)
    end
    clock = clock + 2000; App.tick()
    Schema.save, player.getInventory = save, nil
    same(app:getChecklist().ids, {missing, "native:Food"})
    assert(#writes > 0)
    same(writes[#writes], {missing, "native:Food"})
    same(app:getChecklist().types, {"Example.Bag"})
    assert(app:setChecklist(before))
end)

test("keeping a kind is saved, and damaged storage data costs only what is damaged", function()
    App.reset()
    local app = assert(App.get(0))
    assert(app:keepType("Base.Nails", true) and app:isTypeKept("Base.Nails"))
    local details = app.store:field("details")
    details.good, details.bad, details.worse = {name = "Pantry"}, 7, {name = {}, order = "sideways"}
    app.state.keepTypes[12] = true
    assert(app:persist())
    App.reset()
    app = assert(App.get(0))
    assert(app:isTypeKept("Base.Nails") and app.state.keepTypes[12] == nil)
    assert(app.state.storage.good.name == "Pantry" and app.state.storage.bad == nil and app.state.storage.worse == nil)
end)

test("turning automatic put-away off forgets the trip, and so does a world opened while it is off", function()
    App.reset()
    local app = assert(App.get(0))
    assert(Options.set("autoPutAway", true)); App.tick()
    app.state.trip = {who = "Ann", had = {}}
    assert(Options.set("autoPutAway", false)); App.tick()
    assert(app.forgotten and app.state.trip == nil)
    app.state.trip = {who = "Ann", had = {}}
    assert(app:persist())
    App.reset()
    assert(assert(App.get(0)).state.trip == nil)
end)

test("Put Away pressed again starts afresh from a paused one, unless that one is carrying something", function()
    App.reset()
    local app = assert(App.get(0))
    local request = {shortcutIntent = "put-away", only = {["1"] = true}}
    local status = {hasJob = true, intent = "put-away", canResume = true, carried = 0}
    app.jobs.status = function() return status end
    assert(app:again(request) == false)
    status.carried = 2
    assert(app:again(request) == true)
    status.canResume, status.carried = false, 0
    local found, outcome = app:again(request)
    assert(found and outcome == "running")
end)

test("a job for certain items is not offered again as the last one", function()
    App.reset()
    local app = assert(App.get(0))
    assert(app:rememberSetup({scope = "inventory", filter = {all = true, ids = {}, types = {}}, destination = {kind = "labels", labels = {}}, only = {["1"] = true}}))
    assert(app:lastSetup() == nil)
end)

test("the game item catalog is read once and custom categories refresh it", function()
    App.reset()
    local reads, original = 0, getAllItems
    getAllItems = function() reads = reads + 1; return original() end
    local first = assert(App.catalog())
    assert(App.catalog() == first and reads == 1)
    assert(App.saveCategory({name = "Fresh", types = {}, includes = {}}))
    local second = assert(App.catalog())
    assert(second ~= first and reads == 1 and second.categories[#second.categories].name == "Fresh")
    getAllItems = original
end)

test("an item's current display category may differ from its catalog entry", function()
    local catalog = require "SecondNature/Logistics/Catalog"
    local category = "ModdedCategory"
    local value = { getDisplayCategory = function() return category end, getCategory = function() return "Fallback" end }
    assert(catalog.read())
    assert(catalog.categoryId(value) == "native:ModdedCategory")
    category = "Unlisted"
    assert(catalog.categoryId(value) == "native:Unlisted")
    category = ""
    assert(catalog.categoryId(value) == "native:Fallback")
end)
test("a world change lets go of what was read of the old world: the place graph and the eating clocks", function()
    local places, needs = placesForgotten, driven.forgotten or 0
    App.reset()
    assert(placesForgotten == places + 1 and (driven.forgotten or 0) == needs + 1)
end)

print(passed .. " App integration cases passed (explicit world/action and file doubles)")
