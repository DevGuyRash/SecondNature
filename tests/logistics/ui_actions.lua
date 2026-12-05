-- The single way a click becomes work. Windows and the session are doubles; UI, the logger and Options are real.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
S.game()
local passed, f = 0, nil
function getTimestampMs() return 1 end
function instanceof() return false end
function getSpecificPlayer() return f and f.player end
HaloTextHelper = {addBadText = function(_, text) f.bad = text end, addGoodText = function(_, text) f.good = text end}
local function double(name, value) package.loaded["SecondNature/Logistics/" .. name] = value end
double("App", {get = function() return f.app end, peek = function() return f.app end,
    reviewPreference = function(request)
        local key = request and request.destination.kind == "trash" and "confirmQuickCleanup" or "confirmQuickMoves"
        return f.preferences[key] == true, key
    end})
double("MainWindow", {open = {}, show = function(_, page, context) f.page, f.pageContext = page, context end, closeAll = function() end})
double("JobBar", {bars = {}, show = function() f.bar = {}; return f.bar end, tick = function() end, closeAll = function() end})
double("Review", {open = {}, show = function(_, options) f.review = options; return options end, closeAll = function() end})
double("AreaPicker", {open = {}, start = function(_, done) f.areaDone = done; return {} end, closeAll = function() end})
double("PlanList", {})
double("StorageView", {tick = function() end, closeAll = function() end})
local UI = require "SecondNature/Logistics/UI"
local function test(name, run)
    f = {player = {}, preferences = {jobBar = true}, plan = {moves = {{}}, skipped = {}, label = "Take nails"}}
    f.app = {player = f.player, preview = function(_, request) f.previewed = request; return f.plan, f.problem end,
        start = function(_, plan, options) f.started, f.startOptions = plan, options; if f.refuse then return nil, f.refuse end return true end,
        again = function(_, request) if f.mine and request.shortcutIntent == f.mine then return true, f.outcome, f.againError end return false end,
        world = {owns = function(_, c) return c == "bag" end},
        rememberSetup = function() f.remembered = true; return true end, previewCondense = function() return f.plan, f.problem end}
    run()
    passed = passed + 1
    S.pass(name)
end
local function request(kind) return {scope = "room", filter = {all = true, ids = {}, types = {}}, destination = {kind = kind or "inventory", labels = {}}} end

test("a click starts the job at once when no review is wanted", function()
    assert(UI.act(0, request()))
    assert(f.started == f.plan and f.startOptions ~= nil and not f.review and not f.page)
end)

test("pressing a toolbar button again carries on with its job instead of planning another", function()
    f.mine, f.outcome = "matching:nearby", "resumed"
    local what = request(); what.shortcutIntent = "matching:nearby"
    local ok, outcome, kind = UI.act(0, what)
    assert(ok and outcome == "resumed" and kind == "continued" and not f.previewed and not f.started and not f.bad)
    f.outcome, f.againError = nil, "Aiming paused the job. Stop that action before choosing Resume."
    ok = UI.act(0, what)
    assert(ok == nil and f.bad == f.againError and not f.previewed and not f.started)
    what.shortcutIntent = "matching:displayed"
    assert(UI.act(0, what) and f.started == f.plan)
    f.started, f.mine, f.outcome = nil, "condense", "running"
    assert(UI.condense(0) and not f.started)
end)

test("nothing to do says why, opens nothing and starts nothing", function()
    f.plan = {moves = {}, skipped = {{itemName = "Axe", reason = "Equipped"}}, pending = 0}
    assert(UI.act(0, request()))
    assert(f.bad == "Axe: Equipped" and not f.started and not f.review and not f.page and not f.remembered)
end)

test("a refused plan tells the player and opens no window", function()
    f.plan, f.problem = nil, "No usable known trash can"
    local ok, err = UI.act(0, request("trash"))
    assert(ok == nil and err == f.problem and f.bad == f.problem and not f.page)
end)

test("a wanted review waits, then starts with the same plan", function()
    f.preferences.confirmQuickCleanup = true
    UI.act(0, request("trash"))
    assert(f.review and not f.started and f.review.preference == "confirmQuickCleanup")
    assert(f.review.start() and f.started == f.plan)
    f.review.other()
    assert(f.page == "plan" and f.pageContext.request.destination.kind == "trash")
end)

test("deleting carried items is always confirmed, from any entrance", function()
    for _, change in ipairs({{scope = "inventory"}, {includeInventory = true}, {scope = "container", sourceContainer = "bag"}}) do
        f.review = nil
        local what = request("trash")
        for key, value in pairs(change) do what[key] = value end
        UI.act(0, what, {quiet = true})
        assert(f.review and f.review.preference == nil and not f.started)
    end
    f.review = nil
    UI.act(0, request("trash"))
    assert(not f.review and f.started, "Loot that is not carried follows the player's setting")
end)

test("a review can skip trash can checks for this job only", function()
    f.preferences.confirmQuickCleanup = true
    local App = package.loaded["SecondNature/Logistics/App"]
    local before = App.reviewPreference
    App.reviewPreference = function(what, bin) if bin then return true, "confirmBinReviews" end return before(what) end
    UI.act(0, request("trash"))
    assert(f.review.startWithoutBins() and f.startOptions.reviewBins == false)
    App.reviewPreference = before
end)

test("an area job asks for the area first and cancels quietly", function()
    local what = request()
    what.scope = "area"
    UI.act(0, what, {area = true})
    assert(f.areaDone and not f.previewed)
    f.areaDone(nil)
    assert(not f.previewed and not f.started)
    f.areaDone({x1 = 1, y1 = 1, x2 = 2, y2 = 2, z = 0})
    assert(f.previewed.area.x2 == 2 and f.started)
end)

test("a start refusal is told to the player", function()
    f.refuse = "Get out of the vehicle first"
    UI.act(0, request())
    assert(f.bad == f.refuse)
end)

test("condense says when bags are already packed well", function()
    f.plan = {moves = {}, skipped = {}, pending = 0, condense = {reason = "Already packed"}}
    assert(UI.condense(0) and f.good == "Already packed" and not f.started)
end)

test("Put Away says when nothing carried has a place, and otherwise plans a job for just those items", function()
    local entries = {}
    f.app.world.forgetGlance = function() end
    f.app.world.putAway = function() return entries end
    f.app.world.nearHere = function() return "here" end
    assert(UI.putAway(0, "toolbar.put-away") and f.bad == "Nothing you carry has a place here" and not f.previewed)
    entries[1] = {item = {getID = function() return 7 end}}
    assert(UI.putAway(0, "menu.item") and f.previewed.only["7"] and f.previewed.destination.near == "here" and f.started == f.plan)
end)

test("the job key shows the job while there is one, and otherwise opens or closes the planner", function()
    f.app.status = function() return {recovery = {}} end
    f.app.active = function() return f.running == true end
    local body = {num = 0}
    UI.onJobKey(body)
    assert(f.page == "plan" and not f.bar)
    f.running = true
    UI.onJobKey(body)
    assert(f.bar and f.bar.pinned == true)
end)

test("install registers the module's own events and the job key, once, through Hooks", function()
    local events = S.events({ "OnTick", "OnGameStart", "OnDisconnect", "OnMainMenuEnter", "OnKeyPressed" })
    local Settings = require "SecondNature/Core/Data/Settings"
    Settings.register({{id = "logistics", title = "Logistics", settings = require("SecondNature/Logistics/Options").schema}})
    for _ = 1, 2 do UI.install() end
    assert(events.count("OnTick") == 1 and events.count("OnGameStart") == 1 and events.count("OnDisconnect") == 1
        and events.count("OnMainMenuEnter") == 1 and events.count("OnKeyPressed") == 1, "a second install replaces the first")
end)

test("an Escape is a window's only when that window takes it, and the strip goes with its session", function()
    local Main, Review, JobBar = package.loaded["SecondNature/Logistics/MainWindow"], package.loaded["SecondNature/Logistics/Review"],
        package.loaded["SecondNature/Logistics/JobBar"]
    local takes = false
    Main.open[0] = {isVisible = function() return true end, attended = function() return takes end}
    assert(not UI.escapeGuard(0), "the planner is open but the pointer is elsewhere: the Escape is the game's")
    takes = true
    assert(UI.escapeGuard(0), "the pointer is over it: the Escape closes it")
    Main.open[0] = nil
    Review.open[0] = {isVisible = function() return true end, attended = function() return false end}
    assert(not UI.escapeGuard(0), "a review that is not attended does not take it either")
    Review.open[0] = nil
    -- The job strip of a player whose session is gone (died, or a new game) is hidden.
    getNumActivePlayers = function() return 1 end
    f.player = {getPlayerNum = function() return 0 end, isDead = function() return true end, getJoypadBind = function() return -1 end}
    local shown = true
    JobBar.bars[0] = {isVisible = function() return shown end, setVisible = function(_, on) shown = on end, pinned = true}
    UI.tick()
    assert(shown == false and JobBar.bars[0].pinned == false, "a dead survivor's job strip is hidden")
    JobBar.bars[0] = nil
    getNumActivePlayers = nil
end)

test("the Options buttons open their page for the player at the controls, for player 0 on the main menu, and nothing while off", function()
    local Options = require "SecondNature/Logistics/Options"
    local action
    for _, entry in ipairs(Options.schema) do if entry.id == "openCategories" then action = entry.action end end
    assert(action, "the button is declared")
    f.page = nil
    action()
    assert(f.page == "categories", "no survivor on the main menu: it opens for player 0")
    f.page = nil
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    Hooks.off("logistics")
    action()
    assert(f.page == nil, "a module that is off opens nothing")
    Hooks.enable("logistics")
end)

S.pass(passed .. " UI action cases (window and engine doubles)")
